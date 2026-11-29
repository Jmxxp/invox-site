-- Account-owned cosmetics. The service maps stable IDs to built-in game assets.
begin;

create table invox_private.cosmetic_catalogue (
  item_id text collate "C" primary key check (item_id ~ '^[a-z][a-z0-9_-]{0,79}$'),
  slot text not null check (slot in ('shirt', 'outer', 'pants', 'shoes', 'back', 'head', 'face', 'ears', 'weapon_finish', 'knife_shape')),
  native_id text not null check (native_id ~ '^[a-z][a-z0-9_-]{0,79}$'),
  display_name text not null check (char_length(display_name) between 1 and 96),
  rarity text not null check (rarity in ('common', 'uncommon', 'rare', 'epic', 'legendary')),
  unlock_source text not null check (unlock_source in ('starter', 'store', 'achievement', 'event')),
  active boolean not null default true,
  unique (slot, native_id),
  check (unlock_source <> 'starter' or active)
);

create table invox_private.cosmetic_catalogue_revision (
  singleton boolean primary key default true check (singleton),
  revision bigint not null check (revision > 0)
);

insert into invox_private.cosmetic_catalogue_revision (revision) values (1);

create table invox_private.player_cosmetic_inventory (
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  item_id text collate "C" not null references invox_private.cosmetic_catalogue(item_id),
  granted_at timestamptz not null default pg_catalog.statement_timestamp(),
  primary key (player_id, item_id)
);

create index player_cosmetic_inventory_item_idx on invox_private.player_cosmetic_inventory (item_id);

create table invox_private.player_cosmetic_revision (
  player_id uuid primary key references invox_private.player_accounts(user_id) on delete cascade,
  revision bigint not null check (revision > 0)
);

create table invox_private.cosmetic_admin_actions (
  id bigint generated always as identity primary key,
  admin_id uuid references auth.users(id) on delete set null,
  request_id uuid not null,
  player_id uuid references invox_private.player_accounts(user_id) on delete cascade,
  item_id text collate "C" not null references invox_private.cosmetic_catalogue(item_id),
  request jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  unique (admin_id, request_id)
);

create index cosmetic_admin_actions_player_idx on invox_private.cosmetic_admin_actions (player_id);
create index cosmetic_admin_actions_item_idx on invox_private.cosmetic_admin_actions (item_id);

alter table invox_private.cosmetic_catalogue enable row level security;
alter table invox_private.cosmetic_catalogue_revision enable row level security;
alter table invox_private.player_cosmetic_inventory enable row level security;
alter table invox_private.player_cosmetic_revision enable row level security;
alter table invox_private.cosmetic_admin_actions enable row level security;

revoke all on table invox_private.cosmetic_catalogue, invox_private.cosmetic_catalogue_revision,
  invox_private.player_cosmetic_inventory, invox_private.player_cosmetic_revision, invox_private.cosmetic_admin_actions
  from public, anon, authenticated, service_role;

grant select, update (rarity, unlock_source, active) on invox_private.cosmetic_catalogue to service_role;
grant select, update (revision) on invox_private.cosmetic_catalogue_revision to service_role;
grant select, insert (player_id, item_id), delete on invox_private.player_cosmetic_inventory to service_role;
grant select, insert (player_id, revision), update (revision) on invox_private.player_cosmetic_revision to service_role;
grant select (admin_id, request_id, request, result), insert (admin_id, request_id, player_id, item_id, request, result)
  on invox_private.cosmetic_admin_actions to service_role;

create function invox_private.advance_cosmetic_catalogue_revision() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  update invox_private.cosmetic_catalogue_revision set revision = revision + 1 where singleton;
  return null;
end;
$$;

create trigger cosmetic_catalogue_changed
  after insert or update or delete on invox_private.cosmetic_catalogue
  for each statement execute function invox_private.advance_cosmetic_catalogue_revision();

create function invox_private.cosmetic_output(p_item invox_private.cosmetic_catalogue) returns jsonb
language sql immutable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'id', p_item.item_id, 'slot', p_item.slot, 'nativeId', p_item.native_id,
    'name', p_item.display_name, 'rarity', p_item.rarity, 'source', p_item.unlock_source, 'active', p_item.active
  );
$$;

create function invox_private.cosmetic_inventory_revision(p_user_id uuid) returns bigint
language sql stable security invoker set search_path = '' as $$
  select coalesce((select revision from invox_private.player_cosmetic_revision where player_id = p_user_id), 0);
$$;

create function public.invox_player_cosmetics_snapshot(
  p_user_id uuid, p_catalog_revision bigint default null, p_inventory_revision bigint default null
) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_catalog_revision bigint;
  v_inventory_revision bigint;
  v_banned_at timestamptz;
  v_result jsonb;
  v_rows jsonb;
begin
  if invox_private.google_player_display_name(p_user_id) is null then
    return pg_catalog.jsonb_build_object('status', 'google_required');
  end if;
  select banned_at into v_banned_at from invox_private.player_accounts where user_id = p_user_id;
  if not found then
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

create function public.invox_admin_cosmetics_list(
  p_admin_id uuid, p_query text default '', p_limit integer default 50, p_after text default null
) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_limit integer := least(100, greatest(1, coalesce(p_limit, 50)));
  v_query text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_query, '')));
  v_result jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if pg_catalog.char_length(v_query) > 80 or (p_after is not null and p_after !~ '^[a-z][a-z0-9_-]{0,79}$') then
    raise exception 'Invalid catalogue query' using errcode = '22023';
  end if;

  with candidates as (
    select item.item_id, item as item_row
    from invox_private.cosmetic_catalogue item
    where (p_after is null or item.item_id > p_after)
      and (v_query = '' or pg_catalog.strpos(item.item_id, v_query) > 0
        or pg_catalog.strpos(pg_catalog.lower(item.display_name), v_query) > 0)
    order by item.item_id
    limit v_limit + 1
  ), page as (
    select * from candidates order by item_id limit v_limit
  )
  select pg_catalog.jsonb_build_object(
    'catalogRevision', (select revision from invox_private.cosmetic_catalogue_revision where singleton),
    'items', coalesce((select pg_catalog.jsonb_agg(invox_private.cosmetic_output(item_row) order by item_id) from page), '[]'::jsonb),
    'nextCursor', case when (select count(*) from candidates) > v_limit then
      (select item_id from page order by item_id desc limit 1) end
  ) into v_result;
  return v_result;
end;
$$;

create function public.invox_admin_player_cosmetics(p_admin_id uuid, p_user_id uuid) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_result jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if not exists (select 1 from invox_private.player_accounts where user_id = p_user_id) then
    raise exception 'Player account not found' using errcode = 'P0002';
  end if;

  select pg_catalog.jsonb_build_object(
    'inventoryRevision', invox_private.cosmetic_inventory_revision(p_user_id),
    'ownedItemIds', coalesce(pg_catalog.jsonb_agg(held.item_id order by held.item_id), '[]'::jsonb),
    'items', coalesce(pg_catalog.jsonb_agg(invox_private.cosmetic_output(item) order by held.item_id), '[]'::jsonb)
  ) into v_result
  from invox_private.player_cosmetic_inventory held
  join invox_private.cosmetic_catalogue item on item.item_id = held.item_id
  where held.player_id = p_user_id;
  return v_result;
end;
$$;

-- This lock is acquired before touching any target. The same key cannot apply
-- two commands even when concurrent requests name different players or items.
create function invox_private.replay_cosmetic_admin_action(p_admin_id uuid, p_request_id uuid, p_request jsonb) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_request jsonb;
  v_result jsonb;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'invox-cosmetics:' || p_admin_id::text || ':' || p_request_id::text, 0));
  select request, result into v_request, v_result from invox_private.cosmetic_admin_actions
    where admin_id = p_admin_id and request_id = p_request_id;
  if v_request is distinct from p_request and found then
    raise exception 'invox_request_conflict' using errcode = '23505';
  end if;
  return v_result || '{"replayed":true}'::jsonb;
end;
$$;

create function public.invox_admin_player_cosmetic_set(
  p_admin_id uuid, p_user_id uuid, p_item_id text, p_owned boolean, p_request_id uuid, p_reason text default ''
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_item_source text;
  v_banned_at timestamptz;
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
  select banned_at into v_banned_at from invox_private.player_accounts where user_id = p_user_id for no key update;
  if not found then raise exception 'Player account not found' using errcode = 'P0002'; end if;
  if v_banned_at is not null then raise exception 'invox_account_banned' using errcode = '55000'; end if;
  if invox_private.google_player_display_name(p_user_id) is null then
    raise exception 'Player account needs Google authentication' using errcode = '22023';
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

create function public.invox_admin_cosmetic_update(
  p_admin_id uuid, p_item_id text, p_rarity text, p_source text, p_active boolean, p_request_id uuid, p_reason text default ''
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_item invox_private.cosmetic_catalogue;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_request jsonb;
  v_result jsonb;
  v_revision bigint;
  v_changed boolean;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_request_id is null or p_item_id is null or p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$'
    or p_active is null or p_rarity is null or p_rarity not in ('common', 'uncommon', 'rare', 'epic', 'legendary')
    or p_source is null or p_source not in ('starter', 'store', 'achievement', 'event') or pg_catalog.char_length(v_reason) > 240 then
    raise exception 'Invalid catalogue action' using errcode = '22023';
  end if;

  v_request := pg_catalog.jsonb_build_object('kind', 'catalogue', 'itemId', p_item_id,
    'rarity', p_rarity, 'source', p_source, 'active', p_active, 'reason', v_reason);
  v_result := invox_private.replay_cosmetic_admin_action(p_admin_id, p_request_id, v_request);
  if v_result is not null then return v_result; end if;

  select * into v_item from invox_private.cosmetic_catalogue where item_id = p_item_id for no key update;
  if not found then raise exception 'Cosmetic not found' using errcode = 'P0002'; end if;
  if (p_source = 'starter') <> (v_item.unlock_source = 'starter') or (p_source = 'starter' and not p_active) then
    raise exception 'invox_starter_item' using errcode = '55000';
  end if;

  v_changed := (v_item.rarity, v_item.unlock_source, v_item.active) is distinct from (p_rarity, p_source, p_active);
  if v_changed then
    update invox_private.cosmetic_catalogue set rarity = p_rarity, unlock_source = p_source, active = p_active
    where item_id = p_item_id returning * into v_item;
  end if;
  select revision into strict v_revision from invox_private.cosmetic_catalogue_revision where singleton;
  v_result := pg_catalog.jsonb_build_object('item', invox_private.cosmetic_output(v_item),
    'catalogRevision', v_revision, 'changed', v_changed, 'replayed', false);
  insert into invox_private.cosmetic_admin_actions (admin_id, request_id, item_id, request, result)
  values (p_admin_id, p_request_id, p_item_id, v_request, v_result);
  return v_result;
end;
$$;

revoke all on function invox_private.advance_cosmetic_catalogue_revision(),
  invox_private.cosmetic_output(invox_private.cosmetic_catalogue), invox_private.cosmetic_inventory_revision(uuid),
  invox_private.replay_cosmetic_admin_action(uuid, uuid, jsonb), public.invox_player_cosmetics_snapshot(uuid, bigint, bigint),
  public.invox_admin_cosmetics_list(uuid, text, integer, text), public.invox_admin_player_cosmetics(uuid, uuid),
  public.invox_admin_player_cosmetic_set(uuid, uuid, text, boolean, uuid, text),
  public.invox_admin_cosmetic_update(uuid, text, text, text, boolean, uuid, text)
  from public, anon, authenticated, service_role;

grant execute on function invox_private.advance_cosmetic_catalogue_revision(),
  invox_private.cosmetic_output(invox_private.cosmetic_catalogue), invox_private.cosmetic_inventory_revision(uuid),
  invox_private.replay_cosmetic_admin_action(uuid, uuid, jsonb), public.invox_player_cosmetics_snapshot(uuid, bigint, bigint),
  public.invox_admin_cosmetics_list(uuid, text, integer, text), public.invox_admin_player_cosmetics(uuid, uuid),
  public.invox_admin_player_cosmetic_set(uuid, uuid, text, boolean, uuid, text),
  public.invox_admin_cosmetic_update(uuid, text, text, text, boolean, uuid, text)
  to service_role;

-- Seed emitted from the native wardrobe and weapon catalogues.
insert into invox_private.cosmetic_catalogue
  (item_id, slot, native_id, display_name, rarity, unlock_source, active)
values
  ('invox_wear_astronaut_back', 'back', 'invox_wear_astronaut_back', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_astronaut_head', 'head', 'invox_wear_astronaut_head', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_astronaut_pants', 'pants', 'invox_wear_astronaut_pants', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_astronaut_shirt', 'shirt', 'invox_wear_astronaut_shirt', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_astronaut_shoes', 'shoes', 'invox_wear_astronaut_shoes', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_aviator_head', 'head', 'invox_wear_aviator_head', 'Aviador', 'common', 'starter', true),
  ('invox_wear_aviator_pants', 'pants', 'invox_wear_aviator_pants', 'Aviador', 'common', 'starter', true),
  ('invox_wear_aviator_shirt', 'shirt', 'invox_wear_aviator_shirt', 'Aviador', 'common', 'starter', true),
  ('invox_wear_aviator_shoes', 'shoes', 'invox_wear_aviator_shoes', 'Aviador', 'common', 'starter', true),
  ('invox_wear_casual_head', 'head', 'invox_wear_casual_head', 'Urbano', 'common', 'starter', true),
  ('invox_wear_casual_pants', 'pants', 'invox_wear_casual_pants', 'Urbano', 'common', 'starter', true),
  ('invox_wear_casual_shirt', 'shirt', 'invox_wear_casual_shirt', 'Urbano', 'common', 'starter', true),
  ('invox_wear_casual_shoes', 'shoes', 'invox_wear_casual_shoes', 'Urbano', 'common', 'starter', true),
  ('invox_wear_explorer_back', 'back', 'invox_wear_explorer_back', 'Explorador', 'common', 'starter', true),
  ('invox_wear_explorer_head', 'head', 'invox_wear_explorer_head', 'Explorador', 'common', 'starter', true),
  ('invox_wear_explorer_pants', 'pants', 'invox_wear_explorer_pants', 'Explorador', 'common', 'starter', true),
  ('invox_wear_explorer_shirt', 'shirt', 'invox_wear_explorer_shirt', 'Explorador', 'common', 'starter', true),
  ('invox_wear_explorer_shoes', 'shoes', 'invox_wear_explorer_shoes', 'Explorador', 'common', 'starter', true),
  ('invox_wear_firefighter_head', 'head', 'invox_wear_firefighter_head', 'Bombeiro', 'common', 'starter', true),
  ('invox_wear_firefighter_pants', 'pants', 'invox_wear_firefighter_pants', 'Bombeiro', 'common', 'starter', true),
  ('invox_wear_firefighter_shirt', 'shirt', 'invox_wear_firefighter_shirt', 'Bombeiro', 'common', 'starter', true),
  ('invox_wear_firefighter_shoes', 'shoes', 'invox_wear_firefighter_shoes', 'Bombeiro', 'common', 'starter', true),
  ('invox_wear_formal_pants', 'pants', 'invox_wear_formal_pants', 'Elegante', 'common', 'starter', true),
  ('invox_wear_formal_shirt', 'shirt', 'invox_wear_formal_shirt', 'Elegante', 'common', 'starter', true),
  ('invox_wear_formal_shoes', 'shoes', 'invox_wear_formal_shoes', 'Elegante', 'common', 'starter', true),
  ('invox_wear_hazmat_back', 'back', 'invox_wear_hazmat_back', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_hazmat_head', 'head', 'invox_wear_hazmat_head', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_hazmat_pants', 'pants', 'invox_wear_hazmat_pants', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_hazmat_shirt', 'shirt', 'invox_wear_hazmat_shirt', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_hazmat_shoes', 'shoes', 'invox_wear_hazmat_shoes', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_individual_beanie_head', 'head', 'invox_wear_individual_beanie_head', 'Gorro canelado', 'common', 'starter', true),
  ('invox_wear_individual_bomber_shirt', 'shirt', 'invox_wear_individual_bomber_shirt', 'Jaqueta bomber', 'common', 'starter', true),
  ('invox_wear_individual_bucket_head', 'head', 'invox_wear_individual_bucket_head', 'Chapéu pescador', 'common', 'starter', true),
  ('invox_wear_individual_canvas_shoes', 'shoes', 'invox_wear_individual_canvas_shoes', 'Tênis de lona', 'common', 'starter', true),
  ('invox_wear_individual_cargo_pants', 'pants', 'invox_wear_individual_cargo_pants', 'Calça cargo', 'common', 'starter', true),
  ('invox_wear_individual_city_boot_shoes', 'shoes', 'invox_wear_individual_city_boot_shoes', 'Bota urbana', 'common', 'starter', true),
  ('invox_wear_individual_denim_pants', 'pants', 'invox_wear_individual_denim_pants', 'Jeans reto', 'common', 'starter', true),
  ('invox_wear_individual_flatcap_head', 'head', 'invox_wear_individual_flatcap_head', 'Boné de aba reta', 'common', 'starter', true),
  ('invox_wear_individual_fold_wings_back', 'back', 'invox_wear_individual_fold_wings_back', 'Asas de origami', 'common', 'starter', true),
  ('invox_wear_individual_headphones_head', 'head', 'invox_wear_individual_headphones_head', 'Fones de ouvido', 'common', 'starter', true),
  ('invox_wear_individual_high_top_shoes', 'shoes', 'invox_wear_individual_high_top_shoes', 'Tênis cano alto', 'common', 'starter', true),
  ('invox_wear_individual_hiking_shoes', 'shoes', 'invox_wear_individual_hiking_shoes', 'Bota de trilha', 'common', 'starter', true),
  ('invox_wear_individual_jogger_pants', 'pants', 'invox_wear_individual_jogger_pants', 'Calça jogger', 'common', 'starter', true),
  ('invox_wear_individual_knit_shirt', 'shirt', 'invox_wear_individual_knit_shirt', 'Suéter de gola alta', 'uncommon', 'store', true),
  ('invox_wear_individual_modular_pack_back', 'back', 'invox_wear_individual_modular_pack_back', 'Mochila modular', 'common', 'starter', true),
  ('invox_wear_individual_plaid_shirt', 'shirt', 'invox_wear_individual_plaid_shirt', 'Camisa xadrez', 'common', 'starter', true),
  ('invox_wear_individual_puffer_shirt', 'shirt', 'invox_wear_individual_puffer_shirt', 'Colete acolchoado', 'common', 'starter', true),
  ('invox_wear_individual_runner_shoes', 'shoes', 'invox_wear_individual_runner_shoes', 'Tênis de corrida', 'common', 'starter', true),
  ('invox_wear_individual_shorts_pants', 'pants', 'invox_wear_individual_shorts_pants', 'Bermuda urbana', 'common', 'starter', true),
  ('invox_wear_individual_sling_back', 'back', 'invox_wear_individual_sling_back', 'Bolsa transversal', 'common', 'starter', true),
  ('invox_wear_individual_tailored_pants', 'pants', 'invox_wear_individual_tailored_pants', 'Calça de alfaiataria', 'common', 'starter', true),
  ('invox_wear_individual_tech_case_back', 'back', 'invox_wear_individual_tech_case_back', 'Estojo técnico', 'common', 'starter', true),
  ('invox_wear_individual_tee_shirt', 'shirt', 'invox_wear_individual_tee_shirt', 'Camiseta básica', 'common', 'starter', true),
  ('invox_wear_individual_trail_pack_back', 'back', 'invox_wear_individual_trail_pack_back', 'Mochila de caminhada', 'common', 'starter', true),
  ('invox_wear_individual_visor_head', 'head', 'invox_wear_individual_visor_head', 'Viseira esportiva', 'common', 'starter', true),
  ('invox_wear_mechanic_head', 'head', 'invox_wear_mechanic_head', 'Mecânico', 'common', 'starter', true),
  ('invox_wear_mechanic_pants', 'pants', 'invox_wear_mechanic_pants', 'Mecânico', 'common', 'starter', true),
  ('invox_wear_mechanic_shirt', 'shirt', 'invox_wear_mechanic_shirt', 'Mecânico', 'common', 'starter', true),
  ('invox_wear_mechanic_shoes', 'shoes', 'invox_wear_mechanic_shoes', 'Mecânico', 'common', 'starter', true),
  ('invox_wear_medic_back', 'back', 'invox_wear_medic_back', 'Resgate', 'common', 'starter', true),
  ('invox_wear_medic_pants', 'pants', 'invox_wear_medic_pants', 'Resgate', 'common', 'starter', true),
  ('invox_wear_medic_shirt', 'shirt', 'invox_wear_medic_shirt', 'Resgate', 'common', 'starter', true),
  ('invox_wear_medic_shoes', 'shoes', 'invox_wear_medic_shoes', 'Resgate', 'common', 'starter', true),
  ('invox_wear_ninja_head', 'head', 'invox_wear_ninja_head', 'Ninja', 'common', 'starter', true),
  ('invox_wear_ninja_pants', 'pants', 'invox_wear_ninja_pants', 'Ninja', 'common', 'starter', true),
  ('invox_wear_ninja_shirt', 'shirt', 'invox_wear_ninja_shirt', 'Ninja', 'common', 'starter', true),
  ('invox_wear_ninja_shoes', 'shoes', 'invox_wear_ninja_shoes', 'Ninja', 'common', 'starter', true),
  ('invox_wear_nov14_back_basket_back', 'back', 'invox_wear_nov14_back_basket_back', 'Cesto trançado', 'common', 'starter', true),
  ('invox_wear_nov14_back_bedroll_back', 'back', 'invox_wear_nov14_back_bedroll_back', 'Rolo de acampamento', 'common', 'starter', true),
  ('invox_wear_nov14_back_book_satchel_back', 'back', 'invox_wear_nov14_back_book_satchel_back', 'Pasta de livros', 'common', 'starter', true),
  ('invox_wear_nov14_back_bow_case_back', 'back', 'invox_wear_nov14_back_bow_case_back', 'Estojo curvo', 'common', 'starter', true),
  ('invox_wear_nov14_back_butterfly_wings_back', 'back', 'invox_wear_nov14_back_butterfly_wings_back', 'Asas de borboleta', 'common', 'starter', true),
  ('invox_wear_nov14_back_courier_box_back', 'back', 'invox_wear_nov14_back_courier_box_back', 'Caixa de entregador', 'common', 'starter', true),
  ('invox_wear_nov14_back_display_shield_back', 'back', 'invox_wear_nov14_back_display_shield_back', 'Escudo decorativo', 'common', 'starter', true),
  ('invox_wear_nov14_back_duffel_back', 'back', 'invox_wear_nov14_back_duffel_back', 'Bolsa de viagem', 'common', 'starter', true),
  ('invox_wear_nov14_back_folded_umbrella_back', 'back', 'invox_wear_nov14_back_folded_umbrella_back', 'Guarda-chuva dobrado', 'common', 'starter', true),
  ('invox_wear_nov14_back_framed_canvas_back', 'back', 'invox_wear_nov14_back_framed_canvas_back', 'Quadro de viagem', 'common', 'starter', true),
  ('invox_wear_nov14_back_guitar_case_back', 'back', 'invox_wear_nov14_back_guitar_case_back', 'Capa de violão', 'common', 'starter', true),
  ('invox_wear_nov14_back_kite_back', 'back', 'invox_wear_nov14_back_kite_back', 'Pipa de blocos', 'common', 'starter', true),
  ('invox_wear_nov14_back_lunchbox_back', 'back', 'invox_wear_nov14_back_lunchbox_back', 'Lancheira retrô', 'common', 'starter', true),
  ('invox_wear_nov14_back_messenger_back', 'back', 'invox_wear_nov14_back_messenger_back', 'Bolsa de mensageiro', 'common', 'starter', true),
  ('invox_wear_nov14_back_picnic_back', 'back', 'invox_wear_nov14_back_picnic_back', 'Mochila de piquenique', 'common', 'starter', true),
  ('invox_wear_nov14_back_radio_pack_back', 'back', 'invox_wear_nov14_back_radio_pack_back', 'Mochila de rádio', 'common', 'starter', true),
  ('invox_wear_nov14_back_rolltop_back', 'back', 'invox_wear_nov14_back_rolltop_back', 'Mochila enrolável', 'common', 'starter', true),
  ('invox_wear_nov14_back_round_rucksack_back', 'back', 'invox_wear_nov14_back_round_rucksack_back', 'Mochila arredondada', 'common', 'starter', true),
  ('invox_wear_nov14_back_telescope_case_back', 'back', 'invox_wear_nov14_back_telescope_case_back', 'Estojo de observação', 'common', 'starter', true),
  ('invox_wear_nov14_back_tool_board_back', 'back', 'invox_wear_nov14_back_tool_board_back', 'Painel de ferramentas', 'common', 'starter', true),
  ('invox_wear_nov14_head_antenna_band_head', 'head', 'invox_wear_nov14_head_antenna_band_head', 'Tiara de antenas', 'common', 'starter', true),
  ('invox_wear_nov14_head_beret_head', 'head', 'invox_wear_nov14_head_beret_head', 'Boina', 'common', 'starter', true),
  ('invox_wear_nov14_head_boater_head', 'head', 'invox_wear_nov14_head_boater_head', 'Chapéu de palheta', 'common', 'starter', true),
  ('invox_wear_nov14_head_bowler_head', 'head', 'invox_wear_nov14_head_bowler_head', 'Chapéu-coco', 'common', 'starter', true),
  ('invox_wear_nov14_head_cat_ears_head', 'head', 'invox_wear_nov14_head_cat_ears_head', 'Tiara de orelhas', 'common', 'starter', true),
  ('invox_wear_nov14_head_chef_toque_head', 'head', 'invox_wear_nov14_head_chef_toque_head', 'Toque de chef', 'common', 'starter', true),
  ('invox_wear_nov14_head_cowboy_head', 'head', 'invox_wear_nov14_head_cowboy_head', 'Chapéu de vaqueiro', 'common', 'starter', true),
  ('invox_wear_nov14_head_crown_head', 'head', 'invox_wear_nov14_head_crown_head', 'Coroa de blocos', 'common', 'starter', true),
  ('invox_wear_nov14_head_cycling_helmet_head', 'head', 'invox_wear_nov14_head_cycling_helmet_head', 'Capacete de ciclismo', 'common', 'starter', true),
  ('invox_wear_nov14_head_ear_fins_head', 'head', 'invox_wear_nov14_head_ear_fins_head', 'Aletas laterais', 'common', 'starter', true),
  ('invox_wear_nov14_head_earmuffs_head', 'head', 'invox_wear_nov14_head_earmuffs_head', 'Protetores de orelha', 'common', 'starter', true),
  ('invox_wear_nov14_head_fedora_head', 'head', 'invox_wear_nov14_head_fedora_head', 'Fedora', 'common', 'starter', true),
  ('invox_wear_nov14_head_graduation_head', 'head', 'invox_wear_nov14_head_graduation_head', 'Capelo de formatura', 'common', 'starter', true),
  ('invox_wear_nov14_head_miner_helmet_head', 'head', 'invox_wear_nov14_head_miner_helmet_head', 'Capacete de mineração', 'common', 'starter', true),
  ('invox_wear_nov14_head_mohawk_head', 'head', 'invox_wear_nov14_head_mohawk_head', 'Crista de blocos', 'common', 'starter', true),
  ('invox_wear_nov14_head_sun_hat_head', 'head', 'invox_wear_nov14_head_sun_hat_head', 'Chapéu de sol', 'common', 'starter', true),
  ('invox_wear_nov14_head_tiara_head', 'head', 'invox_wear_nov14_head_tiara_head', 'Tiara estrelada', 'common', 'starter', true),
  ('invox_wear_nov14_head_top_hat_head', 'head', 'invox_wear_nov14_head_top_hat_head', 'Cartola', 'common', 'starter', true),
  ('invox_wear_nov14_head_turban_head', 'head', 'invox_wear_nov14_head_turban_head', 'Turbante dobrado', 'common', 'starter', true),
  ('invox_wear_nov14_head_ushanka_head', 'head', 'invox_wear_nov14_head_ushanka_head', 'Gorro com abas', 'common', 'starter', true),
  ('invox_wear_nov14_pants_biker_pants', 'pants', 'invox_wear_nov14_pants_biker_pants', 'Calça de motociclista', 'common', 'starter', true),
  ('invox_wear_nov14_pants_cropped_pants', 'pants', 'invox_wear_nov14_pants_cropped_pants', 'Calça cropped', 'common', 'starter', true),
  ('invox_wear_nov14_pants_cuffed_chino_pants', 'pants', 'invox_wear_nov14_pants_cuffed_chino_pants', 'Chino com barra dobrada', 'common', 'starter', true),
  ('invox_wear_nov14_pants_drawstring_wide_pants', 'pants', 'invox_wear_nov14_pants_drawstring_wide_pants', 'Calça ampla de cordão', 'common', 'starter', true),
  ('invox_wear_nov14_pants_flared_pants', 'pants', 'invox_wear_nov14_pants_flared_pants', 'Calça boca de sino', 'common', 'starter', true),
  ('invox_wear_nov14_pants_jodhpur_pants', 'pants', 'invox_wear_nov14_pants_jodhpur_pants', 'Calça de montaria', 'common', 'starter', true),
  ('invox_wear_nov14_pants_knee_pads_pants', 'pants', 'invox_wear_nov14_pants_knee_pads_pants', 'Calça com joelheiras', 'common', 'starter', true),
  ('invox_wear_nov14_pants_panel_shorts_pants', 'pants', 'invox_wear_nov14_pants_panel_shorts_pants', 'Bermuda com painéis', 'common', 'starter', true),
  ('invox_wear_nov14_pants_patched_pants', 'pants', 'invox_wear_nov14_pants_patched_pants', 'Calça remendada', 'common', 'starter', true),
  ('invox_wear_nov14_pants_pleated_pants', 'pants', 'invox_wear_nov14_pants_pleated_pants', 'Calça com pregas', 'common', 'starter', true),
  ('invox_wear_nov14_pants_pocket_overall_pants', 'pants', 'invox_wear_nov14_pants_pocket_overall_pants', 'Jardineira utilitária', 'common', 'starter', true),
  ('invox_wear_nov14_pants_reinforced_pants', 'pants', 'invox_wear_nov14_pants_reinforced_pants', 'Calça de trabalho reforçada', 'common', 'starter', true),
  ('invox_wear_nov14_pants_sailor_pants', 'pants', 'invox_wear_nov14_pants_sailor_pants', 'Calça marinheira', 'common', 'starter', true),
  ('invox_wear_nov14_pants_snowboard_pants', 'pants', 'invox_wear_nov14_pants_snowboard_pants', 'Calça de neve', 'common', 'starter', true),
  ('invox_wear_nov14_pants_strap_jogger_pants', 'pants', 'invox_wear_nov14_pants_strap_jogger_pants', 'Jogger com tiras', 'common', 'starter', true),
  ('invox_wear_nov14_pants_track_snap_pants', 'pants', 'invox_wear_nov14_pants_track_snap_pants', 'Calça com botões laterais', 'common', 'starter', true),
  ('invox_wear_nov14_pants_work_apron_pants', 'pants', 'invox_wear_nov14_pants_work_apron_pants', 'Calça com avental', 'common', 'starter', true),
  ('invox_wear_nov14_pants_wrap_kilt_pants', 'pants', 'invox_wear_nov14_pants_wrap_kilt_pants', 'Saia-calça transpassada', 'common', 'starter', true),
  ('invox_wear_nov14_pants_zip_cuff_pants', 'pants', 'invox_wear_nov14_pants_zip_cuff_pants', 'Calça com zíper na barra', 'common', 'starter', true),
  ('invox_wear_nov14_pants_zip_leg_pants', 'pants', 'invox_wear_nov14_pants_zip_leg_pants', 'Calça conversível', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_asym_wrap_shirt', 'shirt', 'invox_wear_nov14_shirt_asym_wrap_shirt', 'Jaqueta assimétrica', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_cardigan_shirt', 'shirt', 'invox_wear_nov14_shirt_cardigan_shirt', 'Cardigã aberto', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_chef_shirt', 'shirt', 'invox_wear_nov14_shirt_chef_shirt', 'Dólmã de cozinha', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_cropped_shirt', 'shirt', 'invox_wear_nov14_shirt_cropped_shirt', 'Jaqueta curta', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_desert_tunic_shirt', 'shirt', 'invox_wear_nov14_shirt_desert_tunic_shirt', 'Túnica de viagem', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_field_vest_shirt', 'shirt', 'invox_wear_nov14_shirt_field_vest_shirt', 'Colete de campo', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_fishing_shirt', 'shirt', 'invox_wear_nov14_shirt_fishing_shirt', 'Colete de pescaria', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_henley_shirt', 'shirt', 'invox_wear_nov14_shirt_henley_shirt', 'Camiseta henley', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_kimono_shirt', 'shirt', 'invox_wear_nov14_shirt_kimono_shirt', 'Casaco kimono', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_lace_hoodie_shirt', 'shirt', 'invox_wear_nov14_shirt_lace_hoodie_shirt', 'Moletom com cordão', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_pea_coat_shirt', 'shirt', 'invox_wear_nov14_shirt_pea_coat_shirt', 'Casaco naval', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_polo_shirt', 'shirt', 'invox_wear_nov14_shirt_polo_shirt', 'Camisa polo', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_poncho_shirt', 'shirt', 'invox_wear_nov14_shirt_poncho_shirt', 'Poncho de viagem', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_racer_shirt', 'shirt', 'invox_wear_nov14_shirt_racer_shirt', 'Jaqueta de corrida', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_raglan_shirt', 'shirt', 'invox_wear_nov14_shirt_raglan_shirt', 'Blusa raglan', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_ribbed_zip_shirt', 'shirt', 'invox_wear_nov14_shirt_ribbed_zip_shirt', 'Blusa canelada com zíper', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_sailor_shirt', 'shirt', 'invox_wear_nov14_shirt_sailor_shirt', 'Blusa marinheira', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_scarf_coat_shirt', 'shirt', 'invox_wear_nov14_shirt_scarf_coat_shirt', 'Casaco com cachecol', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_trench_shirt', 'shirt', 'invox_wear_nov14_shirt_trench_shirt', 'Sobretudo com cinto', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_varsity_shirt', 'shirt', 'invox_wear_nov14_shirt_varsity_shirt', 'Jaqueta universitária', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_basketball_shoes', 'shoes', 'invox_wear_nov14_shoes_basketball_shoes', 'Tênis de basquete', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_biker_shoes', 'shoes', 'invox_wear_nov14_shoes_biker_shoes', 'Bota com proteção', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_buckled_shoes', 'shoes', 'invox_wear_nov14_shoes_buckled_shoes', 'Sapato de fivela', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_chelsea_shoes', 'shoes', 'invox_wear_nov14_shoes_chelsea_shoes', 'Bota elástica', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_clog_shoes', 'shoes', 'invox_wear_nov14_shoes_clog_shoes', 'Tamanco fechado', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_derby_shoes', 'shoes', 'invox_wear_nov14_shoes_derby_shoes', 'Sapato de amarrar', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_loafer_shoes', 'shoes', 'invox_wear_nov14_shoes_loafer_shoes', 'Mocassim de tira', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_moccasin_shoes', 'shoes', 'invox_wear_nov14_shoes_moccasin_shoes', 'Sapato com costura', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_platform_shoes', 'shoes', 'invox_wear_nov14_shoes_platform_shoes', 'Tênis plataforma', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_rainboot_shoes', 'shoes', 'invox_wear_nov14_shoes_rainboot_shoes', 'Galocha alta', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_retro_shoes', 'shoes', 'invox_wear_nov14_shoes_retro_shoes', 'Tênis retrô', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_sandal_shoes', 'shoes', 'invox_wear_nov14_shoes_sandal_shoes', 'Sandália de tiras', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_skate_shoes', 'shoes', 'invox_wear_nov14_shoes_skate_shoes', 'Tênis de skate', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_slipon_shoes', 'shoes', 'invox_wear_nov14_shoes_slipon_shoes', 'Tênis sem cadarço', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_snowboot_shoes', 'shoes', 'invox_wear_nov14_shoes_snowboot_shoes', 'Bota de neve', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_sport_socks_shoes', 'shoes', 'invox_wear_nov14_shoes_sport_socks_shoes', 'Tênis com meia alta', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_strapped_shoes', 'shoes', 'invox_wear_nov14_shoes_strapped_shoes', 'Tênis de velcro', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_tabi_shoes', 'shoes', 'invox_wear_nov14_shoes_tabi_shoes', 'Bota de ponta dividida', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_trailrunner_shoes', 'shoes', 'invox_wear_nov14_shoes_trailrunner_shoes', 'Tênis de trilha', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_wingtip_shoes', 'shoes', 'invox_wear_nov14_shoes_wingtip_shoes', 'Sapato bicolor', 'common', 'starter', true),
  ('invox_wear_pilot_basketball_shirt', 'shirt', 'invox_wear_pilot_basketball_shirt', 'Regata de basquete', 'common', 'starter', true),
  ('invox_wear_pilot_boxy_tee_shirt', 'shirt', 'invox_wear_pilot_boxy_tee_shirt', 'Camiseta boxy', 'common', 'starter', true),
  ('invox_wear_pilot_camp_shirt_shirt', 'shirt', 'invox_wear_pilot_camp_shirt_shirt', 'Camisa de gola aberta', 'uncommon', 'store', true),
  ('invox_wear_raincoat_head', 'head', 'invox_wear_raincoat_head', 'Chuva', 'common', 'starter', true),
  ('invox_wear_raincoat_pants', 'pants', 'invox_wear_raincoat_pants', 'Chuva', 'common', 'starter', true),
  ('invox_wear_raincoat_shirt', 'shirt', 'invox_wear_raincoat_shirt', 'Chuva', 'common', 'starter', true),
  ('invox_wear_raincoat_shoes', 'shoes', 'invox_wear_raincoat_shoes', 'Chuva', 'common', 'starter', true),
  ('invox_wear_short_cape_back', 'back', 'invox_wear_short_cape_back', 'Capa curta', 'common', 'starter', true),
  ('invox_wear_sport_pack_back', 'back', 'invox_wear_sport_pack_back', 'Mochila esportiva', 'common', 'starter', true),
  ('invox_wear_sport_pants', 'pants', 'invox_wear_sport_pants', 'Esportivo', 'common', 'starter', true),
  ('invox_wear_sport_shirt', 'shirt', 'invox_wear_sport_shirt', 'Esportivo', 'common', 'starter', true),
  ('invox_wear_sport_shoes', 'shoes', 'invox_wear_sport_shoes', 'Esportivo', 'common', 'starter', true),
  ('invox_wear_tactical_head', 'head', 'invox_wear_tactical_head', 'Tático', 'common', 'starter', true),
  ('invox_wear_tactical_pants', 'pants', 'invox_wear_tactical_pants', 'Tático', 'common', 'starter', true),
  ('invox_wear_tactical_shirt', 'shirt', 'invox_wear_tactical_shirt', 'Tático', 'common', 'starter', true),
  ('invox_wear_tactical_shoes', 'shoes', 'invox_wear_tactical_shoes', 'Tático', 'common', 'starter', true),
  ('invox_wear_urban_pack_back', 'back', 'invox_wear_urban_pack_back', 'Mochila urbana', 'common', 'starter', true),
  ('invox_wear_wardrobe23_aur_01_ears', 'ears', 'invox_wear_wardrobe23_aur_01_ears', 'Fone compacto sobre a orelha', 'common', 'starter', true),
  ('invox_wear_wardrobe23_aur_02_ears', 'ears', 'invox_wear_wardrobe23_aur_02_ears', 'Fone de estúdio', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_03_ears', 'ears', 'invox_wear_wardrobe23_aur_03_ears', 'Fone gamer angular', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_04_ears', 'ears', 'invox_wear_wardrobe23_aur_04_ears', 'Fone esportivo de arco', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_05_ears', 'ears', 'invox_wear_wardrobe23_aur_05_ears', 'Fone retrô almofadado', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_06_ears', 'ears', 'invox_wear_wardrobe23_aur_06_ears', 'Fone de aviador', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_07_ears', 'ears', 'invox_wear_wardrobe23_aur_07_ears', 'Headset de comunicação decorativo', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_aur_08_ears', 'ears', 'invox_wear_wardrobe23_aur_08_ears', 'Protetor auricular de oficina', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_09_ears', 'ears', 'invox_wear_wardrobe23_aur_09_ears', 'Abafador de frio', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_10_ears', 'ears', 'invox_wear_wardrobe23_aur_10_ears', 'Auricular de um lado', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_11_ears', 'ears', 'invox_wear_wardrobe23_aur_11_ears', 'Antenas robóticas laterais', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_12_ears', 'ears', 'invox_wear_wardrobe23_aur_12_ears', 'Acessório lateral de cristal', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ber_01_pants', 'pants', 'invox_wear_wardrobe23_ber_01_pants', 'Bermuda de sarja reta', 'common', 'starter', true),
  ('invox_wear_wardrobe23_ber_02_pants', 'pants', 'invox_wear_wardrobe23_ber_02_pants', 'Bermuda de sarja dobrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_03_pants', 'pants', 'invox_wear_wardrobe23_ber_03_pants', 'Bermuda chino de pregas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_04_pants', 'pants', 'invox_wear_wardrobe23_ber_04_pants', 'Bermuda de linho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_05_pants', 'pants', 'invox_wear_wardrobe23_ber_05_pants', 'Bermuda alfaiatada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_06_pants', 'pants', 'invox_wear_wardrobe23_ber_06_pants', 'Bermuda ampla urbana', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_07_pants', 'pants', 'invox_wear_wardrobe23_ber_07_pants', 'Bermuda jeans clássica', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_08_pants', 'pants', 'invox_wear_wardrobe23_ber_08_pants', 'Bermuda jeans baggy', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_09_pants', 'pants', 'invox_wear_wardrobe23_ber_09_pants', 'Bermuda jeans carpenter', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_10_pants', 'pants', 'invox_wear_wardrobe23_ber_10_pants', 'Bermuda jeans de barra dobrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_11_pants', 'pants', 'invox_wear_wardrobe23_ber_11_pants', 'Bermuda cargo de fole', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_12_pants', 'pants', 'invox_wear_wardrobe23_ber_12_pants', 'Bermuda cargo técnica', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_13_pants', 'pants', 'invox_wear_wardrobe23_ber_13_pants', 'Bermuda de agasalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_14_pants', 'pants', 'invox_wear_wardrobe23_ber_14_pants', 'Bermuda de moletom', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_15_pants', 'pants', 'invox_wear_wardrobe23_ber_15_pants', 'Short de corrida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_16_pants', 'pants', 'invox_wear_wardrobe23_ber_16_pants', 'Short de corrida sobre legging curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_17_pants', 'pants', 'invox_wear_wardrobe23_ber_17_pants', 'Bermuda de basquete', 'common', 'starter', true),
  ('invox_wear_wardrobe23_ber_18_pants', 'pants', 'invox_wear_wardrobe23_ber_18_pants', 'Bermuda de futebol', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_19_pants', 'pants', 'invox_wear_wardrobe23_ber_19_pants', 'Bermuda de ciclismo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_20_pants', 'pants', 'invox_wear_wardrobe23_ber_20_pants', 'Short de tênis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_21_pants', 'pants', 'invox_wear_wardrobe23_ber_21_pants', 'Bermuda de trilha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_22_pants', 'pants', 'invox_wear_wardrobe23_ber_22_pants', 'Bermuda de escalada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_23_pants', 'pants', 'invox_wear_wardrobe23_ber_23_pants', 'Bermuda de trabalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_24_pants', 'pants', 'invox_wear_wardrobe23_ber_24_pants', 'Bermuda de skate', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_25_pants', 'pants', 'invox_wear_wardrobe23_ber_25_pants', 'Bermuda de praia com cordão', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_26_pants', 'pants', 'invox_wear_wardrobe23_ber_26_pants', 'Boardshort de recortes', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_27_pants', 'pants', 'invox_wear_wardrobe23_ber_27_pants', 'Short de praia com viés', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_28_pants', 'pants', 'invox_wear_wardrobe23_ber_28_pants', 'Bermuda impermeável', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_29_pants', 'pants', 'invox_wear_wardrobe23_ber_29_pants', 'Bermuda futurista de painéis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_30_pants', 'pants', 'invox_wear_wardrobe23_ber_30_pants', 'Bermuda de aventura com cintas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_01_head', 'head', 'invox_wear_wardrobe23_cab_01_head', 'Boné de aba curva', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cab_02_head', 'head', 'invox_wear_wardrobe23_cab_02_head', 'Boné de aba reta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_03_head', 'head', 'invox_wear_wardrobe23_cab_03_head', 'Boné de cinco painéis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_04_head', 'head', 'invox_wear_wardrobe23_cab_04_head', 'Boné trucker', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_05_head', 'head', 'invox_wear_wardrobe23_cab_05_head', 'Boné de ciclista', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_06_head', 'head', 'invox_wear_wardrobe23_cab_06_head', 'Boné de uniforme', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_07_head', 'head', 'invox_wear_wardrobe23_cab_07_head', 'Gorro canelado de dobra', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_08_head', 'head', 'invox_wear_wardrobe23_cab_08_head', 'Gorro curto de pescador', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_09_head', 'head', 'invox_wear_wardrobe23_cab_09_head', 'Gorro slouch', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_10_head', 'head', 'invox_wear_wardrobe23_cab_10_head', 'Gorro com pompom', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_11_head', 'head', 'invox_wear_wardrobe23_cab_11_head', 'Gorro de neve com abas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_12_head', 'head', 'invox_wear_wardrobe23_cab_12_head', 'Touca esportiva', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_13_head', 'head', 'invox_wear_wardrobe23_cab_13_head', 'Chapéu bucket', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_14_head', 'head', 'invox_wear_wardrobe23_cab_14_head', 'Chapéu boonie', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_15_head', 'head', 'invox_wear_wardrobe23_cab_15_head', 'Chapéu de trilha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_16_head', 'head', 'invox_wear_wardrobe23_cab_16_head', 'Chapéu panamá', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_17_head', 'head', 'invox_wear_wardrobe23_cab_17_head', 'Chapéu fedora', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_18_head', 'head', 'invox_wear_wardrobe23_cab_18_head', 'Chapéu western', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_19_head', 'head', 'invox_wear_wardrobe23_cab_19_head', 'Boina clássica', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_20_head', 'head', 'invox_wear_wardrobe23_cab_20_head', 'Boina de trabalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_21_head', 'head', 'invox_wear_wardrobe23_cab_21_head', 'Quepe de aviador', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_22_head', 'head', 'invox_wear_wardrobe23_cab_22_head', 'Cartola curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_23_head', 'head', 'invox_wear_wardrobe23_cab_23_head', 'Chapéu de cozinheiro', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_24_head', 'head', 'invox_wear_wardrobe23_cab_24_head', 'Chapéu de mago', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_25_head', 'head', 'invox_wear_wardrobe23_cab_25_head', 'Capacete de skate', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_26_head', 'head', 'invox_wear_wardrobe23_cab_26_head', 'Capacete de ciclismo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_27_head', 'head', 'invox_wear_wardrobe23_cab_27_head', 'Capacete de obra', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_28_head', 'head', 'invox_wear_wardrobe23_cab_28_head', 'Capacete de bombeiro', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_29_head', 'head', 'invox_wear_wardrobe23_cab_29_head', 'Capacete tático', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cab_30_head', 'head', 'invox_wear_wardrobe23_cab_30_head', 'Capacete de astronauta', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cab_31_head', 'head', 'invox_wear_wardrobe23_cab_31_head', 'Elmo de cavaleiro autoral', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cab_32_head', 'head', 'invox_wear_wardrobe23_cab_32_head', 'Elmo de explorador fantástico', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cab_33_head', 'head', 'invox_wear_wardrobe23_cab_33_head', 'Coroa de metal fosco', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cab_34_head', 'head', 'invox_wear_wardrobe23_cab_34_head', 'Coroa de cristal estilizado', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cab_35_head', 'head', 'invox_wear_wardrobe23_cab_35_head', 'Tiara geométrica', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cab_36_head', 'head', 'invox_wear_wardrobe23_cab_36_head', 'Chapéu de criatura autoral', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cal_01_pants', 'pants', 'invox_wear_wardrobe23_cal_01_pants', 'Jeans reto clássico', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cal_02_pants', 'pants', 'invox_wear_wardrobe23_cal_02_pants', 'Jeans slim', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_03_pants', 'pants', 'invox_wear_wardrobe23_cal_03_pants', 'Jeans baggy', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cal_04_pants', 'pants', 'invox_wear_wardrobe23_cal_04_pants', 'Jeans carpenter', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_05_pants', 'pants', 'invox_wear_wardrobe23_cal_05_pants', 'Jeans de barra dobrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_06_pants', 'pants', 'invox_wear_wardrobe23_cal_06_pants', 'Jeans com painéis de joelho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_07_pants', 'pants', 'invox_wear_wardrobe23_cal_07_pants', 'Chino reto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_08_pants', 'pants', 'invox_wear_wardrobe23_cal_08_pants', 'Chino cropped', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_09_pants', 'pants', 'invox_wear_wardrobe23_cal_09_pants', 'Chino amplo de pregas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_10_pants', 'pants', 'invox_wear_wardrobe23_cal_10_pants', 'Alfaiataria de vinco', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cal_11_pants', 'pants', 'invox_wear_wardrobe23_cal_11_pants', 'Alfaiataria ampla', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_12_pants', 'pants', 'invox_wear_wardrobe23_cal_12_pants', 'Alfaiataria de cintura alta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_13_pants', 'pants', 'invox_wear_wardrobe23_cal_13_pants', 'Cargo clássica', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cal_14_pants', 'pants', 'invox_wear_wardrobe23_cal_14_pants', 'Cargo afunilada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_15_pants', 'pants', 'invox_wear_wardrobe23_cal_15_pants', 'Cargo ampla com fole', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_16_pants', 'pants', 'invox_wear_wardrobe23_cal_16_pants', 'Cargo técnica de fechos', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cal_17_pants', 'pants', 'invox_wear_wardrobe23_cal_17_pants', 'Cargo de expedição', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_18_pants', 'pants', 'invox_wear_wardrobe23_cal_18_pants', 'Cargo com joelheiras', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_19_pants', 'pants', 'invox_wear_wardrobe23_cal_19_pants', 'Jogger de malha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_20_pants', 'pants', 'invox_wear_wardrobe23_cal_20_pants', 'Jogger de sarja', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_21_pants', 'pants', 'invox_wear_wardrobe23_cal_21_pants', 'Jogger com tiras', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_22_pants', 'pants', 'invox_wear_wardrobe23_cal_22_pants', 'Calça de agasalho reta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_23_pants', 'pants', 'invox_wear_wardrobe23_cal_23_pants', 'Calça de botões laterais', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_24_pants', 'pants', 'invox_wear_wardrobe23_cal_24_pants', 'Calça de treino ajustada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_25_pants', 'pants', 'invox_wear_wardrobe23_cal_25_pants', 'Calça de trabalho reforçada', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cal_26_pants', 'pants', 'invox_wear_wardrobe23_cal_26_pants', 'Jardineira utilitária', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_27_pants', 'pants', 'invox_wear_wardrobe23_cal_27_pants', 'Calça de oficina com avental', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_28_pants', 'pants', 'invox_wear_wardrobe23_cal_28_pants', 'Calça de pescador', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_29_pants', 'pants', 'invox_wear_wardrobe23_cal_29_pants', 'Calça de montaria', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_30_pants', 'pants', 'invox_wear_wardrobe23_cal_30_pants', 'Calça de motociclista', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_31_pants', 'pants', 'invox_wear_wardrobe23_cal_31_pants', 'Calça de neve', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_32_pants', 'pants', 'invox_wear_wardrobe23_cal_32_pants', 'Calça impermeável', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_33_pants', 'pants', 'invox_wear_wardrobe23_cal_33_pants', 'Calça de trekking conversível', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_34_pants', 'pants', 'invox_wear_wardrobe23_cal_34_pants', 'Calça ampla de cordão', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_35_pants', 'pants', 'invox_wear_wardrobe23_cal_35_pants', 'Calça flare', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_36_pants', 'pants', 'invox_wear_wardrobe23_cal_36_pants', 'Calça marinheira', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_37_pants', 'pants', 'invox_wear_wardrobe23_cal_37_pants', 'Calça de veludo canelado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_38_pants', 'pants', 'invox_wear_wardrobe23_cal_38_pants', 'Calça de linho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_39_pants', 'pants', 'invox_wear_wardrobe23_cal_39_pants', 'Calça hakama articulada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_40_pants', 'pants', 'invox_wear_wardrobe23_cal_40_pants', 'Calça futurista de placas leves', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_41_pants', 'pants', 'invox_wear_wardrobe23_cal_41_pants', 'Calça de bardo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_42_pants', 'pants', 'invox_wear_wardrobe23_cal_42_pants', 'Calça de explorador fantástico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_03_shirt', 'shirt', 'invox_wear_wardrobe23_cam_03_shirt', 'Oversized pesada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_04_shirt', 'shirt', 'invox_wear_wardrobe23_cam_04_shirt', 'Longline de barra curva', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_05_shirt', 'shirt', 'invox_wear_wardrobe23_cam_05_shirt', 'Ajustada de gola V', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_06_shirt', 'shirt', 'invox_wear_wardrobe23_cam_06_shirt', 'Cropped ampla', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_07_shirt', 'shirt', 'invox_wear_wardrobe23_cam_07_shirt', 'Henley de manga curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_08_shirt', 'shirt', 'invox_wear_wardrobe23_cam_08_shirt', 'Raglan de manga três quartos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_09_shirt', 'shirt', 'invox_wear_wardrobe23_cam_09_shirt', 'Ringer de gola espessa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_10_shirt', 'shirt', 'invox_wear_wardrobe23_cam_10_shirt', 'Bolso de peito com fole', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_11_shirt', 'shirt', 'invox_wear_wardrobe23_cam_11_shirt', 'Barra dupla sobreposta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_12_shirt', 'shirt', 'invox_wear_wardrobe23_cam_12_shirt', 'Manga larga de skate', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cam_13_shirt', 'shirt', 'invox_wear_wardrobe23_cam_13_shirt', 'Ombro caído com pala', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_14_shirt', 'shirt', 'invox_wear_wardrobe23_cam_14_shirt', 'Frente cruzada curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_15_shirt', 'shirt', 'invox_wear_wardrobe23_cam_15_shirt', 'Gola canoa estruturada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_16_shirt', 'shirt', 'invox_wear_wardrobe23_cam_16_shirt', 'Corte lateral assimétrico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_17_shirt', 'shirt', 'invox_wear_wardrobe23_cam_17_shirt', 'Painéis diagonais sobrepostos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_18_shirt', 'shirt', 'invox_wear_wardrobe23_cam_18_shirt', 'Manga curta dobrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_19_shirt', 'shirt', 'invox_wear_wardrobe23_cam_19_shirt', 'Corrida com painéis respiráveis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_20_shirt', 'shirt', 'invox_wear_wardrobe23_cam_20_shirt', 'Ciclismo com bolsos traseiros', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_21_shirt', 'shirt', 'invox_wear_wardrobe23_cam_21_shirt', 'Futebol com gola e punhos próprios', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_22_shirt', 'shirt', 'invox_wear_wardrobe23_cam_22_shirt', 'Beisebol com mangas contrastantes', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_23_shirt', 'shirt', 'invox_wear_wardrobe23_cam_23_shirt', 'Rugby de ombros reforçados', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_24_shirt', 'shirt', 'invox_wear_wardrobe23_cam_24_shirt', 'Treino de compressão segmentada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_25_shirt', 'shirt', 'invox_wear_wardrobe23_cam_25_shirt', 'Oficina com reforço de ombro', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_26_shirt', 'shirt', 'invox_wear_wardrobe23_cam_26_shirt', 'Expedição com bolso lateral', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_27_shirt', 'shirt', 'invox_wear_wardrobe23_cam_27_shirt', 'Marinheira de gola barco', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_28_shirt', 'shirt', 'invox_wear_wardrobe23_cam_28_shirt', 'Tecnológica com canais em relevo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_29_shirt', 'shirt', 'invox_wear_wardrobe23_cam_29_shirt', 'Robótica de painéis articulados', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_30_shirt', 'shirt', 'invox_wear_wardrobe23_cam_30_shirt', 'Arcana de barra recortada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_31_shirt', 'shirt', 'invox_wear_wardrobe23_cam_31_shirt', 'Gola aberta com tiras', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_32_shirt', 'shirt', 'invox_wear_wardrobe23_cam_32_shirt', 'Manga curta bufante', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_33_shirt', 'shirt', 'invox_wear_wardrobe23_cam_33_shirt', 'Ombros recortados', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_34_shirt', 'shirt', 'invox_wear_wardrobe23_cam_34_shirt', 'Peitilho plissado curto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_35_shirt', 'shirt', 'invox_wear_wardrobe23_cam_35_shirt', 'Coleção retrô com pala arredondada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_36_shirt', 'shirt', 'invox_wear_wardrobe23_cam_36_shirt', 'Utilitária de bolso diagonal', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_01_shirt', 'shirt', 'invox_wear_wardrobe23_cms_01_shirt', 'Oxford clássica', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cms_02_shirt', 'shirt', 'invox_wear_wardrobe23_cms_02_shirt', 'Linho de gola aberta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_05_shirt', 'shirt', 'invox_wear_wardrobe23_cms_05_shirt', 'Jeans western', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_06_shirt', 'shirt', 'invox_wear_wardrobe23_cms_06_shirt', 'Sarja de trabalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_07_shirt', 'shirt', 'invox_wear_wardrobe23_cms_07_shirt', 'Polo de piquê', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_08_shirt', 'shirt', 'invox_wear_wardrobe23_cms_08_shirt', 'Polo com zíper curto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_09_shirt', 'shirt', 'invox_wear_wardrobe23_cms_09_shirt', 'Henley de manga longa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_10_shirt', 'shirt', 'invox_wear_wardrobe23_cms_10_shirt', 'Gola padre', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_11_shirt', 'shirt', 'invox_wear_wardrobe23_cms_11_shirt', 'Social de punho duplo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_12_shirt', 'shirt', 'invox_wear_wardrobe23_cms_12_shirt', 'Social com peitilho oculto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_13_shirt', 'shirt', 'invox_wear_wardrobe23_cms_13_shirt', 'Boliniche retrô', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_14_shirt', 'shirt', 'invox_wear_wardrobe23_cms_14_shirt', 'Safari de manga enrolada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_15_shirt', 'shirt', 'invox_wear_wardrobe23_cms_15_shirt', 'Militar leve de dragonas', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cms_16_shirt', 'shirt', 'invox_wear_wardrobe23_cms_16_shirt', 'Veludo de gola larga', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_17_shirt', 'shirt', 'invox_wear_wardrobe23_cms_17_shirt', 'Pescador com pala ventilada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_18_shirt', 'shirt', 'invox_wear_wardrobe23_cms_18_shirt', 'Marinheira com gola quadrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_19_shirt', 'shirt', 'invox_wear_wardrobe23_cms_19_shirt', 'Túnica de abertura lateral', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_20_shirt', 'shirt', 'invox_wear_wardrobe23_cms_20_shirt', 'Corte alongado com pala traseira', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_21_shirt', 'shirt', 'invox_wear_wardrobe23_cms_21_shirt', 'Cropped de bolsos quadrados', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_22_shirt', 'shirt', 'invox_wear_wardrobe23_cms_22_shirt', 'Assimétrica de botões laterais', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_23_shirt', 'shirt', 'invox_wear_wardrobe23_cms_23_shirt', 'Transpassada de faixa curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_24_shirt', 'shirt', 'invox_wear_wardrobe23_cms_24_shirt', 'Gola laço em blocos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_25_shirt', 'shirt', 'invox_wear_wardrobe23_cms_25_shirt', 'Dólmã de cozinha', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cms_26_shirt', 'shirt', 'invox_wear_wardrobe23_cms_26_shirt', 'Camisa de mecânico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_27_shirt', 'shirt', 'invox_wear_wardrobe23_cms_27_shirt', 'Uniforme de aviação autoral', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cms_28_shirt', 'shirt', 'invox_wear_wardrobe23_cms_28_shirt', 'Coleção musical com pregas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_29_shirt', 'shirt', 'invox_wear_wardrobe23_cms_29_shirt', 'Cerimonial de gola alta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_30_shirt', 'shirt', 'invox_wear_wardrobe23_cms_30_shirt', 'Futurista de fecho magnético', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cos_01_back', 'back', 'invox_wear_wardrobe23_cos_01_back', 'Mochila urbana compacta', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cos_02_back', 'back', 'invox_wear_wardrobe23_cos_02_back', 'Mochila urbana de rolo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_03_back', 'back', 'invox_wear_wardrobe23_cos_03_back', 'Mochila de estudante', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_04_back', 'back', 'invox_wear_wardrobe23_cos_04_back', 'Mochila de skate', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_05_back', 'back', 'invox_wear_wardrobe23_cos_05_back', 'Mochila esportiva', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_06_back', 'back', 'invox_wear_wardrobe23_cos_06_back', 'Mochila de ciclismo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_07_back', 'back', 'invox_wear_wardrobe23_cos_07_back', 'Mochila de trilha com isolante', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_08_back', 'back', 'invox_wear_wardrobe23_cos_08_back', 'Mochila de expedição', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_09_back', 'back', 'invox_wear_wardrobe23_cos_09_back', 'Mochila tática modular', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cos_10_back', 'back', 'invox_wear_wardrobe23_cos_10_back', 'Mochila de escalada', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_11_back', 'back', 'invox_wear_wardrobe23_cos_11_back', 'Mochila de câmera', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_12_back', 'back', 'invox_wear_wardrobe23_cos_12_back', 'Mochila impermeável', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_13_back', 'back', 'invox_wear_wardrobe23_cos_13_back', 'Mochila de oficina', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cos_14_back', 'back', 'invox_wear_wardrobe23_cos_14_back', 'Mochila de resgate', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_15_back', 'back', 'invox_wear_wardrobe23_cos_15_back', 'Mochila de aviador', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cos_16_back', 'back', 'invox_wear_wardrobe23_cos_16_back', 'Mochila de astronauta decorativa', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_17_back', 'back', 'invox_wear_wardrobe23_cos_17_back', 'Mochila rígida futurista', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_18_back', 'back', 'invox_wear_wardrobe23_cos_18_back', 'Mochila de entregador', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_19_back', 'back', 'invox_wear_wardrobe23_cos_19_back', 'Bolsa transversal compacta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_20_back', 'back', 'invox_wear_wardrobe23_cos_20_back', 'Bolsa mensageiro', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_21_back', 'back', 'invox_wear_wardrobe23_cos_21_back', 'Bolsa de viagem lateral', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_22_back', 'back', 'invox_wear_wardrobe23_cos_22_back', 'Saco esportivo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_23_back', 'back', 'invox_wear_wardrobe23_cos_23_back', 'Estojo técnico vertical', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_24_back', 'back', 'invox_wear_wardrobe23_cos_24_back', 'Estojo de desenho', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_25_back', 'back', 'invox_wear_wardrobe23_cos_25_back', 'Estojo de guitarra decorativa', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_26_back', 'back', 'invox_wear_wardrobe23_cos_26_back', 'Estojo de violino decorativo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_27_back', 'back', 'invox_wear_wardrobe23_cos_27_back', 'Rádio de expedição decorativo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_28_back', 'back', 'invox_wear_wardrobe23_cos_28_back', 'Tanque de mergulho decorativo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_29_back', 'back', 'invox_wear_wardrobe23_cos_29_back', 'Kit de camping dobrado', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_30_back', 'back', 'invox_wear_wardrobe23_cos_30_back', 'Caixa de ferramentas nas costas', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_31_back', 'back', 'invox_wear_wardrobe23_cos_31_back', 'Capa curta reta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_32_back', 'back', 'invox_wear_wardrobe23_cos_32_back', 'Capa com gola', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_33_back', 'back', 'invox_wear_wardrobe23_cos_33_back', 'Capa de herói recortada', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_34_back', 'back', 'invox_wear_wardrobe23_cos_34_back', 'Manto de viagem', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_35_back', 'back', 'invox_wear_wardrobe23_cos_35_back', 'Manto de mago', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cos_36_back', 'back', 'invox_wear_wardrobe23_cos_36_back', 'Poncho de costas', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cos_37_back', 'back', 'invox_wear_wardrobe23_cos_37_back', 'Asas de origami', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cos_38_back', 'back', 'invox_wear_wardrobe23_cos_38_back', 'Asas mecânicas dobradas', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cos_39_back', 'back', 'invox_wear_wardrobe23_cos_39_back', 'Asas de dragão decorativas', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cos_40_back', 'back', 'invox_wear_wardrobe23_cos_40_back', 'Asas de penas estilizadas', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cos_41_back', 'back', 'invox_wear_wardrobe23_cos_41_back', 'Pergaminho gigante', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_42_back', 'back', 'invox_wear_wardrobe23_cos_42_back', 'Mochila de criatura autoral', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_01_outer', 'outer', 'invox_wear_wardrobe23_ext_01_outer', 'Moletom canguru clássico', 'common', 'starter', true),
  ('invox_wear_wardrobe23_ext_02_outer', 'outer', 'invox_wear_wardrobe23_ext_02_outer', 'Moletom oversized', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_03_outer', 'outer', 'invox_wear_wardrobe23_ext_03_outer', 'Moletom de zíper aberto', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_04_outer', 'outer', 'invox_wear_wardrobe23_ext_04_outer', 'Moletom cropped', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_05_outer', 'outer', 'invox_wear_wardrobe23_ext_05_outer', 'Moletom sem capuz', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_06_outer', 'outer', 'invox_wear_wardrobe23_ext_06_outer', 'Moletom de gola alta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_07_outer', 'outer', 'invox_wear_wardrobe23_ext_07_outer', 'Moletom de meio zíper', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_08_outer', 'outer', 'invox_wear_wardrobe23_ext_08_outer', 'Moletom técnico de painéis', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_09_outer', 'outer', 'invox_wear_wardrobe23_ext_09_outer', 'Moletom sem mangas', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_10_outer', 'outer', 'invox_wear_wardrobe23_ext_10_outer', 'Moletom de capuz amplo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_11_outer', 'outer', 'invox_wear_wardrobe23_ext_11_outer', 'Moletom com faixa lateral', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_12_outer', 'outer', 'invox_wear_wardrobe23_ext_12_outer', 'Moletom de barra assimétrica', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_13_outer', 'outer', 'invox_wear_wardrobe23_ext_13_outer', 'Bomber urbana', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_14_outer', 'outer', 'invox_wear_wardrobe23_ext_14_outer', 'Universitária com mangas contrastantes', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_15_outer', 'outer', 'invox_wear_wardrobe23_ext_15_outer', 'Jaqueta jeans curta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_16_outer', 'outer', 'invox_wear_wardrobe23_ext_16_outer', 'Jaqueta trucker alongada', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_17_outer', 'outer', 'invox_wear_wardrobe23_ext_17_outer', 'Jaqueta de couro biker', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_18_outer', 'outer', 'invox_wear_wardrobe23_ext_18_outer', 'Jaqueta de corrida', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_19_outer', 'outer', 'invox_wear_wardrobe23_ext_19_outer', 'Anorak de bolso frontal', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_20_outer', 'outer', 'invox_wear_wardrobe23_ext_20_outer', 'Corta-vento com pala', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_21_outer', 'outer', 'invox_wear_wardrobe23_ext_21_outer', 'Parka de expedição', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_22_outer', 'outer', 'invox_wear_wardrobe23_ext_22_outer', 'Puffer de gomos largos', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_23_outer', 'outer', 'invox_wear_wardrobe23_ext_23_outer', 'Puffer curta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_24_outer', 'outer', 'invox_wear_wardrobe23_ext_24_outer', 'Jaqueta impermeável', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_25_outer', 'outer', 'invox_wear_wardrobe23_ext_25_outer', 'Jaqueta tática leve', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_ext_26_outer', 'outer', 'invox_wear_wardrobe23_ext_26_outer', 'Jaqueta de trabalho com reforços', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_ext_27_outer', 'outer', 'invox_wear_wardrobe23_ext_27_outer', 'Aviador com gola forrada', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_ext_28_outer', 'outer', 'invox_wear_wardrobe23_ext_28_outer', 'Jaqueta de snowboard', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_29_outer', 'outer', 'invox_wear_wardrobe23_ext_29_outer', 'Blazer de alfaiataria', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_30_outer', 'outer', 'invox_wear_wardrobe23_ext_30_outer', 'Blazer desconstruído', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_31_outer', 'outer', 'invox_wear_wardrobe23_ext_31_outer', 'Colete acolchoado', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_32_outer', 'outer', 'invox_wear_wardrobe23_ext_32_outer', 'Colete utilitário', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_33_outer', 'outer', 'invox_wear_wardrobe23_ext_33_outer', 'Colete de pescaria', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_34_outer', 'outer', 'invox_wear_wardrobe23_ext_34_outer', 'Colete social', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_35_outer', 'outer', 'invox_wear_wardrobe23_ext_35_outer', 'Colete esportivo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_36_outer', 'outer', 'invox_wear_wardrobe23_ext_36_outer', 'Colete de oficina', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_37_outer', 'outer', 'invox_wear_wardrobe23_ext_37_outer', 'Sobretudo com cinto', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ext_38_outer', 'outer', 'invox_wear_wardrobe23_ext_38_outer', 'Casaco naval de lapelas', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ext_39_outer', 'outer', 'invox_wear_wardrobe23_ext_39_outer', 'Trench curto', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_ext_40_outer', 'outer', 'invox_wear_wardrobe23_ext_40_outer', 'Poncho de viagem', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ext_41_outer', 'outer', 'invox_wear_wardrobe23_ext_41_outer', 'Kimono urbano', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ext_42_outer', 'outer', 'invox_wear_wardrobe23_ext_42_outer', 'Manto arcano curto', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_pes_01_shoes', 'shoes', 'invox_wear_wardrobe23_pes_01_shoes', 'Tênis de lona baixo', 'common', 'starter', true),
  ('invox_wear_wardrobe23_pes_02_shoes', 'shoes', 'invox_wear_wardrobe23_pes_02_shoes', 'Tênis de lona alto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_03_shoes', 'shoes', 'invox_wear_wardrobe23_pes_03_shoes', 'Tênis retrô de corrida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_04_shoes', 'shoes', 'invox_wear_wardrobe23_pes_04_shoes', 'Tênis de corrida leve', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_05_shoes', 'shoes', 'invox_wear_wardrobe23_pes_05_shoes', 'Tênis de corrida com sola segmentada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_06_shoes', 'shoes', 'invox_wear_wardrobe23_pes_06_shoes', 'Tênis de trilha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_07_shoes', 'shoes', 'invox_wear_wardrobe23_pes_07_shoes', 'Tênis de basquete cano alto', 'common', 'starter', true),
  ('invox_wear_wardrobe23_pes_08_shoes', 'shoes', 'invox_wear_wardrobe23_pes_08_shoes', 'Tênis de basquete cano médio', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_09_shoes', 'shoes', 'invox_wear_wardrobe23_pes_09_shoes', 'Tênis de skate robusto', 'common', 'starter', true),
  ('invox_wear_wardrobe23_pes_10_shoes', 'shoes', 'invox_wear_wardrobe23_pes_10_shoes', 'Tênis de skate vulcanizado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_11_shoes', 'shoes', 'invox_wear_wardrobe23_pes_11_shoes', 'Tênis sem cadarço', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_12_shoes', 'shoes', 'invox_wear_wardrobe23_pes_12_shoes', 'Tênis de três fechos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_13_shoes', 'shoes', 'invox_wear_wardrobe23_pes_13_shoes', 'Tênis de couro minimalista', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_14_shoes', 'shoes', 'invox_wear_wardrobe23_pes_14_shoes', 'Tênis de plataforma', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_15_shoes', 'shoes', 'invox_wear_wardrobe23_pes_15_shoes', 'Tênis de malha com cano', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_16_shoes', 'shoes', 'invox_wear_wardrobe23_pes_16_shoes', 'Tênis de quadra clássico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_17_shoes', 'shoes', 'invox_wear_wardrobe23_pes_17_shoes', 'Tênis de treino estável', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_18_shoes', 'shoes', 'invox_wear_wardrobe23_pes_18_shoes', 'Tênis de caminhada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_19_shoes', 'shoes', 'invox_wear_wardrobe23_pes_19_shoes', 'Tênis de futebol de salão', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_20_shoes', 'shoes', 'invox_wear_wardrobe23_pes_20_shoes', 'Tênis de tênis com reforço lateral', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_21_shoes', 'shoes', 'invox_wear_wardrobe23_pes_21_shoes', 'Tênis técnico de amarração rápida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_22_shoes', 'shoes', 'invox_wear_wardrobe23_pes_22_shoes', 'Tênis de sola dividida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_23_shoes', 'shoes', 'invox_wear_wardrobe23_pes_23_shoes', 'Tênis de biqueira reforçada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_24_shoes', 'shoes', 'invox_wear_wardrobe23_pes_24_shoes', 'Tênis de cano dobrado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_25_shoes', 'shoes', 'invox_wear_wardrobe23_pes_25_shoes', 'Tênis com meia esportiva', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_26_shoes', 'shoes', 'invox_wear_wardrobe23_pes_26_shoes', 'Tênis com tira diagonal', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_27_shoes', 'shoes', 'invox_wear_wardrobe23_pes_27_shoes', 'Tênis de painéis multicamada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_28_shoes', 'shoes', 'invox_wear_wardrobe23_pes_28_shoes', 'Tênis retrô de língua larga', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_29_shoes', 'shoes', 'invox_wear_wardrobe23_pes_29_shoes', 'Tênis futurista modular', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_30_shoes', 'shoes', 'invox_wear_wardrobe23_pes_30_shoes', 'Tênis robótico articulado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_31_shoes', 'shoes', 'invox_wear_wardrobe23_pes_31_shoes', 'Tênis com iluminação discreta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_32_shoes', 'shoes', 'invox_wear_wardrobe23_pes_32_shoes', 'Tênis de aventura com polaina', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_33_shoes', 'shoes', 'invox_wear_wardrobe23_pes_33_shoes', 'Bota de trilha', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_pes_34_shoes', 'shoes', 'invox_wear_wardrobe23_pes_34_shoes', 'Bota urbana de amarrar', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_35_shoes', 'shoes', 'invox_wear_wardrobe23_pes_35_shoes', 'Bota Chelsea', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_36_shoes', 'shoes', 'invox_wear_wardrobe23_pes_36_shoes', 'Bota de trabalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_37_shoes', 'shoes', 'invox_wear_wardrobe23_pes_37_shoes', 'Coturno tático', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_pes_38_shoes', 'shoes', 'invox_wear_wardrobe23_pes_38_shoes', 'Coturno de paraquedista', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_39_shoes', 'shoes', 'invox_wear_wardrobe23_pes_39_shoes', 'Bota biker', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_40_shoes', 'shoes', 'invox_wear_wardrobe23_pes_40_shoes', 'Bota de motocross', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_41_shoes', 'shoes', 'invox_wear_wardrobe23_pes_41_shoes', 'Bota de neve', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_pes_42_shoes', 'shoes', 'invox_wear_wardrobe23_pes_42_shoes', 'Galocha curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_43_shoes', 'shoes', 'invox_wear_wardrobe23_pes_43_shoes', 'Galocha alta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_44_shoes', 'shoes', 'invox_wear_wardrobe23_pes_44_shoes', 'Bota western', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_45_shoes', 'shoes', 'invox_wear_wardrobe23_pes_45_shoes', 'Bota de aviação', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_46_shoes', 'shoes', 'invox_wear_wardrobe23_pes_46_shoes', 'Bota de explorador fantástico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_47_shoes', 'shoes', 'invox_wear_wardrobe23_pes_47_shoes', 'Bota de ponta dividida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_48_shoes', 'shoes', 'invox_wear_wardrobe23_pes_48_shoes', 'Bota espacial decorativa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_49_shoes', 'shoes', 'invox_wear_wardrobe23_pes_49_shoes', 'Oxford de biqueira marcada', 'common', 'starter', true),
  ('invox_wear_wardrobe23_pes_50_shoes', 'shoes', 'invox_wear_wardrobe23_pes_50_shoes', 'Derby de cadarço', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_51_shoes', 'shoes', 'invox_wear_wardrobe23_pes_51_shoes', 'Brogue de painéis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_52_shoes', 'shoes', 'invox_wear_wardrobe23_pes_52_shoes', 'Mocassim de tira', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_53_shoes', 'shoes', 'invox_wear_wardrobe23_pes_53_shoes', 'Mocassim com costura elevada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_54_shoes', 'shoes', 'invox_wear_wardrobe23_pes_54_shoes', 'Sapato de fivela', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_55_shoes', 'shoes', 'invox_wear_wardrobe23_pes_55_shoes', 'Sapato de duas fivelas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_56_shoes', 'shoes', 'invox_wear_wardrobe23_pes_56_shoes', 'Sapato social de salto baixo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_57_shoes', 'shoes', 'invox_wear_wardrobe23_pes_57_shoes', 'Sandália de tiras', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_58_shoes', 'shoes', 'invox_wear_wardrobe23_pes_58_shoes', 'Sandália de trilha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_59_shoes', 'shoes', 'invox_wear_wardrobe23_pes_59_shoes', 'Chinelo de tira larga', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_60_shoes', 'shoes', 'invox_wear_wardrobe23_pes_60_shoes', 'Tamanco fechado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_01_shirt', 'shirt', 'invox_wear_wardrobe23_reg_01_shirt', 'Regata essencial de alça larga', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_02_shirt', 'shirt', 'invox_wear_wardrobe23_reg_02_shirt', 'Regata cavada de treino', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_03_shirt', 'shirt', 'invox_wear_wardrobe23_reg_03_shirt', 'Regata de costas em Y', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_05_shirt', 'shirt', 'invox_wear_wardrobe23_reg_05_shirt', 'Regata canelada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_06_shirt', 'shirt', 'invox_wear_wardrobe23_reg_06_shirt', 'Regata longline', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_07_shirt', 'shirt', 'invox_wear_wardrobe23_reg_07_shirt', 'Top esportivo de faixa dupla', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_08_shirt', 'shirt', 'invox_wear_wardrobe23_reg_08_shirt', 'Top de alças cruzadas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_09_shirt', 'shirt', 'invox_wear_wardrobe23_reg_09_shirt', 'Regata de corrida com recortes', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_10_shirt', 'shirt', 'invox_wear_wardrobe23_reg_10_shirt', 'Blusa térmica segmentada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_11_shirt', 'shirt', 'invox_wear_wardrobe23_reg_11_shirt', 'Segunda pele de gola baixa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_12_shirt', 'shirt', 'invox_wear_wardrobe23_reg_12_shirt', 'Malha de manga três quartos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_13_shirt', 'shirt', 'invox_wear_wardrobe23_reg_13_shirt', 'Suéter de gola V', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_15_shirt', 'shirt', 'invox_wear_wardrobe23_reg_15_shirt', 'Suéter de trama grossa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_16_shirt', 'shirt', 'invox_wear_wardrobe23_reg_16_shirt', 'Blusa de gola barco', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_17_shirt', 'shirt', 'invox_wear_wardrobe23_reg_17_shirt', 'Malha com meio zíper', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_18_shirt', 'shirt', 'invox_wear_wardrobe23_reg_18_shirt', 'Colete de tricô', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ros_01_face', 'face', 'invox_wear_wardrobe23_ros_01_face', 'Óculos de aro redondo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_02_face', 'face', 'invox_wear_wardrobe23_ros_02_face', 'Óculos de aro retangular', 'common', 'starter', true),
  ('invox_wear_wardrobe23_ros_03_face', 'face', 'invox_wear_wardrobe23_ros_03_face', 'Óculos de aro hexagonal', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_04_face', 'face', 'invox_wear_wardrobe23_ros_04_face', 'Óculos aviador', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_05_face', 'face', 'invox_wear_wardrobe23_ros_05_face', 'Óculos esportivos envolventes', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_06_face', 'face', 'invox_wear_wardrobe23_ros_06_face', 'Óculos retrô de meia armação', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_07_face', 'face', 'invox_wear_wardrobe23_ros_07_face', 'Óculos de proteção transparente', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_ros_08_face', 'face', 'invox_wear_wardrobe23_ros_08_face', 'Óculos de voo sobre o visor', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_09_face', 'face', 'invox_wear_wardrobe23_ros_09_face', 'Monóculo técnico', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_10_face', 'face', 'invox_wear_wardrobe23_ros_10_face', 'Máscara urbana de tecido', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_11_face', 'face', 'invox_wear_wardrobe23_ros_11_face', 'Respirador de oficina decorativo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_12_face', 'face', 'invox_wear_wardrobe23_ros_12_face', 'Máscara de fantasia autoral', 'epic', 'event', true),
  ('knife_shape_rescue', 'knife_shape', 'knife_shape_rescue', 'Lâmina de Resgate', 'rare', 'event', true),
  ('knife_shape_tanto', 'knife_shape', 'knife_shape_tanto', 'Lâmina Chanfrada', 'uncommon', 'store', true),
  ('knife_shape_trailing_point', 'knife_shape', 'knife_shape_trailing_point', 'Lâmina Curva', 'epic', 'achievement', true),
  ('weapon_finish_amethyst', 'weapon_finish', 'weapon_finish_amethyst', 'Ametista', 'legendary', 'event', true),
  ('weapon_finish_arctic', 'weapon_finish', 'weapon_finish_arctic', 'Ártico', 'rare', 'store', true),
  ('weapon_finish_carbon', 'weapon_finish', 'weapon_finish_carbon', 'Carbono', 'common', 'store', true),
  ('weapon_finish_ember', 'weapon_finish', 'weapon_finish_ember', 'Brasa', 'epic', 'achievement', true),
  ('weapon_finish_ocean', 'weapon_finish', 'weapon_finish_ocean', 'Oceano', 'rare', 'achievement', true),
  ('weapon_finish_sand', 'weapon_finish', 'weapon_finish_sand', 'Areia', 'uncommon', 'store', true);

commit;
