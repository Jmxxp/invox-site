-- Run after the account and cosmetic migrations on a disposable database.
begin;

do $$
declare
  v_admin uuid := pg_catalog.gen_random_uuid();
  v_player uuid := pg_catalog.gen_random_uuid();
  v_other uuid := pg_catalog.gen_random_uuid();
  v_item text := 'fixture_optional_' || pg_catalog.right(v_player::text, 12);
  v_starter text := 'fixture_starter_' || pg_catalog.right(v_player::text, 12);
  v_grant uuid := pg_catalog.gen_random_uuid();
  v_revoke uuid := pg_catalog.gen_random_uuid();
  v_metadata uuid := pg_catalog.gen_random_uuid();
  v_receipt jsonb;
  v_result jsonb;
  v_snapshot jsonb;
  v_list jsonb;
  v_catalogue_revision bigint;
  v_player_revision bigint;
  v_role text;
  v_denied boolean;
begin
  insert into auth.users (id, email, aud, role, email_confirmed_at, raw_user_meta_data)
  values (v_admin, v_admin::text || '@example.invalid', 'authenticated', 'authenticated', now(), '{}'),
    (v_player, v_player::text || '@example.invalid', 'authenticated', 'authenticated', now(), '{}'),
    (v_other, v_other::text || '@example.invalid', 'authenticated', 'authenticated', now(), '{}');
  insert into auth.identities (provider_id, user_id, identity_data, provider)
  values (v_player::text, v_player, jsonb_build_object('sub', v_player, 'full_name', 'Cosmetic tester'), 'google'),
    (v_other::text, v_other, jsonb_build_object('sub', v_other, 'full_name', 'Separate tester'), 'google');
  insert into public.invox_admins (email, username, user_id)
  values (v_admin::text || '@example.invalid', 'qa_' || pg_catalog.left(v_admin::text, 12), v_admin);
  insert into invox_private.cosmetic_catalogue (item_id, slot, native_id, display_name, rarity, unlock_source)
  values (v_item, 'head', v_item, 'Fixture optional cosmetic', 'rare', 'store'),
    (v_starter, 'shirt', v_starter, 'Fixture starter cosmetic', 'common', 'starter');

  foreach v_role in array array['anon', 'authenticated'] loop
    assert not has_schema_privilege(v_role, 'invox_private', 'CREATE');
    assert not has_table_privilege(v_role, 'invox_private.cosmetic_catalogue', 'SELECT,INSERT,UPDATE,DELETE');
    assert not has_table_privilege(v_role, 'invox_private.player_cosmetic_inventory', 'SELECT,INSERT,UPDATE,DELETE');
    assert not has_table_privilege(v_role, 'invox_private.cosmetic_admin_actions', 'SELECT,INSERT,UPDATE,DELETE');
    assert not has_function_privilege(v_role, 'public.invox_player_cosmetics_snapshot(uuid,bigint,bigint)', 'EXECUTE');
    assert not has_function_privilege(v_role, 'public.invox_admin_cosmetics_list(uuid,text,integer,text)', 'EXECUTE');
    assert not has_function_privilege(v_role, 'public.invox_admin_player_cosmetics(uuid,uuid)', 'EXECUTE');
    assert not has_function_privilege(v_role, 'public.invox_admin_player_cosmetic_set(uuid,uuid,text,boolean,uuid,text)', 'EXECUTE');
    assert not has_function_privilege(v_role, 'public.invox_admin_cosmetic_update(uuid,text,text,text,boolean,uuid,text)', 'EXECUTE');
  end loop;
  assert (select count(*) from pg_class where relnamespace = 'invox_private'::regnamespace and relrowsecurity
    and relname in ('cosmetic_catalogue', 'cosmetic_catalogue_revision', 'player_cosmetic_inventory',
      'player_cosmetic_revision', 'cosmetic_admin_actions')) = 5;

  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '{}', true);
  execute 'set local role service_role';

  assert public.invox_player_cosmetics_snapshot(v_admin) = '{"status":"google_required"}';
  assert public.invox_player_cosmetics_snapshot(v_player) = '{"status":"google_required"}';
  assert public.invox_player_bootstrap(v_player)->>'status' = 'active';
  assert public.invox_player_bootstrap(v_other)->>'status' = 'active';
  v_snapshot := public.invox_player_cosmetics_snapshot(v_player);
  assert v_snapshot->>'status' = 'active' and v_snapshot->'ownedItemIds' = '[]';
  assert (v_snapshot->>'inventoryRevision')::bigint = 0;
  assert v_snapshot->'items' @> jsonb_build_array(jsonb_build_object('id', v_starter, 'source', 'starter', 'active', true));
  v_catalogue_revision := (v_snapshot->>'catalogRevision')::bigint;
  assert not (public.invox_player_cosmetics_snapshot(v_player, v_catalogue_revision, 0) ?| array['items','ownedItemIds']);

  v_list := public.invox_admin_cosmetics_list(v_admin, 'fixture', 1);
  assert v_list->'items'->0->>'id' = v_item;
  assert v_list->>'nextCursor' = v_item;
  v_result := public.invox_admin_cosmetics_list(v_admin, 'fixture', 1, v_item);
  assert v_result->'items'->0->>'id' = v_starter and v_result->'nextCursor' = 'null';
  assert public.invox_admin_cosmetics_list(v_admin, 'no such item')->'items' = '[]';

  v_denied := false;
  begin
    perform public.invox_admin_player_cosmetic_set(v_player, v_other, v_item, true, v_grant);
  exception when insufficient_privilege then v_denied := true;
  end;
  assert v_denied, 'Player was allowed to grant cosmetics';
  v_denied := false;
  begin
    perform public.invox_admin_player_cosmetic_set(v_admin, v_player, v_starter, false, v_grant);
  exception when sqlstate '55000' then v_denied := (sqlerrm = 'invox_starter_item');
  end;
  assert v_denied, 'A starter could be revoked';

  v_receipt := public.invox_admin_player_cosmetic_set(v_admin, v_player, v_item, true, v_grant, ' Grant fixture ');
  assert (v_receipt->>'changed')::boolean and (v_receipt->>'owned')::boolean;
  assert (v_receipt->>'inventoryRevision')::bigint = 1;
  assert public.invox_admin_player_cosmetic_set(v_admin, v_player, v_item, true, v_grant, 'Grant fixture')
    = (v_receipt || '{"replayed":true}');
  v_result := public.invox_admin_player_cosmetic_set(v_admin, v_player, v_item, true, pg_catalog.gen_random_uuid());
  assert not (v_result->>'changed')::boolean and (v_result->>'inventoryRevision')::bigint = 1;
  v_denied := false;
  begin
    perform public.invox_admin_player_cosmetic_set(v_admin, v_other, v_item, true, v_grant, 'Grant fixture');
  exception when unique_violation then v_denied := (sqlerrm = 'invox_request_conflict');
  end;
  assert v_denied, 'Request reuse applied to another account';

  v_snapshot := public.invox_player_cosmetics_snapshot(v_player, v_catalogue_revision, 0);
  assert not (v_snapshot ? 'items') and v_snapshot->'ownedItemIds' = jsonb_build_array(v_item);
  assert public.invox_player_cosmetics_snapshot(v_other)->'ownedItemIds' = '[]';
  assert (public.invox_admin_player_cosmetics(v_admin, v_other)->>'inventoryRevision')::bigint = 0;

  v_denied := false;
  begin
    perform public.invox_admin_cosmetic_update(v_admin, v_starter, 'epic', 'starter', false, v_metadata);
  exception when sqlstate '55000' then v_denied := (sqlerrm = 'invox_starter_item');
  end;
  assert v_denied, 'Catalogue edit hid a starter';
  v_denied := false;
  begin
    perform public.invox_admin_cosmetic_update(v_admin, v_item, 'rare', 'starter', true, v_metadata);
  exception when sqlstate '55000' then v_denied := (sqlerrm = 'invox_starter_item');
  end;
  assert v_denied, 'Catalogue edit converted an optional cosmetic to unconditional ownership';

  v_result := public.invox_admin_cosmetic_update(v_admin, v_item, 'epic', 'event', false, v_metadata, 'Retired fixture');
  assert (v_result->>'changed')::boolean and (v_result->>'catalogRevision')::bigint = v_catalogue_revision + 1;
  assert not (v_result->'item'->>'active')::boolean;
  assert v_result->'item'->>'nativeId' = v_item and v_result->'item'->>'rarity' = 'epic';
  assert public.invox_admin_cosmetic_update(v_admin, v_item, 'epic', 'event', false, v_metadata, 'Retired fixture')
    = (v_result || '{"replayed":true}');
  assert not (public.invox_admin_cosmetic_update(v_admin, v_item, 'epic', 'event', false, pg_catalog.gen_random_uuid())->>'changed')::boolean;
  v_snapshot := public.invox_player_cosmetics_snapshot(v_player, v_catalogue_revision, 1);
  assert v_snapshot->'items' @> jsonb_build_array(jsonb_build_object('id', v_item, 'active', false));
  assert not (v_snapshot ? 'ownedItemIds');
  v_result := public.invox_admin_player_cosmetics(v_admin, v_player);
  assert v_result->'ownedItemIds' = jsonb_build_array(v_item) and v_result->'items'->0->>'name' = 'Fixture optional cosmetic';

  v_result := public.invox_admin_player_cosmetic_set(v_admin, v_player, v_item, false, v_revoke);
  assert (v_result->>'changed')::boolean and not (v_result->>'owned')::boolean;
  v_player_revision := (v_result->>'inventoryRevision')::bigint;
  assert v_player_revision = 2;
  assert (public.invox_admin_player_cosmetic_set(v_admin, v_player, v_item, true, v_grant, 'Grant fixture')->>'replayed')::boolean;
  v_snapshot := public.invox_player_cosmetics_snapshot(v_player);
  assert v_snapshot->'ownedItemIds' = '[]' and (v_snapshot->>'inventoryRevision')::bigint = v_player_revision;

  assert public.invox_admin_player_set_banned(v_admin, v_player, true)->>'status' = 'banned';
  assert public.invox_player_cosmetics_snapshot(v_player, v_catalogue_revision + 1, 2) = '{"status":"banned"}';
  assert public.invox_admin_player_cosmetics(v_admin, v_player)->'ownedItemIds' = '[]';
  v_denied := false;
  begin
    perform public.invox_admin_player_cosmetic_set(v_admin, v_player, v_item, true, pg_catalog.gen_random_uuid());
  exception when sqlstate '55000' then v_denied := (sqlerrm = 'invox_account_banned');
  end;
  assert v_denied, 'Banned account received an inventory change';

  execute 'reset role';
  assert (select count(*) from invox_private.cosmetic_admin_actions where admin_id = v_admin) = 5;
  assert (select request->>'reason' from invox_private.cosmetic_admin_actions where request_id = v_grant) = 'Grant fixture';
  assert not has_table_privilege('service_role', 'invox_private.cosmetic_admin_actions', 'UPDATE,DELETE');

  update public.invox_admins set enabled = false where user_id = v_admin;
  execute 'set local role service_role';
  v_denied := false;
  begin
    perform public.invox_admin_cosmetics_list(v_admin);
  exception when insufficient_privilege then v_denied := true;
  end;
  assert v_denied, 'Disabled admin retained cosmetic access';
  execute 'reset role';
  delete from auth.identities where user_id = v_other and provider = 'google';
  execute 'set local role service_role';
  assert public.invox_player_cosmetics_snapshot(v_other) = '{"status":"google_required"}';
  execute 'reset role';
  delete from auth.users where id = v_player;
  assert not exists (select 1 from invox_private.player_cosmetic_revision where player_id = v_player);
  assert not exists (select 1 from invox_private.cosmetic_admin_actions where player_id = v_player);
end;
$$;

select 'Cosmetic catalogue, grants, privacy and revisions passed' as validation;
rollback;
