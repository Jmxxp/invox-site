-- Run on a disposable database with the INVOX migrations applied.
begin;

insert into auth.users (id) values
  ('ce004000-0000-4000-8000-000000000001'),
  ('ce004000-0000-4000-8000-000000000002');
insert into public.invox_admins (user_id, enabled, email, username) values
  ('ce004000-0000-4000-8000-000000000001', true, 'commerce-qa@example.invalid', 'commerce-qa'),
  ('ce004000-0000-4000-8000-000000000002', false, 'commerce-disabled@example.invalid', 'commerce-disabled');
insert into invox_private.cosmetic_catalogue
  (item_id, slot, native_id, display_name, rarity, unlock_source, active)
values
  ('store_qa_a', 'knife_shape', 'store_qa_a', 'Lâmina A', 'common', 'store', true),
  ('store_qa_b', 'profile_banner', 'store_qa_b', 'Bandeira B', 'rare', 'store', true),
  ('store_qa_c', 'profile_icon', 'store_qa_c', 'Símbolo C', 'uncommon', 'store', true),
  ('store_qa_daily', 'weapon_finish', 'store_qa_daily', 'Presente diário', 'rare', 'event', true),
  ('store_qa_starter', 'outfits', 'store_qa_starter', 'Conjunto inicial', 'common', 'starter', true);

do $$
declare
  routine record;
  relation record;
begin
  for routine in select proc.oid, proc.prosecdef from pg_catalog.pg_proc proc
    where proc.proname like 'invox\_%\_commerce\_%' escape '\' loop
    assert not routine.prosecdef, 'Economy routines are invoker functions';
    assert not pg_catalog.has_function_privilege('anon', routine.oid, 'execute'), 'Anonymous execution denied';
    assert not pg_catalog.has_function_privilege('authenticated', routine.oid, 'execute'), 'Direct authenticated execution denied';
    assert pg_catalog.has_function_privilege('service_role', routine.oid, 'execute'), 'Edge role has access';
  end loop;
  for relation in select tab.oid, tab.relrowsecurity from pg_catalog.pg_class tab
    where tab.relnamespace = 'invox_private'::regnamespace
      and tab.relname in ('store_item_prices', 'store_offers', 'store_purchase_receipts', 'store_daily_config', 'store_daily_claims') loop
    assert relation.relrowsecurity, 'RLS for private store data';
    assert not pg_catalog.has_table_privilege('authenticated', relation.oid, 'select'), 'Table reads not exposed';
    assert not pg_catalog.has_table_privilege('anon', relation.oid, 'select'), 'Table reads not exposed to anonymous role';
  end loop;
end;
$$;

set local role service_role;

do $$
declare
  admin constant uuid := 'ce004000-0000-4000-8000-000000000001';
  disabled_admin constant uuid := 'ce004000-0000-4000-8000-000000000002';
  request_a constant uuid := 'ce004000-0000-4000-8000-000000000010';
  request_b constant uuid := 'ce004000-0000-4000-8000-000000000011';
  request_c constant uuid := 'ce004000-0000-4000-8000-000000000012';
  local_day constant date := (pg_catalog.now() at time zone 'America/Sao_Paulo')::date;
  player_a uuid;
  player_b uuid;
  player_c uuid;
  promo uuid;
  bundle uuid;
  scheduled uuid;
  expired uuid;
  result jsonb;
begin
  player_a := (public.invox_epic_player_bootstrap('ce004000000040008000000000000003', 'Conta A')->'account'->>'id')::uuid;
  player_b := (public.invox_epic_player_bootstrap('ce004000000040008000000000000004', 'Conta B')->'account'->>'id')::uuid;
  player_c := (public.invox_epic_player_bootstrap('ce004000000040008000000000000005', 'Conta C')->'account'->>'id')::uuid;
  insert into invox_private.player_store_progress (player_id, coins) values (player_a, 40), (player_c, 2000000000);

  assert public.invox_player_commerce_state(disabled_admin)->>'status' = 'account_not_initialized';
  assert public.invox_player_commerce_daily_claim(disabled_admin)->>'status' = 'account_not_initialized';
  assert public.invox_player_commerce_daily_claim(player_a)->>'status' = 'daily_unavailable';
  result := public.invox_player_commerce_state(player_a);
  assert result->'prices' = '[]'::jsonb and result->'offers' = '[]'::jsonb;
  assert result->'dailyReward'->>'enabled' = 'false' and result->'dailyReward'->>'coins' = '0';
  assert (result->'dailyReward'->>'date')::date = local_day, 'Uses the current São Paulo date';
  assert (result->'dailyReward'->>'nextAt')::timestamptz = ((local_day + 1)::timestamp at time zone 'America/Sao_Paulo');

  begin
    perform public.invox_admin_commerce_price_set(disabled_admin, 'store_qa_a', 99, true);
    raise exception 'Disabled admin received write access';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.invox_admin_commerce_state(player_a);
    raise exception 'Regular account received admin access';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.invox_admin_commerce_offer_save(admin, null, 'Duplicado', 'bundle',
      array['store_qa_a', 'store_qa_a'], 1, true, null, null);
    raise exception 'Duplicate contents were allowed';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.invox_admin_commerce_price_set(admin, 'store_qa_a', null, true);
    raise exception 'Published item without a price was allowed';
  exception when invalid_parameter_value then null;
  end;
  assert public.invox_admin_commerce_price_set(admin, 'unknown_cosmetic', 8, true)->>'status' = 'item_unavailable';
  assert public.invox_admin_commerce_price_set(admin, 'store_qa_a', 100, true)->>'status' = 'saved';
  assert public.invox_admin_commerce_price_set(admin, 'store_qa_c', 0, true)->'price'->>'price' = '0';
  assert public.invox_admin_commerce_price_set(admin, 'store_qa_starter', 99, true)->>'status' = 'saved';
  assert public.invox_admin_commerce_daily_set(admin, true, 0, 'store_qa_starter')->>'status' = 'item_unavailable';
  assert public.invox_admin_commerce_offer_save(admin, null, 'Inicial', 'promotion', array['store_qa_starter'], 4,
    true, null, null)->>'status' = 'item_unavailable';

  promo := (public.invox_admin_commerce_offer_save(admin, null, 'Hoje', 'promotion', array['store_qa_a'], 75,
    true, pg_catalog.now() - interval '1 hour', pg_catalog.now() + interval '1 hour')->'offer'->>'id')::uuid;
  bundle := (public.invox_admin_commerce_offer_save(admin, null, 'Pacote', 'bundle',
    array['store_qa_a', 'store_qa_b'], 35, true, null, null)->'offer'->>'id')::uuid;
  scheduled := (public.invox_admin_commerce_offer_save(admin, null, 'Amanhã', 'promotion', array['store_qa_c'], 8,
    true, pg_catalog.now() + interval '1 hour', pg_catalog.now() + interval '2 hours')->'offer'->>'id')::uuid;
  expired := (public.invox_admin_commerce_offer_save(admin, null, 'Antiga', 'promotion', array['store_qa_c'], 8,
    true, pg_catalog.now() - interval '2 hours', pg_catalog.now() - interval '1 hour')->'offer'->>'id')::uuid;
  assert pg_catalog.jsonb_array_length(public.invox_admin_commerce_state(admin)->'offers') = 4;
  result := public.invox_player_commerce_state(player_a);
  assert pg_catalog.jsonb_array_length(result->'prices') = 2, 'Starter settings cannot make a free item purchasable';
  assert pg_catalog.jsonb_array_length(result->'offers') = 2, 'Only bundles and promotions in their publication window';
  assert public.invox_player_commerce_purchase(player_a, scheduled::text, 'offer', 8, request_a)->>'status' = 'item_unavailable';
  assert public.invox_player_commerce_purchase(player_a, expired::text, 'offer', 8, request_a)->>'status' = 'item_unavailable';
  assert public.invox_player_commerce_purchase(player_b, promo::text, 'offer', 75, request_c)->>'status' = 'insufficient_coins';
  result := public.invox_player_commerce_purchase(player_a, 'store_qa_a', 'item', 95, request_a);
  assert result->>'status' = 'price_changed' and result->>'price' = '100';

  assert public.invox_admin_commerce_daily_set(admin, true, 100, 'store_qa_daily')->>'status' = 'saved';
  assert public.invox_player_commerce_daily_claim(player_c)->>'status' = 'wallet_full';
  result := public.invox_player_commerce_daily_claim(player_a);
  assert result->>'status' = 'claimed' and result->>'coins' = '140' and result->>'newlyClaimed' = 'true'
    and result->'reward' = '{"coins":100,"itemId":"store_qa_daily"}'::jsonb;
  assert public.invox_player_commerce_daily_claim(player_a)->>'newlyClaimed' = 'false';
  assert public.invox_player_commerce_state(player_a)->'dailyReward'->>'claimed' = 'true';
  assert public.invox_player_cosmetics_snapshot(player_a)->'ownedItemIds' ? 'store_qa_daily';
  assert public.invox_player_cosmetics_snapshot(player_a)->>'inventoryRevision' = '1';

  result := public.invox_player_commerce_purchase(player_a, 'store_qa_a', 'item', 100, request_a);
  assert result->>'status' = 'purchased' and result->>'coins' = '40'
    and result->'itemIds' = '["store_qa_a"]'::jsonb, 'Item and wallet charged in the same transaction';
  assert public.invox_admin_commerce_price_set(admin, 'store_qa_a', null, false)->>'status' = 'saved';
  result := public.invox_player_commerce_state(player_b);
  assert result->'hiddenItemIds' ? 'store_qa_a';
  assert result->'offers' = '[]'::jsonb, 'Offers with hidden content stay unpublished';
  assert public.invox_player_commerce_purchase(player_b, 'store_qa_a', 'item', 100, request_a)->>'status' = 'item_unavailable';
  assert public.invox_player_commerce_purchase(player_a, 'store_qa_a', 'item', 100, request_a)->>'coins' = '40', 'Receipt still works after delisting';
  assert public.invox_player_commerce_purchase(player_a, bundle::text, 'offer', 35, request_a)->>'status' = 'request_conflict';
  assert public.invox_admin_commerce_price_set(admin, 'store_qa_a', 100, true)->>'status' = 'saved';

  result := public.invox_player_commerce_purchase(player_a, bundle::text, 'offer', 35, request_b);
  assert result->>'status' = 'purchased' and result->>'coins' = '5'
    and result->'itemIds' = '["store_qa_b"]'::jsonb, 'Partly owned bundle grants the missing item only';
  assert public.invox_player_commerce_purchase(player_a, bundle::text, 'offer', 35, request_c)->>'status' = 'already_owned';
  assert public.invox_player_commerce_purchase(player_a, 'store_qa_a', 'item', 100, request_a)->>'coins' = '5', 'Retries return current balance';
  assert public.invox_player_cosmetics_snapshot(player_a)->>'inventoryRevision' = '3';
  assert public.invox_player_commerce_purchase(player_b, 'store_qa_c', 'item', 0, request_c)->>'coins' = '0', 'Free products require no wallet row';
  assert public.invox_player_commerce_purchase(player_b, 'store_qa_c', 'item', 0, request_c)->>'status' = 'purchased', 'Free retry uses receipt';
  assert (select count(*) from invox_private.store_purchase_receipts where player_id = player_a) = 2;
  assert (select count(*) from invox_private.store_daily_claims where player_id = player_a) = 1;
  assert not exists (select 1 from invox_private.store_daily_claims where player_id = player_c), 'Overflow creates no partial daily receipt';

  perform public.invox_admin_commerce_daily_set(admin, false, 999, 'store_qa_daily');
  assert public.invox_player_commerce_daily_claim(player_a)->'reward'->>'coins' = '100', 'Editing daily config never rewrites a receipt';
  assert public.invox_player_commerce_daily_claim(player_b)->>'status' = 'daily_unavailable';
  perform public.invox_admin_commerce_daily_set(admin, true, 0, 'store_qa_daily');
  result := public.invox_player_commerce_daily_claim(player_b);
  assert result->>'coins' = '0' and result->'reward'->>'itemId' = 'store_qa_daily', 'Item-only rewards can be configured';
  perform public.invox_admin_player_set_banned(admin, player_b, true, 'Commerce test');
  assert public.invox_player_commerce_purchase(player_b, 'store_qa_c', 'item', 0, request_c)->>'status' = 'banned';
  assert public.invox_player_commerce_daily_claim(player_b)->>'status' = 'banned';
  assert public.invox_player_commerce_state(player_b)->>'status' = 'banned';
  assert public.invox_player_store_state(player_a)->>'coins' = '5', 'Legacy wallet reads reflect purchases';

  begin
    perform public.invox_admin_cosmetic_update(admin, 'profile_icon_origin', 'common', 'store', true, request_a);
    raise exception 'The default profile icon could be reclassified';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.invox_admin_cosmetic_update(admin, 'store_qa_starter', 'common', 'starter', false, request_a);
    raise exception 'An inactive starter outfit was allowed';
  exception when object_not_in_prerequisite_state then null;
  end;
  result := public.invox_admin_cosmetic_update(admin, 'store_qa_starter', 'rare', 'store', true, request_a);
  assert result->'item'->>'source' = 'store' and result->>'changed' = 'true', 'Outfit reclassified by an explicit admin change';
  assert public.invox_admin_cosmetic_update(admin, 'store_qa_starter', 'rare', 'store', true, request_a)->>'replayed' = 'true';
  assert public.invox_admin_commerce_price_set(admin, 'store_qa_starter', 5, true)->>'status' = 'saved';
  result := public.invox_player_commerce_purchase(player_a, 'store_qa_starter', 'item', 5, request_c);
  assert result->>'status' = 'purchased' and result->>'coins' = '0'
    and result->'itemIds' = '["store_qa_starter"]'::jsonb, 'Reclassified outfit is now purchasable';
  assert public.invox_admin_commerce_daily_set(admin, true, 0, 'store_qa_starter')->>'status' = 'saved';
  assert public.invox_player_commerce_daily_claim(player_c)->'reward'->>'itemId' = 'store_qa_starter', 'Reclassified outfit is rewardable';
  result := public.invox_admin_cosmetic_update(admin, 'store_qa_starter', 'common', 'starter', true, request_b);
  assert result->'item'->>'source' = 'starter', 'An outfit may be included again without changing purchases';
  assert public.invox_player_cosmetics_snapshot(player_a)->'ownedItemIds' ? 'store_qa_starter';
end;
$$;

rollback;
