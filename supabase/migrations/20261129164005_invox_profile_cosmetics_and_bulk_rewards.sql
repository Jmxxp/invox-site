-- Profile cosmetics and complete-catalogue reward codes.
begin;

alter table invox_private.cosmetic_catalogue
  drop constraint cosmetic_catalogue_slot_check,
  add constraint cosmetic_catalogue_slot_check check (slot in (
    'shirt', 'outer', 'pants', 'shoes', 'back', 'head', 'face', 'ears', 'weapon_finish',
    'knife_shape', 'outfits', 'profile_icon', 'profile_banner'
  ));

insert into invox_private.cosmetic_catalogue (item_id, slot, native_id, display_name, rarity, unlock_source) values
  ('invox_set_abobora', 'outfits', 'invox_set_abobora', 'Cabeça de Abóbora', 'common', 'starter'),
  ('invox_set_adventurer', 'outfits', 'invox_set_adventurer', 'Aventureiro', 'common', 'starter'),
  ('invox_set_agente_secreto', 'outfits', 'invox_set_agente_secreto', 'Agente Secreto', 'common', 'starter'),
  ('invox_set_alienigena', 'outfits', 'invox_set_alienigena', 'Alienígena', 'common', 'starter'),
  ('invox_set_anao', 'outfits', 'invox_set_anao', 'Anão', 'common', 'starter'),
  ('invox_set_arqueiro', 'outfits', 'invox_set_arqueiro', 'Arqueiro', 'common', 'starter'),
  ('invox_set_astronauta', 'outfits', 'invox_set_astronauta', 'Astronauta', 'common', 'starter'),
  ('invox_set_ballet_dancer', 'outfits', 'invox_set_ballet_dancer', 'Bailarino', 'common', 'starter'),
  ('invox_set_banana', 'outfits', 'invox_set_banana', 'Roupa de Banana', 'common', 'starter'),
  ('invox_set_bruxa', 'outfits', 'invox_set_bruxa', 'Bruxa', 'common', 'starter'),
  ('invox_set_cavaleiro', 'outfits', 'invox_set_cavaleiro', 'Cavaleiro', 'common', 'starter'),
  ('invox_set_chef', 'outfits', 'invox_set_chef', 'Chef', 'common', 'starter'),
  ('invox_set_ciclope', 'outfits', 'invox_set_ciclope', 'Ciclope', 'common', 'starter'),
  ('invox_set_cientista', 'outfits', 'invox_set_cientista', 'Cientista', 'common', 'starter'),
  ('invox_set_congelado', 'outfits', 'invox_set_congelado', 'Congelado', 'common', 'starter'),
  ('invox_set_cowboy', 'outfits', 'invox_set_cowboy', 'Cowboy', 'common', 'starter'),
  ('invox_set_dinosaur', 'outfits', 'invox_set_dinosaur', 'Macacão de Dinossauro', 'common', 'starter'),
  ('invox_set_duck', 'outfits', 'invox_set_duck', 'Roupa de Pato', 'common', 'starter'),
  ('invox_set_elfo', 'outfits', 'invox_set_elfo', 'Elfo', 'common', 'starter'),
  ('invox_set_esqueleto', 'outfits', 'invox_set_esqueleto', 'Esqueleto', 'common', 'starter'),
  ('invox_set_executive', 'outfits', 'invox_set_executive', 'Terno Executivo', 'common', 'starter'),
  ('invox_set_firefighter', 'outfits', 'invox_set_firefighter', 'Bombeiro', 'common', 'starter'),
  ('invox_set_flamejante', 'outfits', 'invox_set_flamejante', 'Flamejante', 'common', 'starter'),
  ('invox_set_footballer', 'outfits', 'invox_set_footballer', 'Jogador de Futebol', 'common', 'starter'),
  ('invox_set_forcas_especiais', 'outfits', 'invox_set_forcas_especiais', 'Forças Especiais', 'common', 'starter'),
  ('invox_set_general', 'outfits', 'invox_set_general', 'General', 'common', 'starter'),
  ('invox_set_goblin', 'outfits', 'invox_set_goblin', 'Goblin', 'common', 'starter'),
  ('invox_set_lenda_do_invox', 'outfits', 'invox_set_lenda_do_invox', 'Lenda do INVOX', 'common', 'starter'),
  ('invox_set_lobisomem', 'outfits', 'invox_set_lobisomem', 'Lobisomem', 'common', 'starter'),
  ('invox_set_lumberjack', 'outfits', 'invox_set_lumberjack', 'Lenhador', 'common', 'starter'),
  ('invox_set_mage', 'outfits', 'invox_set_mage', 'Mago', 'common', 'starter'),
  ('invox_set_magician', 'outfits', 'invox_set_magician', 'Mágico da Cartola', 'common', 'starter'),
  ('invox_set_necromante', 'outfits', 'invox_set_necromante', 'Necromante', 'common', 'starter'),
  ('invox_set_ninja', 'outfits', 'invox_set_ninja', 'Ninja', 'common', 'starter'),
  ('invox_set_piloto', 'outfits', 'invox_set_piloto', 'Piloto', 'common', 'starter'),
  ('invox_set_pirata', 'outfits', 'invox_set_pirata', 'Pirata', 'common', 'starter'),
  ('invox_set_pizza', 'outfits', 'invox_set_pizza', 'Roupa de Pizza', 'common', 'starter'),
  ('invox_set_protecao_radioativa', 'outfits', 'invox_set_protecao_radioativa', 'Proteção Radioativa', 'common', 'starter'),
  ('invox_set_quimico', 'outfits', 'invox_set_quimico', 'Químico', 'common', 'starter'),
  ('invox_set_radioativo', 'outfits', 'invox_set_radioativo', 'Radioativo', 'common', 'starter'),
  ('invox_set_robo', 'outfits', 'invox_set_robo', 'Robô', 'common', 'starter'),
  ('invox_set_robo_de_ouro', 'outfits', 'invox_set_robo_de_ouro', 'Robô de Ouro', 'common', 'starter'),
  ('invox_set_samurai', 'outfits', 'invox_set_samurai', 'Samurai', 'common', 'starter'),
  ('invox_set_santa', 'outfits', 'invox_set_santa', 'Papai Noel', 'common', 'starter'),
  ('invox_set_street_dance', 'outfits', 'invox_set_street_dance', 'Street Dance', 'common', 'starter'),
  ('invox_set_unicorn', 'outfits', 'invox_set_unicorn', 'Unicórnio', 'common', 'starter'),
  ('invox_set_urso', 'outfits', 'invox_set_urso', 'Urso', 'common', 'starter'),
  ('invox_set_viking', 'outfits', 'invox_set_viking', 'Viking', 'common', 'starter'),
  ('invox_set_void', 'outfits', 'invox_set_void', 'Void', 'common', 'starter'),
  ('invox_set_zumbi', 'outfits', 'invox_set_zumbi', 'Zumbi', 'common', 'starter'),
  ('profile_banner_arctic', 'profile_banner', 'profile_banner_arctic', 'Cordilheira Ártica', 'rare', 'achievement'),
  ('profile_banner_aurora', 'profile_banner', 'profile_banner_aurora', 'Aurora Boreal', 'rare', 'store'),
  ('profile_banner_eclipse', 'profile_banner', 'profile_banner_eclipse', 'Órbita do Eclipse', 'epic', 'achievement'),
  ('profile_banner_ember', 'profile_banner', 'profile_banner_ember', 'Horizonte em Brasa', 'rare', 'store'),
  ('profile_banner_golden', 'profile_banner', 'profile_banner_golden', 'Abóbada Dourada', 'legendary', 'event'),
  ('profile_banner_origin', 'profile_banner', 'profile_banner_origin', 'Pórtico INVOX', 'common', 'starter'),
  ('profile_banner_rift', 'profile_banner', 'profile_banner_rift', 'Corte Dimensional', 'epic', 'store'),
  ('profile_banner_sentinel', 'profile_banner', 'profile_banner_sentinel', 'Distrito Sentinela', 'uncommon', 'store'),
  ('profile_icon_arctic', 'profile_icon', 'profile_icon_arctic', 'Cristal Ártico', 'rare', 'achievement'),
  ('profile_icon_aurora', 'profile_icon', 'profile_icon_aurora', 'Aurora', 'rare', 'store'),
  ('profile_icon_eclipse', 'profile_icon', 'profile_icon_eclipse', 'Eclipse', 'epic', 'achievement'),
  ('profile_icon_ember', 'profile_icon', 'profile_icon_ember', 'Brasa', 'rare', 'store'),
  ('profile_icon_golden', 'profile_icon', 'profile_icon_golden', 'Coroa Dourada', 'legendary', 'event'),
  ('profile_icon_origin', 'profile_icon', 'profile_icon_origin', 'Núcleo INVOX', 'common', 'starter'),
  ('profile_icon_rift', 'profile_icon', 'profile_icon_rift', 'Fenda', 'epic', 'store'),
  ('profile_icon_sentinel', 'profile_icon', 'profile_icon_sentinel', 'Sentinela', 'uncommon', 'store')
on conflict (item_id) do nothing;

alter table invox_private.reward_codes
  add column reward_all_items boolean not null default false,
  drop constraint reward_codes_check,
  add constraint reward_codes_has_reward check (reward_coins > 0 or reward_item_id is not null or reward_all_items),
  add constraint reward_codes_single_item_or_all check (not reward_all_items or reward_item_id is null);

alter table invox_private.reward_code_redemptions
  add column reward_all_items boolean not null default false,
  add column items_granted integer not null default 0 check (items_granted >= 0),
  drop constraint reward_code_redemptions_check,
  add constraint reward_redemptions_has_reward check (coins > 0 or reward_item_id is not null or items_granted > 0),
  add constraint reward_redemptions_bulk_consistency check (
    (reward_all_items and reward_item_id is null) or (not reward_all_items and items_granted = 0)
  );

grant insert (reward_all_items), update (reward_all_items) on invox_private.reward_codes to service_role;
grant insert (reward_all_items, items_granted) on invox_private.reward_code_redemptions to service_role;


create or replace function public.invox_player_redeem_code(p_player_id uuid, p_code text) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
  v_code invox_private.reward_codes;
  v_awarded_item text;
  v_wallet integer;
  v_items_granted integer := 0;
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
  if v_code.reward_all_items then
    with eligible as (
      select item_id from invox_private.cosmetic_catalogue
      where active and unlock_source <> 'starter'
      order by item_id for share
    )
    insert into invox_private.player_cosmetic_inventory (player_id, item_id)
      select p_player_id, item_id from eligible on conflict (player_id, item_id) do nothing;
    get diagnostics v_items_granted = row_count;
    if v_items_granted > 0 then
      insert into invox_private.player_cosmetic_revision as revisions (player_id, revision) values (p_player_id, 1)
        on conflict (player_id) do update set revision = revisions.revision + 1;
    elsif v_code.reward_coins = 0 then
      return pg_catalog.jsonb_build_object('status', 'item_already_owned');
    end if;
  elsif v_code.reward_item_id is not null then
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
  insert into invox_private.reward_code_redemptions (code_id, player_id, coins, reward_item_id, reward_all_items, items_granted)
    values (v_code.id, p_player_id, v_code.reward_coins, v_awarded_item, v_code.reward_all_items, v_items_granted);
  update invox_private.reward_codes set uses = uses + 1 where id = v_code.id;
  return public.invox_player_store_state(p_player_id) ||
    pg_catalog.jsonb_build_object('reward', pg_catalog.jsonb_build_object('coins', v_code.reward_coins, 'itemId', v_awarded_item,
      'allItems', v_code.reward_all_items, 'itemsGranted', v_items_granted));
end;
$$;

create or replace function invox_private.reward_code_output(p_record invox_private.reward_codes) returns jsonb
language sql stable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'id', p_record.id, 'code', p_record.code, 'coins', p_record.reward_coins, 'itemId', p_record.reward_item_id,
    'active', p_record.active, 'expiresAt', p_record.expires_at, 'maxUses', p_record.max_uses,
    'uses', p_record.uses, 'createdAt', p_record.created_at, 'allItems', p_record.reward_all_items
  );
$$;

create or replace function public.invox_admin_reward_code_save(
  p_admin_id uuid, p_id uuid, p_code text, p_coins integer, p_item_id text,
  p_active boolean, p_expires_at timestamptz, p_max_uses integer, p_all_items boolean
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_saved invox_private.reward_codes;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_code is null or p_code !~ '^[A-Z0-9][A-Z0-9_-]{3,31}$' or
    p_active is null or p_coins is null or p_coins not between 0 and 1000000 or
    (p_coins = 0 and p_item_id is null and not p_all_items) or
    p_all_items is null or (p_all_items and p_item_id is not null) or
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
    insert into invox_private.reward_codes (code, reward_coins, reward_item_id, active, expires_at, max_uses, created_by, reward_all_items)
      values (p_code, p_coins, p_item_id, p_active, p_expires_at, p_max_uses, p_admin_id, p_all_items)
      on conflict (code) do nothing returning * into v_saved;
    if not found then return pg_catalog.jsonb_build_object('status', 'code_conflict'); end if;
  else
    update invox_private.reward_codes set reward_coins = p_coins, reward_item_id = p_item_id, reward_all_items = p_all_items,
      active = p_active, expires_at = p_expires_at, max_uses = p_max_uses
      where id = p_id returning * into v_saved;
  end if;
  return pg_catalog.jsonb_build_object('status', 'saved', 'code', invox_private.reward_code_output(v_saved));
end;
$$;

create or replace function public.invox_admin_reward_code_save(
  p_admin_id uuid, p_id uuid, p_code text, p_coins integer, p_item_id text,
  p_active boolean, p_expires_at timestamptz, p_max_uses integer
) returns jsonb
language sql volatile security invoker set search_path = '' as $$
  select public.invox_admin_reward_code_save(p_admin_id, p_id, p_code, p_coins, p_item_id,
    p_active, p_expires_at, p_max_uses, false);
$$;

create or replace function public.invox_admin_reward_code_redemptions(p_admin_id uuid, p_code_id uuid, p_cursor uuid, p_limit integer) returns jsonb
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
    select id, player_id, coins, reward_item_id, reward_all_items, items_granted, created_at from invox_private.reward_code_redemptions
    where code_id = p_code_id and (p_cursor is null or (created_at, id) < (v_before, p_cursor))
    order by created_at desc, id desc limit p_limit + 1
  ), page as (
    select * from candidates order by created_at desc, id desc limit p_limit
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id', page.id, 'playerId', page.player_id,
      'displayName', player.display_name, 'coins', page.coins, 'itemId', page.reward_item_id,
      'createdAt', page.created_at, 'allItems', page.reward_all_items, 'itemsGranted', page.items_granted) order by page.created_at desc, page.id desc), '[]'::jsonb),
    case when (select pg_catalog.count(*) from candidates) > p_limit
      then (select id from page order by created_at, id limit 1) end
    into v_page, v_cursor from page
    join invox_private.player_accounts player on player.user_id = page.player_id;
  return pg_catalog.jsonb_build_object('status', 'listed', 'redemptions', v_page, 'nextCursor', v_cursor);
end;
$$;

revoke all on function public.invox_admin_reward_code_save(uuid, uuid, text, integer, text, boolean, timestamptz, integer, boolean)
  from public, anon, authenticated;
grant execute on function public.invox_admin_reward_code_save(uuid, uuid, text, integer, text, boolean, timestamptz, integer, boolean)
  to service_role;

commit;
