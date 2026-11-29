-- Run after the account, cosmetic and Epic identity migrations on a disposable database.
begin;

do $$
declare
  v_admin uuid := pg_catalog.gen_random_uuid();
  v_epic text := pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '');
  v_second_epic text := pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '');
  v_item text := 'fixture_epic_' || pg_catalog.left(v_epic, 12);
  v_player uuid;
  v_other uuid;
  v_role text;
  v_grant uuid := pg_catalog.gen_random_uuid();
  v_profile jsonb;
  v_account jsonb;
  v_snapshot jsonb;
  v_denied boolean := false;
begin
  insert into auth.users (id, email, aud, role, email_confirmed_at, raw_user_meta_data)
  values (v_admin, v_admin::text || '@example.invalid', 'authenticated', 'authenticated', now(), '{}');
  insert into public.invox_admins (email, username, user_id)
  values (v_admin::text || '@example.invalid', 'qa_' || pg_catalog.left(v_admin::text, 12), v_admin);
  insert into invox_private.cosmetic_catalogue (item_id, slot, native_id, display_name, rarity, unlock_source)
  values (v_item, 'head', v_item, 'Epic fixture cosmetic', 'rare', 'store');

  foreach v_role in array array['anon', 'authenticated'] loop
    assert not has_column_privilege(v_role, 'invox_private.player_accounts', 'epic_account_id', 'SELECT,INSERT,UPDATE');
    assert not has_function_privilege(v_role, 'public.invox_epic_player_bootstrap(text,text)', 'EXECUTE');
    assert not has_function_privilege(v_role, 'public.invox_epic_player_id(text)', 'EXECUTE');
  end loop;

  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '{}', true);
  execute 'set local role service_role';

  assert public.invox_epic_player_id(v_epic) is null;
  begin
    perform public.invox_epic_player_bootstrap('invalid-epic-id', 'Ignore');
  exception when invalid_parameter_value then v_denied := true;
  end;
  assert v_denied, 'An invalid Epic account could be registered';

  v_profile := public.invox_epic_player_bootstrap(v_epic, U&'   Teste\200B   Epic   ');
  assert v_profile->>'status' = 'active';
  v_account := v_profile->'account';
  v_player := (v_account->>'id')::uuid;
  assert v_account->>'displayName' = 'Teste Epic';
  assert (v_account->>'createdAt')::timestamptz is not null;
  assert not (v_account ?| array['epicAccountId', 'email', 'token', 'bannedAt', 'banReason']);
  assert public.invox_epic_player_id(v_epic) = v_player;
  assert public.invox_epic_player_bootstrap(v_epic, null) = v_profile;
  assert public.invox_epic_player_bootstrap(v_epic, 'Teste Epic') = v_profile;
  assert public.invox_player_bootstrap(v_player)->>'status' = 'google_required';

  v_account := public.invox_epic_player_bootstrap(v_second_epic, 'Teste Epic')->'account';
  v_other := (v_account->>'id')::uuid;
  assert v_other <> v_player and v_account->>'displayName' = 'Teste Epic';
  assert public.invox_epic_player_id(v_second_epic) = v_other;
  assert (public.invox_epic_player_bootstrap(pg_catalog.repeat('0', 32), U&'\200B')->'account'->>'displayName') = 'Jogador Epic';

  v_account := public.invox_admin_players_list(v_admin, v_player::text)->'players'->0;
  assert v_account->>'id' = v_player::text and v_account->>'displayName' = 'Teste Epic';
  assert public.invox_player_cosmetics_snapshot(v_player)->>'status' = 'active';
  assert (public.invox_admin_player_cosmetic_set(v_admin, v_player, v_item, true, v_grant)->>'changed')::boolean;
  assert (public.invox_admin_player_cosmetic_set(v_admin, v_player, v_item, true, v_grant)->>'replayed')::boolean;
  assert (public.invox_admin_player_cosmetics(v_admin, v_player)->'ownedItemIds') = jsonb_build_array(v_item);
  assert public.invox_player_cosmetics_snapshot(v_other)->'ownedItemIds' = '[]';

  v_account := public.invox_epic_player_bootstrap(v_epic, pg_catalog.repeat('Á', 40))->'account';
  assert (v_account->>'id')::uuid = v_player and v_account->>'createdAt' = v_profile->'account'->>'createdAt';
  assert v_account->>'displayName' = pg_catalog.repeat('Á', 32);
  v_snapshot := public.invox_player_cosmetics_snapshot(v_player);
  assert v_snapshot->'ownedItemIds' = jsonb_build_array(v_item);
  assert (v_snapshot->>'inventoryRevision')::integer = 1;
  assert not (public.invox_player_cosmetics_snapshot(v_player, (v_snapshot->>'catalogRevision')::bigint, 1) ?| array['items', 'ownedItemIds']);

  assert public.invox_admin_player_set_banned(v_admin, v_player, true, 'Fixture')->>'status' = 'banned';
  assert public.invox_epic_player_id(v_epic) = v_player;
  assert public.invox_epic_player_bootstrap(v_epic, 'Blocked name') = '{"status":"banned"}'::jsonb;
  assert public.invox_player_cosmetics_snapshot(v_player) = '{"status":"banned"}'::jsonb;
  assert public.invox_admin_player_set_banned(v_admin, v_player, false)->>'status' = 'active';
  assert public.invox_epic_player_bootstrap(v_epic, null)->'account' = v_account;
  assert public.invox_player_cosmetics_snapshot(v_player)->'ownedItemIds' = jsonb_build_array(v_item);

  execute 'reset role';
  assert not exists (select 1 from auth.users where id in (v_player, v_other));
  assert (select legacy_auth_user_id is null from invox_private.player_accounts where user_id = v_player);
  assert (select count(*) from invox_private.player_accounts where epic_account_id = v_epic) = 1;
  assert (select count(*) from invox_private.player_account_moderation where player_id = v_player) = 2;
end;
$$;

select 'Epic identity, account permissions, inventory and moderation passed' as validation;
rollback;
