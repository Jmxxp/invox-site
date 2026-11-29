-- Store progress belongs to the verified Epic player, independent of the device.
begin;

create table invox_private.player_store_progress (
  player_id uuid primary key references invox_private.player_accounts(user_id) on delete cascade,
  coins integer not null default 0 check (coins between 0 and 2000000000),
  level integer not null default 1 check (level >= 1)
);

-- Starter sets are native art and deliberately do not acquire a rarity or a
-- purchase requirement simply because they can be added to the wishlist.
create table invox_private.store_native_outfits (
  item_id text collate "C" primary key check (item_id ~ '^invox_set_[a-z0-9_]{1,69}$')
);
insert into invox_private.store_native_outfits (item_id) values
  ('invox_set_abobora'),
  ('invox_set_adventurer'),
  ('invox_set_agente_secreto'),
  ('invox_set_alienigena'),
  ('invox_set_anao'),
  ('invox_set_arqueiro'),
  ('invox_set_astronauta'),
  ('invox_set_ballet_dancer'),
  ('invox_set_banana'),
  ('invox_set_bruxa'),
  ('invox_set_cavaleiro'),
  ('invox_set_chef'),
  ('invox_set_ciclope'),
  ('invox_set_cientista'),
  ('invox_set_congelado'),
  ('invox_set_cowboy'),
  ('invox_set_dinosaur'),
  ('invox_set_duck'),
  ('invox_set_elfo'),
  ('invox_set_esqueleto'),
  ('invox_set_executive'),
  ('invox_set_firefighter'),
  ('invox_set_flamejante'),
  ('invox_set_footballer'),
  ('invox_set_forcas_especiais'),
  ('invox_set_general'),
  ('invox_set_goblin'),
  ('invox_set_lenda_do_invox'),
  ('invox_set_lobisomem'),
  ('invox_set_lumberjack'),
  ('invox_set_mage'),
  ('invox_set_magician'),
  ('invox_set_necromante'),
  ('invox_set_ninja'),
  ('invox_set_piloto'),
  ('invox_set_pirata'),
  ('invox_set_pizza'),
  ('invox_set_protecao_radioativa'),
  ('invox_set_quimico'),
  ('invox_set_radioativo'),
  ('invox_set_robo'),
  ('invox_set_robo_de_ouro'),
  ('invox_set_samurai'),
  ('invox_set_santa'),
  ('invox_set_street_dance'),
  ('invox_set_unicorn'),
  ('invox_set_urso'),
  ('invox_set_viking'),
  ('invox_set_void'),
  ('invox_set_zumbi');

create table invox_private.player_wishlist (
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  item_id text collate "C" not null check (item_id ~ '^[a-z][a-z0-9_-]{0,79}$'),
  primary key (player_id, item_id)
);

create table invox_private.reward_codes (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  code text collate "C" not null unique check (code ~ '^[A-Z0-9][A-Z0-9_-]{3,31}$'),
  reward_coins integer not null check (reward_coins between 0 and 1000000),
  reward_item_id text collate "C" references invox_private.cosmetic_catalogue(item_id),
  active boolean not null default true,
  expires_at timestamptz,
  max_uses integer check (max_uses between 1 and 1000000),
  uses integer not null default 0 check (uses >= 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  check (reward_coins > 0 or reward_item_id is not null),
  check (max_uses is null or uses <= max_uses)
);

create index reward_codes_page_idx on invox_private.reward_codes (created_at desc, id desc);
create index reward_codes_reward_item_idx on invox_private.reward_codes (reward_item_id) where reward_item_id is not null;
create index reward_codes_created_by_idx on invox_private.reward_codes (created_by) where created_by is not null;

create table invox_private.reward_code_redemptions (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  code_id uuid not null references invox_private.reward_codes(id),
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  coins integer not null check (coins between 0 and 1000000),
  reward_item_id text collate "C" references invox_private.cosmetic_catalogue(item_id),
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  unique (code_id, player_id),
  check (coins > 0 or reward_item_id is not null)
);

create index reward_code_redemptions_page_idx on invox_private.reward_code_redemptions (code_id, created_at desc, id desc);
create index reward_code_redemptions_player_idx on invox_private.reward_code_redemptions (player_id);
create index reward_code_redemptions_item_idx on invox_private.reward_code_redemptions (reward_item_id) where reward_item_id is not null;

alter table invox_private.player_store_progress enable row level security;
alter table invox_private.store_native_outfits enable row level security;
alter table invox_private.player_wishlist enable row level security;
alter table invox_private.reward_codes enable row level security;
alter table invox_private.reward_code_redemptions enable row level security;

revoke all on table invox_private.player_store_progress, invox_private.store_native_outfits,
  invox_private.player_wishlist, invox_private.reward_codes, invox_private.reward_code_redemptions
  from public, anon, authenticated, service_role;
grant select, insert (player_id, coins), update (coins) on invox_private.player_store_progress to service_role;
grant select on invox_private.store_native_outfits to service_role;
grant select, insert (player_id, item_id), delete on invox_private.player_wishlist to service_role;
grant select, insert (code, reward_coins, reward_item_id, active, expires_at, max_uses, created_by),
  update (reward_coins, reward_item_id, active, expires_at, max_uses, uses) on invox_private.reward_codes to service_role;
grant select, insert (code_id, player_id, coins, reward_item_id) on invox_private.reward_code_redemptions to service_role;

create function public.invox_player_store_state(p_player_id uuid) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
  v_progress invox_private.player_store_progress;
  v_wishlist jsonb;
begin
  select * into v_player from invox_private.player_accounts where user_id = p_player_id;
  if not found or v_player.epic_account_id is null then
    return pg_catalog.jsonb_build_object('status', 'account_not_initialized');
  end if;
  if v_player.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;

  select * into v_progress from invox_private.player_store_progress where player_id = p_player_id;
  select coalesce(pg_catalog.jsonb_agg(item_id order by item_id), '[]'::jsonb)
    into v_wishlist from invox_private.player_wishlist where player_id = p_player_id;
  return pg_catalog.jsonb_build_object('status', 'active', 'coins', coalesce(v_progress.coins, 0),
    'level', coalesce(v_progress.level, 1), 'wishlist', v_wishlist);
end;
$$;

create function public.invox_player_wishlist_set(p_player_id uuid, p_item_id text, p_favorite boolean) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
begin
  if p_item_id is null or p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$' or p_favorite is null then
    raise exception 'Invalid wishlist selection' using errcode = '22023';
  end if;

  -- Serializes changes to the same player's list and with account moderation.
  select * into v_player from invox_private.player_accounts where user_id = p_player_id for no key update;
  if not found or v_player.epic_account_id is null then
    return pg_catalog.jsonb_build_object('status', 'account_not_initialized');
  end if;
  if v_player.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;

  if p_favorite then
    if not exists (select 1 from invox_private.store_native_outfits where item_id = p_item_id)
      and not exists (select 1 from invox_private.cosmetic_catalogue item where item.item_id = p_item_id and (
        item.active or exists (select 1 from invox_private.player_cosmetic_inventory owned
          where owned.player_id = p_player_id and owned.item_id = item.item_id)
      )) then
      return pg_catalog.jsonb_build_object('status', 'item_unavailable');
    end if;
    if not exists (select 1 from invox_private.player_wishlist where player_id = p_player_id and item_id = p_item_id) then
      if (select pg_catalog.count(*) from invox_private.player_wishlist where player_id = p_player_id) >= 2048 then
        return pg_catalog.jsonb_build_object('status', 'wishlist_full');
      end if;
      insert into invox_private.player_wishlist (player_id, item_id) values (p_player_id, p_item_id);
    end if;
  else
    delete from invox_private.player_wishlist where player_id = p_player_id and item_id = p_item_id;
  end if;
  return public.invox_player_store_state(p_player_id);
end;
$$;

create function public.invox_player_redeem_code(p_player_id uuid, p_code text) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
  v_code invox_private.reward_codes;
  v_awarded_item text;
  v_wallet integer;
begin
  if p_code is null or p_code !~ '^[A-Z0-9][A-Z0-9_-]{3,31}$' then
    raise exception 'Invalid reward code' using errcode = '22023';
  end if;

  -- Account -> code -> catalogue item. Quota and ownership are read under
  -- the same locks as the writes, and every reward plus its receipt is atomic.
  select * into v_player from invox_private.player_accounts where user_id = p_player_id for no key update;
  if not found or v_player.epic_account_id is null then
    return pg_catalog.jsonb_build_object('status', 'account_not_initialized');
  end if;
  if v_player.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;
  select * into v_code from invox_private.reward_codes where code = p_code for no key update;
  if not found then
    return pg_catalog.jsonb_build_object('status', 'code_unavailable');
  end if;
  if exists (select 1 from invox_private.reward_code_redemptions where code_id = v_code.id and player_id = p_player_id) then
    return pg_catalog.jsonb_build_object('status', 'already_redeemed');
  end if;
  if not v_code.active or v_code.expires_at <= pg_catalog.clock_timestamp() or v_code.uses >= v_code.max_uses then
    return pg_catalog.jsonb_build_object('status', 'code_unavailable');
  end if;

  select coins into v_wallet from invox_private.player_store_progress where player_id = p_player_id;
  if coalesce(v_wallet, 0) > 2000000000 - v_code.reward_coins then
    return pg_catalog.jsonb_build_object('status', 'wallet_full');
  end if;
  if v_code.reward_item_id is not null then
    perform 1 from invox_private.cosmetic_catalogue
      where item_id = v_code.reward_item_id and active and unlock_source <> 'starter' for share;
    if not found then
      return pg_catalog.jsonb_build_object('status', 'item_unavailable');
    end if;
    insert into invox_private.player_cosmetic_inventory (player_id, item_id) values (p_player_id, v_code.reward_item_id)
      on conflict (player_id, item_id) do nothing returning item_id into v_awarded_item;
    if found then
      insert into invox_private.player_cosmetic_revision as revisions (player_id, revision) values (p_player_id, 1)
        on conflict (player_id) do update set revision = revisions.revision + 1;
    elsif v_code.reward_coins = 0 then
      return pg_catalog.jsonb_build_object('status', 'item_already_owned');
    end if;
  end if;
  if v_code.reward_coins > 0 then
    insert into invox_private.player_store_progress as progress (player_id, coins) values (p_player_id, v_code.reward_coins)
      on conflict (player_id) do update set coins = progress.coins + excluded.coins;
  end if;
  insert into invox_private.reward_code_redemptions (code_id, player_id, coins, reward_item_id)
    values (v_code.id, p_player_id, v_code.reward_coins, v_awarded_item);
  update invox_private.reward_codes set uses = uses + 1 where id = v_code.id;
  return public.invox_player_store_state(p_player_id) ||
    pg_catalog.jsonb_build_object('reward', pg_catalog.jsonb_build_object('coins', v_code.reward_coins, 'itemId', v_awarded_item));
end;
$$;

create function invox_private.reward_code_output(p_record invox_private.reward_codes) returns jsonb
language sql stable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'id', p_record.id, 'code', p_record.code, 'coins', p_record.reward_coins, 'itemId', p_record.reward_item_id,
    'active', p_record.active, 'expiresAt', p_record.expires_at, 'maxUses', p_record.max_uses,
    'uses', p_record.uses, 'createdAt', p_record.created_at
  );
$$;

create function public.invox_admin_reward_codes_list(p_admin_id uuid, p_cursor uuid, p_limit integer) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_before timestamptz;
  v_page jsonb;
  v_cursor uuid;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_limit is null or p_limit not between 1 and 100 then
    raise exception 'Invalid page size' using errcode = '22023';
  end if;
  if p_cursor is not null then
    select created_at into v_before from invox_private.reward_codes where id = p_cursor;
    if not found then raise exception 'Invalid code cursor' using errcode = '22023'; end if;
  end if;
  with candidates as (
    select code_row as record, id, created_at from invox_private.reward_codes code_row
    where p_cursor is null or (created_at, id) < (v_before, p_cursor)
    order by created_at desc, id desc limit p_limit + 1
  ), page as (
    select * from candidates order by created_at desc, id desc limit p_limit
  )
  select coalesce(pg_catalog.jsonb_agg(invox_private.reward_code_output(record) order by created_at desc, id desc), '[]'::jsonb),
    case when (select pg_catalog.count(*) from candidates) > p_limit
      then (select id from page order by created_at, id limit 1) end
    into v_page, v_cursor from page;
  return pg_catalog.jsonb_build_object('codes', v_page, 'nextCursor', v_cursor);
end;
$$;

create function public.invox_admin_reward_code_save(
  p_admin_id uuid, p_id uuid, p_code text, p_coins integer, p_item_id text,
  p_active boolean, p_expires_at timestamptz, p_max_uses integer
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_saved invox_private.reward_codes;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_code is null or p_code !~ '^[A-Z0-9][A-Z0-9_-]{3,31}$' or
    p_active is null or p_coins is null or p_coins not between 0 and 1000000 or
    (p_coins = 0 and p_item_id is null) or
    (p_item_id is not null and p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$') or
    (p_max_uses is not null and p_max_uses not between 1 and 1000000) or
    (p_expires_at is not null and not pg_catalog.isfinite(p_expires_at)) then
    raise exception 'Invalid reward code configuration' using errcode = '22023';
  end if;
  if p_id is not null then
    select * into v_saved from invox_private.reward_codes where id = p_id for no key update;
    if not found then return pg_catalog.jsonb_build_object('status', 'code_not_found'); end if;
    if v_saved.code <> p_code then return pg_catalog.jsonb_build_object('status', 'code_immutable'); end if;
    if p_max_uses < v_saved.uses then return pg_catalog.jsonb_build_object('status', 'limit_below_uses'); end if;
  end if;
  if p_item_id is not null and (p_id is null or p_item_id is distinct from v_saved.reward_item_id or (p_active and not v_saved.active)) then
    perform 1 from invox_private.cosmetic_catalogue where item_id = p_item_id and active and unlock_source <> 'starter';
    if not found then return pg_catalog.jsonb_build_object('status', 'item_unavailable'); end if;
  end if;
  if p_id is null then
    insert into invox_private.reward_codes (code, reward_coins, reward_item_id, active, expires_at, max_uses, created_by)
      values (p_code, p_coins, p_item_id, p_active, p_expires_at, p_max_uses, p_admin_id)
      on conflict (code) do nothing returning * into v_saved;
    if not found then return pg_catalog.jsonb_build_object('status', 'code_conflict'); end if;
  else
    update invox_private.reward_codes set reward_coins = p_coins, reward_item_id = p_item_id,
      active = p_active, expires_at = p_expires_at, max_uses = p_max_uses
      where id = p_id returning * into v_saved;
  end if;
  return pg_catalog.jsonb_build_object('status', 'saved', 'code', invox_private.reward_code_output(v_saved));
end;
$$;

create function public.invox_admin_reward_code_redemptions(p_admin_id uuid, p_code_id uuid, p_cursor uuid, p_limit integer) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_before timestamptz;
  v_page jsonb;
  v_cursor uuid;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_limit is null or p_limit not between 1 and 100 or p_code_id is null then
    raise exception 'Invalid redemption query' using errcode = '22023';
  end if;
  if not exists (select 1 from invox_private.reward_codes where id = p_code_id) then
    return pg_catalog.jsonb_build_object('status', 'code_not_found');
  end if;
  if p_cursor is not null then
    select created_at into v_before from invox_private.reward_code_redemptions where id = p_cursor and code_id = p_code_id;
    if not found then raise exception 'Invalid redemption cursor' using errcode = '22023'; end if;
  end if;
  with candidates as (
    select id, player_id, coins, reward_item_id, created_at from invox_private.reward_code_redemptions
    where code_id = p_code_id and (p_cursor is null or (created_at, id) < (v_before, p_cursor))
    order by created_at desc, id desc limit p_limit + 1
  ), page as (
    select * from candidates order by created_at desc, id desc limit p_limit
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id', page.id, 'playerId', page.player_id,
      'displayName', player.display_name, 'coins', page.coins, 'itemId', page.reward_item_id,
      'createdAt', page.created_at) order by page.created_at desc, page.id desc), '[]'::jsonb),
    case when (select pg_catalog.count(*) from candidates) > p_limit
      then (select id from page order by created_at, id limit 1) end
    into v_page, v_cursor from page
    join invox_private.player_accounts player on player.user_id = page.player_id;
  return pg_catalog.jsonb_build_object('status', 'listed', 'redemptions', v_page, 'nextCursor', v_cursor);
end;
$$;

revoke all on function public.invox_player_store_state(uuid), public.invox_player_wishlist_set(uuid, text, boolean),
  public.invox_player_redeem_code(uuid, text), invox_private.reward_code_output(invox_private.reward_codes),
  public.invox_admin_reward_codes_list(uuid, uuid, integer),
  public.invox_admin_reward_code_save(uuid, uuid, text, integer, text, boolean, timestamptz, integer),
  public.invox_admin_reward_code_redemptions(uuid, uuid, uuid, integer)
  from public, anon, authenticated, service_role;

grant execute on function public.invox_player_store_state(uuid), public.invox_player_wishlist_set(uuid, text, boolean),
  public.invox_player_redeem_code(uuid, text), invox_private.reward_code_output(invox_private.reward_codes),
  public.invox_admin_reward_codes_list(uuid, uuid, integer),
  public.invox_admin_reward_code_save(uuid, uuid, text, integer, text, boolean, timestamptz, integer),
  public.invox_admin_reward_code_redemptions(uuid, uuid, uuid, integer)
  to service_role;

commit;
