-- Run after the account migration on a disposable development database.
begin;

do $$
declare
  v_admin uuid := pg_catalog.gen_random_uuid();
  v_player uuid := pg_catalog.gen_random_uuid();
  v_email_user uuid := pg_catalog.gen_random_uuid();
  v_display_name text := 'Fixture ' || pg_catalog.left(v_player::text, 8);
  v_admin_email text := v_admin::text || '@example.invalid';
  v_profile jsonb;
  v_result jsonb;
  v_role text;
  v_denied boolean;
begin
  insert into auth.users (id, email, aud, role, email_confirmed_at, raw_user_meta_data)
  values
    (v_admin, v_admin_email, 'authenticated', 'authenticated', now(), '{}'::jsonb),
    (v_player, v_player::text || '@example.invalid', 'authenticated', 'authenticated', now(), '{}'::jsonb),
    (v_email_user, v_email_user::text || '@example.invalid', 'authenticated', 'authenticated', now(),
      '{"provider":"google","role":"admin"}'::jsonb);
  insert into auth.identities (provider_id, user_id, identity_data, provider)
  values (v_player::text, v_player, jsonb_build_object('sub', v_player, 'full_name', v_display_name), 'google');
  insert into public.invox_admins (email, username, user_id)
  values (v_admin_email, 'qa_' || pg_catalog.left(v_admin::text, 12), v_admin);

  assert (select relrowsecurity from pg_class where oid = 'invox_private.player_accounts'::regclass);
  assert (select relrowsecurity from pg_class where oid = 'invox_private.player_account_moderation'::regclass);
  foreach v_role in array array['anon', 'authenticated'] loop
    assert not has_table_privilege(v_role, 'invox_private.player_accounts', 'SELECT,INSERT,UPDATE,DELETE');
    assert not has_table_privilege(v_role, 'invox_private.player_account_moderation', 'SELECT,INSERT,UPDATE,DELETE');
    assert not has_function_privilege(v_role, 'public.invox_player_bootstrap(uuid)', 'EXECUTE');
    assert not has_function_privilege(v_role, 'public.invox_admin_players_list(uuid,text,integer,uuid)', 'EXECUTE');
    assert not has_function_privilege(v_role, 'public.invox_admin_player_set_banned(uuid,uuid,boolean,text)', 'EXECUTE');
  end loop;

  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '{}', true);
  execute 'set local role service_role';
  v_profile := public.invox_player_bootstrap(v_player);
  assert v_profile->>'status' = 'active' and v_profile->'account'->>'id' = v_player::text;
  assert v_profile->'account'->>'displayName' = v_display_name;
  assert not (v_profile->'account' ?| array['email', 'bannedAt', 'banReason']);
  assert public.invox_player_bootstrap(v_player) = v_profile;
  assert public.invox_player_bootstrap(v_email_user) = '{"status":"google_required"}'::jsonb;

  v_denied := false;
  begin
    perform public.invox_admin_players_list(v_email_user);
  exception when insufficient_privilege then
    v_denied := true;
  end;
  assert v_denied, 'Non-admin was allowed to list players';
  v_result := public.invox_admin_players_list(v_admin, v_player::text);
  assert jsonb_array_length(v_result->'players') = 1;
  assert (v_result->'players'->0->>'id')::uuid = v_player;
  assert v_result->'nextCursor' = 'null'::jsonb;

  v_result := public.invox_admin_player_set_banned(v_admin, v_player, true, 'Test moderation');
  assert v_result->>'status' = 'banned' and v_result->'account'->>'banReason' = 'Test moderation';
  assert public.invox_player_bootstrap(v_player) = '{"status":"banned"}'::jsonb;
  assert public.invox_admin_player_set_banned(v_admin, v_player, true, 'Repeated attempt') = v_result;
  assert public.invox_admin_player_set_banned(v_admin, v_player, false)->>'status' = 'active';
  assert public.invox_player_bootstrap(v_player) = v_profile;
  execute 'reset role';

  assert (select count(*) from invox_private.player_account_moderation
    where player_id = v_player and admin_id = v_admin) = 2;
  update public.invox_admins set enabled = false where user_id = v_admin;
  execute 'set local role service_role';
  v_denied := false;
  begin
    perform public.invox_admin_player_set_banned(v_admin, v_player, true);
  exception when insufficient_privilege then
    v_denied := true;
  end;
  assert v_denied, 'Disabled admin was allowed to ban a player';
  execute 'reset role';
end;
$$;

select 'Google profile, moderation, audit and role grants passed' as validation;
rollback;
