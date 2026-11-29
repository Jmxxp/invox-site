-- Run on a disposable database with the INVOX migrations applied.
begin;

insert into auth.users (id) values ('cf0a0000-0000-4000-8000-000000000001');
insert into public.invox_admins (user_id, enabled, email, username) values
  ('cf0a0000-0000-4000-8000-000000000001', true, 'store-fixture@example.invalid', 'store-fixture');

insert into invox_private.cosmetic_catalogue
  (item_id, slot, native_id, display_name, rarity, unlock_source, active)
values ('store_test_item', 'knife_shape', 'store_test_item', 'Reward test item', 'common', 'event', true);

do $$
begin
  if (select pg_catalog.count(*) from invox_private.store_native_outfits) <> 50 then
    raise exception 'All native outfits must be seeded';
  end if;
  if pg_catalog.has_function_privilege('anon', 'public.invox_player_store_state(uuid)', 'execute')
    or pg_catalog.has_function_privilege('authenticated', 'public.invox_player_wishlist_set(uuid,text,boolean)', 'execute')
    or pg_catalog.has_function_privilege('authenticated', 'public.invox_player_redeem_code(uuid,text)', 'execute')
    or pg_catalog.has_function_privilege('authenticated', 'public.invox_admin_reward_codes_list(uuid,uuid,integer)', 'execute')
    or pg_catalog.has_function_privilege('authenticated', 'public.invox_admin_reward_code_save(uuid,uuid,text,integer,text,boolean,timestamptz,integer)', 'execute')
    or pg_catalog.has_function_privilege('authenticated', 'public.invox_admin_reward_code_redemptions(uuid,uuid,uuid,integer)', 'execute')
    or pg_catalog.has_table_privilege('authenticated', 'invox_private.reward_codes', 'select')
    or pg_catalog.has_column_privilege('service_role', 'invox_private.player_store_progress', 'level', 'update') then
    raise exception 'The store allowed direct access or a level write';
  end if;
end;
$$;

set local role service_role;

do $$
declare
  admin uuid := 'cf0a0000-0000-4000-8000-000000000001';
  stranger uuid := 'cf0a0000-0000-4000-8000-000000000002';
  player_one uuid;
  player_two uuid;
  capped_code uuid;
  ongoing_code uuid;
  result jsonb;
  next_cursor uuid;
begin
  player_one := (public.invox_epic_player_bootstrap('cf0a0000000000000000000000000001', 'Conta Um')->'account'->>'id')::uuid;
  player_two := (public.invox_epic_player_bootstrap('cf0a0000000000000000000000000002', 'Conta Dois')->'account'->>'id')::uuid;

  result := public.invox_player_store_state(player_one);
  assert result = '{"status":"active","coins":0,"level":1,"wishlist":[]}'::jsonb, 'Wallet and level start at defaults';
  assert (public.invox_player_store_state(stranger)->>'status') = 'account_not_initialized', 'Unknown account endpoint denied';
  assert (public.invox_player_wishlist_set(player_one, 'not_invox_item', true)->>'status') = 'item_unavailable', 'Unknown ID rejected';
  assert (public.invox_player_wishlist_set(player_one, 'invox_set_astronauta', true)->'wishlist') = '["invox_set_astronauta"]'::jsonb, 'Native set persisted';
  assert (public.invox_player_wishlist_set(player_one, 'invox_set_astronauta', true)->'wishlist') = '["invox_set_astronauta"]'::jsonb, 'Repeated favorite is idempotent';
  assert (public.invox_player_wishlist_set(player_one, 'store_test_item', true)->'wishlist') = '["invox_set_astronauta","store_test_item"]'::jsonb, 'Catalogue item persisted';
  assert (public.invox_player_store_state(player_two)->'wishlist') = '[]'::jsonb, 'Wishlist isolated per player';
  assert (public.invox_player_wishlist_set(player_one, 'invox_set_astronauta', false)->'wishlist') = '["store_test_item"]'::jsonb, 'Removing favorite persists';

  begin
    perform public.invox_admin_reward_codes_list(stranger, null, 50);
    raise exception 'Regular account got admin access';
  exception when insufficient_privilege then null;
  end;
  result := public.invox_admin_reward_code_save(admin, null, 'SALE_LIMIT', 125, 'store_test_item', true, null, 1);
  assert (result->>'status') = 'saved', 'Capped code created';
  capped_code := (result->'code'->>'id')::uuid;
  assert (public.invox_admin_reward_code_save(admin, null, 'SALE_LIMIT', 7, null, true, null, null)->>'status') = 'code_conflict', 'Duplicate public code rejected';
  assert (public.invox_admin_reward_code_save(admin, capped_code, 'CHANGED', 125, null, true, null, 1)->>'status') = 'code_immutable', 'Existing code string cannot change';
  assert (public.invox_admin_reward_code_save(admin, null, 'NO_ITEM', 0, 'not_invox_item', true, null, null)->>'status') = 'item_unavailable', 'Only verified cosmetic may be offered';
  assert (public.invox_player_redeem_code(player_two, 'NOT_FOUND')->>'status') = 'code_unavailable', 'Unknown code shares public failure';

  result := public.invox_player_redeem_code(player_one, 'SALE_LIMIT');
  assert result = '{"status":"active","coins":125,"level":1,"wishlist":["store_test_item"],"reward":{"coins":125,"itemId":"store_test_item"}}'::jsonb, 'Redeem updates wallet and reward atomically';
  assert (public.invox_player_cosmetics_snapshot(player_one)->'ownedItemIds') ? 'store_test_item', 'Granted item in existing inventory';
  assert (public.invox_player_cosmetics_snapshot(player_one)->>'inventoryRevision')::int = 1, 'Inventory revision changed';
  assert (public.invox_player_redeem_code(player_one, 'SALE_LIMIT')->>'status') = 'already_redeemed', 'Duplicate cannot award again';
  assert (public.invox_player_redeem_code(player_two, 'SALE_LIMIT')->>'status') = 'code_unavailable', 'Quota blocks the next account';
  assert (public.invox_player_store_state(player_two)->>'coins')::int = 0, 'Quota failure had no partial award';
  result := public.invox_admin_reward_code_redemptions(admin, capped_code, null, 5);
  assert result->'redemptions'->0->>'displayName' = 'Conta Um', 'Audit shows Epic display name';
  assert result->'redemptions'->0->>'itemId' = 'store_test_item', 'Audit stores actual granted item';

  perform public.invox_admin_reward_code_save(admin, null, 'EXPIRED', 30, null, true, pg_catalog.now() - interval '1 second', null);
  perform public.invox_admin_reward_code_save(admin, null, 'PAUSED', 30, null, false, null, null);
  assert (public.invox_player_redeem_code(player_two, 'EXPIRED')->>'status') = 'code_unavailable', 'Expiry is enforced';
  assert (public.invox_player_redeem_code(player_two, 'PAUSED')->>'status') = 'code_unavailable', 'Disabled code not redeemable';
  result := public.invox_admin_reward_code_save(admin, null, 'FOREVER', 2, null, true, null, null);
  ongoing_code := (result->'code'->>'id')::uuid;
  assert (public.invox_player_redeem_code(player_one, 'FOREVER')->>'coins')::int = 127, 'Permanent code can be redeemed';
  assert (public.invox_player_redeem_code(player_two, 'FOREVER')->>'coins')::int = 2, 'Unlimited code serves another account';
  assert (public.invox_admin_reward_code_save(admin, ongoing_code, 'FOREVER', 5, null, true, null, 1)->>'status') = 'limit_below_uses', 'Existing redemptions reserve quota';
  assert (public.invox_admin_reward_code_save(admin, ongoing_code, 'FOREVER', 5, null, false, null, 2)->'code'->>'uses')::int = 2, 'Code edits keep its used count';
  result := public.invox_admin_reward_code_redemptions(admin, ongoing_code, null, 1);
  next_cursor := (result->>'nextCursor')::uuid;
  assert next_cursor is not null and pg_catalog.jsonb_array_length(result->'redemptions') = 1, 'History page size bounded';
  assert (public.invox_admin_reward_code_redemptions(admin, ongoing_code, next_cursor, 1)->>'nextCursor') is null, 'History pagination finishes second page';
  result := public.invox_admin_reward_codes_list(admin, null, 2);
  next_cursor := (result->>'nextCursor')::uuid;
  assert next_cursor is not null and pg_catalog.jsonb_array_length(result->'codes') = 2, 'Code listing supports a cursor';
  assert (public.invox_admin_reward_codes_list(admin, next_cursor, 2)->>'nextCursor') is null, 'Codes page completes without skipping';

  perform public.invox_admin_reward_code_save(admin, null, 'ITEM_OWNED', 0, 'store_test_item', true, null, 1);
  assert (public.invox_player_redeem_code(player_one, 'ITEM_OWNED')->>'status') = 'item_already_owned', 'Already owned item does not consume an item-only code';
  assert (public.invox_player_redeem_code(player_two, 'ITEM_OWNED')->'reward'->>'itemId') = 'store_test_item', 'Item-only code still has its one slot';
  perform public.invox_admin_reward_code_save(admin, null, 'STILL_OK', 20, null, true, null, null);
  perform public.invox_admin_player_set_banned(admin, player_two, true, 'Store test');
  assert (public.invox_player_store_state(player_two)->>'status') = 'banned', 'Banned accounts cannot read state';
  assert (public.invox_player_wishlist_set(player_two, 'invox_set_void', true)->>'status') = 'banned', 'Banned accounts cannot mutate wishlist';
  assert (public.invox_player_redeem_code(player_two, 'STILL_OK')->>'status') = 'banned', 'Banned accounts cannot claim rewards';
end;
$$;

rollback;
