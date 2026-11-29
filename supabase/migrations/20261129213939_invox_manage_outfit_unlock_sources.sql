-- Allow explicit outfit source changes without changing any existing item.
begin;

create or replace function public.invox_admin_cosmetic_update(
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
  -- Whole outfits may be explicitly reclassified by an administrator.
  if (v_item.slot <> 'outfits' and (p_source = 'starter') <> (v_item.unlock_source = 'starter'))
    or (p_source = 'starter' and not p_active) then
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
commit;
