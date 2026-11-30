-- Run on a disposable database with the INVOX migrations applied.
begin;

insert into auth.users (id) values
  ('bd290000-0000-4000-8000-000000000001'),
  ('bd290000-0000-4000-8000-000000000002');
insert into public.invox_admins (user_id, enabled, email, username) values
  ('bd290000-0000-4000-8000-000000000001', true, 'birthday-qa@example.invalid', 'birthday-qa'),
  ('bd290000-0000-4000-8000-000000000002', false, 'birthday-disabled@example.invalid', 'birthday-disabled');

do $$
declare
  routine record;
  relation record;
begin
  for routine in select proc.oid, proc.prosecdef from pg_catalog.pg_proc proc
    where proc.proname like '%birthday%' and proc.pronamespace in ('public'::regnamespace, 'invox_private'::regnamespace) loop
    assert not routine.prosecdef, 'Birthday functions use the invoker role';
    assert not pg_catalog.has_function_privilege('anon', routine.oid, 'execute');
    assert not pg_catalog.has_function_privilege('authenticated', routine.oid, 'execute');
    assert pg_catalog.has_function_privilege('service_role', routine.oid, 'execute');
  end loop;
  for relation in select tab.oid, tab.relrowsecurity from pg_catalog.pg_class tab
    where tab.relnamespace = 'invox_private'::regnamespace
      and tab.relname in ('player_birthdays', 'birthday_reward_settings', 'player_birthday_claims') loop
    assert relation.relrowsecurity, 'Birthday data is private';
    assert not pg_catalog.has_table_privilege('authenticated', relation.oid, 'select');
    assert not pg_catalog.has_table_privilege('anon', relation.oid, 'select');
  end loop;
  assert not pg_catalog.has_table_privilege('service_role', 'invox_private.player_birthday_claims', 'delete');
end;
$$;

set local role service_role;

do $$
declare
  admin constant uuid := 'bd290000-0000-4000-8000-000000000001';
  disabled_admin constant uuid := 'bd290000-0000-4000-8000-000000000002';
  today constant date := (pg_catalog.clock_timestamp() at time zone 'America/Sao_Paulo')::date;
  day_now constant integer := extract(day from today)::integer;
  month_now constant integer := extract(month from today)::integer;
  other_day constant integer := extract(day from today + 3)::integer;
  other_month constant integer := extract(month from today + 3)::integer;
  player_a uuid;
  player_b uuid;
  player_c uuid;
  player_d uuid;
  result jsonb;
begin
  assert invox_private.birthday_local_day('2026-01-01T02:59:59Z'::timestamptz) = '2025-12-31'::date;
  assert invox_private.birthday_local_day('2026-01-01T03:00:00Z'::timestamptz) = '2026-01-01'::date;
  assert invox_private.birthday_due(29, 2, '2026-02-28'::date);
  assert not invox_private.birthday_due(29, 2, '2026-03-01'::date);
  assert invox_private.birthday_due(29, 2, '2028-02-29'::date);
  assert not invox_private.birthday_due(29, 2, '2028-02-28'::date);

  player_a := (public.invox_epic_player_bootstrap('bd290000000040008000000000000003', 'Conta A')->'account'->>'id')::uuid;
  player_b := (public.invox_epic_player_bootstrap('bd290000000040008000000000000004', 'Conta B')->'account'->>'id')::uuid;
  player_c := (public.invox_epic_player_bootstrap('bd290000000040008000000000000005', 'Conta C')->'account'->>'id')::uuid;
  player_d := (public.invox_epic_player_bootstrap('bd290000000040008000000000000006', 'Conta D')->'account'->>'id')::uuid;
  insert into invox_private.player_store_progress (player_id, coins, level) values
    (player_a, 25, 9), (player_c, 2000000000, 6);

  assert public.invox_player_birthday_state(disabled_admin)->>'status' = 'account_not_initialized';
  assert (public.invox_admin_birthday_settings(admin)->'settings') = '{"enabled":true,"coins":1500}'::jsonb;
  result := public.invox_player_birthday_state(player_a);
  assert result->>'status' = 'active' and result->>'coins' = '25';
  assert result->'birthday' = '{"day":null,"month":null,"locked":false,"enabled":true,"rewardCoins":1500,"claimedThisYear":false,"newlyClaimed":false,"grantedCoins":0}'::jsonb;

  begin
    perform public.invox_admin_birthday_settings_set(disabled_admin, false, 0);
    raise exception 'Disabled administrator wrote settings';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.invox_admin_player_birthday(player_a, player_b);
    raise exception 'Ordinary user read another date';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.invox_admin_player_birthday_set(admin, disabled_admin, 31, 2);
    raise exception 'Invalid admin date accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.invox_admin_player_birthday(admin, 'bd290000-0000-4000-8000-000000000099');
    raise exception 'Missing player not reported';
  exception when no_data_found then null;
  end;
  begin
    perform public.invox_player_birthday_set(player_a, 29, null);
    raise exception 'Partial birthday accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.invox_admin_birthday_settings_set(admin, true, 0);
    raise exception 'An enabled zero-coin reward was accepted';
  exception when invalid_parameter_value then null;
  end;

  result := public.invox_player_birthday_set(player_a, day_now, month_now);
  assert result->>'status' = 'active' and result->>'coins' = '1525';
  assert result->'birthday'->>'locked' = 'true' and result->'birthday'->>'newlyClaimed' = 'true';
  assert result->'birthday'->>'claimedThisYear' = 'true' and result->'birthday'->>'grantedCoins' = '1500';
  assert (public.invox_player_store_state(player_a)->>'level')::integer = 9, 'Currency does not change level';
  result := public.invox_player_birthday_set(player_a, day_now, month_now);
  assert result->>'status' = 'active' and result->>'coins' = '1525';
  assert result->'birthday'->>'newlyClaimed' = 'false' and result->'birthday'->>'grantedCoins' = '0';
  assert public.invox_player_birthday_set(player_a, other_day, other_month)->>'status' = 'birthday_already_set';

  assert public.invox_admin_player_birthday_set(admin, player_a, other_day, other_month)->>'status' = 'saved';
  result := public.invox_admin_player_birthday_set(admin, player_a, null, null);
  assert result->'birthday' = '{"day":null,"month":null,"locked":true,"claimedThisYear":true}'::jsonb;
  assert public.invox_player_birthday_set(player_a, day_now, month_now)->>'status' = 'birthday_already_set';
  assert public.invox_admin_player_birthday_set(admin, player_a, day_now, month_now)->>'status' = 'saved';

  assert public.invox_admin_birthday_settings_set(admin, false, 2500)->>'status' = 'saved';
  insert into invox_private.player_birthday_claims (player_id, reward_year, coins)
    values (player_b, extract(year from today)::integer - 1, 1500);
  result := public.invox_player_birthday_set(player_b, day_now, month_now);
  assert result->'birthday'->>'enabled' = 'false' and result->'birthday'->>'claimedThisYear' = 'false';
  assert result->>'coins' = '0';
  assert public.invox_admin_birthday_settings_set(admin, true, 2500)->'settings'->>'coins' = '2500';
  result := public.invox_player_birthday_state(player_b);
  assert result->>'coins' = '2500' and result->'birthday'->>'grantedCoins' = '2500', 'Last year does not block this reward';
  assert (select count(*) from invox_private.player_birthday_claims where player_id = player_b) = 2;
  assert public.invox_player_birthday_state(player_a)->>'coins' = '1525', 'Editing reward and date never pays twice';

  result := public.invox_player_birthday_set(player_c, day_now, month_now);
  assert result->>'status' = 'active' and result->'birthday'->>'locked' = 'true';
  assert result->'birthday'->>'claimedThisYear' = 'false' and result->>'coins' = '2000000000';
  result := public.invox_player_birthday_state(player_c);
  assert result->>'status' = 'wallet_full' and result->'birthday'->>'day' = day_now::text;
  assert not exists (select 1 from invox_private.player_birthday_claims where player_id = player_c);
  update invox_private.player_store_progress set coins = 1999997500 where player_id = player_c;
  result := public.invox_player_birthday_state(player_c);
  assert result->>'coins' = '2000000000' and result->'birthday'->>'newlyClaimed' = 'true';

  result := public.invox_admin_player_birthday_set(admin, player_d, null, null);
  assert result->'birthday'->>'locked' = 'false', 'Clearing a new account does not spend its one entry';
  result := public.invox_player_birthday_set(player_d, other_day, other_month);
  assert result->>'status' = 'active' and result->>'coins' = '0', 'Only the real birthday pays';
  result := public.invox_admin_player_birthday_set(admin, player_d, day_now, month_now);
  assert result->'birthday'->>'claimedThisYear' = 'false';
  assert not exists (select 1 from invox_private.player_birthday_claims where player_id = player_d);
  update invox_private.player_accounts set banned_at = pg_catalog.now() where user_id = player_d;
  assert public.invox_player_birthday_state(player_d) = '{"status":"banned"}'::jsonb;
  assert public.invox_player_birthday_set(player_d, day_now, month_now) = '{"status":"banned"}'::jsonb;
  assert not exists (select 1 from invox_private.player_birthday_claims where player_id = player_d);
  assert (select count(*) from invox_private.player_birthday_claims where player_id = player_a) = 1;
end;
$$;

rollback;
