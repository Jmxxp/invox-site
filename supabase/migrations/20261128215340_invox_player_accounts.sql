-- Google-linked game accounts. The game reaches this schema through invox-api.
begin;

create table invox_private.player_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 32),
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  banned_at timestamptz,
  ban_reason text check (char_length(ban_reason) between 1 and 240),
  check (banned_at is not null or ban_reason is null)
);

create index player_accounts_display_name_prefix_idx
  on invox_private.player_accounts (pg_catalog.lower(display_name) text_pattern_ops);

create table invox_private.player_account_moderation (
  id bigint generated always as identity primary key,
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  admin_id uuid references auth.users(id) on delete set null,
  banned boolean not null,
  reason text check (char_length(reason) between 1 and 240),
  created_at timestamptz not null default pg_catalog.statement_timestamp()
);

create index player_account_moderation_player_idx
  on invox_private.player_account_moderation (player_id, created_at desc, id desc);
create index player_account_moderation_admin_idx
  on invox_private.player_account_moderation (admin_id);

alter table invox_private.player_accounts enable row level security;
alter table invox_private.player_account_moderation enable row level security;
revoke all on table invox_private.player_accounts, invox_private.player_account_moderation
  from public, anon, authenticated, service_role;
grant select, insert (user_id, display_name), update (banned_at, ban_reason)
  on table invox_private.player_accounts to service_role;
grant insert (player_id, admin_id, banned, reason)
  on table invox_private.player_account_moderation to service_role;

-- A restricted lookup verifies the Auth identity without granting read access
-- to the Auth tables. A caller with a Supabase user UUID may only look up itself.
create function invox_private.google_player_display_name(p_user_id uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    nullif(
      pg_catalog.left(
        pg_catalog.btrim(
          pg_catalog.regexp_replace(
            pg_catalog.regexp_replace(
              pg_catalog.left(coalesce(
                case when pg_catalog.jsonb_typeof(i.identity_data->'full_name') = 'string'
                  then nullif(pg_catalog.btrim(i.identity_data->>'full_name'), '') end,
                case when pg_catalog.jsonb_typeof(i.identity_data->'name') = 'string'
                  then nullif(pg_catalog.btrim(i.identity_data->>'name'), '') end
              ), 160),
              U&'[\200B-\200F\202A-\202E\2060-\2069\FEFF]', '', 'g'
            ),
            '[[:space:][:cntrl:]]+', ' ', 'g'
          )
        ), 32
      ), ''
    ),
    'Jogador ' || pg_catalog.right(p_user_id::text, 8)
  )
  from auth.identities i
  join auth.users u on u.id = i.user_id
  where i.user_id = p_user_id and i.provider = 'google' and u.is_anonymous is not true
    and ((select auth.uid()) is null or (select auth.uid()) = p_user_id)
  limit 1;
$$;

create function public.invox_player_bootstrap(p_user_id uuid) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_display_name text;
  v_account invox_private.player_accounts;
begin
  v_display_name := invox_private.google_player_display_name(p_user_id);
  if v_display_name is null then
    return pg_catalog.jsonb_build_object('status', 'google_required');
  end if;

  select * into v_account from invox_private.player_accounts where user_id = p_user_id;
  if not found then
    insert into invox_private.player_accounts (user_id, display_name)
    values (p_user_id, v_display_name)
    on conflict (user_id) do nothing;
    select * into strict v_account from invox_private.player_accounts where user_id = p_user_id;
  end if;

  if v_account.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;
  return pg_catalog.jsonb_build_object(
    'status', 'active',
    'account', pg_catalog.jsonb_build_object(
      'id', v_account.user_id, 'displayName', v_account.display_name, 'createdAt', v_account.created_at
    )
  );
end;
$$;

create function invox_private.player_account_admin_output(p_account invox_private.player_accounts) returns jsonb
language sql immutable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'id', p_account.user_id, 'displayName', p_account.display_name, 'createdAt', p_account.created_at,
    'bannedAt', p_account.banned_at, 'banReason', p_account.ban_reason
  );
$$;

create function public.invox_admin_players_list(
  p_admin_id uuid, p_query text default '', p_limit integer default 50, p_after uuid default null
) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_limit integer := least(100, greatest(1, coalesce(p_limit, 50)));
  v_query text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_query, '')));
  v_id uuid;
  v_prefix text;
  v_page jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if pg_catalog.char_length(v_query) > 80 then
    raise exception 'Search is too long' using errcode = '22023';
  end if;
  if v_query ~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' then
    v_id := v_query::uuid;
  end if;
  v_prefix := pg_catalog.replace(pg_catalog.replace(pg_catalog.replace(v_query, '!', '!!'), '%', '!%'), '_', '!_') || '%';

  with candidates as (
    select account.user_id, account as account_row
    from invox_private.player_accounts account
    where (p_after is null or account.user_id > p_after)
      and (v_query = '' or (v_id is not null and account.user_id = v_id)
        or (v_id is null and pg_catalog.lower(account.display_name) like v_prefix escape '!'))
    order by account.user_id
    limit v_limit + 1
  ), page as (
    select * from candidates order by user_id limit v_limit
  )
  select pg_catalog.jsonb_build_object(
    'players', coalesce(
      (select pg_catalog.jsonb_agg(invox_private.player_account_admin_output(account_row) order by user_id) from page),
      '[]'::jsonb
    ),
    'nextCursor', case when (select count(*) from candidates) > v_limit then
      (select user_id from page order by user_id desc limit 1) end
  ) into v_page;
  return v_page;
end;
$$;

create function public.invox_admin_player_set_banned(
  p_admin_id uuid, p_user_id uuid, p_banned boolean, p_reason text default ''
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_account invox_private.player_accounts;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_user_id is null or p_banned is null or pg_catalog.char_length(v_reason) > 240 then
    raise exception 'Invalid moderation action' using errcode = '22023';
  end if;
  if p_user_id = p_admin_id then
    raise exception 'Cannot moderate your own account' using errcode = '22023';
  end if;

  select * into v_account from invox_private.player_accounts where user_id = p_user_id for update;
  if not found then
    raise exception 'Player account not found' using errcode = 'P0002';
  end if;
  if p_banned <> (v_account.banned_at is not null) then
    update invox_private.player_accounts
    set banned_at = case when p_banned then pg_catalog.statement_timestamp() end,
        ban_reason = case when p_banned then v_reason end
    where user_id = p_user_id
    returning * into v_account;

    insert into invox_private.player_account_moderation (player_id, admin_id, banned, reason)
    values (p_user_id, p_admin_id, p_banned, v_reason);
  end if;
  return pg_catalog.jsonb_build_object(
    'status', case when p_banned then 'banned' else 'active' end,
    'account', invox_private.player_account_admin_output(v_account)
  );
end;
$$;

revoke all on function invox_private.google_player_display_name(uuid),
  invox_private.player_account_admin_output(invox_private.player_accounts),
  public.invox_player_bootstrap(uuid),
  public.invox_admin_players_list(uuid, text, integer, uuid),
  public.invox_admin_player_set_banned(uuid, uuid, boolean, text)
  from public, anon, authenticated, service_role;
grant execute on function invox_private.google_player_display_name(uuid),
  invox_private.player_account_admin_output(invox_private.player_accounts),
  public.invox_player_bootstrap(uuid),
  public.invox_admin_players_list(uuid, text, integer, uuid),
  public.invox_admin_player_set_banned(uuid, uuid, boolean, text)
  to service_role;

commit;
