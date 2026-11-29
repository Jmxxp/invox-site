-- Presence counts anonymous game installations observed by the public heartbeat.
begin;

create table public.invox_player_presence (
  installation_hash text primary key check (installation_hash ~ '^[a-f0-9]{64}$'),
  first_seen_at timestamptz not null default pg_catalog.statement_timestamp(),
  last_seen_at timestamptz not null default pg_catalog.statement_timestamp(),
  check (last_seen_at >= first_seen_at)
);

create index invox_player_presence_last_seen_idx on public.invox_player_presence (last_seen_at);

alter table public.invox_player_presence enable row level security;
revoke all on table public.invox_player_presence from public, anon, authenticated;
grant select, insert, update on table public.invox_player_presence to service_role;

create function public.invox_player_heartbeat(p_installation_hash text) returns void
language sql volatile security invoker set search_path = '' as $$
  insert into public.invox_player_presence as presence (installation_hash)
  values (p_installation_hash)
  on conflict (installation_hash) do update set last_seen_at = excluded.last_seen_at
  where presence.last_seen_at < excluded.last_seen_at - interval '15 seconds';
$$;

create function public.invox_player_counts() returns jsonb
language sql stable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'total', (select count(*) from public.invox_player_presence),
    'online', (
      select count(*) from public.invox_player_presence
      where last_seen_at >= pg_catalog.statement_timestamp() - interval '120 seconds'
    )
  );
$$;

revoke all on function public.invox_player_heartbeat(text), public.invox_player_counts()
  from public, anon, authenticated;
grant execute on function public.invox_player_heartbeat(text), public.invox_player_counts()
  to service_role;

commit;
