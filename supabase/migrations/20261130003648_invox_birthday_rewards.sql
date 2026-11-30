-- Birthdays keep only the month and day. A receipt identifies an account and
-- a reward year, so a correction to the birthday never creates a second grant.
begin;

create function invox_private.birthday_valid(p_day integer, p_month integer) returns boolean
language sql immutable strict security invoker set search_path = '' as $$
  select p_month between 1 and 12
    and p_day between 1 and (array[31,29,31,30,31,30,31,31,30,31,30,31])[p_month];
$$;

create table invox_private.player_birthdays (
  player_id uuid primary key references invox_private.player_accounts(user_id) on delete cascade,
  day integer,
  month integer,
  constraint player_birthdays_valid_date check (
    (day is null and month is null)
    or invox_private.birthday_valid(day, month) is true
  )
);

create table invox_private.birthday_reward_settings (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default true,
  coins integer not null default 1500 check (coins between 0 and 1000000),
  check (not enabled or coins > 0)
);
insert into invox_private.birthday_reward_settings (singleton) values (true);

create table invox_private.player_birthday_claims (
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  reward_year integer not null check (reward_year between 1 and 9999),
  coins integer not null check (coins between 1 and 1000000),
  claimed_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (player_id, reward_year)
);

alter table invox_private.player_birthdays enable row level security;
alter table invox_private.birthday_reward_settings enable row level security;
alter table invox_private.player_birthday_claims enable row level security;

revoke all on table invox_private.player_birthdays, invox_private.birthday_reward_settings,
  invox_private.player_birthday_claims from public, anon, authenticated, service_role;
grant select, insert (player_id, day, month), update (day, month)
  on invox_private.player_birthdays to service_role;
grant select, update (enabled, coins) on invox_private.birthday_reward_settings to service_role;
grant select, insert (player_id, reward_year, coins) on invox_private.player_birthday_claims to service_role;

create function invox_private.birthday_local_day(p_instant timestamptz) returns date
language sql stable strict security invoker set search_path = '' as $$
  select (p_instant at time zone 'America/Sao_Paulo')::date;
$$;

create function invox_private.birthday_due(p_day integer, p_month integer, p_local_day date) returns boolean
language sql immutable strict security invoker set search_path = '' as $$
  select p_local_day = case
    when p_day = 29 and p_month = 2 then pg_catalog.make_date(extract(year from p_local_day)::integer, 3, 1) - 1
    else pg_catalog.make_date(extract(year from p_local_day)::integer, p_month, p_day)
  end;
$$;

create function invox_private.birthday_snapshot(p_player_id uuid, p_local_day date) returns jsonb
language sql stable strict security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'day', birthday.day,
    'month', birthday.month,
    'locked', birthday.player_id is not null,
    'claimedThisYear', exists (
      select 1 from invox_private.player_birthday_claims
      where player_id = p_player_id and reward_year = extract(year from p_local_day)::integer
    )
  )
  from (select p_player_id as player_id) account
  left join invox_private.player_birthdays birthday using (player_id);
$$;

create function invox_private.birthday_player_sync(
  p_player_id uuid, p_register boolean, p_day integer, p_month integer
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
  v_settings invox_private.birthday_reward_settings;
  v_birthday invox_private.player_birthdays;
  v_today date;
  v_year integer;
  v_wallet integer;
  v_locked boolean;
  v_claimed boolean;
  v_registered_now boolean := false;
  v_granted integer := 0;
  v_status text := 'active';
begin
  if p_register and invox_private.birthday_valid(p_day, p_month) is not true then
    raise exception 'Invalid birthday' using errcode = '22023';
  end if;

  -- The same account lock serializes purchases, other rewards and edits.
  select * into v_player from invox_private.player_accounts
    where user_id = p_player_id for no key update;
  if not found or v_player.epic_account_id is null then
    return pg_catalog.jsonb_build_object('status', 'account_not_initialized');
  end if;
  if v_player.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;

  select * into v_birthday from invox_private.player_birthdays where player_id = p_player_id;
  v_locked := found;
  if p_register then
    if not v_locked then
      insert into invox_private.player_birthdays (player_id, day, month) values (p_player_id, p_day, p_month)
        returning * into v_birthday;
      v_locked := true;
      v_registered_now := true;
    elsif (v_birthday.day, v_birthday.month) is distinct from (p_day, p_month) then
      v_status := 'birthday_already_set';
    end if;
  end if;

  v_today := invox_private.birthday_local_day(pg_catalog.clock_timestamp());
  v_year := extract(year from v_today)::integer;
  select * into strict v_settings from invox_private.birthday_reward_settings where singleton;
  select coalesce((select coins from invox_private.player_store_progress where player_id = p_player_id), 0) into v_wallet;
  select exists (select 1 from invox_private.player_birthday_claims
    where player_id = p_player_id and reward_year = v_year) into v_claimed;

  if v_status = 'active' and v_settings.enabled and not v_claimed
    and invox_private.birthday_due(v_birthday.day, v_birthday.month, v_today) then
    if v_wallet > 2000000000 - v_settings.coins then
      -- A full wallet never rolls back or masks a successful date registration.
      if not v_registered_now then v_status := 'wallet_full'; end if;
    else
      insert into invox_private.player_birthday_claims (player_id, reward_year, coins)
        values (p_player_id, v_year, v_settings.coins);
      insert into invox_private.player_store_progress as progress (player_id, coins) values (p_player_id, v_settings.coins)
        on conflict (player_id) do update set coins = progress.coins + excluded.coins
        returning coins into v_wallet;
      v_granted := v_settings.coins;
      v_claimed := true;
    end if;
  end if;

  return pg_catalog.jsonb_build_object('status', v_status, 'coins', v_wallet, 'birthday', pg_catalog.jsonb_build_object(
    'day', v_birthday.day, 'month', v_birthday.month, 'locked', v_locked,
    'enabled', v_settings.enabled, 'rewardCoins', v_settings.coins,
    'claimedThisYear', v_claimed, 'newlyClaimed', v_granted > 0, 'grantedCoins', v_granted
  ));
end;
$$;

create function public.invox_player_birthday_state(p_player_id uuid) returns jsonb
language sql volatile security invoker set search_path = '' as $$
  select invox_private.birthday_player_sync(p_player_id, false, null, null);
$$;

create function public.invox_player_birthday_set(p_player_id uuid, p_day integer, p_month integer) returns jsonb
language sql volatile security invoker set search_path = '' as $$
  select invox_private.birthday_player_sync(p_player_id, true, p_day, p_month);
$$;

create function public.invox_admin_birthday_settings(p_admin_id uuid) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
begin
  perform public.invox_multipart_admin(p_admin_id);
  return (select pg_catalog.jsonb_build_object(
    'status', 'active', 'settings', pg_catalog.jsonb_build_object('enabled', enabled, 'coins', coins)
  ) from invox_private.birthday_reward_settings where singleton);
end;
$$;

create function public.invox_admin_birthday_settings_set(
  p_admin_id uuid, p_enabled boolean, p_coins integer
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_settings invox_private.birthday_reward_settings;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_enabled is null or p_coins is null or p_coins not between 0 and 1000000 or (p_enabled and p_coins = 0) then
    raise exception 'Invalid birthday settings' using errcode = '22023';
  end if;
  update invox_private.birthday_reward_settings set enabled = p_enabled, coins = p_coins
    where singleton returning * into strict v_settings;
  return pg_catalog.jsonb_build_object('status', 'saved', 'settings',
    pg_catalog.jsonb_build_object('enabled', v_settings.enabled, 'coins', v_settings.coins));
end;
$$;

create function public.invox_admin_player_birthday(p_admin_id uuid, p_player_id uuid) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
begin
  perform public.invox_multipart_admin(p_admin_id);
  if not exists (select 1 from invox_private.player_accounts where user_id = p_player_id) then
    raise exception 'Player does not exist' using errcode = 'P0002';
  end if;
  return pg_catalog.jsonb_build_object('status', 'active',
    'birthday', invox_private.birthday_snapshot(p_player_id, invox_private.birthday_local_day(pg_catalog.statement_timestamp())));
end;
$$;

create function public.invox_admin_player_birthday_set(
  p_admin_id uuid, p_player_id uuid, p_day integer, p_month integer
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
begin
  perform public.invox_multipart_admin(p_admin_id);
  if (p_day is not null or p_month is not null) and invox_private.birthday_valid(p_day, p_month) is not true then
    raise exception 'Invalid birthday' using errcode = '22023';
  end if;
  perform 1 from invox_private.player_accounts where user_id = p_player_id for no key update;
  if not found then raise exception 'Player does not exist' using errcode = 'P0002'; end if;

  if p_day is null then
    -- Clearing removes the date, preserving the previous player edit lock.
    update invox_private.player_birthdays set day = null, month = null where player_id = p_player_id;
  else
    insert into invox_private.player_birthdays (player_id, day, month) values (p_player_id, p_day, p_month)
      on conflict (player_id) do update set day = excluded.day, month = excluded.month;
  end if;

  return pg_catalog.jsonb_build_object('status', 'saved',
    'birthday', invox_private.birthday_snapshot(p_player_id, invox_private.birthday_local_day(pg_catalog.clock_timestamp())));
end;
$$;

revoke all on function invox_private.birthday_valid(integer, integer),
  invox_private.birthday_local_day(timestamptz), invox_private.birthday_due(integer, integer, date),
  invox_private.birthday_snapshot(uuid, date), invox_private.birthday_player_sync(uuid, boolean, integer, integer),
  public.invox_player_birthday_state(uuid), public.invox_player_birthday_set(uuid, integer, integer),
  public.invox_admin_birthday_settings(uuid), public.invox_admin_birthday_settings_set(uuid, boolean, integer),
  public.invox_admin_player_birthday(uuid, uuid), public.invox_admin_player_birthday_set(uuid, uuid, integer, integer)
  from public, anon, authenticated, service_role;
grant execute on function invox_private.birthday_valid(integer, integer),
  invox_private.birthday_local_day(timestamptz), invox_private.birthday_due(integer, integer, date),
  invox_private.birthday_snapshot(uuid, date), invox_private.birthday_player_sync(uuid, boolean, integer, integer),
  public.invox_player_birthday_state(uuid), public.invox_player_birthday_set(uuid, integer, integer),
  public.invox_admin_birthday_settings(uuid), public.invox_admin_birthday_settings_set(uuid, boolean, integer),
  public.invox_admin_player_birthday(uuid, uuid), public.invox_admin_player_birthday_set(uuid, uuid, integer, integer)
  to service_role;

commit;
