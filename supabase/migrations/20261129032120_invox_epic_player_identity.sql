-- Link the Epic identity verified by invox-api to the existing player UUID.
begin;

alter table invox_private.player_accounts
  add column epic_account_id text collate "C" unique check (epic_account_id ~ '^[0-9a-f]{32}$');

-- Keep the Supabase Auth deletion cascade for existing Google player rows.
-- Epic player UUIDs are owned by INVOX and have no matching auth.users row.
alter table invox_private.player_accounts
  add column legacy_auth_user_id uuid generated always as (
    case when epic_account_id is null then user_id end
  ) stored references auth.users(id) on delete cascade,
  drop constraint player_accounts_user_id_fkey;

create index player_accounts_legacy_auth_user_id_idx
  on invox_private.player_accounts (legacy_auth_user_id) where legacy_auth_user_id is not null;

grant insert (epic_account_id), update (display_name) on invox_private.player_accounts to service_role;

create function public.invox_epic_player_bootstrap(p_epic_account_id text, p_display_name text) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_account invox_private.player_accounts;
  v_display_name text;
begin
  if p_epic_account_id is null or p_epic_account_id !~ '^[0-9a-f]{32}$' then
    raise exception 'Invalid Epic account ID' using errcode = '22023';
  end if;

  v_display_name := nullif(pg_catalog.btrim(pg_catalog.left(pg_catalog.btrim(pg_catalog.regexp_replace(
    pg_catalog.regexp_replace(pg_catalog.left(p_display_name, 160), U&'[\200B-\200F\202A-\202E\2060-\2069\FEFF]', '', 'g'),
    '[[:space:][:cntrl:]]+', ' ', 'g'
  )), 32)), '');

  select * into v_account from invox_private.player_accounts where epic_account_id = p_epic_account_id;
  if not found then
    insert into invox_private.player_accounts (user_id, epic_account_id, display_name)
    values (pg_catalog.gen_random_uuid(), p_epic_account_id, coalesce(v_display_name, 'Jogador Epic'))
    on conflict (epic_account_id) do nothing
    returning * into v_account;
    if not found then
      select * into strict v_account from invox_private.player_accounts where epic_account_id = p_epic_account_id;
    end if;
  end if;

  if v_account.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;
  if v_display_name is not null and v_account.display_name <> v_display_name then
    update invox_private.player_accounts set display_name = v_display_name
    where user_id = v_account.user_id and banned_at is null
    returning * into v_account;
    if not found then
      return pg_catalog.jsonb_build_object('status', 'banned');
    end if;
  end if;
  return pg_catalog.jsonb_build_object(
    'status', 'active',
    'account', pg_catalog.jsonb_build_object(
      'id', v_account.user_id, 'displayName', v_account.display_name, 'createdAt', v_account.created_at
    )
  );
end;
$$;

create function public.invox_epic_player_id(p_epic_account_id text) returns uuid
language sql stable security invoker set search_path = '' as $$
  select user_id from invox_private.player_accounts where epic_account_id = p_epic_account_id;
$$;

revoke all on function public.invox_epic_player_bootstrap(text, text), public.invox_epic_player_id(text)
  from public, anon, authenticated, service_role;
grant execute on function public.invox_epic_player_bootstrap(text, text), public.invox_epic_player_id(text)
  to service_role;

create or replace function public.invox_player_cosmetics_snapshot(
  p_user_id uuid, p_catalog_revision bigint default null, p_inventory_revision bigint default null
) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_catalog_revision bigint;
  v_inventory_revision bigint;
  v_banned_at timestamptz;
  v_epic_account_id text;
  v_result jsonb;
  v_rows jsonb;
begin
  select banned_at, epic_account_id into v_banned_at, v_epic_account_id
  from invox_private.player_accounts where user_id = p_user_id;
  if not found or (v_epic_account_id is null and invox_private.google_player_display_name(p_user_id) is null) then
    return pg_catalog.jsonb_build_object('status', 'google_required');
  end if;
  if v_banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;

  select revision into strict v_catalog_revision from invox_private.cosmetic_catalogue_revision where singleton;
  v_inventory_revision := invox_private.cosmetic_inventory_revision(p_user_id);
  v_result := pg_catalog.jsonb_build_object('status', 'active',
    'catalogRevision', v_catalog_revision, 'inventoryRevision', v_inventory_revision);

  if p_catalog_revision is distinct from v_catalog_revision then
    select coalesce(pg_catalog.jsonb_agg(invox_private.cosmetic_output(item) order by item.item_id), '[]'::jsonb)
    into v_rows from invox_private.cosmetic_catalogue item;
    v_result := v_result || pg_catalog.jsonb_build_object('items', v_rows);
  end if;
  if p_inventory_revision is distinct from v_inventory_revision then
    select coalesce(pg_catalog.jsonb_agg(item_id order by item_id), '[]'::jsonb)
    into v_rows from invox_private.player_cosmetic_inventory where player_id = p_user_id;
    v_result := v_result || pg_catalog.jsonb_build_object('ownedItemIds', v_rows);
  end if;
  return v_result;
end;
$$;

create or replace function public.invox_admin_player_cosmetic_set(
  p_admin_id uuid, p_user_id uuid, p_item_id text, p_owned boolean, p_request_id uuid, p_reason text default ''
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_item_source text;
  v_banned_at timestamptz;
  v_epic_account_id text;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_request jsonb;
  v_result jsonb;
  v_changed boolean;
  v_revision bigint;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_user_id is null or p_request_id is null or p_owned is null or p_item_id is null
    or p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$' or pg_catalog.char_length(v_reason) > 240 then
    raise exception 'Invalid inventory action' using errcode = '22023';
  end if;

  v_request := pg_catalog.jsonb_build_object('kind', 'inventory', 'playerId', p_user_id,
    'itemId', p_item_id, 'owned', p_owned, 'reason', v_reason);
  v_result := invox_private.replay_cosmetic_admin_action(p_admin_id, p_request_id, v_request);
  if v_result is not null then return v_result; end if;

  -- Serialize against the account ban and against other grants to this player.
  select banned_at, epic_account_id into v_banned_at, v_epic_account_id
  from invox_private.player_accounts where user_id = p_user_id for no key update;
  if not found then raise exception 'Player account not found' using errcode = 'P0002'; end if;
  if v_banned_at is not null then raise exception 'invox_account_banned' using errcode = '55000'; end if;
  if v_epic_account_id is null and invox_private.google_player_display_name(p_user_id) is null then
    raise exception 'Player account needs a verified identity' using errcode = '22023';
  end if;

  select unlock_source into v_item_source from invox_private.cosmetic_catalogue where item_id = p_item_id;
  if not found then raise exception 'Cosmetic not found' using errcode = 'P0002'; end if;
  if v_item_source = 'starter' then raise exception 'invox_starter_item' using errcode = '55000'; end if;

  if p_owned then
    insert into invox_private.player_cosmetic_inventory (player_id, item_id) values (p_user_id, p_item_id)
    on conflict (player_id, item_id) do nothing;
    v_changed := found;
  else
    delete from invox_private.player_cosmetic_inventory where player_id = p_user_id and item_id = p_item_id;
    v_changed := found;
  end if;

  if v_changed then
    insert into invox_private.player_cosmetic_revision as versions (player_id, revision) values (p_user_id, 1)
    on conflict (player_id) do update set revision = versions.revision + 1
    returning revision into v_revision;
  else
    v_revision := invox_private.cosmetic_inventory_revision(p_user_id);
  end if;

  v_result := pg_catalog.jsonb_build_object('itemId', p_item_id, 'owned', p_owned,
    'changed', v_changed, 'replayed', false, 'inventoryRevision', v_revision);
  insert into invox_private.cosmetic_admin_actions (admin_id, request_id, player_id, item_id, request, result)
  values (p_admin_id, p_request_id, p_user_id, p_item_id, v_request, v_result);
  return v_result;
end;
$$;

commit;
