-- Virtual-coin prices, scheduled offers and a single daily login reward.
begin;

create table invox_private.store_item_prices (
  item_id text collate "C" primary key references invox_private.cosmetic_catalogue(item_id),
  price integer check (price between 0 and 1000000),
  visible boolean not null,
  check (price is not null or not visible)
);

create table invox_private.store_offers (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  title text not null check (pg_catalog.char_length(title) between 1 and 96),
  kind text not null check (kind in ('bundle', 'promotion')),
  item_ids text[] not null check (pg_catalog.cardinality(item_ids) between 1 and 20),
  price integer not null check (price between 0 and 1000000),
  active boolean not null,
  starts_at timestamptz check (pg_catalog.isfinite(starts_at)),
  ends_at timestamptz check (pg_catalog.isfinite(ends_at)),
  updated_at timestamptz not null default pg_catalog.statement_timestamp(),
  check (starts_at is null or ends_at is null or starts_at < ends_at)
);

create index store_offers_published_idx on invox_private.store_offers (ends_at, starts_at) where active;
create index store_offers_recent_idx on invox_private.store_offers (updated_at desc, id desc);

create table invox_private.store_purchase_receipts (
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  request_id uuid not null,
  product_id text not null,
  source text not null check (source in ('item', 'offer')),
  price integer not null check (price between 0 and 1000000),
  item_ids text[] not null check (pg_catalog.cardinality(item_ids) between 1 and 20),
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  primary key (player_id, request_id)
);

create table invox_private.store_daily_config (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null,
  coins integer not null check (coins between 0 and 1000000),
  item_id text collate "C" references invox_private.cosmetic_catalogue(item_id),
  check (not enabled or coins > 0 or item_id is not null)
);

insert into invox_private.store_daily_config (enabled, coins) values (false, 0);

create table invox_private.store_daily_claims (
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  reward_date date not null,
  coins integer not null check (coins between 0 and 1000000),
  item_id text collate "C" references invox_private.cosmetic_catalogue(item_id),
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  primary key (player_id, reward_date)
);

create index store_daily_config_item_idx on invox_private.store_daily_config (item_id) where item_id is not null;
create index store_daily_claims_item_idx on invox_private.store_daily_claims (item_id) where item_id is not null;

alter table invox_private.store_item_prices enable row level security;
alter table invox_private.store_offers enable row level security;
alter table invox_private.store_purchase_receipts enable row level security;
alter table invox_private.store_daily_config enable row level security;
alter table invox_private.store_daily_claims enable row level security;

revoke all on invox_private.store_item_prices, invox_private.store_offers, invox_private.store_purchase_receipts,
  invox_private.store_daily_config, invox_private.store_daily_claims from public, anon, authenticated, service_role;
grant select, insert (item_id, price, visible), update (price, visible) on invox_private.store_item_prices to service_role;
grant select, insert (title, kind, item_ids, price, active, starts_at, ends_at),
  update (title, kind, item_ids, price, active, starts_at, ends_at, updated_at) on invox_private.store_offers to service_role;
grant select, insert (player_id, request_id, product_id, source, price, item_ids)
  on invox_private.store_purchase_receipts to service_role;
grant select, update (enabled, coins, item_id) on invox_private.store_daily_config to service_role;
grant select, insert (player_id, reward_date, coins, item_id) on invox_private.store_daily_claims to service_role;

create function invox_private.store_price_output(p_item invox_private.store_item_prices) returns jsonb
language sql immutable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object('itemId', p_item.item_id, 'price', p_item.price, 'visible', p_item.visible);
$$;

create function invox_private.store_offer_output(p_offer invox_private.store_offers) returns jsonb
language sql immutable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object('id', p_offer.id, 'title', p_offer.title, 'kind', p_offer.kind,
    'itemIds', p_offer.item_ids, 'price', p_offer.price, 'active', p_offer.active,
    'startsAt', p_offer.starts_at, 'endsAt', p_offer.ends_at);
$$;

create function invox_private.store_daily_output(p_config invox_private.store_daily_config) returns jsonb
language sql immutable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object('enabled', p_config.enabled, 'coins', p_config.coins, 'itemId', p_config.item_id);
$$;

create function invox_private.store_item_is_sellable(p_item_id text) returns boolean
language sql stable security invoker set search_path = '' as $$
  select exists (
    select 1 from invox_private.cosmetic_catalogue item
    left join invox_private.store_item_prices pricing on pricing.item_id = item.item_id
    where item.item_id = p_item_id and item.active and item.unlock_source = 'store'
      and coalesce(pricing.visible, true)
  );
$$;

create function public.invox_admin_commerce_state(p_admin_id uuid) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
begin
  perform public.invox_multipart_admin(p_admin_id);
  return pg_catalog.jsonb_build_object(
    'status', 'active',
    'prices', coalesce((
      select pg_catalog.jsonb_agg(invox_private.store_price_output(pricing) order by item_id)
      from invox_private.store_item_prices pricing
    ), '[]'::jsonb),
    'offers', coalesce((
      select pg_catalog.jsonb_agg(invox_private.store_offer_output(offer) order by priority desc, updated_at desc, id desc)
      from (
        select entry as offer, entry.id, entry.updated_at,
          entry.active and (entry.ends_at is null or entry.ends_at > pg_catalog.statement_timestamp()) as priority
        from invox_private.store_offers entry
        order by priority desc, updated_at desc, id desc
        limit 256
      ) recent
    ), '[]'::jsonb),
    'dailyReward', (select invox_private.store_daily_output(config) from invox_private.store_daily_config config)
  );
end;
$$;

create function public.invox_admin_commerce_price_set(
  p_admin_id uuid, p_item_id text, p_price integer, p_visible boolean
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_price invox_private.store_item_prices;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_item_id is null or p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$' or p_visible is null
    or p_price not between 0 and 1000000 or (p_visible and p_price is null) then
    raise exception 'Invalid store price' using errcode = '22023';
  end if;
  if not exists (select 1 from invox_private.cosmetic_catalogue where item_id = p_item_id) then
    return pg_catalog.jsonb_build_object('status', 'item_unavailable');
  end if;
  insert into invox_private.store_item_prices (item_id, price, visible)
    values (p_item_id, p_price, p_visible)
    on conflict (item_id) do update set price = excluded.price, visible = excluded.visible
    returning * into v_price;
  return pg_catalog.jsonb_build_object('status', 'saved', 'price', invox_private.store_price_output(v_price));
end;
$$;

create function public.invox_admin_commerce_offer_save(
  p_admin_id uuid, p_offer_id uuid, p_title text, p_kind text, p_item_ids text[], p_price integer,
  p_active boolean, p_starts_at timestamptz, p_ends_at timestamptz
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_offer invox_private.store_offers;
  v_title text := pg_catalog.btrim(p_title);
  v_now timestamptz := pg_catalog.statement_timestamp();
begin
  perform public.invox_multipart_admin(p_admin_id);
  if v_title is null or pg_catalog.char_length(v_title) not between 1 and 96
    or p_kind is null or p_kind not in ('bundle', 'promotion') or p_item_ids is null or pg_catalog.array_ndims(p_item_ids) > 1
    or pg_catalog.cardinality(p_item_ids) not between 1 and 20
    or p_price is null or p_price not between 0 and 1000000 or p_active is null
    or p_starts_at >= p_ends_at or not pg_catalog.isfinite(p_starts_at) or not pg_catalog.isfinite(p_ends_at)
    or exists (select 1 from pg_catalog.unnest(p_item_ids) ids(item_id)
      where item_id is null or item_id !~ '^[a-z][a-z0-9_-]{0,79}$')
    or (select count(distinct item_id) from pg_catalog.unnest(p_item_ids) ids(item_id)) <> pg_catalog.cardinality(p_item_ids) then
    raise exception 'Invalid store offer' using errcode = '22023';
  end if;
  if exists (
    select 1 from pg_catalog.unnest(p_item_ids) ids(item_id)
    left join invox_private.cosmetic_catalogue item using (item_id)
    where item.item_id is null or (p_active and not invox_private.store_item_is_sellable(item.item_id))
  ) then
    return pg_catalog.jsonb_build_object('status', 'item_unavailable');
  end if;

  -- Allow scheduled and currently published entries up to the player snapshot limit.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('invox.store.offer.capacity', 0));
  if p_active and (p_ends_at is null or p_ends_at > v_now) and (
    select count(*) from invox_private.store_offers
    where active and id is distinct from p_offer_id and (ends_at is null or ends_at > v_now)
  ) >= 128 then
    return pg_catalog.jsonb_build_object('status', 'offer_limit');
  end if;
  if p_offer_id is null then
    insert into invox_private.store_offers (title, kind, item_ids, price, active, starts_at, ends_at)
      values (v_title, p_kind, p_item_ids, p_price, p_active, p_starts_at, p_ends_at)
      returning * into v_offer;
  else
    update invox_private.store_offers set title = v_title, kind = p_kind, item_ids = p_item_ids, price = p_price,
      active = p_active, starts_at = p_starts_at, ends_at = p_ends_at, updated_at = v_now
      where id = p_offer_id returning * into v_offer;
    if not found then raise exception 'Store offer not found' using errcode = 'P0002'; end if;
  end if;
  return pg_catalog.jsonb_build_object('status', 'saved', 'offer', invox_private.store_offer_output(v_offer));
end;
$$;

create function public.invox_admin_commerce_daily_set(
  p_admin_id uuid, p_enabled boolean, p_coins integer, p_item_id text
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_config invox_private.store_daily_config;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_enabled is null or p_coins is null or p_coins not between 0 and 1000000
    or (p_enabled and p_coins = 0 and p_item_id is null)
    or (p_item_id is not null and p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$') then
    raise exception 'Invalid daily reward' using errcode = '22023';
  end if;
  if p_item_id is not null and not exists (
    select 1 from invox_private.cosmetic_catalogue where item_id = p_item_id
      and (not p_enabled or (active and unlock_source <> 'starter'))
  ) then
    return pg_catalog.jsonb_build_object('status', 'item_unavailable');
  end if;
  update invox_private.store_daily_config set enabled = p_enabled, coins = p_coins, item_id = p_item_id
    where singleton returning * into v_config;
  return pg_catalog.jsonb_build_object('status', 'saved', 'dailyReward', invox_private.store_daily_output(v_config));
end;
$$;

create function public.invox_player_commerce_state(p_player_id uuid) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_state jsonb := public.invox_player_store_state(p_player_id);
  v_now timestamptz := pg_catalog.statement_timestamp();
  v_day date := (v_now at time zone 'America/Sao_Paulo')::date;
  v_config invox_private.store_daily_config;
  v_claimed boolean;
begin
  if v_state->>'status' <> 'active' then return v_state; end if;
  select * into strict v_config from invox_private.store_daily_config where singleton;
  select exists (select 1 from invox_private.store_daily_claims where player_id = p_player_id and reward_date = v_day)
    into v_claimed;
  if v_config.item_id is not null and not exists (select 1 from invox_private.cosmetic_catalogue
    where item_id = v_config.item_id and active and unlock_source <> 'starter') then
    v_config.item_id := null;
  end if;
  if not v_config.enabled then
    v_config.coins := 0;
    v_config.item_id := null;
  else
    v_config.enabled := v_config.coins > 0 or v_config.item_id is not null;
  end if;
  return v_state || pg_catalog.jsonb_build_object(
    'prices', coalesce((
      select pg_catalog.jsonb_agg(invox_private.store_price_output(pricing) order by pricing.item_id)
      from invox_private.store_item_prices pricing
      join invox_private.cosmetic_catalogue item on item.item_id = pricing.item_id
      where pricing.visible and pricing.price is not null and item.active and item.unlock_source = 'store'
    ), '[]'::jsonb),
    'hiddenItemIds', coalesce((
      select pg_catalog.jsonb_agg(item_id order by item_id)
      from invox_private.store_item_prices where not visible
    ), '[]'::jsonb),
    'offers', coalesce((
      select pg_catalog.jsonb_agg(invox_private.store_offer_output(offer) order by offer.updated_at desc, offer.id desc)
      from invox_private.store_offers offer where offer.active
        and (offer.starts_at is null or offer.starts_at <= v_now)
        and (offer.ends_at is null or offer.ends_at > v_now)
        and not exists (select 1 from pg_catalog.unnest(offer.item_ids) ids(item_id)
          where not invox_private.store_item_is_sellable(ids.item_id))
    ), '[]'::jsonb),
    'dailyReward', invox_private.store_daily_output(v_config) || pg_catalog.jsonb_build_object(
      'date', v_day, 'claimed', v_claimed,
      'nextAt', (v_day + 1)::timestamp at time zone 'America/Sao_Paulo')
  );
end;
$$;

create function invox_private.store_grant_items(p_player_id uuid, p_item_ids text[]) returns text[]
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_grants text[];
begin
  with inserted as (
    insert into invox_private.player_cosmetic_inventory (player_id, item_id)
      select p_player_id, ids.item_id from pg_catalog.unnest(p_item_ids) ids(item_id) order by ids.item_id
      on conflict (player_id, item_id) do nothing returning item_id
  )
  select coalesce(pg_catalog.array_agg(item_id order by item_id), '{}'::text[]) into v_grants from inserted;
  if pg_catalog.cardinality(v_grants) > 0 then
    insert into invox_private.player_cosmetic_revision as revisions (player_id, revision) values (p_player_id, 1)
      on conflict (player_id) do update set revision = revisions.revision + 1;
  end if;
  return v_grants;
end;
$$;

create function public.invox_player_commerce_purchase(
  p_player_id uuid, p_product_id text, p_source text, p_expected_price integer, p_request_id uuid
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
  v_receipt invox_private.store_purchase_receipts;
  v_offer invox_private.store_offers;
  v_product_id text;
  v_items text[];
  v_price integer;
  v_wallet integer;
  v_now timestamptz;
begin
  if p_source is null or p_source not in ('item', 'offer') or p_product_id is null or p_request_id is null
    or p_expected_price is null or p_expected_price not between 0 and 1000000
    or (p_source = 'item' and p_product_id !~ '^[a-z][a-z0-9_-]{0,79}$')
    or (p_source = 'offer' and p_product_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
    raise exception 'Invalid store purchase' using errcode = '22023';
  end if;
  v_product_id := case when p_source = 'offer' then (p_product_id::uuid)::text else p_product_id end;

  -- Code redemptions, admin grants and daily claims use the same account lock.
  -- Retrying a confirmed purchase uses its receipt even if the offer expired.
  select * into v_player from invox_private.player_accounts where user_id = p_player_id for no key update;
  if not found or v_player.epic_account_id is null then
    return pg_catalog.jsonb_build_object('status', 'account_not_initialized');
  end if;
  if v_player.banned_at is not null then return pg_catalog.jsonb_build_object('status', 'banned'); end if;
  select coalesce((select coins from invox_private.player_store_progress where player_id = p_player_id), 0) into v_wallet;
  select * into v_receipt from invox_private.store_purchase_receipts
    where player_id = p_player_id and request_id = p_request_id;
  if found then
    if (v_receipt.product_id, v_receipt.source, v_receipt.price) <> (v_product_id, p_source, p_expected_price) then
      return pg_catalog.jsonb_build_object('status', 'request_conflict');
    end if;
    return pg_catalog.jsonb_build_object('status', 'purchased', 'coins', v_wallet,
      'itemIds', v_receipt.item_ids, 'price', v_receipt.price, 'productId', v_receipt.product_id, 'source', v_receipt.source);
  end if;

  if p_source = 'item' then
    select price into v_price from invox_private.store_item_prices
      where item_id = v_product_id and visible and price is not null for share;
    if not found then return pg_catalog.jsonb_build_object('status', 'item_unavailable'); end if;
    v_items := array[v_product_id];
  else
    select * into v_offer from invox_private.store_offers where id = v_product_id::uuid for share;
    v_now := pg_catalog.clock_timestamp();
    if not found or not v_offer.active or v_offer.starts_at > v_now or v_offer.ends_at <= v_now then
      return pg_catalog.jsonb_build_object('status', 'item_unavailable');
    end if;
    v_items := v_offer.item_ids;
    v_price := v_offer.price;
    perform pricing.item_id from invox_private.store_item_prices pricing
      where pricing.item_id = any(v_items) order by pricing.item_id for share;
  end if;
  perform item.item_id from invox_private.cosmetic_catalogue item
    where item.item_id = any(v_items) order by item.item_id for share;
  if exists (select 1 from pg_catalog.unnest(v_items) ids(item_id)
      where not invox_private.store_item_is_sellable(ids.item_id)) then
    return pg_catalog.jsonb_build_object('status', 'item_unavailable');
  end if;
  if v_price <> p_expected_price then
    return pg_catalog.jsonb_build_object('status', 'price_changed', 'price', v_price);
  end if;
  if not exists (select 1 from pg_catalog.unnest(v_items) ids(item_id)
      where not exists (select 1 from invox_private.player_cosmetic_inventory held
        where held.player_id = p_player_id and held.item_id = ids.item_id)) then
    return pg_catalog.jsonb_build_object('status', 'already_owned');
  end if;
  if v_wallet < v_price then
    return pg_catalog.jsonb_build_object('status', 'insufficient_coins', 'coins', v_wallet);
  end if;

  v_items := invox_private.store_grant_items(p_player_id, v_items);
  if pg_catalog.cardinality(v_items) = 0 then
    return pg_catalog.jsonb_build_object('status', 'already_owned');
  end if;
  if v_price > 0 then
    update invox_private.player_store_progress set coins = coins - v_price where player_id = p_player_id
      returning coins into strict v_wallet;
  end if;
  insert into invox_private.store_purchase_receipts (player_id, request_id, product_id, source, price, item_ids)
    values (p_player_id, p_request_id, v_product_id, p_source, v_price, v_items);
  return pg_catalog.jsonb_build_object('status', 'purchased', 'coins', v_wallet,
    'itemIds', v_items, 'price', v_price, 'productId', v_product_id, 'source', p_source);
end;
$$;

create function public.invox_player_commerce_daily_claim(p_player_id uuid) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
  v_claim invox_private.store_daily_claims;
  v_config invox_private.store_daily_config;
  v_day date;
  v_grants text[];
  v_wallet integer;
  v_newly_claimed boolean;
begin
  select * into v_player from invox_private.player_accounts where user_id = p_player_id for no key update;
  if not found or v_player.epic_account_id is null then
    return pg_catalog.jsonb_build_object('status', 'account_not_initialized');
  end if;
  if v_player.banned_at is not null then return pg_catalog.jsonb_build_object('status', 'banned'); end if;
  v_day := (pg_catalog.clock_timestamp() at time zone 'America/Sao_Paulo')::date;
  select coalesce((select coins from invox_private.player_store_progress where player_id = p_player_id), 0) into v_wallet;
  select * into v_claim from invox_private.store_daily_claims where player_id = p_player_id and reward_date = v_day;
  v_newly_claimed := not found;
  if v_newly_claimed then
    select * into strict v_config from invox_private.store_daily_config where singleton for share;
    if not v_config.enabled then return pg_catalog.jsonb_build_object('status', 'daily_unavailable'); end if;
    if v_wallet > 2000000000 - v_config.coins then
      return pg_catalog.jsonb_build_object('status', 'wallet_full');
    end if;
    if v_config.item_id is not null then
      perform 1 from invox_private.cosmetic_catalogue where item_id = v_config.item_id
        and active and unlock_source <> 'starter' for share;
      if found then
        v_grants := invox_private.store_grant_items(p_player_id, array[v_config.item_id]);
      end if;
    end if;
    if v_config.coins = 0 and v_grants[1] is null then
      return pg_catalog.jsonb_build_object('status', 'daily_unavailable');
    end if;
    if v_config.coins > 0 then
      insert into invox_private.player_store_progress as progress (player_id, coins) values (p_player_id, v_config.coins)
        on conflict (player_id) do update set coins = progress.coins + excluded.coins returning coins into v_wallet;
    end if;
    insert into invox_private.store_daily_claims (player_id, reward_date, coins, item_id)
      values (p_player_id, v_day, v_config.coins, v_grants[1]) returning * into v_claim;
  end if;
  return pg_catalog.jsonb_build_object('status', 'claimed', 'date', v_day, 'coins', v_wallet,
    'newlyClaimed', v_newly_claimed,
    'reward', pg_catalog.jsonb_build_object('coins', v_claim.coins, 'itemId', v_claim.item_id));
end;
$$;

revoke all on function invox_private.store_price_output(invox_private.store_item_prices),
  invox_private.store_offer_output(invox_private.store_offers),
  invox_private.store_daily_output(invox_private.store_daily_config),
  invox_private.store_item_is_sellable(text), invox_private.store_grant_items(uuid, text[]),
  public.invox_admin_commerce_state(uuid), public.invox_admin_commerce_price_set(uuid, text, integer, boolean),
  public.invox_admin_commerce_offer_save(uuid, uuid, text, text, text[], integer, boolean, timestamptz, timestamptz),
  public.invox_admin_commerce_daily_set(uuid, boolean, integer, text), public.invox_player_commerce_state(uuid),
  public.invox_player_commerce_purchase(uuid, text, text, integer, uuid), public.invox_player_commerce_daily_claim(uuid)
  from public, anon, authenticated, service_role;
grant execute on function invox_private.store_price_output(invox_private.store_item_prices),
  invox_private.store_offer_output(invox_private.store_offers),
  invox_private.store_daily_output(invox_private.store_daily_config),
  invox_private.store_item_is_sellable(text), invox_private.store_grant_items(uuid, text[]),
  public.invox_admin_commerce_state(uuid), public.invox_admin_commerce_price_set(uuid, text, integer, boolean),
  public.invox_admin_commerce_offer_save(uuid, uuid, text, text, text[], integer, boolean, timestamptz, timestamptz),
  public.invox_admin_commerce_daily_set(uuid, boolean, integer, text), public.invox_player_commerce_state(uuid),
  public.invox_player_commerce_purchase(uuid, text, text, integer, uuid), public.invox_player_commerce_daily_claim(uuid)
  to service_role;

commit;
