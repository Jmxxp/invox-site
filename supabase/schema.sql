-- INVOX: snapshot SQL do backend. Aplicar somente após inspecionar o projeto alvo.
-- Não contém dados de exemplo, credenciais ou uma conta administrativa padrão.
begin;

create table public.invox_admins (
  email text primary key,
  username text not null unique,
  user_id uuid unique references auth.users(id),
  enabled boolean not null default true,
  created_at timestamptz not null default now(),
  constraint invox_admin_email_normalized check (
    email = lower(btrim(email)) and char_length(email) between 3 and 254
    and position('@' in email) > 1
  ),
  constraint invox_admin_username_normalized check (
    username = lower(btrim(username)) and username ~ '^[a-z0-9][a-z0-9_.-]{1,31}$'
  )
);

create table public.invox_site_settings (
  id boolean primary key default true check (id),
  visibility text not null default 'public' check (visibility in ('public', 'private')),
  download_password_hash text,
  version text not null default '1.1.0' check (char_length(version) between 1 and 64),
  release_notes text not null default '' check (char_length(release_notes) <= 5000),
  updated_at timestamptz not null default now(),
  constraint invox_private_requires_password check (
    visibility <> 'private' or coalesce(char_length(download_password_hash), 0) >= 32
  )
);

create table public.invox_feedbacks (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 2 and 80),
  contact text check (char_length(btrim(contact)) between 3 and 200),
  message text not null check (char_length(btrim(message)) between 10 and 2000),
  kind text not null default 'feedback' check (kind in ('feedback', 'suggestion')),
  source text not null default 'site' check (source in ('site', 'game')),
  status text not null default 'new' check (status in ('new', 'answered')),
  note text not null default '' check (char_length(note) <= 5000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index invox_feedbacks_recent_idx on public.invox_feedbacks (created_at desc, id desc);
create index invox_feedbacks_status_recent_idx on public.invox_feedbacks (status, created_at desc, id desc);

create table public.invox_announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(btrim(title)) between 1 and 100),
  message text not null check (char_length(btrim(message)) between 1 and 2000),
  active boolean not null default true,
  published_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid not null references auth.users(id)
);
create index invox_announcements_active_recent_idx on public.invox_announcements (active, published_at desc, id desc);
alter table public.invox_announcements enable row level security;
revoke all on table public.invox_announcements from public, anon, authenticated;
grant all on table public.invox_announcements to service_role;

create table public.invox_installers (
  platform text primary key check (platform in ('windows', 'macos', 'android')),
  path text not null unique check (char_length(path) between 1 and 512 and path !~ '(^|/)\.\.(/|$)' and path !~ '^[\\/]'),
  file_name text not null check (char_length(file_name) between 1 and 180 and file_name !~ '[\\/[:cntrl:]]'),
  size bigint not null check (size between 1 and 52428800),
  version text not null check (char_length(version) between 1 and 64),
  updated_at timestamptz not null default now(),
  constraint invox_installer_extension check (
    (platform = 'windows' and file_name ~* '\.(exe|msi|zip)$') or
    (platform = 'macos' and file_name ~* '\.(dmg|pkg|zip)$') or
    (platform = 'android' and file_name ~* '\.apk$')
  )
);

create table public.invox_uploads (
  path text primary key check (char_length(path) between 1 and 512 and path !~ '(^|/)\.\.(/|$)' and path !~ '^[\\/]'),
  platform text not null check (platform in ('windows', 'macos', 'android')),
  file_name text not null check (char_length(file_name) between 1 and 180 and file_name !~ '[\\/[:cntrl:]]'),
  size bigint not null check (size between 1 and 52428800),
  version text not null check (char_length(version) between 1 and 64),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  published boolean not null default false,
  constraint invox_upload_extension check (
    (platform = 'windows' and file_name ~* '\.(exe|msi|zip)$') or
    (platform = 'macos' and file_name ~* '\.(dmg|pkg|zip)$') or
    (platform = 'android' and file_name ~* '\.apk$')
  )
);
create index invox_uploads_created_by_idx on public.invox_uploads (created_by);
create index invox_uploads_created_at_idx on public.invox_uploads (created_at);

create table public.invox_rate_limits (
  category text not null check (category ~ '^[a-z][a-z0-9_-]{0,63}$'),
  key_hash text not null check (key_hash ~ '^[a-f0-9]{64}$'),
  window_start timestamptz not null,
  attempts integer not null check (attempts > 0),
  primary key (category, key_hash, window_start)
);
create index invox_rate_limits_expiry_idx on public.invox_rate_limits (window_start);

alter table public.invox_admins enable row level security;
alter table public.invox_site_settings enable row level security;
alter table public.invox_feedbacks enable row level security;
alter table public.invox_installers enable row level security;
alter table public.invox_uploads enable row level security;
alter table public.invox_rate_limits enable row level security;

revoke all on table public.invox_admins, public.invox_site_settings,
  public.invox_feedbacks, public.invox_installers, public.invox_uploads,
  public.invox_rate_limits from public, anon, authenticated;
grant all on table public.invox_admins, public.invox_site_settings,
  public.invox_feedbacks, public.invox_installers, public.invox_uploads,
  public.invox_rate_limits to service_role;

insert into public.invox_site_settings (id, visibility, version)
values (true, 'public', '1.1.0');

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('invox-installers', 'invox-installers', false, 52428800, array['application/octet-stream']);

-- Uma política ampla legada não pode abrir os instaladores deste bucket.
create policy invox_installers_object_guard on storage.objects
  as restrictive for all to anon, authenticated
  using (bucket_id <> 'invox-installers')
  with check (bucket_id <> 'invox-installers');
create policy invox_installers_bucket_guard on storage.buckets
  as restrictive for all to anon, authenticated
  using (id <> 'invox-installers')
  with check (id <> 'invox-installers');

create function public.invox_take_rate_limit(
  p_key_hash text,
  p_category text,
  p_window_seconds integer,
  p_limit integer
) returns boolean
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_window timestamptz;
  v_attempts integer;
begin
  if p_key_hash is null or p_key_hash !~ '^[a-f0-9]{64}$'
    or p_category is null or p_category !~ '^[a-z][a-z0-9_-]{0,63}$'
    or p_window_seconds is null or p_window_seconds not between 1 and 86400
    or p_limit is null or p_limit not between 1 and 10000 then
    raise exception 'Invalid rate-limit parameters' using errcode = '22023';
  end if;
  v_window := pg_catalog.to_timestamp(
    pg_catalog.floor(extract(epoch from v_now) / p_window_seconds) * p_window_seconds
  );
  insert into public.invox_rate_limits (category, key_hash, window_start, attempts)
  values (p_category, p_key_hash, v_window, 1)
  on conflict (category, key_hash, window_start) do update
    set attempts = least(public.invox_rate_limits.attempts, 10000) + 1
  returning attempts into v_attempts;

  -- Limpeza limitada; os contadores guardam hashes, sem IP em texto.
  delete from public.invox_rate_limits
  where (category, key_hash, window_start) in (
    select category, key_hash, window_start
    from public.invox_rate_limits
    where window_start < v_now - interval '1 day'
    order by window_start
    limit 1000
  );
  return v_attempts <= p_limit;
end;
$$;
revoke all on function public.invox_take_rate_limit(text, text, integer, integer)
  from public, anon, authenticated;
grant execute on function public.invox_take_rate_limit(text, text, integer, integer) to service_role;

create function public.invox_publish_release(
  p_version text,
  p_release_notes text,
  p_files jsonb,
  p_admin_id uuid
) returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_file jsonb;
  v_upload public.invox_uploads%rowtype;
  v_platforms text[] := array[]::text[];
  v_platform text;
  v_size bigint;
begin
  if p_admin_id is null or not exists (
    select 1 from public.invox_admins where user_id = p_admin_id and enabled
  ) then
    raise exception 'Administrator not authorized' using errcode = '42501';
  end if;
  if p_files is null or jsonb_typeof(p_files) <> 'array' then
    raise exception 'Installer manifest must be an array' using errcode = '22023';
  end if;
  if p_version is null or char_length(p_version) not between 1 and 64
    or p_version !~ '^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)*$'
    or p_release_notes is null or char_length(p_release_notes) > 5000
    or jsonb_array_length(p_files) > 3 then
    raise exception 'Invalid release parameters' using errcode = '22023';
  end if;
  -- Serializa publicações e garante a configuração única antes de alterar arquivos.
  perform id from public.invox_site_settings where id = true for update;
  if not found then
    raise exception 'Site settings not initialized' using errcode = 'P0002';
  end if;

  for v_file in select value from jsonb_array_elements(p_files) loop
    if jsonb_typeof(v_file) is distinct from 'object'
      or jsonb_typeof(v_file -> 'platform') is distinct from 'string'
      or jsonb_typeof(v_file -> 'path') is distinct from 'string'
      or jsonb_typeof(v_file -> 'fileName') is distinct from 'string'
      or jsonb_typeof(v_file -> 'size') is distinct from 'number'
      or (v_file ->> 'size') !~ '^[1-9][0-9]{0,7}$' then
      raise exception 'Invalid installer manifest' using errcode = '22023';
    end if;
    v_platform := v_file ->> 'platform';
    v_size := (v_file ->> 'size')::bigint;
    if v_platform not in ('windows', 'macos', 'android')
      or v_platform = any(v_platforms) or v_size > 52428800 then
      raise exception 'Invalid or duplicated platform' using errcode = '22023';
    end if;
    v_platforms := array_append(v_platforms, v_platform);

    select * into v_upload from public.invox_uploads
    where path = v_file ->> 'path'
    for update;
    if not found
      or v_upload.created_by is distinct from p_admin_id
      or v_upload.platform is distinct from v_platform
      or v_upload.file_name is distinct from (v_file ->> 'fileName')
      or v_upload.size is distinct from v_size
      or v_upload.version is distinct from p_version then
      raise exception 'Installer does not match its authorized upload' using errcode = '22023';
    end if;

    insert into public.invox_installers (platform, path, file_name, size, version, updated_at)
    values (v_platform, v_upload.path, v_upload.file_name, v_upload.size, p_version, now())
    on conflict (platform) do update set
      path = excluded.path, file_name = excluded.file_name, size = excluded.size,
      version = excluded.version, updated_at = excluded.updated_at;
    update public.invox_uploads set published = true where path = v_upload.path;
  end loop;

  update public.invox_site_settings
  set version = p_version, release_notes = p_release_notes, updated_at = now()
  where id = true;
end;
$$;
revoke all on function public.invox_publish_release(text, text, jsonb, uuid)
  from public, anon, authenticated;
grant execute on function public.invox_publish_release(text, text, jsonb, uuid) to service_role;

commit;

-- Aggregate analytics feature.
begin;
-- Aggregate counters only: no cookies, visitor identifiers, IP addresses or URLs.
alter table public.invox_site_settings
  add column analytics_started_at timestamptz not null default now();

create table public.invox_analytics_hourly (
  bucket timestamptz primary key,
  page_views bigint not null default 0 check (page_views >= 0),
  downloads_windows bigint not null default 0 check (downloads_windows >= 0),
  downloads_macos bigint not null default 0 check (downloads_macos >= 0),
  downloads_android bigint not null default 0 check (downloads_android >= 0)
);
create table public.invox_analytics_dedup (
  event_id uuid primary key,
  created_at timestamptz not null default now()
);
create index invox_analytics_dedup_expiry_idx on public.invox_analytics_dedup(created_at);
alter table public.invox_analytics_hourly enable row level security;
alter table public.invox_analytics_dedup enable row level security;
revoke all on public.invox_analytics_hourly, public.invox_analytics_dedup from public, anon, authenticated;
grant all on public.invox_analytics_hourly, public.invox_analytics_dedup to service_role;

create function public.invox_record_analytics(
  p_kind text,
  p_event_id uuid default null,
  p_platform text default null
) returns boolean
language plpgsql security invoker set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_bucket timestamptz;
  v_inserted integer;
begin
  if p_kind is null or p_kind not in ('page_view','download') then
    raise exception 'Invalid analytics kind' using errcode = '22023';
  end if;
  if p_kind = 'page_view' then
    if p_event_id is null or p_platform is not null then
      raise exception 'Invalid page event' using errcode = '22023';
    end if;
    insert into public.invox_analytics_dedup(event_id,created_at)
    values (p_event_id,v_now) on conflict (event_id) do nothing;
    get diagnostics v_inserted = row_count;
    if v_inserted = 0 then return false; end if;
  elsif p_event_id is not null or p_platform is null or p_platform not in ('windows','macos','android') then
    raise exception 'Invalid download event' using errcode = '22023';
  end if;
  v_bucket := pg_catalog.date_trunc('hour',v_now at time zone 'UTC') at time zone 'UTC';
  insert into public.invox_analytics_hourly(bucket,page_views,downloads_windows,downloads_macos,downloads_android)
  values (v_bucket,(p_kind='page_view')::integer,(p_kind='download' and p_platform='windows')::integer,
    (p_kind='download' and p_platform='macos')::integer,(p_kind='download' and p_platform='android')::integer)
  on conflict (bucket) do update set
    page_views = public.invox_analytics_hourly.page_views + excluded.page_views,
    downloads_windows = public.invox_analytics_hourly.downloads_windows + excluded.downloads_windows,
    downloads_macos = public.invox_analytics_hourly.downloads_macos + excluded.downloads_macos,
    downloads_android = public.invox_analytics_hourly.downloads_android + excluded.downloads_android;
  delete from public.invox_analytics_dedup where event_id in (
    select event_id from public.invox_analytics_dedup where created_at < v_now - interval '1 day'
    order by created_at limit 1000
  );
  return true;
end;
$$;
revoke all on function public.invox_record_analytics(text,uuid,text) from public,anon,authenticated;
grant execute on function public.invox_record_analytics(text,uuid,text) to service_role;

create function public.invox_analytics_report(p_period text) returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.statement_timestamp();
  v_local timestamp := v_now at time zone 'America/Sao_Paulo';
  v_start timestamp;
  v_last timestamp;
  v_step interval;
  v_start_utc timestamptz;
  v_started_at timestamptz;
  v_series jsonb;
  v_totals jsonb;
  v_platforms jsonb;
  v_all_time jsonb;
begin
  case p_period
    when 'day' then
      v_start := pg_catalog.date_trunc('day',v_local);
      v_last := pg_catalog.date_trunc('hour',v_local); v_step := interval '1 hour';
    when 'week' then
      v_start := pg_catalog.date_trunc('day',v_local) - interval '6 days';
      v_last := pg_catalog.date_trunc('day',v_local); v_step := interval '1 day';
    when 'month' then
      v_start := pg_catalog.date_trunc('day',v_local) - interval '29 days';
      v_last := pg_catalog.date_trunc('day',v_local); v_step := interval '1 day';
    when 'year' then
      v_start := pg_catalog.date_trunc('month',v_local) - interval '11 months';
      v_last := pg_catalog.date_trunc('month',v_local); v_step := interval '1 month';
    else raise exception 'Invalid analytics period' using errcode = '22023';
  end case;
  v_start_utc := v_start at time zone 'America/Sao_Paulo';
  select analytics_started_at into strict v_started_at from public.invox_site_settings where id=true;

  with buckets as (
    select s as local_start, s at time zone 'America/Sao_Paulo' as utc_start,
      (s+v_step) at time zone 'America/Sao_Paulo' as utc_end
    from pg_catalog.generate_series(v_start,v_last,v_step) s
  ), counts as (
    select b.local_start,b.utc_start,coalesce(sum(a.page_views),0) as views,
      coalesce(sum(a.downloads_windows+a.downloads_macos+a.downloads_android),0) as downloads
    from buckets b left join public.invox_analytics_hourly a
      on a.bucket>=b.utc_start and a.bucket<b.utc_end and a.bucket<=v_now
    group by b.local_start,b.utc_start
  ) select coalesce(jsonb_agg(jsonb_build_object(
      'key',utc_start,
      'label',case when p_period='day' then pg_catalog.to_char(local_start,'HH24')||'h'
        when p_period='year' then (array['jan','fev','mar','abr','mai','jun','jul','ago','set','out','nov','dez'])[extract(month from local_start)::integer]||'/'||pg_catalog.to_char(local_start,'YY')
        else pg_catalog.to_char(local_start,'DD/MM') end,
      'views',views,'downloads',downloads
    ) order by utc_start),'[]'::jsonb) into v_series from counts;

  select jsonb_build_object('views',coalesce(sum(page_views),0),
    'downloads',coalesce(sum(downloads_windows+downloads_macos+downloads_android),0)),
    jsonb_build_array(
      jsonb_build_object('platform','windows','downloads',coalesce(sum(downloads_windows),0)),
      jsonb_build_object('platform','macos','downloads',coalesce(sum(downloads_macos),0)),
      jsonb_build_object('platform','android','downloads',coalesce(sum(downloads_android),0)))
    into v_totals,v_platforms from public.invox_analytics_hourly
    where bucket>=v_start_utc and bucket<=v_now;

  select jsonb_build_object('views',coalesce(sum(page_views),0),
    'downloads',coalesce(sum(downloads_windows+downloads_macos+downloads_android),0))
    into v_all_time from public.invox_analytics_hourly where bucket<=v_now;
  return jsonb_build_object('period',p_period,'timezone','America/Sao_Paulo','startedAt',v_started_at,
    'range',jsonb_build_object('start',v_start_utc,'end',v_now),'series',v_series,
    'totals',v_totals,'platforms',v_platforms,'allTime',v_all_time);
end;
$$;
revoke all on function public.invox_analytics_report(text) from public,anon,authenticated;
grant execute on function public.invox_analytics_report(text) to service_role;

commit;

-- Persistent visitor download grants.
begin;
-- Visitor grants contain no plaintext token or password.
create table public.invox_download_sessions (
  token_hash text primary key check (token_hash ~ '^[a-f0-9]{64}$'),
  password_fingerprint text not null check (password_fingerprint ~ '^[a-f0-9]{64}$'),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now()+interval '30 days'),
  check (expires_at > created_at)
);
create index invox_download_sessions_expiry_idx on public.invox_download_sessions(expires_at);
alter table public.invox_download_sessions enable row level security;
revoke all on public.invox_download_sessions from public,anon,authenticated;
grant all on public.invox_download_sessions to service_role;

create function public.invox_create_download_session(p_token_hash text,p_password_fingerprint text)
returns timestamptz
language plpgsql security invoker set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_expires timestamptz := v_now + interval '30 days';
begin
  if p_token_hash is null or p_token_hash !~ '^[a-f0-9]{64}$'
    or p_password_fingerprint is null or p_password_fingerprint !~ '^[a-f0-9]{64}$' then
    raise exception 'Invalid session hashes' using errcode = '22023';
  end if;
  insert into public.invox_download_sessions(token_hash,password_fingerprint,created_at,expires_at)
  values(p_token_hash,p_password_fingerprint,v_now,v_expires);
  delete from public.invox_download_sessions where token_hash in (
    select token_hash from public.invox_download_sessions where expires_at <= v_now
    order by expires_at limit 1000
  );
  return v_expires;
end;
$$;
revoke all on function public.invox_create_download_session(text,text) from public,anon,authenticated;
grant execute on function public.invox_create_download_session(text,text) to service_role;

commit;

-- Each counting session has its own aggregates. Reset never deletes history.
begin;

alter table public.invox_site_settings
  add column analytics_generation bigint not null default 1
  check (analytics_generation between 1 and 9007199254740991);

create table public.invox_analytics_runs (
  generation bigint primary key check (generation between 1 and 9007199254740991),
  started_at timestamptz not null,
  ended_at timestamptz check (ended_at >= started_at),
  created_by uuid references auth.users(id) on delete set null
);
create unique index invox_analytics_one_active_run_idx
  on public.invox_analytics_runs ((ended_at is null)) where ended_at is null;
insert into public.invox_analytics_runs(generation,started_at)
  select analytics_generation,analytics_started_at from public.invox_site_settings where id=true;
alter table public.invox_analytics_runs enable row level security;
revoke all on public.invox_analytics_runs from public,anon,authenticated;
grant select,insert,update on public.invox_analytics_runs to service_role;
alter table public.invox_site_settings
  add constraint invox_settings_analytics_generation_fkey foreign key (analytics_generation)
  references public.invox_analytics_runs(generation);

alter table public.invox_analytics_hourly
  add column generation bigint not null default 1 references public.invox_analytics_runs(generation),
  drop constraint invox_analytics_hourly_pkey,
  add primary key (generation,bucket);
alter table public.invox_analytics_hourly alter column generation drop default;

create or replace function public.invox_record_analytics(
  p_kind text,
  p_event_id uuid default null,
  p_platform text default null
) returns boolean
language plpgsql security invoker set search_path = ''
as $$
declare
  v_now timestamptz;
  v_bucket timestamptz;
  v_generation bigint;
  v_inserted integer;
begin
  if p_kind is null or p_kind not in ('page_view','download') then
    raise exception 'Invalid analytics kind' using errcode = '22023';
  end if;
  if (p_kind='page_view' and (p_event_id is null or p_platform is not null))
    or (p_kind='download' and (p_event_id is not null or p_platform is null
      or p_platform not in ('windows','macos','android'))) then
    raise exception 'Invalid analytics event' using errcode = '22023';
  end if;
  -- Reset takes FOR UPDATE on this same row. Capture time only after the lock.
  select analytics_generation into strict v_generation
    from public.invox_site_settings where id=true for share;
  v_now := pg_catalog.clock_timestamp();
  if p_kind='page_view' then
    -- Global deduplication prevents an old retried event counting after reset.
    insert into public.invox_analytics_dedup(event_id,created_at)
      values(p_event_id,v_now) on conflict(event_id) do nothing;
    get diagnostics v_inserted = row_count;
    if v_inserted=0 then return false; end if;
  end if;
  v_bucket := pg_catalog.date_trunc('hour',v_now at time zone 'UTC') at time zone 'UTC';
  insert into public.invox_analytics_hourly(generation,bucket,page_views,downloads_windows,downloads_macos,downloads_android)
    values(v_generation,v_bucket,(p_kind='page_view')::integer,
      (p_kind='download' and p_platform='windows')::integer,
      (p_kind='download' and p_platform='macos')::integer,
      (p_kind='download' and p_platform='android')::integer)
    on conflict(generation,bucket) do update set
      page_views=public.invox_analytics_hourly.page_views+excluded.page_views,
      downloads_windows=public.invox_analytics_hourly.downloads_windows+excluded.downloads_windows,
      downloads_macos=public.invox_analytics_hourly.downloads_macos+excluded.downloads_macos,
      downloads_android=public.invox_analytics_hourly.downloads_android+excluded.downloads_android;
  delete from public.invox_analytics_dedup where event_id in (
    select event_id from public.invox_analytics_dedup where created_at<v_now-interval '1 day'
      order by created_at limit 1000
  );
  return true;
end;
$$;
revoke all on function public.invox_record_analytics(text,uuid,text) from public,anon,authenticated;
grant execute on function public.invox_record_analytics(text,uuid,text) to service_role;

create function public.invox_reset_analytics(p_admin_id uuid) returns jsonb
language plpgsql security invoker set search_path = ''
as $$
declare
  v_previous bigint;
  v_generation bigint;
  v_started_at timestamptz;
begin
  if p_admin_id is null or not exists (
    select 1 from public.invox_admins where user_id=p_admin_id and enabled
  ) then
    raise exception 'Administrator required' using errcode='42501';
  end if;
  select analytics_generation into strict v_previous
    from public.invox_site_settings where id=true for update;
  if v_previous>=9007199254740991 then
    raise exception 'Analytics generation exhausted' using errcode='22003';
  end if;
  v_generation := v_previous+1;
  v_started_at := pg_catalog.clock_timestamp();
  update public.invox_analytics_runs set ended_at=v_started_at where generation=v_previous;
  insert into public.invox_analytics_runs(generation,started_at,created_by)
    values(v_generation,v_started_at,p_admin_id);
  update public.invox_site_settings set analytics_generation=v_generation,analytics_started_at=v_started_at
    where id=true;
  return jsonb_build_object('startedAt',v_started_at,'generation',v_generation);
end;
$$;
revoke all on function public.invox_reset_analytics(uuid) from public,anon,authenticated;
grant execute on function public.invox_reset_analytics(uuid) to service_role;

create or replace function public.invox_analytics_report(p_period text) returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.statement_timestamp();
  v_local timestamp := v_now at time zone 'America/Sao_Paulo';
  v_start timestamp;
  v_last timestamp;
  v_step interval;
  v_start_utc timestamptz;
  v_started_at timestamptz;
  v_generation bigint;
  v_series jsonb;
  v_totals jsonb;
  v_platforms jsonb;
  v_all_time jsonb;
begin
  case p_period
    when 'day' then
      v_start := pg_catalog.date_trunc('day',v_local);
      v_last := pg_catalog.date_trunc('hour',v_local); v_step := interval '1 hour';
    when 'week' then
      v_start := pg_catalog.date_trunc('day',v_local)-interval '6 days';
      v_last := pg_catalog.date_trunc('day',v_local); v_step := interval '1 day';
    when 'month' then
      v_start := pg_catalog.date_trunc('day',v_local)-interval '29 days';
      v_last := pg_catalog.date_trunc('day',v_local); v_step := interval '1 day';
    when 'year' then
      v_start := pg_catalog.date_trunc('month',v_local)-interval '11 months';
      v_last := pg_catalog.date_trunc('month',v_local); v_step := interval '1 month';
    else raise exception 'Invalid analytics period' using errcode='22023';
  end case;
  v_start_utc := v_start at time zone 'America/Sao_Paulo';
  select analytics_started_at,analytics_generation into strict v_started_at,v_generation
    from public.invox_site_settings where id=true;
  with buckets as (
    select s as local_start,s at time zone 'America/Sao_Paulo' as utc_start,
      (s+v_step) at time zone 'America/Sao_Paulo' as utc_end
      from pg_catalog.generate_series(v_start,v_last,v_step) s
  ), counts as (
    select b.local_start,b.utc_start,coalesce(sum(a.page_views),0) as views,
      coalesce(sum(a.downloads_windows+a.downloads_macos+a.downloads_android),0) as downloads
    from buckets b left join public.invox_analytics_hourly a
      on a.generation=v_generation and a.bucket>=b.utc_start and a.bucket<b.utc_end and a.bucket<=v_now
    group by b.local_start,b.utc_start
  ) select coalesce(jsonb_agg(jsonb_build_object(
    'key',utc_start,
    'label',case when p_period='day' then pg_catalog.to_char(local_start,'HH24')||'h'
      when p_period='year' then (array['jan','fev','mar','abr','mai','jun','jul','ago','set','out','nov','dez'])[extract(month from local_start)::integer]||'/'||pg_catalog.to_char(local_start,'YY')
      else pg_catalog.to_char(local_start,'DD/MM') end,
    'views',views,'downloads',downloads
  ) order by utc_start),'[]'::jsonb) into v_series from counts;
  select jsonb_build_object('views',coalesce(sum(page_views),0),
    'downloads',coalesce(sum(downloads_windows+downloads_macos+downloads_android),0)),
    jsonb_build_array(
      jsonb_build_object('platform','windows','downloads',coalesce(sum(downloads_windows),0)),
      jsonb_build_object('platform','macos','downloads',coalesce(sum(downloads_macos),0)),
      jsonb_build_object('platform','android','downloads',coalesce(sum(downloads_android),0)))
    into v_totals,v_platforms from public.invox_analytics_hourly
    where generation=v_generation and bucket>=v_start_utc and bucket<=v_now;
  select jsonb_build_object('views',coalesce(sum(page_views),0),
    'downloads',coalesce(sum(downloads_windows+downloads_macos+downloads_android),0))
    into v_all_time from public.invox_analytics_hourly where generation=v_generation and bucket<=v_now;
  return jsonb_build_object('period',p_period,'timezone','America/Sao_Paulo','startedAt',v_started_at,
    'generation',v_generation,'range',jsonb_build_object('start',v_start_utc,'end',v_now),
    'series',v_series,'totals',v_totals,'platforms',v_platforms,'allTime',v_all_time);
end;
$$;
revoke all on function public.invox_analytics_report(text) from public,anon,authenticated;
grant execute on function public.invox_analytics_report(text) to service_role;

commit;

-- Multipart installer feature.
-- Logical installers are immutable ordered objects, never a larger Storage object.
-- Create the private invox-installer-parts bucket through the Storage API with a
-- 20971520-byte object limit. The existing bucket/global limit stays unchanged.
begin;
alter table public.invox_site_settings add column download_access_generation bigint not null default 1 check(download_access_generation>0);
create function public.invox_bump_download_access() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if new.visibility is distinct from old.visibility or new.download_password_hash is distinct from old.download_password_hash then
    new.download_access_generation:=old.download_access_generation+1;
  end if;
  return new;
end; $$;
create trigger invox_download_access_revision before update of visibility,download_password_hash on public.invox_site_settings
for each row execute function public.invox_bump_download_access();
revoke all on function public.invox_bump_download_access() from public,anon,authenticated;

create table public.invox_multipart_uploads(
  id uuid primary key default gen_random_uuid(),
  platform text not null check(platform in('windows','macos','android')),
  file_name text not null check(char_length(file_name) between 1 and 180 and file_name!~'[\\/[:cntrl:]]'),
  size bigint not null check(size between 1 and 1610612736),
  version text not null check(char_length(version) between 1 and 64),
  sha256 text not null check(sha256~'^[a-f0-9]{64}$'),
  manifest_sha256 text not null check(manifest_sha256~'^[a-f0-9]{64}$'),
  created_by uuid not null references auth.users(id),
  status text not null default 'uploading' check(status in('uploading','ready','published','retired','cancelled','purged')),
  created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
  last_ticket_at timestamptz,cleanup_after timestamptz,
  check((platform='windows' and file_name~*'\.(exe|msi|zip)$') or(platform='macos' and file_name~*'\.(dmg|pkg|zip)$') or(platform='android' and file_name~*'\.apk$'))
);
create unique index invox_multipart_resume_idx on public.invox_multipart_uploads(created_by,platform,version,file_name,size,sha256,manifest_sha256)
where status in('uploading','ready','published');
create index invox_multipart_cleanup_idx on public.invox_multipart_uploads(cleanup_after) where status in('cancelled','retired');
create table public.invox_multipart_parts(
  upload_id uuid not null references public.invox_multipart_uploads(id),
  part_index integer not null check(part_index between 0 and 76),
  path text not null unique check(path~'^uploads/[a-f0-9-]{36}/[0-9]{3}-[a-f0-9]{64}\.part$'),
  size bigint not null check(size between 1 and 20971520),
  sha256 text not null check(sha256~'^[a-f0-9]{64}$'),
  verified_object_id uuid,verified_object_version text,verified_sha256 text,verified_at timestamptz,
  primary key(upload_id,part_index),
  check((verified_at is null and verified_object_id is null and verified_object_version is null and verified_sha256 is null)
    or(verified_at is not null and verified_object_id is not null and verified_object_version is not null and verified_sha256=sha256))
);
create table public.invox_multipart_downloads(
  token_hash text primary key check(token_hash~'^[a-f0-9]{64}$'),
  upload_id uuid not null references public.invox_multipart_uploads(id),
  access_generation bigint not null check(access_generation>0),
  is_preview boolean not null default false,created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),expires_at timestamptz not null,
  counted_at timestamptz,
  check(expires_at>created_at and expires_at<=created_at+interval '8 hours'),
  check(not is_preview or created_by is not null)
);
create index invox_multipart_downloads_upload_idx on public.invox_multipart_downloads(upload_id,expires_at);
create index invox_multipart_downloads_expiry_idx on public.invox_multipart_downloads(expires_at);
alter table public.invox_multipart_uploads enable row level security;
alter table public.invox_multipart_parts enable row level security;
alter table public.invox_multipart_downloads enable row level security;
revoke all on public.invox_multipart_uploads,public.invox_multipart_parts,public.invox_multipart_downloads from public,anon,authenticated;
grant select,insert,update,delete on public.invox_multipart_uploads,public.invox_multipart_parts,public.invox_multipart_downloads to service_role;
create policy invox_parts_object_guard on storage.objects as restrictive for all to anon,authenticated
using(bucket_id<>'invox-installer-parts') with check(bucket_id<>'invox-installer-parts');
create policy invox_parts_bucket_guard on storage.buckets as restrictive for all to anon,authenticated
using(id<>'invox-installer-parts') with check(id<>'invox-installer-parts');

create function public.invox_multipart_admin(p_admin_id uuid) returns void
language plpgsql stable security invoker set search_path='' as $$
begin
  if p_admin_id is null or not exists(select 1 from public.invox_admins where user_id=p_admin_id and enabled) then
    raise exception 'Administrator required' using errcode='42501';
  end if;
end; $$;
create function public.invox_storage_status(p_budget_bytes bigint) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_used bigint;v_reserved bigint;v_cleanup bigint;
begin
  if p_budget_bytes is null or p_budget_bytes not between 1 and 9007199254740991 then raise exception 'Invalid storage budget' using errcode='22023';end if;
  if exists(select 1 from storage.objects where metadata->>'size' is null or metadata->>'size'!~'^[0-9]{1,16}$') then raise exception 'Storage accounting unavailable';end if;
  select coalesce(sum((metadata->>'size')::bigint),0) into v_used from storage.objects;
  with reserved_paths as(
    select 'invox-installer-parts'::text bucket,p.path,20971520::bigint capacity,u.status in('cancelled','retired') cleanup
    from public.invox_multipart_parts p join public.invox_multipart_uploads u on u.id=p.upload_id where u.status<>'purged'
    union all
    select 'invox-installers',u.path,52428800::bigint,false from public.invox_uploads u where u.created_at>pg_catalog.statement_timestamp()-interval '25 hours'
  ) select coalesce(sum(greatest(r.capacity-coalesce((o.metadata->>'size')::bigint,0),0)),0),
    coalesce(sum(case when r.cleanup then greatest(r.capacity,coalesce((o.metadata->>'size')::bigint,0)) else 0 end),0)
    into v_reserved,v_cleanup from reserved_paths r left join storage.objects o on o.bucket_id=r.bucket and o.name=r.path;
  return jsonb_build_object('capacityBytes',p_budget_bytes,'usedBytes',v_used,'reservedBytes',v_reserved,
    'availableBytes',greatest(p_budget_bytes-v_used-v_reserved,0),'cleanupPendingBytes',v_cleanup);
end; $$;
create function public.invox_multipart_complete(p_upload_id uuid) returns boolean
language sql stable security invoker set search_path='' as $$
  select exists(select 1 from public.invox_multipart_uploads u where u.id=p_upload_id
    and(select count(*) from public.invox_multipart_parts p where p.upload_id=u.id)=(u.size+20971519)/20971520)
  and not exists(select 1 from public.invox_multipart_parts p left join storage.objects o
    on o.bucket_id='invox-installer-parts' and o.name=p.path
    where p.upload_id=p_upload_id and(p.verified_at is null or p.verified_sha256 is distinct from p.sha256
      or o.id is distinct from p.verified_object_id or o.version is distinct from p.verified_object_version
      or (o.metadata->>'size')::bigint is distinct from p.size));
$$;

create function public.invox_create_multipart_upload(p_admin_id uuid,p_platform text,p_file_name text,p_size bigint,p_version text,p_sha256 text,p_manifest_sha256 text,p_parts jsonb,p_budget_bytes bigint) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_id uuid;v_part jsonb;v_ordinal bigint;v_expected bigint;v_quota jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_platform is null or p_platform not in('windows','macos','android') or p_size is null or p_size not between 1 and 1610612736
    or p_sha256 is null or p_sha256!~'^[a-f0-9]{64}$' or p_manifest_sha256 is null or p_manifest_sha256!~'^[a-f0-9]{64}$'
    or p_parts is null or jsonb_typeof(p_parts)<>'array' or jsonb_array_length(p_parts)<>((p_size+20971519)/20971520) then
    raise exception 'Invalid multipart manifest' using errcode='22023';end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('invox-installer-quota',0));
  select id into v_id from public.invox_multipart_uploads where created_by=p_admin_id and platform=p_platform and file_name=p_file_name and size=p_size and version=p_version
    and sha256=p_sha256 and manifest_sha256=p_manifest_sha256 and status in('uploading','ready','published') for update;
  if v_id is null then
    v_quota:=public.invox_storage_status(p_budget_bytes);
    if (v_quota->>'availableBytes')::bigint<jsonb_array_length(p_parts)::bigint*20971520 then raise exception 'invox_storage_quota_exceeded';end if;
    insert into public.invox_multipart_uploads(platform,file_name,size,version,sha256,manifest_sha256,created_by)
      values(p_platform,p_file_name,p_size,p_version,p_sha256,p_manifest_sha256,p_admin_id) returning id into v_id;
    for v_part,v_ordinal in select value,ordinality from jsonb_array_elements(p_parts) with ordinality loop
      v_expected:=least(20971520,p_size-(v_ordinal-1)*20971520);
      if jsonb_typeof(v_part->'index') is distinct from 'number' or v_part->>'index'!~'^(0|[1-9][0-9]?)$' or(v_part->>'index')::integer<>v_ordinal-1
        or jsonb_typeof(v_part->'size') is distinct from 'number' or v_part->>'size'!~'^[1-9][0-9]{0,7}$' or(v_part->>'size')::bigint<>v_expected
        or jsonb_typeof(v_part->'sha256') is distinct from 'string' or v_part->>'sha256'!~'^[a-f0-9]{64}$' then raise exception 'Invalid multipart part' using errcode='22023';end if;
      insert into public.invox_multipart_parts(upload_id,part_index,path,size,sha256) values(v_id,v_ordinal-1,
        'uploads/'||v_id::text||'/'||pg_catalog.lpad((v_ordinal-1)::text,3,'0')||'-'||(v_part->>'sha256')||'.part',v_expected,v_part->>'sha256');
    end loop;
  end if;
  return jsonb_build_object('uploadId',v_id,'status',(select status from public.invox_multipart_uploads where id=v_id),
    'completedParts',coalesce((select jsonb_agg(p.part_index order by p.part_index) from public.invox_multipart_parts p join storage.objects o
      on o.bucket_id='invox-installer-parts' and o.name=p.path where p.upload_id=v_id and p.verified_at is not null
      and o.id=p.verified_object_id and o.version=p.verified_object_version and(o.metadata->>'size')::bigint=p.size),'[]'::jsonb));
end; $$;

create function public.invox_reserve_single_upload(p_admin_id uuid,p_path text,p_platform text,p_file_name text,p_size bigint,p_version text,p_budget_bytes bigint) returns void
language plpgsql security invoker set search_path='' as $$
declare v_quota jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_size is null or p_size not between 1 and 52428800 then raise exception 'Invalid object size' using errcode='22023';end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('invox-installer-quota',0));
  v_quota:=public.invox_storage_status(p_budget_bytes);
  if(v_quota->>'availableBytes')::bigint<52428800 then raise exception 'invox_storage_quota_exceeded';end if;
  insert into public.invox_uploads(path,platform,file_name,size,version,created_by) values(p_path,p_platform,p_file_name,p_size,p_version,p_admin_id);
end; $$;

create function public.invox_multipart_part(p_admin_id uuid,p_upload_id uuid,p_index integer) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_part jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  select to_jsonb(p)||jsonb_build_object('uploadStatus',u.status,'objectId',o.id,'objectVersion',o.version,'objectSize',(o.metadata->>'size')::bigint)
    into v_part from public.invox_multipart_uploads u join public.invox_multipart_parts p on p.upload_id=u.id
    left join storage.objects o on o.bucket_id='invox-installer-parts' and o.name=p.path
    where u.id=p_upload_id and u.created_by=p_admin_id and u.status in('uploading','ready','published') and p.part_index=p_index;
  if v_part is null then raise exception 'Multipart upload unavailable' using errcode='42501';end if;
  return v_part;
end; $$;

create function public.invox_multipart_upload_ticket(p_admin_id uuid,p_upload_id uuid,p_index integer,p_budget_bytes bigint) returns void
language plpgsql security invoker set search_path='' as $$
declare v_upload public.invox_multipart_uploads%rowtype;v_quota jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('invox-installer-quota',0));
  select * into v_upload from public.invox_multipart_uploads where id=p_upload_id and created_by=p_admin_id for update;
  if not found or v_upload.status not in('uploading','ready') or not exists(select 1 from public.invox_multipart_parts where upload_id=p_upload_id and part_index=p_index) then
    raise exception 'Multipart upload unavailable' using errcode='42501';end if;
  v_quota:=public.invox_storage_status(p_budget_bytes);
  if(v_quota->>'usedBytes')::bigint+(v_quota->>'reservedBytes')::bigint>p_budget_bytes then raise exception 'invox_storage_quota_exceeded';end if;
  update public.invox_multipart_parts set verified_object_id=null,verified_object_version=null,verified_sha256=null,verified_at=null where upload_id=p_upload_id and part_index=p_index;
  update public.invox_multipart_uploads set status='uploading',last_ticket_at=clock_timestamp(),updated_at=clock_timestamp() where id=p_upload_id;
end; $$;

create function public.invox_confirm_multipart_part(p_admin_id uuid,p_upload_id uuid,p_index integer,p_object_id uuid,p_object_version text,p_sha256 text) returns boolean
language plpgsql security invoker set search_path='' as $$
declare v_upload public.invox_multipart_uploads%rowtype;v_part public.invox_multipart_parts%rowtype;v_object storage.objects%rowtype;
begin
  perform public.invox_multipart_admin(p_admin_id);
  select * into v_upload from public.invox_multipart_uploads where id=p_upload_id and created_by=p_admin_id for update;
  if not found or v_upload.status not in('uploading','ready','published') then raise exception 'Multipart upload unavailable' using errcode='42501';end if;
  select * into strict v_part from public.invox_multipart_parts where upload_id=p_upload_id and part_index=p_index for update;
  select * into v_object from storage.objects where bucket_id='invox-installer-parts' and name=v_part.path for share;
  if not found or v_object.id is distinct from p_object_id or v_object.version is distinct from p_object_version
    or(v_object.metadata->>'size')::bigint is distinct from v_part.size or v_part.sha256 is distinct from p_sha256 then raise exception 'Multipart integrity mismatch' using errcode='22023';end if;
  if v_upload.status='published' and(v_part.verified_object_id is distinct from p_object_id or v_part.verified_object_version is distinct from p_object_version) then
    raise exception 'Published installer is immutable' using errcode='42501';end if;
  update public.invox_multipart_parts set verified_object_id=p_object_id,verified_object_version=p_object_version,verified_sha256=p_sha256,verified_at=clock_timestamp()
    where upload_id=p_upload_id and part_index=p_index;
  return true;
end; $$;

create function public.invox_finish_multipart_upload(p_admin_id uuid,p_upload_id uuid) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_upload public.invox_multipart_uploads%rowtype;
begin
  perform public.invox_multipart_admin(p_admin_id);
  select * into v_upload from public.invox_multipart_uploads where id=p_upload_id and created_by=p_admin_id for update;
  if not found or v_upload.status not in('uploading','ready','published') then raise exception 'Multipart upload unavailable' using errcode='42501';end if;
  perform o.id from storage.objects o join public.invox_multipart_parts p on p.path=o.name and o.bucket_id='invox-installer-parts' where p.upload_id=p_upload_id for share of o;
  if not public.invox_multipart_complete(p_upload_id) then raise exception 'Multipart upload incomplete' using errcode='22023';end if;
  if v_upload.status<>'published' then update public.invox_multipart_uploads set status='ready',updated_at=clock_timestamp() where id=p_upload_id;end if;
  return jsonb_build_object('kind','multipart','uploadId',v_upload.id,'platform',v_upload.platform,'fileName',v_upload.file_name,'size',v_upload.size,'version',v_upload.version,'sha256',v_upload.sha256);
end; $$;

alter table public.invox_installers add column multipart_upload_id uuid unique references public.invox_multipart_uploads(id),add column sha256 text;
alter table public.invox_installers alter column path drop not null,drop constraint invox_installers_size_check;
alter table public.invox_installers add constraint invox_installer_object_kind check(
  (multipart_upload_id is null and path is not null and size between 1 and 52428800 and sha256 is null)
  or(multipart_upload_id is not null and path is null and size between 1 and 1610612736 and sha256 is not null and sha256~'^[a-f0-9]{64}$'));

create or replace function public.invox_publish_release(p_version text,p_release_notes text,p_files jsonb,p_admin_id uuid) returns void
language plpgsql security invoker set search_path='' as $$
declare v_file jsonb;v_single public.invox_uploads%rowtype;v_multi public.invox_multipart_uploads%rowtype;v_platform text;v_size bigint;v_platforms text[]:=array[]::text[];v_old uuid;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_files is null or jsonb_typeof(p_files)<>'array' or jsonb_array_length(p_files)>3 or p_version is null or char_length(p_version) not between 1 and 64
    or p_version!~'^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)*$' or p_release_notes is null or char_length(p_release_notes)>5000 then raise exception 'Invalid release' using errcode='22023';end if;
  perform id from public.invox_site_settings where id=true for update;
  for v_file in select value from jsonb_array_elements(p_files) loop
    if jsonb_typeof(v_file) is distinct from 'object' or jsonb_typeof(v_file->'size') is distinct from 'number' or v_file->>'size'!~'^[1-9][0-9]{0,9}$' then raise exception 'Invalid installer' using errcode='22023';end if;
    v_platform:=v_file->>'platform';v_size:=(v_file->>'size')::bigint;
    if v_platform is null or v_platform not in('windows','macos','android') or v_platform=any(v_platforms) then raise exception 'Invalid platform' using errcode='22023';end if;
    v_platforms:=array_append(v_platforms,v_platform);
    select multipart_upload_id into v_old from public.invox_installers where platform=v_platform;
    if v_file->>'kind'='multipart' then
      select * into v_multi from public.invox_multipart_uploads where id=(v_file->>'uploadId')::uuid and created_by=p_admin_id for update;
      if not found or v_multi.status not in('ready','published') or v_multi.platform is distinct from v_platform or v_multi.version is distinct from p_version
        or v_multi.file_name is distinct from(v_file->>'fileName') or v_multi.size is distinct from v_size or v_multi.sha256 is distinct from(v_file->>'sha256') then raise exception 'Multipart manifest mismatch' using errcode='22023';end if;
      perform o.id from storage.objects o join public.invox_multipart_parts p on p.path=o.name and o.bucket_id='invox-installer-parts' where p.upload_id=v_multi.id for share of o;
      if not public.invox_multipart_complete(v_multi.id) then raise exception 'Multipart upload incomplete' using errcode='22023';end if;
      insert into public.invox_installers(platform,path,file_name,size,version,multipart_upload_id,sha256,updated_at)
        values(v_platform,null,v_multi.file_name,v_multi.size,p_version,v_multi.id,v_multi.sha256,clock_timestamp())
        on conflict(platform) do update set path=null,file_name=excluded.file_name,size=excluded.size,version=excluded.version,multipart_upload_id=excluded.multipart_upload_id,sha256=excluded.sha256,updated_at=excluded.updated_at;
      update public.invox_multipart_uploads set status='published',updated_at=clock_timestamp() where id=v_multi.id;
    else
      select * into v_single from public.invox_uploads where path=v_file->>'path' for update;
      if not found or v_size>52428800 or v_single.created_by is distinct from p_admin_id or v_single.platform is distinct from v_platform or v_single.file_name is distinct from(v_file->>'fileName')
        or v_single.size is distinct from v_size or v_single.version is distinct from p_version then raise exception 'Installer manifest mismatch' using errcode='22023';end if;
      insert into public.invox_installers(platform,path,file_name,size,version,multipart_upload_id,sha256,updated_at)
        values(v_platform,v_single.path,v_single.file_name,v_single.size,p_version,null,null,clock_timestamp())
        on conflict(platform) do update set path=excluded.path,file_name=excluded.file_name,size=excluded.size,version=excluded.version,multipart_upload_id=null,sha256=null,updated_at=excluded.updated_at;
      update public.invox_uploads set published=true where path=v_single.path;
    end if;
    if v_old is not null and v_old is distinct from(case when v_file->>'kind'='multipart' then v_multi.id else null end) then
      update public.invox_multipart_uploads set status='retired',cleanup_after=greatest(clock_timestamp()+interval '1 hour 5 minutes',coalesce(last_ticket_at,created_at)+interval '25 hours',
        coalesce((select max(expires_at)+interval '5 minutes' from public.invox_multipart_downloads where upload_id=v_old),clock_timestamp())) where id=v_old;
    end if;
  end loop;
  update public.invox_site_settings set version=p_version,release_notes=p_release_notes,updated_at=clock_timestamp() where id=true;
end; $$;

create function public.invox_mint_multipart_download(p_upload_id uuid,p_token_hash text,p_access_generation bigint,p_preview boolean default false,p_admin_id uuid default null) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_generation bigint;v_upload public.invox_multipart_uploads%rowtype;v_now timestamptz;
begin
  if p_token_hash is null or p_token_hash!~'^[a-f0-9]{64}$' or p_preview is null then raise exception 'Invalid download ticket' using errcode='22023';end if;
  select download_access_generation into strict v_generation from public.invox_site_settings where id=true for share;
  if v_generation is distinct from p_access_generation then raise exception 'invox_download_ticket_expired';end if;
  select * into v_upload from public.invox_multipart_uploads where id=p_upload_id for share;
  if not found then raise exception 'Installer unavailable' using errcode='P0002';end if;
  if p_preview then
    perform public.invox_multipart_admin(p_admin_id);
    if v_upload.created_by is distinct from p_admin_id or v_upload.status<>'ready' then raise exception 'Preview unavailable' using errcode='42501';end if;
  elsif v_upload.status<>'published' or not exists(select 1 from public.invox_installers where multipart_upload_id=p_upload_id) then raise exception 'Installer unavailable' using errcode='P0002';end if;
  if not public.invox_multipart_complete(p_upload_id) then raise exception 'Installer unavailable' using errcode='P0002';end if;
  v_now:=clock_timestamp();
  insert into public.invox_multipart_downloads(token_hash,upload_id,access_generation,is_preview,created_by,created_at,expires_at)
    values(p_token_hash,p_upload_id,v_generation,p_preview,case when p_preview then p_admin_id else null end,v_now,v_now+interval '8 hours');
  return jsonb_build_object('kind','multipart','fileName',v_upload.file_name,'size',v_upload.size,'sha256',v_upload.sha256,'expiresAt',v_now+interval '8 hours',
    'parts',(select jsonb_agg(jsonb_build_object('index',part_index,'size',size,'sha256',sha256) order by part_index) from public.invox_multipart_parts where upload_id=p_upload_id));
end; $$;

create function public.invox_download_multipart_part(p_token_hash text,p_index integer) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_ticket public.invox_multipart_downloads%rowtype;v_status text;v_part jsonb;
begin
  select * into v_ticket from public.invox_multipart_downloads where token_hash=p_token_hash;
  select status into v_status from public.invox_multipart_uploads where id=v_ticket.upload_id;
  if v_ticket.token_hash is null or v_ticket.expires_at<=statement_timestamp() or v_ticket.access_generation is distinct from(select download_access_generation from public.invox_site_settings where id=true)
    or(v_ticket.is_preview and(v_status<>'ready' or not exists(select 1 from public.invox_admins where user_id=v_ticket.created_by and enabled)))
    or(not v_ticket.is_preview and v_status not in('published','retired')) then raise exception 'invox_download_ticket_expired';end if;
  select jsonb_build_object('uploadId',v_ticket.upload_id,'path',p.path,'index',p.part_index,'size',p.size,'sha256',p.sha256) into v_part
    from public.invox_multipart_parts p join storage.objects o on o.bucket_id='invox-installer-parts' and o.name=p.path
    where p.upload_id=v_ticket.upload_id and p.part_index=p_index and p.verified_at is not null and p.verified_sha256=p.sha256
      and o.id=p.verified_object_id and o.version=p.verified_object_version and(o.metadata->>'size')::bigint=p.size;
  if v_part is null then raise exception 'Installer part unavailable' using errcode='P0002';end if;
  return v_part;
end; $$;

create function public.invox_count_multipart_download(p_token_hash text) returns boolean
language plpgsql security invoker set search_path='' as $$
declare v_generation bigint;v_ticket public.invox_multipart_downloads%rowtype;v_upload public.invox_multipart_uploads%rowtype;
begin
  select download_access_generation into strict v_generation from public.invox_site_settings where id=true for share;
  select * into v_ticket from public.invox_multipart_downloads where token_hash=p_token_hash for update;
  select * into v_upload from public.invox_multipart_uploads where id=v_ticket.upload_id;
  if v_ticket.token_hash is null or v_ticket.expires_at<=clock_timestamp() or v_ticket.access_generation is distinct from v_generation
    or(v_ticket.is_preview and(v_upload.status<>'ready' or not exists(select 1 from public.invox_admins where user_id=v_ticket.created_by and enabled)))
    or(not v_ticket.is_preview and v_upload.status not in('published','retired')) then raise exception 'invox_download_ticket_expired';end if;
  if v_ticket.counted_at is null then
    if not v_ticket.is_preview and not public.invox_record_analytics('download',null,v_upload.platform) then raise exception 'Download counter unavailable';end if;
    update public.invox_multipart_downloads set counted_at=clock_timestamp() where token_hash=p_token_hash;
  end if;
  return true;
end; $$;

create function public.invox_cancel_multipart_upload(p_admin_id uuid,p_upload_id uuid) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_upload public.invox_multipart_uploads%rowtype;v_after timestamptz;
begin
  perform public.invox_multipart_admin(p_admin_id);
  select * into v_upload from public.invox_multipart_uploads where id=p_upload_id and created_by=p_admin_id for update;
  if not found or v_upload.status not in('uploading','ready','cancelled','purged') then raise exception 'Cleanup unavailable' using errcode='42501';end if;
  v_after:=greatest(coalesce(v_upload.cleanup_after,clock_timestamp()),coalesce(v_upload.last_ticket_at,v_upload.created_at)+interval '25 hours');
  if v_upload.status<>'purged' then update public.invox_multipart_uploads set status='cancelled',cleanup_after=v_after,updated_at=clock_timestamp() where id=p_upload_id;end if;
  return jsonb_build_object('paths',case when v_upload.status='purged' then '[]'::jsonb else(select jsonb_agg(path order by part_index) from public.invox_multipart_parts where upload_id=p_upload_id)end,'cleanupAfter',v_after);
end; $$;
create function public.invox_finish_multipart_cleanup(p_admin_id uuid,p_upload_id uuid) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_upload public.invox_multipart_uploads%rowtype;
begin
  perform public.invox_multipart_admin(p_admin_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('invox-installer-quota',0));
  select * into v_upload from public.invox_multipart_uploads where id=p_upload_id and created_by=p_admin_id for update;
  if not found or v_upload.status not in('cancelled','purged') then raise exception 'Cleanup unavailable' using errcode='42501';end if;
  if exists(select 1 from storage.objects o join public.invox_multipart_parts p on p.path=o.name and o.bucket_id='invox-installer-parts' where p.upload_id=p_upload_id) then raise exception 'Cleanup incomplete';end if;
  if v_upload.cleanup_after<=clock_timestamp() then update public.invox_multipart_uploads set status='purged',updated_at=clock_timestamp() where id=p_upload_id;end if;
  return jsonb_build_object('cancelled',true,'cleanupPending',v_upload.cleanup_after>clock_timestamp(),'cleanupAfter',v_upload.cleanup_after);
end; $$;

create function public.invox_multipart_cleanup_due(p_admin_id uuid,p_limit integer default 2) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_upload public.invox_multipart_uploads%rowtype; v_result jsonb:='[]'::jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_limit is null or p_limit not between 1 and 5 then raise exception 'Invalid cleanup batch' using errcode='22023'; end if;
  for v_upload in
    select u.* from public.invox_multipart_uploads u
    where u.created_by=p_admin_id and u.status in('retired','cancelled') and u.cleanup_after<=clock_timestamp()
      and not exists(select 1 from public.invox_installers i where i.multipart_upload_id=u.id)
      and not exists(select 1 from public.invox_multipart_downloads d where d.upload_id=u.id and d.expires_at>clock_timestamp())
    order by u.cleanup_after,u.id limit p_limit for update of u skip locked
  loop
    v_result:=v_result||jsonb_build_array(jsonb_build_object('uploadId',v_upload.id,'paths',
      coalesce((select jsonb_agg(path order by part_index) from public.invox_multipart_parts where upload_id=v_upload.id),'[]'::jsonb)));
  end loop;
  return v_result;
end; $$;

create function public.invox_purge_multipart_due(p_admin_id uuid,p_upload_id uuid) returns boolean
language plpgsql security invoker set search_path='' as $$
declare v_upload public.invox_multipart_uploads%rowtype;
begin
  perform public.invox_multipart_admin(p_admin_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('invox-installer-quota',0));
  select * into v_upload from public.invox_multipart_uploads where id=p_upload_id and created_by=p_admin_id for update;
  if not found then raise exception 'Cleanup unavailable' using errcode='42501'; end if;
  if v_upload.status='purged' then return true; end if;
  if v_upload.status not in('retired','cancelled') or v_upload.cleanup_after is null or v_upload.cleanup_after>clock_timestamp()
    or exists(select 1 from public.invox_installers where multipart_upload_id=p_upload_id)
    or exists(select 1 from public.invox_multipart_downloads where upload_id=p_upload_id and expires_at>clock_timestamp()) then
    raise exception 'Cleanup not due' using errcode='42501';
  end if;
  if exists(select 1 from storage.objects o join public.invox_multipart_parts p
    on o.bucket_id='invox-installer-parts' and o.name=p.path where p.upload_id=p_upload_id) then raise exception 'Cleanup incomplete'; end if;
  update public.invox_multipart_uploads set status='purged',updated_at=clock_timestamp() where id=p_upload_id;
  return true;
end; $$;

do $$ declare v_function regprocedure;begin
  for v_function in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname=any(array['invox_bump_download_access','invox_multipart_admin','invox_storage_status','invox_multipart_complete',
      'invox_create_multipart_upload','invox_reserve_single_upload','invox_multipart_part','invox_multipart_upload_ticket','invox_confirm_multipart_part',
      'invox_finish_multipart_upload','invox_publish_release','invox_mint_multipart_download','invox_download_multipart_part','invox_count_multipart_download',
      'invox_cancel_multipart_upload','invox_finish_multipart_cleanup','invox_multipart_cleanup_due','invox_purge_multipart_due']) loop
    execute format('revoke all on function %s from public,anon,authenticated',v_function);
    execute format('grant execute on function %s to service_role',v_function);
  end loop;
end; $$;
commit;

-- Broadcast only invalidation scopes. Business rows remain service-only.
begin;

create schema invox_private;
revoke all on schema invox_private from public,anon,authenticated,service_role;
grant usage on schema invox_private to authenticated,service_role;

-- A parameterless identity check is the only privileged lookup needed by RLS.
-- It reveals no account details and never trusts editable user_metadata.
create function invox_private.realtime_admin() returns boolean
language sql stable security definer set search_path='' as $$
  select (select auth.uid()) is not null and exists(
    select 1 from public.invox_admins a join auth.users u on u.id=a.user_id
    where a.user_id=(select auth.uid()) and a.enabled and u.email_confirmed_at is not null
      and pg_catalog.lower(u.email)=a.email
  );
$$;
revoke all on function invox_private.realtime_admin() from public,anon,authenticated,service_role;
grant execute on function invox_private.realtime_admin() to authenticated;

-- Realtime already owns/enables RLS on messages. Do not ALTER its schema.
create policy invox_admin_realtime_receive on realtime.messages
for select to authenticated using(
  extension='broadcast' and (select realtime.topic())='invox:admin'
  and (select invox_private.realtime_admin())
);
-- Narrow guards prevent unrelated broad policies from opening INVOX's topic.
create policy invox_admin_realtime_read_guard on realtime.messages as restrictive
for select to authenticated using(
  (select realtime.topic()) is distinct from 'invox:admin'
  or(extension='broadcast' and (select invox_private.realtime_admin()))
);
create policy invox_admin_realtime_anon_guard on realtime.messages as restrictive
for select to anon using((select realtime.topic()) is distinct from 'invox:admin');
create policy invox_admin_realtime_write_guard on realtime.messages as restrictive
for insert to anon,authenticated
with check((select realtime.topic()) is distinct from 'invox:admin');

create function invox_private.emit_invalidation(p_scope text,p_site boolean default false) returns void
language plpgsql security invoker set search_path='' as $$
begin
  if p_scope is null or p_scope not in('feedback','analytics','settings','installers','all') or p_site is null
    or(p_site and p_scope not in('settings','installers')) then
    raise exception 'Invalid INVOX notification scope' using errcode='22023';
  end if;
  -- Notifications are best effort: Realtime availability must not abort writes.
  begin
    perform realtime.send(jsonb_build_object('scope',p_scope),'invalidate','invox:admin',true);
  exception when others then raise warning 'INVOX realtime notification unavailable'; end;
  if p_site then
    begin
      perform realtime.send(jsonb_build_object('scope',p_scope),'invalidate','invox:site',false);
    exception when others then raise warning 'INVOX realtime notification unavailable'; end;
  end if;
end; $$;

create function invox_private.notify_settings() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if tg_op='UPDATE' then
    if row(new.visibility,new.download_password_hash,new.version,new.release_notes)
      is distinct from row(old.visibility,old.download_password_hash,old.version,old.release_notes) then
      perform invox_private.emit_invalidation('settings',true);
    end if;
    if row(new.analytics_generation,new.analytics_started_at)
      is distinct from row(old.analytics_generation,old.analytics_started_at) then
      perform invox_private.emit_invalidation('analytics');
    end if;
  else
    perform invox_private.emit_invalidation('settings',true);
    perform invox_private.emit_invalidation('analytics');
  end if;
  return null;
end; $$;

create function invox_private.notify_table() returns trigger
language plpgsql security invoker set search_path='' as $$
declare v_changed boolean:=true;
begin
  case tg_table_name
    when 'invox_feedbacks' then
      if tg_op='UPDATE' then
        v_changed:=row(new.name,new.contact,new.message,new.status,new.note)
          is distinct from row(old.name,old.contact,old.message,old.status,old.note);
      end if;
      if v_changed then perform invox_private.emit_invalidation('feedback'); end if;
    when 'invox_installers' then
      perform invox_private.emit_invalidation('installers',true);
    when 'invox_analytics_hourly','invox_analytics_runs' then
      perform invox_private.emit_invalidation('analytics');
    when 'invox_admins' then
      perform invox_private.emit_invalidation('all');
    when 'invox_uploads' then
      if tg_op='UPDATE' then
        v_changed:=row(new.platform,new.size,new.version,new.published)
          is distinct from row(old.platform,old.size,old.version,old.published);
      end if;
      if v_changed then perform invox_private.emit_invalidation('installers'); end if;
    when 'invox_multipart_uploads' then
      if tg_op='UPDATE' then
        -- Part tickets only update timestamps; do not emit 77 redundant events.
        v_changed:=row(new.platform,new.size,new.version,new.status,new.cleanup_after)
          is distinct from row(old.platform,old.size,old.version,old.status,old.cleanup_after);
      end if;
      if v_changed then perform invox_private.emit_invalidation('installers'); end if;
    else raise exception 'Invalid INVOX notification table' using errcode='22023';
  end case;
  return null;
end; $$;

revoke all on function invox_private.emit_invalidation(text,boolean),invox_private.notify_settings(),invox_private.notify_table()
  from public,anon,authenticated,service_role;
grant execute on function invox_private.emit_invalidation(text,boolean),invox_private.notify_settings(),invox_private.notify_table()
  to service_role;

create trigger invox_settings_realtime after insert or update or delete on public.invox_site_settings
for each row execute function invox_private.notify_settings();
create trigger invox_feedback_realtime after insert or update or delete on public.invox_feedbacks
for each row execute function invox_private.notify_table();
create trigger invox_installers_realtime after insert or update or delete on public.invox_installers
for each row execute function invox_private.notify_table();
create trigger invox_analytics_hourly_realtime after insert or update or delete on public.invox_analytics_hourly
for each row execute function invox_private.notify_table();
create trigger invox_analytics_runs_realtime after insert or update or delete on public.invox_analytics_runs
for each row execute function invox_private.notify_table();
create trigger invox_admins_realtime after insert or update or delete on public.invox_admins
for each row execute function invox_private.notify_table();
create trigger invox_uploads_realtime after insert or update or delete on public.invox_uploads
for each row execute function invox_private.notify_table();
create trigger invox_multipart_uploads_realtime after insert or update or delete on public.invox_multipart_uploads
for each row execute function invox_private.notify_table();

commit;

-- Installer version history feature.
-- Display versions are separate from immutable staged uploads and object bytes.
begin;
create table public.invox_installer_history(
  id uuid primary key default gen_random_uuid(),
  platform text not null check(platform in('windows','macos','android')),
  version text not null check(char_length(version) between 1 and 64),
  file_name text not null check(char_length(file_name) between 1 and 180 and file_name!~'[\\/[:cntrl:]]'),
  size bigint not null check(size between 1 and 1610612736),
  kind text not null check(kind in('legacy','multipart')),
  path text,multipart_upload_id uuid,sha256 text,
  published_at timestamptz not null,
  action text not null check(action in('published','version_updated')),
  migrated boolean not null default false,
  check((kind='legacy' and path is not null and multipart_upload_id is null and sha256 is null and size<=52428800)
    or(kind='multipart' and path is null and multipart_upload_id is not null and sha256 is not null and sha256~'^[a-f0-9]{64}$'))
);
create index invox_installer_history_recent_idx on public.invox_installer_history(published_at desc,id desc);
alter table public.invox_installer_history enable row level security;
revoke all on public.invox_installer_history from public,anon,authenticated,service_role;
grant select,insert on public.invox_installer_history to service_role;
alter table public.invox_installers add column current_history_id uuid references public.invox_installer_history(id);
create index invox_installers_history_idx on public.invox_installers(current_history_id);
create function public.invox_installer_history_immutable() returns trigger
language plpgsql security invoker set search_path='' as $$
begin raise exception 'Publication history is append-only' using errcode='42501';end; $$;
create trigger invox_installer_history_append_only before update or delete on public.invox_installer_history
for each row execute function public.invox_installer_history_immutable();
revoke all on function public.invox_installer_history_immutable() from public,anon,authenticated;

-- No cascading asset reference. Preserve the known current timestamp, marked imported.
do $$ declare v_installer public.invox_installers%rowtype;v_history uuid;begin
  for v_installer in select * from public.invox_installers for update loop
    insert into public.invox_installer_history(platform,version,file_name,size,kind,path,multipart_upload_id,sha256,published_at,action,migrated)
    values(v_installer.platform,v_installer.version,v_installer.file_name,v_installer.size,
      case when v_installer.multipart_upload_id is null then 'legacy' else 'multipart' end,
      v_installer.path,v_installer.multipart_upload_id,v_installer.sha256,v_installer.updated_at,'published',true) returning id into v_history;
    update public.invox_installers set current_history_id=v_history where platform=v_installer.platform;
  end loop;
end; $$;

create function public.invox_installer_history_list(p_admin_id uuid,p_limit integer default 100) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_result jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_limit is null or p_limit not between 1 and 100 then raise exception 'Invalid history limit' using errcode='22023';end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',h.id,'platform',h.platform,'version',h.version,'fileName',h.file_name,'size',h.size,
    'publishedAt',h.published_at,'action',h.action,'isCurrent',i.current_history_id is not null,'migrated',h.migrated)
    order by h.published_at desc,h.id desc),'[]'::jsonb) into v_result
  from(select * from public.invox_installer_history order by published_at desc,id desc limit p_limit)h
  left join public.invox_installers i on i.current_history_id=h.id;
  return v_result;
end; $$;
revoke all on function public.invox_installer_history_list(uuid,integer) from public,anon,authenticated;
grant execute on function public.invox_installer_history_list(uuid,integer) to service_role;

create function public.invox_update_installer_version(p_admin_id uuid,p_platform text,p_version text) returns void
language plpgsql security invoker set search_path='' as $$
declare v_installer public.invox_installers%rowtype;v_history uuid;v_when timestamptz;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_platform is null or p_platform not in('windows','macos','android') or p_version is null or char_length(p_version) not between 1 and 64
    or p_version!~'^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)*$' then raise exception 'Invalid installer version' using errcode='22023';end if;
  -- Match publication's lock order without changing the site's general version.
  perform id from public.invox_site_settings where id=true for update;
  select * into v_installer from public.invox_installers where platform=p_platform for update;
  if not found then raise exception 'Installer unavailable' using errcode='P0002';end if;
  if v_installer.version=p_version then return;end if;
  v_when:=clock_timestamp();
  insert into public.invox_installer_history(platform,version,file_name,size,kind,path,multipart_upload_id,sha256,published_at,action)
  values(p_platform,p_version,v_installer.file_name,v_installer.size,case when v_installer.multipart_upload_id is null then 'legacy' else 'multipart' end,
    v_installer.path,v_installer.multipart_upload_id,v_installer.sha256,v_when,'version_updated') returning id into v_history;
  update public.invox_installers set version=p_version,updated_at=v_when,current_history_id=v_history where platform=p_platform;
end; $$;
revoke all on function public.invox_update_installer_version(uuid,text,text) from public,anon,authenticated;
grant execute on function public.invox_update_installer_version(uuid,text,text) to service_role;

create or replace function public.invox_publish_release(p_version text,p_release_notes text,p_files jsonb,p_admin_id uuid) returns void
language plpgsql security invoker set search_path='' as $$
declare v_file jsonb;v_single public.invox_uploads%rowtype;v_multi public.invox_multipart_uploads%rowtype;v_platform text;v_size bigint;v_platforms text[]:=array[]::text[];v_old uuid;v_file_version text;v_history uuid;v_when timestamptz;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_files is null or jsonb_typeof(p_files)<>'array' or jsonb_array_length(p_files)>3 or p_version is null or char_length(p_version) not between 1 and 64
    or p_version!~'^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)*$' or p_release_notes is null or char_length(p_release_notes)>5000 then raise exception 'Invalid release' using errcode='22023';end if;
  perform id from public.invox_site_settings where id=true for update;
  for v_file in select value from jsonb_array_elements(p_files) loop
    if jsonb_typeof(v_file) is distinct from 'object' or jsonb_typeof(v_file->'size') is distinct from 'number' or v_file->>'size'!~'^[1-9][0-9]{0,9}$' then raise exception 'Invalid installer' using errcode='22023';end if;
    v_platform:=v_file->>'platform';v_size:=(v_file->>'size')::bigint;
    if v_platform is null or v_platform not in('windows','macos','android') or v_platform=any(v_platforms) then raise exception 'Invalid platform' using errcode='22023';end if;
    if v_file?'version' and jsonb_typeof(v_file->'version') is distinct from 'string' then raise exception 'Invalid file version' using errcode='22023';end if;
    v_file_version:=case when v_file?'version' then v_file->>'version' else p_version end;
    if v_file_version is null or char_length(v_file_version) not between 1 and 64 or v_file_version!~'^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)*$' then raise exception 'Invalid file version' using errcode='22023';end if;
    v_platforms:=array_append(v_platforms,v_platform);
    select multipart_upload_id into v_old from public.invox_installers where platform=v_platform;
    if v_file->>'kind'='multipart' then
      select * into v_multi from public.invox_multipart_uploads where id=(v_file->>'uploadId')::uuid and created_by=p_admin_id for update;
      if not found or v_multi.status not in('ready','published') or v_multi.platform is distinct from v_platform
        or v_multi.file_name is distinct from(v_file->>'fileName') or v_multi.size is distinct from v_size or v_multi.sha256 is distinct from(v_file->>'sha256') then raise exception 'Multipart manifest mismatch' using errcode='22023';end if;
      perform o.id from storage.objects o join public.invox_multipart_parts p on p.path=o.name and o.bucket_id='invox-installer-parts' where p.upload_id=v_multi.id for share of o;
      if not public.invox_multipart_complete(v_multi.id) then raise exception 'Multipart upload incomplete' using errcode='22023';end if;
      v_when:=clock_timestamp();
      insert into public.invox_installer_history(platform,version,file_name,size,kind,path,multipart_upload_id,sha256,published_at,action)
        values(v_platform,v_file_version,v_multi.file_name,v_multi.size,'multipart',null,v_multi.id,v_multi.sha256,v_when,'published') returning id into v_history;
      insert into public.invox_installers(platform,path,file_name,size,version,multipart_upload_id,sha256,updated_at,current_history_id)
        values(v_platform,null,v_multi.file_name,v_multi.size,v_file_version,v_multi.id,v_multi.sha256,v_when,v_history)
        on conflict(platform) do update set path=null,file_name=excluded.file_name,size=excluded.size,version=excluded.version,multipart_upload_id=excluded.multipart_upload_id,sha256=excluded.sha256,updated_at=excluded.updated_at,current_history_id=excluded.current_history_id;
      update public.invox_multipart_uploads set status='published',updated_at=clock_timestamp() where id=v_multi.id;
    else
      select * into v_single from public.invox_uploads where path=v_file->>'path' for update;
      if not found or v_size>52428800 or v_single.created_by is distinct from p_admin_id or v_single.platform is distinct from v_platform or v_single.file_name is distinct from(v_file->>'fileName')
        or v_single.size is distinct from v_size then raise exception 'Installer manifest mismatch' using errcode='22023';end if;
      v_when:=clock_timestamp();
      insert into public.invox_installer_history(platform,version,file_name,size,kind,path,multipart_upload_id,sha256,published_at,action)
        values(v_platform,v_file_version,v_single.file_name,v_single.size,'legacy',v_single.path,null,null,v_when,'published') returning id into v_history;
      insert into public.invox_installers(platform,path,file_name,size,version,multipart_upload_id,sha256,updated_at,current_history_id)
        values(v_platform,v_single.path,v_single.file_name,v_single.size,v_file_version,null,null,v_when,v_history)
        on conflict(platform) do update set path=excluded.path,file_name=excluded.file_name,size=excluded.size,version=excluded.version,multipart_upload_id=null,sha256=null,updated_at=excluded.updated_at,current_history_id=excluded.current_history_id;
      update public.invox_uploads set published=true where path=v_single.path;
    end if;
    if v_old is not null and v_old is distinct from(case when v_file->>'kind'='multipart' then v_multi.id else null end) then
      update public.invox_multipart_uploads set status='retired',cleanup_after=greatest(clock_timestamp()+interval '1 hour 5 minutes',coalesce(last_ticket_at,created_at)+interval '25 hours',
        coalesce((select max(expires_at)+interval '5 minutes' from public.invox_multipart_downloads where upload_id=v_old),clock_timestamp())) where id=v_old;
    end if;
  end loop;
  update public.invox_site_settings set version=p_version,release_notes=p_release_notes,updated_at=clock_timestamp() where id=true;
end; $$;

revoke all on function public.invox_publish_release(text,text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.invox_publish_release(text,text,jsonb,uuid) to service_role;
commit;

-- Administration only: no public feed or game delivery channel is installed.
begin;
create table public.invox_game_notices(
  id uuid primary key,
  title text not null check(char_length(title) between 1 and 100 and title=btrim(title) and title!~'[[:cntrl:]]'),
  message text not null check(char_length(message) between 1 and 1200 and message=btrim(message)),
  kind text not null check(kind in('info','update','maintenance')),
  duration_seconds integer not null check(duration_seconds between 5 and 60),
  target text not null default 'lobby' check(target='lobby'),
  status text not null check(status in('draft','published','archived')),
  revision integer not null check(revision between 1 and 2147483647),
  created_at timestamptz not null,updated_at timestamptz not null,
  published_at timestamptz,archived_at timestamptz,
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  check((status='draft' and published_at is null and archived_at is null)
    or(status='published' and published_at is not null and archived_at is null)
    or(status='archived' and archived_at is not null))
);
create index invox_game_notices_recent_idx on public.invox_game_notices(updated_at desc,id desc);
alter table public.invox_game_notices enable row level security;
revoke all on public.invox_game_notices from public,anon,authenticated,service_role;
grant select,insert,update on public.invox_game_notices to service_role;

create function public.invox_game_notice_output(p_notice public.invox_game_notices) returns jsonb
language sql stable security invoker set search_path='' as $$
  select jsonb_build_object('id',p_notice.id,'revision',p_notice.revision,'title',p_notice.title,'message',p_notice.message,
    'kind',p_notice.kind,'durationSeconds',p_notice.duration_seconds,'target',p_notice.target,'status',p_notice.status,
    'createdAt',p_notice.created_at,'updatedAt',p_notice.updated_at,'publishedAt',p_notice.published_at,'archivedAt',p_notice.archived_at);
$$;
create function public.invox_game_notices_list(p_admin_id uuid,p_limit integer default 100) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_result jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_limit is null or p_limit not between 1 and 100 then raise exception 'Invalid notices limit' using errcode='22023';end if;
  with selected as(select n as notice from public.invox_game_notices n order by updated_at desc,id desc limit p_limit)
  select coalesce(jsonb_agg(public.invox_game_notice_output(notice) order by(notice).updated_at desc,(notice).id desc),'[]'::jsonb)
    into v_result from selected;
  return v_result;
end; $$;

create function public.invox_guard_game_notice() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  -- Auth account deletion may clear audit references without changing the notice.
  if (to_jsonb(new)-'created_by'-'updated_by') is not distinct from(to_jsonb(old)-'created_by'-'updated_by')
    and(new.created_by is not distinct from old.created_by or new.created_by is null)
    and(new.updated_by is not distinct from old.updated_by or new.updated_by is null) then return new;end if;
  if new.id is distinct from old.id or new.target is distinct from old.target or new.created_at is distinct from old.created_at
    or new.created_by is distinct from old.created_by or new.revision<>old.revision+1 then
    raise exception 'invox_notice_conflict' using errcode='40001';end if;
  if old.status='archived' or(old.status='published' and(new.status<>'archived'
    or row(new.title,new.message,new.kind,new.duration_seconds,new.published_at)
      is distinct from row(old.title,old.message,old.kind,old.duration_seconds,old.published_at))) then
    raise exception 'invox_notice_conflict' using errcode='40001';end if;
  return new;
end; $$;
create trigger invox_game_notice_guard before update on public.invox_game_notices
for each row execute function public.invox_guard_game_notice();

create or replace function invox_private.emit_invalidation(p_scope text,p_site boolean default false) returns void
language plpgsql security invoker set search_path='' as $$
begin
  if p_scope is null or p_scope not in('feedback','analytics','settings','installers','notices','all') or p_site is null
    or(p_site and p_scope not in('settings','installers')) then
    raise exception 'Invalid INVOX notification scope' using errcode='22023';end if;
  begin
    perform realtime.send(jsonb_build_object('scope',p_scope),'invalidate','invox:admin',true);
  exception when others then raise warning 'INVOX realtime notification unavailable';end;
  if p_site then
    begin perform realtime.send(jsonb_build_object('scope',p_scope),'invalidate','invox:site',false);
    exception when others then raise warning 'INVOX realtime notification unavailable';end;
  end if;
end; $$;
create function invox_private.notify_game_notices() returns trigger
language plpgsql security invoker set search_path='' as $$
begin perform invox_private.emit_invalidation('notices');return null;end; $$;
create trigger invox_game_notices_realtime after insert or update on public.invox_game_notices
for each row execute function invox_private.notify_game_notices();

create function public.invox_save_game_notice(p_admin_id uuid,p_id uuid,p_expected_revision integer,p_title text,p_message text,p_kind text,p_duration_seconds integer,p_publish boolean default false) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_notice public.invox_game_notices%rowtype;v_now timestamptz;v_same boolean;v_target_status text;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_id is null or p_expected_revision is null or p_expected_revision not between 0 and 2147483646 or p_title is null
    or char_length(p_title) not between 1 and 100 or p_title<>btrim(p_title) or p_title~'[[:cntrl:]]' or p_message is null
    or char_length(p_message) not between 1 and 1200 or p_message<>btrim(p_message) or p_kind is null or p_kind not in('info','update','maintenance')
    or p_duration_seconds is null or p_duration_seconds not between 5 and 60 or p_publish is null then
    raise exception 'Invalid game notice' using errcode='22023';end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('invox-game-notice:'||p_id::text,0));
  select * into v_notice from public.invox_game_notices where id=p_id for update;
  v_target_status:=case when p_publish then 'published' else 'draft' end;
  if found then
    v_same:=row(v_notice.title,v_notice.message,v_notice.kind,v_notice.duration_seconds)
      is not distinct from row(p_title,p_message,p_kind,p_duration_seconds);
    -- An exact retry never emits another notification or changes timestamps.
    if v_same and v_notice.status=v_target_status and(p_expected_revision>0 or v_notice.created_by=p_admin_id) then
      return jsonb_build_object('notice',public.invox_game_notice_output(v_notice),'notices',public.invox_game_notices_list(p_admin_id));end if;
    if v_notice.status<>'draft' or v_notice.revision<>p_expected_revision or v_notice.revision>=2147483647 then
      raise exception 'invox_notice_conflict' using errcode='40001';end if;
    v_now:=clock_timestamp();
    update public.invox_game_notices set title=p_title,message=p_message,kind=p_kind,duration_seconds=p_duration_seconds,
      status=v_target_status,revision=revision+1,updated_at=v_now,updated_by=p_admin_id,published_at=case when p_publish then v_now else null end
      where id=p_id returning * into v_notice;
  else
    if p_expected_revision<>0 then raise exception 'Game notice not found' using errcode='P0002';end if;
    v_now:=clock_timestamp();
    insert into public.invox_game_notices(id,title,message,kind,duration_seconds,status,revision,created_at,updated_at,published_at,created_by,updated_by)
      values(p_id,p_title,p_message,p_kind,p_duration_seconds,v_target_status,1,v_now,v_now,case when p_publish then v_now else null end,p_admin_id,p_admin_id)
      returning * into v_notice;
  end if;
  return jsonb_build_object('notice',public.invox_game_notice_output(v_notice),'notices',public.invox_game_notices_list(p_admin_id));
end; $$;

create function public.invox_transition_game_notice(p_admin_id uuid,p_id uuid,p_expected_revision integer,p_action text) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_notice public.invox_game_notices%rowtype;v_status text;v_now timestamptz;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_id is null or p_expected_revision is null or p_expected_revision not between 1 and 2147483646 or p_action is null or p_action not in('publish','archive') then
    raise exception 'Invalid game notice transition' using errcode='22023';end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('invox-game-notice:'||p_id::text,0));
  select * into v_notice from public.invox_game_notices where id=p_id for update;
  if not found then raise exception 'Game notice not found' using errcode='P0002';end if;
  v_status:=case when p_action='publish' then 'published' else 'archived' end;
  if v_notice.status=v_status then
    return jsonb_build_object('notice',public.invox_game_notice_output(v_notice),'notices',public.invox_game_notices_list(p_admin_id));end if;
  if v_notice.status='archived' or(p_action='publish' and v_notice.status<>'draft') or v_notice.revision<>p_expected_revision or v_notice.revision>=2147483647 then
    raise exception 'invox_notice_conflict' using errcode='40001';end if;
  v_now:=clock_timestamp();
  update public.invox_game_notices set status=v_status,revision=revision+1,updated_at=v_now,updated_by=p_admin_id,
    published_at=case when p_action='publish' then v_now else published_at end,
    archived_at=case when p_action='archive' then v_now else null end where id=p_id returning * into v_notice;
  return jsonb_build_object('notice',public.invox_game_notice_output(v_notice),'notices',public.invox_game_notices_list(p_admin_id));
end; $$;

revoke all on function public.invox_game_notice_output(public.invox_game_notices),public.invox_game_notices_list(uuid,integer),
  public.invox_guard_game_notice(),public.invox_save_game_notice(uuid,uuid,integer,text,text,text,integer,boolean),
  public.invox_transition_game_notice(uuid,uuid,integer,text),invox_private.notify_game_notices() from public,anon,authenticated,service_role;
grant execute on function public.invox_game_notice_output(public.invox_game_notices),public.invox_game_notices_list(uuid,integer),
  public.invox_guard_game_notice(),public.invox_save_game_notice(uuid,uuid,integer,text,text,text,integer,boolean),
  public.invox_transition_game_notice(uuid,uuid,integer,text),invox_private.notify_game_notices() to service_role;
-- CREATE OR REPLACE keeps these grants; restate them explicitly for the snapshot.
revoke all on function invox_private.emit_invalidation(text,boolean) from public,anon,authenticated;
grant execute on function invox_private.emit_invalidation(text,boolean) to service_role;
commit;

-- Universal grants and bounded-use codes authorize distinct logical downloads.
begin;
alter table public.invox_site_settings
  add column download_universal_enabled boolean not null default true,
  add column download_mode_generation bigint not null default 1 check(download_mode_generation>0),
  drop constraint invox_private_requires_password;
alter table public.invox_site_settings add constraint invox_private_access_gate check(
  visibility<>'private' or not download_universal_enabled or coalesce(char_length(download_password_hash),0)>=32);
create or replace function public.invox_bump_download_access() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if new.visibility is distinct from old.visibility then new.download_mode_generation:=old.download_mode_generation+1;end if;
  if new.visibility is distinct from old.visibility or new.download_password_hash is distinct from old.download_password_hash
    or new.download_universal_enabled is distinct from old.download_universal_enabled then
    new.download_access_generation:=old.download_access_generation+1;
  end if;
  return new;
end; $$;
drop trigger invox_download_access_revision on public.invox_site_settings;
create trigger invox_download_access_revision before update of visibility,download_password_hash,download_universal_enabled on public.invox_site_settings
for each row execute function public.invox_bump_download_access();
alter table public.invox_download_sessions add column access_generation bigint;
update public.invox_download_sessions set access_generation=(select download_access_generation from public.invox_site_settings where id=true);
alter table public.invox_download_sessions alter column access_generation set not null;
alter table public.invox_download_sessions add constraint invox_session_generation_check check(access_generation>0);
create function public.invox_issue_universal_session(p_token_hash text,p_password_fingerprint text,p_access_generation bigint) returns timestamptz
language plpgsql security invoker set search_path='' as $$
declare s public.invox_site_settings%rowtype;v_now timestamptz:=clock_timestamp();v_expiry timestamptz:=v_now+interval '30 days';
begin
  if p_token_hash is null or p_token_hash!~'^[a-f0-9]{64}$' or p_password_fingerprint is null or p_password_fingerprint!~'^[a-f0-9]{64}$' then
    raise exception 'Invalid session hashes' using errcode='22023';end if;
  select * into strict s from public.invox_site_settings where id=true for share;
  if s.visibility<>'private' or not s.download_universal_enabled or s.download_access_generation is distinct from p_access_generation then
    raise exception 'invox_universal_changed';end if;
  insert into public.invox_download_sessions(token_hash,password_fingerprint,access_generation,created_at,expires_at)
    values(p_token_hash,p_password_fingerprint,p_access_generation,v_now,v_expiry);
  delete from public.invox_download_sessions where token_hash in(select token_hash from public.invox_download_sessions where expires_at<=v_now order by expires_at limit 1000);
  return v_expiry;
end; $$;
create or replace function public.invox_create_download_session(p_token_hash text,p_password_fingerprint text) returns timestamptz
language plpgsql security invoker set search_path='' as $$
begin return public.invox_issue_universal_session(p_token_hash,p_password_fingerprint,(select download_access_generation from public.invox_site_settings where id=true));end; $$;
create function public.invox_authorize_universal_legacy(p_access_generation bigint,p_platform text) returns boolean
language plpgsql security invoker set search_path='' as $$
declare s public.invox_site_settings%rowtype;
begin
  select * into strict s from public.invox_site_settings where id=true for share;
  if s.visibility<>'private' or not s.download_universal_enabled or s.download_access_generation is distinct from p_access_generation then raise exception 'invox_universal_changed';end if;
  return public.invox_record_analytics('download',null,p_platform);
end; $$;
create table public.invox_download_codes(
  id uuid primary key,code_hash text not null unique check(code_hash~'^[a-f0-9]{64}$'),
  label text not null default '' check(char_length(label)<=80 and label=btrim(label) and label!~'[[:cntrl:]]'),
  max_uses integer not null check(max_uses between 1 and 1000),used_count integer not null default 0 check(used_count>=0 and used_count<=max_uses),
  valid_for_hours integer check(valid_for_hours between 1 and 8760),created_at timestamptz not null,expires_at timestamptz,revoked_at timestamptz,
  created_by uuid references auth.users(id) on delete set null,
  check((valid_for_hours is null and expires_at is null) or(valid_for_hours is not null and expires_at>created_at))
);
create index invox_download_codes_recent_idx on public.invox_download_codes(created_at desc,id desc);
alter table public.invox_download_codes enable row level security;
revoke all on public.invox_download_codes from public,anon,authenticated,service_role;
grant select,insert,update on public.invox_download_codes to service_role;
create function public.invox_download_code_output(p_code public.invox_download_codes) returns jsonb
language sql stable security invoker set search_path='' as $$
  select jsonb_build_object('id',p_code.id,'label',p_code.label,'maxUses',p_code.max_uses,'usedCount',p_code.used_count,
    'remainingUses',greatest(0,p_code.max_uses-p_code.used_count),'createdAt',p_code.created_at,'expiresAt',p_code.expires_at,'revokedAt',p_code.revoked_at,
    'status',case when p_code.revoked_at is not null then 'revoked' when p_code.expires_at<=statement_timestamp() then 'expired'
      when p_code.used_count>=p_code.max_uses then 'exhausted' else 'active' end);
$$;
create function public.invox_download_codes_list(p_admin_id uuid,p_limit integer default 100) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_result jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_limit is null or p_limit not between 1 and 100 then raise exception 'Invalid code list limit' using errcode='22023';end if;
  with selected as(select c as entry from public.invox_download_codes c order by created_at desc,id desc limit p_limit)
  select coalesce(jsonb_agg(public.invox_download_code_output(entry) order by(entry).created_at desc,(entry).id desc),'[]'::jsonb) into v_result from selected;
  return v_result;
end; $$;
create function public.invox_create_download_code(p_admin_id uuid,p_id uuid,p_code_hash text,p_label text,p_max_uses integer,p_valid_for_hours integer default null) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare c public.invox_download_codes%rowtype;v_now timestamptz;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_id is null or p_code_hash is null or p_code_hash!~'^[a-f0-9]{64}$' or p_label is null or char_length(p_label)>80 or p_label<>btrim(p_label) or p_label~'[[:cntrl:]]'
    or p_max_uses is null or p_max_uses not between 1 and 1000 or(p_valid_for_hours is not null and p_valid_for_hours not between 1 and 8760) then
    raise exception 'Invalid download code' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('invox-code-create:'||p_id::text,0));
  select * into c from public.invox_download_codes where id=p_id for update;
  if found then
    if c.code_hash is distinct from p_code_hash or c.label is distinct from p_label or c.max_uses is distinct from p_max_uses or c.valid_for_hours is distinct from p_valid_for_hours then
      raise exception 'invox_code_creation_conflict';end if;
  else
    v_now:=clock_timestamp();
    insert into public.invox_download_codes(id,code_hash,label,max_uses,valid_for_hours,created_at,expires_at,created_by)
      values(p_id,p_code_hash,p_label,p_max_uses,p_valid_for_hours,v_now,case when p_valid_for_hours is not null then v_now+make_interval(hours=>p_valid_for_hours) else null end,p_admin_id)
      returning * into c;
  end if;
  return jsonb_build_object('entry',public.invox_download_code_output(c),'downloadCodes',public.invox_download_codes_list(p_admin_id));
end; $$;
create function public.invox_revoke_download_code(p_admin_id uuid,p_id uuid) returns jsonb
language plpgsql security invoker set search_path='' as $$
begin
  perform public.invox_multipart_admin(p_admin_id);
  update public.invox_download_codes set revoked_at=coalesce(revoked_at,clock_timestamp()) where id=p_id;
  if not found then raise exception 'Download code not found' using errcode='P0002';end if;
  return jsonb_build_object('downloadCodes',public.invox_download_codes_list(p_admin_id));
end; $$;
create function invox_private.notify_download_codes() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if tg_op='INSERT' or row(new.used_count,new.revoked_at) is distinct from row(old.used_count,old.revoked_at) then
    perform invox_private.emit_invalidation('settings');end if;
  return null;
end; $$;
create trigger invox_download_codes_realtime after insert or update on public.invox_download_codes
for each row execute function invox_private.notify_download_codes();
create table public.invox_code_downloads(
  id uuid primary key,code_id uuid not null references public.invox_download_codes(id),
  platform text not null check(platform in('windows','macos','android')),
  installer jsonb not null check(jsonb_typeof(installer)='object' and installer->>'platform'=platform),
  mode_generation bigint not null check(mode_generation>0),
  created_at timestamptz not null,expires_at timestamptz not null,
  ticket_hash text unique check(ticket_hash~'^[a-f0-9]{64}$'),
  check(expires_at>created_at and expires_at<=created_at+interval '8 hours')
);
create index invox_code_downloads_code_idx on public.invox_code_downloads(code_id,created_at desc);
alter table public.invox_code_downloads enable row level security;
revoke all on public.invox_code_downloads from public,anon,authenticated,service_role;
grant select,insert on public.invox_code_downloads to service_role;
alter table public.invox_multipart_downloads
  add column auth_source text not null default 'standard' check(auth_source in('standard','code')),
  add column mode_generation bigint,
  add column code_attempt_id uuid references public.invox_code_downloads(id),
  add constraint invox_multipart_authorization_kind check((auth_source='standard' and code_attempt_id is null)
    or(auth_source='code' and code_attempt_id is not null and mode_generation is not null and mode_generation>0));

create function public.invox_code_download_result(p_attempt public.invox_code_downloads) returns jsonb
language sql stable security invoker set search_path='' as $$
  select case when p_attempt.installer->>'multipart_upload_id' is not null then
    jsonb_build_object('kind','multipart','fileName',p_attempt.installer->>'file_name','size',(p_attempt.installer->>'size')::bigint,
      'sha256',p_attempt.installer->>'sha256','expiresAt',p_attempt.expires_at,
      'parts',(select jsonb_agg(jsonb_build_object('index',part_index,'size',size,'sha256',sha256) order by part_index)
        from public.invox_multipart_parts where upload_id=(p_attempt.installer->>'multipart_upload_id')::uuid))
  else jsonb_build_object('kind','legacy','fileName',p_attempt.installer->>'file_name','expiresAt',p_attempt.expires_at) end;
$$;
create function public.invox_prepare_code_download(p_code_hash text,p_request_id uuid,p_platform text) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare s public.invox_site_settings%rowtype;c public.invox_download_codes%rowtype;a public.invox_code_downloads%rowtype;i jsonb;p jsonb;
begin
  if p_code_hash is null or p_code_hash!~'^[a-f0-9]{64}$' or p_request_id is null or p_platform is null or p_platform not in('windows','macos','android') then
    raise exception 'Invalid code download' using errcode='22023';end if;
  select * into strict s from public.invox_site_settings where id=true;
  if s.visibility<>'private' then raise exception 'invox_download_mode_changed';end if;
  select * into c from public.invox_download_codes where code_hash=p_code_hash;
  if not found then raise exception 'invox_invalid_code';end if;
  select * into a from public.invox_code_downloads where id=p_request_id;
  if found then
    if a.code_id<>c.id or a.platform<>p_platform then raise exception 'invox_code_attempt_conflict';end if;
    if a.expires_at<=statement_timestamp() or a.mode_generation<>s.download_mode_generation then raise exception 'invox_download_ticket_expired';end if;
    i:=a.installer;
  else
    if c.revoked_at is not null then raise exception 'invox_code_revoked';end if;
    if c.expires_at<=statement_timestamp() then raise exception 'invox_code_expired';end if;
    if c.used_count>=c.max_uses then raise exception 'invox_code_exhausted';end if;
    select jsonb_build_object('platform',platform,'path',path,'file_name',file_name,'size',size,'version',version,
      'multipart_upload_id',multipart_upload_id,'sha256',sha256) into i from public.invox_installers where platform=p_platform;
    if i is null then raise exception 'Installer unavailable' using errcode='P0002';end if;
  end if;
  if i->>'multipart_upload_id' is not null then
    select jsonb_build_object('path',path,'index',part_index,'size',size,'sha256',sha256) into p from public.invox_multipart_parts
      where upload_id=(i->>'multipart_upload_id')::uuid and part_index=0;
    if p is null then raise exception 'Installer unavailable' using errcode='P0002';end if;
  end if;
  return jsonb_build_object('committed',a.id is not null,'codeId',c.id,'requestId',p_request_id,'modeGeneration',s.download_mode_generation,
    'installer',i,'firstPart',p,'ticketHash',a.ticket_hash,'expiresAt',a.expires_at);
end; $$;
create function public.invox_commit_code_download(p_code_hash text,p_request_id uuid,p_platform text,p_mode_generation bigint,p_installer jsonb,p_ticket_hash text default null) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare s public.invox_site_settings%rowtype;c public.invox_download_codes%rowtype;a public.invox_code_downloads%rowtype;i jsonb;v_now timestamptz;v_minted jsonb;
begin
  if p_code_hash is null or p_code_hash!~'^[a-f0-9]{64}$' or p_request_id is null or p_platform is null or p_platform not in('windows','macos','android')
    or p_mode_generation is null or p_installer is null or jsonb_typeof(p_installer)<>'object' then raise exception 'Invalid code download' using errcode='22023';end if;
  select * into strict s from public.invox_site_settings where id=true for share;
  if s.visibility<>'private' or s.download_mode_generation<>p_mode_generation then raise exception 'invox_download_mode_changed';end if;
  perform pg_advisory_xact_lock(hashtextextended('invox-code-attempt:'||p_request_id::text,0));
  select * into c from public.invox_download_codes where code_hash=p_code_hash for update;
  if not found then raise exception 'invox_invalid_code';end if;
  select * into a from public.invox_code_downloads where id=p_request_id;
  if found then
    if a.code_id<>c.id or a.platform<>p_platform or a.installer is distinct from p_installer then raise exception 'invox_code_attempt_conflict';end if;
    if a.expires_at<=clock_timestamp() or a.mode_generation<>s.download_mode_generation then raise exception 'invox_download_ticket_expired';end if;
    if a.ticket_hash is distinct from p_ticket_hash then raise exception 'invox_code_attempt_conflict';end if;
    return public.invox_code_download_result(a);
  end if;
  if c.revoked_at is not null then raise exception 'invox_code_revoked';end if;
  if c.expires_at<=clock_timestamp() then raise exception 'invox_code_expired';end if;
  if c.used_count>=c.max_uses then raise exception 'invox_code_exhausted';end if;
  select jsonb_build_object('platform',platform,'path',path,'file_name',file_name,'size',size,'version',version,
    'multipart_upload_id',multipart_upload_id,'sha256',sha256) into i from public.invox_installers where platform=p_platform for share;
  if i is null then raise exception 'Installer unavailable' using errcode='P0002';end if;
  if i is distinct from p_installer then raise exception 'invox_download_changed';end if;
  if i->>'multipart_upload_id' is not null then
    if p_ticket_hash is null or p_ticket_hash!~'^[a-f0-9]{64}$' or not public.invox_multipart_complete((i->>'multipart_upload_id')::uuid) then
      raise exception 'Installer unavailable' using errcode='P0002';end if;
  else
    if p_ticket_hash is not null then raise exception 'Invalid legacy ticket' using errcode='22023';end if;
    perform id from storage.objects where bucket_id='invox-installers' and name=i->>'path' and(metadata->>'size')::bigint=(i->>'size')::bigint for share;
    if not found then raise exception 'Installer unavailable' using errcode='P0002';end if;
  end if;
  v_now:=clock_timestamp();
  insert into public.invox_code_downloads(id,code_id,platform,installer,mode_generation,created_at,expires_at,ticket_hash)
    values(p_request_id,c.id,p_platform,i,s.download_mode_generation,v_now,v_now+interval '8 hours',p_ticket_hash) returning * into a;
  if i->>'multipart_upload_id' is not null then
    v_minted:=public.invox_mint_multipart_download((i->>'multipart_upload_id')::uuid,p_ticket_hash,s.download_access_generation,false,null);
    update public.invox_multipart_downloads set auth_source='code',mode_generation=s.download_mode_generation,code_attempt_id=p_request_id where token_hash=p_ticket_hash;
  else
    if not public.invox_record_analytics('download',null,p_platform) then raise exception 'Code download counter unavailable';end if;
  end if;
  update public.invox_download_codes set used_count=used_count+1 where id=c.id;
  return public.invox_code_download_result(a);
end; $$;
create function public.invox_multipart_ticket_valid(p_ticket public.invox_multipart_downloads) returns boolean
language plpgsql stable security invoker set search_path='' as $$
declare s public.invox_site_settings%rowtype;v_status text;
begin
  if p_ticket.token_hash is null or p_ticket.expires_at<=statement_timestamp() then return false;end if;
  select * into strict s from public.invox_site_settings where id=true;
  if p_ticket.auth_source='code' then
    if s.visibility<>'private' or p_ticket.mode_generation is distinct from s.download_mode_generation or not exists(
      select 1 from public.invox_code_downloads a where a.id=p_ticket.code_attempt_id and a.ticket_hash=p_ticket.token_hash
      and a.mode_generation=s.download_mode_generation and a.expires_at>statement_timestamp()
      and(a.installer->>'multipart_upload_id')::uuid=p_ticket.upload_id) then return false;end if;
  elsif p_ticket.access_generation is distinct from s.download_access_generation then return false;end if;
  select status into v_status from public.invox_multipart_uploads where id=p_ticket.upload_id;
  return case when p_ticket.is_preview then v_status='ready' and exists(select 1 from public.invox_admins where user_id=p_ticket.created_by and enabled)
    else v_status in('published','retired') end;
end; $$;
create or replace function public.invox_download_multipart_part(p_token_hash text,p_index integer) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare t public.invox_multipart_downloads%rowtype;v_part jsonb;
begin
  select * into t from public.invox_multipart_downloads where token_hash=p_token_hash;
  if not public.invox_multipart_ticket_valid(t) then raise exception 'invox_download_ticket_expired';end if;
  select jsonb_build_object('uploadId',t.upload_id,'path',p.path,'index',p.part_index,'size',p.size,'sha256',p.sha256) into v_part
    from public.invox_multipart_parts p join storage.objects o on o.bucket_id='invox-installer-parts' and o.name=p.path
    where p.upload_id=t.upload_id and p.part_index=p_index and p.verified_at is not null and p.verified_sha256=p.sha256
      and o.id=p.verified_object_id and o.version=p.verified_object_version and(o.metadata->>'size')::bigint=p.size;
  if v_part is null then raise exception 'Installer part unavailable' using errcode='P0002';end if;
  return v_part;
end; $$;
create or replace function public.invox_count_multipart_download(p_token_hash text) returns boolean
language plpgsql security invoker set search_path='' as $$
declare t public.invox_multipart_downloads%rowtype;v_platform text;
begin
  perform id from public.invox_site_settings where id=true for share;
  select * into t from public.invox_multipart_downloads where token_hash=p_token_hash for update;
  if not public.invox_multipart_ticket_valid(t) then raise exception 'invox_download_ticket_expired';end if;
  if t.counted_at is null then
    select platform into strict v_platform from public.invox_multipart_uploads where id=t.upload_id;
    if not t.is_preview and not public.invox_record_analytics('download',null,v_platform) then raise exception 'Download counter unavailable';end if;
    update public.invox_multipart_downloads set counted_at=clock_timestamp() where token_hash=p_token_hash;
  end if;
  return true;
end; $$;
create or replace function invox_private.notify_settings() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if tg_op='UPDATE' then
    if row(new.visibility,new.download_password_hash,new.download_universal_enabled,new.version,new.release_notes)
      is distinct from row(old.visibility,old.download_password_hash,old.download_universal_enabled,old.version,old.release_notes) then
      perform invox_private.emit_invalidation('settings',true);end if;
    if row(new.analytics_generation,new.analytics_started_at) is distinct from row(old.analytics_generation,old.analytics_started_at) then
      perform invox_private.emit_invalidation('analytics');end if;
  else
    perform invox_private.emit_invalidation('settings',true);perform invox_private.emit_invalidation('analytics');
  end if;
  return null;
end; $$;
do $$ declare f regprocedure;begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=any(array[
    'invox_bump_download_access','invox_issue_universal_session','invox_authorize_universal_legacy','invox_create_download_session','invox_download_code_output','invox_download_codes_list',
    'invox_create_download_code','invox_revoke_download_code','invox_code_download_result','invox_prepare_code_download','invox_commit_code_download',
    'invox_multipart_ticket_valid','invox_download_multipart_part','invox_count_multipart_download']) loop
    execute format('revoke all on function %s from public,anon,authenticated',f);
    execute format('grant execute on function %s to service_role',f);
  end loop;
end; $$;
revoke all on function invox_private.notify_download_codes() from public,anon,authenticated;
grant execute on function invox_private.notify_download_codes() to service_role;
commit;

-- Atomic, idempotent batches contain metadata and hashes only.
begin;
create table public.invox_download_code_batches(
  id uuid primary key,
  label text not null check(char_length(label)<=80 and label=btrim(label) and label!~'[[:cntrl:]]'),
  code_count integer not null check(code_count between 1 and 100),
  max_uses integer not null check(max_uses between 1 and 1000),
  valid_for_hours integer check(valid_for_hours between 1 and 8760),
  code_manifest jsonb not null check(jsonb_typeof(code_manifest)='array' and jsonb_array_length(code_manifest)=code_count),
  created_at timestamptz not null,
  created_by uuid references auth.users(id) on delete set null
);
alter table public.invox_download_code_batches enable row level security;
revoke all on public.invox_download_code_batches from public,anon,authenticated,service_role;
grant select,insert on public.invox_download_code_batches to service_role;
create function public.invox_create_download_codes(p_admin_id uuid,p_id uuid,p_label text,p_count integer,p_max_uses integer,p_valid_for_hours integer,p_codes jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare b public.invox_download_code_batches%rowtype;v_now timestamptz;v_item jsonb;v_entries jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_id is null or p_label is null or char_length(p_label)>80 or p_label<>btrim(p_label) or p_label~'[[:cntrl:]]'
    or p_count is null or p_count not between 1 and 100 or p_max_uses is null or p_max_uses not between 1 and 1000
    or(p_valid_for_hours is not null and p_valid_for_hours not between 1 and 8760)
    or p_codes is null or jsonb_typeof(p_codes)<>'array' then raise exception 'Invalid code batch' using errcode='22023';end if;
  if jsonb_array_length(p_codes)<>p_count or exists(select 1 from jsonb_array_elements(p_codes) e where jsonb_typeof(e)<>'object'
      or e->>'id' is null or e->>'id'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
      or e->>'hash' is null or e->>'hash'!~'^[a-f0-9]{64}$' or e- 'id'- 'hash'<>'{}'::jsonb)
    or(select count(distinct e->>'id') from jsonb_array_elements(p_codes) e)<>p_count
    or(select count(distinct e->>'hash') from jsonb_array_elements(p_codes) e)<>p_count then
    raise exception 'Invalid code batch manifest' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('invox-code-batch:'||p_id::text,0));
  select * into b from public.invox_download_code_batches where id=p_id;
  if found then
    if b.label is distinct from p_label or b.code_count is distinct from p_count or b.max_uses is distinct from p_max_uses
      or b.valid_for_hours is distinct from p_valid_for_hours or b.code_manifest is distinct from p_codes then raise exception 'invox_code_creation_conflict';end if;
  else
    -- The same child ID cannot be attached to a legacy request or another batch.
    -- Deterministic lock order also avoids deadlocks between overlapping manifests.
    for v_item in select value from jsonb_array_elements(p_codes) order by value->>'id' loop
      perform pg_advisory_xact_lock(hashtextextended('invox-code-create:'||(v_item->>'id'),0));
    end loop;
    if exists(select 1 from public.invox_download_codes c join jsonb_array_elements(p_codes) e on c.id=(e->>'id')::uuid or c.code_hash=e->>'hash') then
      raise exception 'invox_code_creation_conflict';end if;
    v_now:=clock_timestamp();
    insert into public.invox_download_code_batches(id,label,code_count,max_uses,valid_for_hours,code_manifest,created_at,created_by)
      values(p_id,p_label,p_count,p_max_uses,p_valid_for_hours,p_codes,v_now,p_admin_id) returning * into b;
    begin
      insert into public.invox_download_codes(id,code_hash,label,max_uses,valid_for_hours,created_at,expires_at,created_by)
      select e.id,e.hash,p_label,p_max_uses,p_valid_for_hours,v_now,
        case when p_valid_for_hours is not null then v_now+make_interval(hours=>p_valid_for_hours) else null end,p_admin_id
      from jsonb_to_recordset(p_codes) as e(id uuid,hash text);
    exception when unique_violation then raise exception 'invox_code_creation_conflict';end;
  end if;
  select jsonb_agg(public.invox_download_code_output(c) order by e.ordinality) into v_entries
    from jsonb_array_elements(b.code_manifest) with ordinality e(value,ordinality)
    join public.invox_download_codes c on c.id=(e.value->>'id')::uuid and c.code_hash=e.value->>'hash';
  if v_entries is null or jsonb_array_length(v_entries)<>p_count then raise exception 'Code batch incomplete';end if;
  return jsonb_build_object('entries',v_entries,'downloadCodes',public.invox_download_codes_list(p_admin_id));
end; $$;
revoke all on function public.invox_create_download_codes(uuid,uuid,text,integer,integer,integer,jsonb) from public,anon,authenticated;
grant execute on function public.invox_create_download_codes(uuid,uuid,text,integer,integer,integer,jsonb) to service_role;
-- One private invalidation per statement, including a batch of 100 codes.
drop trigger invox_download_codes_realtime on public.invox_download_codes;
create or replace function invox_private.notify_download_codes() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if tg_op='INSERT' then
    if exists(select 1 from new_codes) then perform invox_private.emit_invalidation('settings');end if;
  elsif exists(select 1 from new_codes n join old_codes o using(id)
    where row(n.used_count,n.revoked_at) is distinct from row(o.used_count,o.revoked_at)) then
    perform invox_private.emit_invalidation('settings');
  end if;
  return null;
end; $$;
create trigger invox_download_codes_insert_realtime after insert on public.invox_download_codes
referencing new table as new_codes for each statement execute function invox_private.notify_download_codes();
create trigger invox_download_codes_update_realtime after update on public.invox_download_codes
referencing old table as old_codes new table as new_codes for each statement execute function invox_private.notify_download_codes();
revoke all on function invox_private.notify_download_codes() from public,anon,authenticated;
grant execute on function invox_private.notify_download_codes() to service_role;
commit;

-- Recoverable six-character tokens: only hashes, format and derivation nonce persist.
begin;
alter table public.invox_download_codes
  add column code_format smallint not null default 0 check(code_format in(0,1)),
  add column derivation_nonce integer not null default 0 check(derivation_nonce between 0 and 1024);
create index invox_download_codes_unused_short_idx on public.invox_download_codes(created_at,id)
  where code_format=1 and used_count=0 and revoked_at is null;
create or replace function public.invox_download_code_output(p_code public.invox_download_codes) returns jsonb
language sql stable security invoker set search_path='' as $$
  select jsonb_build_object('id',p_code.id,'label',p_code.label,'maxUses',p_code.max_uses,'usedCount',p_code.used_count,
    'remainingUses',greatest(0,p_code.max_uses-p_code.used_count),'createdAt',p_code.created_at,'expiresAt',p_code.expires_at,'revokedAt',p_code.revoked_at,
    'codeFormat',case when p_code.code_format=1 then 'short' else 'legacy' end,
    'status',case when p_code.revoked_at is not null then 'revoked' when p_code.expires_at<=statement_timestamp() then 'expired'
      when p_code.used_count>=p_code.max_uses then 'exhausted' else 'active' end);
$$;
create function public.invox_code_secret_metadata(p_code public.invox_download_codes) returns jsonb
language sql stable security invoker set search_path='' as $$
  select jsonb_build_object('entry',public.invox_download_code_output(p_code),'formatVersion',p_code.code_format,
    'nonce',p_code.derivation_nonce,'hash',p_code.code_hash);
$$;
create function public.invox_lookup_code_creation(p_admin_id uuid,p_id uuid,p_label text,p_max_uses integer,p_valid_for_hours integer) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare c public.invox_download_codes%rowtype;
begin
  perform public.invox_multipart_admin(p_admin_id);
  select * into c from public.invox_download_codes where id=p_id;
  if not found then return jsonb_build_object('found',false);end if;
  if c.label is distinct from p_label or c.max_uses is distinct from p_max_uses or c.valid_for_hours is distinct from p_valid_for_hours then raise exception 'invox_code_creation_conflict';end if;
  return jsonb_build_object('found',true,'metadata',public.invox_code_secret_metadata(c));
end; $$;
create function public.invox_batch_secret_metadata(p_batch public.invox_download_code_batches) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_result jsonb;
begin
  select jsonb_agg(public.invox_code_secret_metadata(c) order by e.ordinality) into v_result
    from jsonb_array_elements(p_batch.code_manifest) with ordinality e(value,ordinality)
    join public.invox_download_codes c on c.id=(e.value->>'id')::uuid and c.code_hash=e.value->>'hash';
  if v_result is null or jsonb_array_length(v_result)<>p_batch.code_count then raise exception 'Code batch incomplete';end if;
  return v_result;
end; $$;
create function public.invox_lookup_code_batch(p_admin_id uuid,p_id uuid,p_label text,p_count integer,p_max_uses integer,p_valid_for_hours integer) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare b public.invox_download_code_batches%rowtype;
begin
  perform public.invox_multipart_admin(p_admin_id);
  select * into b from public.invox_download_code_batches where id=p_id;
  if not found then return jsonb_build_object('found',false);end if;
  if b.label is distinct from p_label or b.code_count is distinct from p_count or b.max_uses is distinct from p_max_uses or b.valid_for_hours is distinct from p_valid_for_hours then raise exception 'invox_code_creation_conflict';end if;
  return jsonb_build_object('found',true,'metadata',public.invox_batch_secret_metadata(b));
end; $$;
create function public.invox_create_short_code(p_admin_id uuid,p_id uuid,p_code_hash text,p_label text,p_max_uses integer,p_valid_for_hours integer,p_nonce integer) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare c public.invox_download_codes%rowtype;v_now timestamptz;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_id is null or p_code_hash is null or p_code_hash!~'^[a-f0-9]{64}$' or p_label is null or char_length(p_label)>80 or p_label<>btrim(p_label) or p_label~'[[:cntrl:]]'
    or p_max_uses is null or p_max_uses not between 1 and 1000 or(p_valid_for_hours is not null and p_valid_for_hours not between 1 and 8760)
    or p_nonce is null or p_nonce not between 0 and 1024 then raise exception 'Invalid short code' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('invox-code-create:'||p_id::text,0));
  select * into c from public.invox_download_codes where id=p_id;
  if found then
    if c.label is distinct from p_label or c.max_uses is distinct from p_max_uses or c.valid_for_hours is distinct from p_valid_for_hours then raise exception 'invox_code_creation_conflict';end if;
  else
    v_now:=clock_timestamp();
    begin
      insert into public.invox_download_codes(id,code_hash,label,max_uses,valid_for_hours,created_at,expires_at,created_by,code_format,derivation_nonce)
        values(p_id,p_code_hash,p_label,p_max_uses,p_valid_for_hours,v_now,case when p_valid_for_hours is not null then v_now+make_interval(hours=>p_valid_for_hours) else null end,p_admin_id,1,p_nonce) returning * into c;
    exception when unique_violation then raise exception 'invox_code_collision';end;
  end if;
  return jsonb_build_object('metadata',public.invox_code_secret_metadata(c),'downloadCodes',public.invox_download_codes_list(p_admin_id));
end; $$;
create function public.invox_create_short_codes(p_admin_id uuid,p_id uuid,p_label text,p_count integer,p_max_uses integer,p_valid_for_hours integer,p_codes jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare b public.invox_download_code_batches%rowtype;v_now timestamptz;v_item jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_id is null or p_label is null or char_length(p_label)>80 or p_label<>btrim(p_label) or p_label~'[[:cntrl:]]'
    or p_count is null or p_count not between 1 and 100 or p_max_uses is null or p_max_uses not between 1 and 1000
    or(p_valid_for_hours is not null and p_valid_for_hours not between 1 and 8760) then raise exception 'Invalid short code batch' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('invox-code-batch:'||p_id::text,0));
  select * into b from public.invox_download_code_batches where id=p_id;
  if found then
    if b.label is distinct from p_label or b.code_count is distinct from p_count or b.max_uses is distinct from p_max_uses or b.valid_for_hours is distinct from p_valid_for_hours then raise exception 'invox_code_creation_conflict';end if;
  else
    if p_codes is null or jsonb_typeof(p_codes)<>'array' then raise exception 'Invalid short code manifest' using errcode='22023';end if;
    if jsonb_array_length(p_codes)<>p_count or exists(select 1 from jsonb_array_elements(p_codes) e where jsonb_typeof(e)<>'object'
      or e->>'id' is null or e->>'id'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
      or e->>'hash' is null or e->>'hash'!~'^[a-f0-9]{64}$' or not(case when jsonb_typeof(e->'nonce')='number' and(e->>'nonce')~'^[0-9]{1,4}$'
        then(e->>'nonce')::integer between 0 and 1024 else false end) or e-'id'-'hash'-'nonce'<>'{}'::jsonb)
      or(select count(distinct e->>'id') from jsonb_array_elements(p_codes) e)<>p_count then raise exception 'Invalid short code manifest' using errcode='22023';end if;
    if(select count(distinct e->>'hash') from jsonb_array_elements(p_codes) e)<>p_count then raise exception 'invox_code_collision';end if;
    for v_item in select value from jsonb_array_elements(p_codes) order by value->>'id' loop
      perform pg_advisory_xact_lock(hashtextextended('invox-code-create:'||(v_item->>'id'),0));
    end loop;
    if exists(select 1 from public.invox_download_codes c join jsonb_array_elements(p_codes) e on c.id=(e->>'id')::uuid) then raise exception 'invox_code_creation_conflict';end if;
    if exists(select 1 from public.invox_download_codes c join jsonb_array_elements(p_codes) e on c.code_hash=e->>'hash') then raise exception 'invox_code_collision';end if;
    v_now:=clock_timestamp();
    insert into public.invox_download_code_batches(id,label,code_count,max_uses,valid_for_hours,code_manifest,created_at,created_by)
      values(p_id,p_label,p_count,p_max_uses,p_valid_for_hours,p_codes,v_now,p_admin_id) returning * into b;
    begin
      insert into public.invox_download_codes(id,code_hash,label,max_uses,valid_for_hours,created_at,expires_at,created_by,code_format,derivation_nonce)
      select e.id,e.hash,p_label,p_max_uses,p_valid_for_hours,v_now,case when p_valid_for_hours is not null then v_now+make_interval(hours=>p_valid_for_hours) else null end,p_admin_id,1,e.nonce
      from jsonb_to_recordset(p_codes) as e(id uuid,hash text,nonce integer);
    exception when unique_violation then raise exception 'invox_code_collision';end;
  end if;
  return jsonb_build_object('metadata',public.invox_batch_secret_metadata(b),'downloadCodes',public.invox_download_codes_list(p_admin_id));
end; $$;
create function public.invox_admin_code_pool(p_admin_id uuid) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_valid jsonb;v_used jsonb;v_inactive jsonb;v_legacy jsonb;v_totals jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  with selected as(select c as entry from public.invox_download_codes c where code_format=1 and used_count=0 and revoked_at is null
    and(expires_at is null or expires_at>statement_timestamp()) order by created_at,id limit 100)
    select coalesce(jsonb_agg(public.invox_code_secret_metadata(entry) order by(entry).created_at,(entry).id),'[]'::jsonb) into v_valid from selected;
  with selected as(select c as entry from public.invox_download_codes c where code_format=1 and used_count>0 order by created_at desc,id desc limit 100)
    select coalesce(jsonb_agg(public.invox_code_secret_metadata(entry) order by(entry).created_at desc,(entry).id desc),'[]'::jsonb) into v_used from selected;
  with selected as(select c as entry from public.invox_download_codes c where code_format=1 and used_count=0 and(revoked_at is not null or expires_at<=statement_timestamp()) order by created_at desc,id desc limit 100)
    select coalesce(jsonb_agg(public.invox_code_secret_metadata(entry) order by(entry).created_at desc,(entry).id desc),'[]'::jsonb) into v_inactive from selected;
  with selected as(select c as entry from public.invox_download_codes c where code_format=0 order by created_at desc,id desc limit 100)
    select coalesce(jsonb_agg(public.invox_download_code_output(entry) order by(entry).created_at desc,(entry).id desc),'[]'::jsonb) into v_legacy from selected;
  select jsonb_build_object('valid',count(*) filter(where code_format=1 and used_count=0 and revoked_at is null and(expires_at is null or expires_at>statement_timestamp())),
    'used',count(*) filter(where code_format=1 and used_count>0),'inactive',count(*) filter(where code_format=1 and used_count=0 and(revoked_at is not null or expires_at<=statement_timestamp())),
    'legacy',count(*) filter(where code_format=0)) into v_totals from public.invox_download_codes;
  return jsonb_build_object('valid',v_valid,'used',v_used,'inactive',v_inactive,'legacy',v_legacy,'totals',v_totals,'evaluatedAt',statement_timestamp());
end; $$;
create function public.invox_select_copy_download_codes(p_admin_id uuid,p_count integer,p_exclude_ids uuid[] default '{}') returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_selected jsonb;v_available bigint;v_total bigint;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_count is null or p_count not between 1 and 100 or p_exclude_ids is null or cardinality(p_exclude_ids)>500 or array_position(p_exclude_ids,null) is not null then
    raise exception 'Invalid code selection' using errcode='22023';end if;
  select count(*),count(*) filter(where not(id=any(p_exclude_ids))) into v_total,v_available from public.invox_download_codes
    where code_format=1 and used_count=0 and revoked_at is null and(expires_at is null or expires_at>statement_timestamp());
  with selected as(select c as entry from public.invox_download_codes c where code_format=1 and used_count=0 and revoked_at is null
    and(expires_at is null or expires_at>statement_timestamp()) and not(id=any(p_exclude_ids)) order by created_at,id limit p_count)
    select coalesce(jsonb_agg(public.invox_code_secret_metadata(entry) order by(entry).created_at,(entry).id),'[]'::jsonb) into v_selected from selected;
  return jsonb_build_object('metadata',v_selected,'evaluatedAt',statement_timestamp(),'availableCount',v_available,'totalEligible',v_total);
end; $$;
do $$ declare f regprocedure;begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=any(array[
    'invox_download_code_output','invox_code_secret_metadata','invox_lookup_code_creation','invox_batch_secret_metadata','invox_lookup_code_batch',
    'invox_create_short_code','invox_create_short_codes','invox_admin_code_pool','invox_select_copy_download_codes']) loop
    execute format('revoke all on function %s from public,anon,authenticated',f);
    execute format('grant execute on function %s to service_role',f);
  end loop;
end; $$;
commit;

-- Explicit replacement pauses one revision; bytes are released via Storage API.
begin;
alter table public.invox_multipart_uploads add column storage_released_at timestamptz;
create table public.invox_installer_replacements(
  history_id uuid primary key references public.invox_installer_history(id),
  platform text not null check(platform in('windows','macos','android')),
  kind text not null check(kind in('legacy','multipart')),path text,upload_id uuid references public.invox_multipart_uploads(id),
  file_name text not null,size bigint not null check(size>0),
  replacement_file_name text not null,replacement_size bigint not null check(replacement_size between 1 and 1610612736),replacement_version text not null,
  reservation_bytes bigint not null check(reservation_bytes>0),started_at timestamptz not null,cleanup_after timestamptz not null,
  completed_at timestamptz,released_bytes bigint not null default 0 check(released_bytes>=0),created_by uuid references auth.users(id) on delete set null,
  check((kind='legacy' and path is not null and upload_id is null) or(kind='multipart' and path is null and upload_id is not null))
);
alter table public.invox_installer_replacements enable row level security;
revoke all on public.invox_installer_replacements from public,anon,authenticated,service_role;
grant select,insert,update on public.invox_installer_replacements to service_role;
create function public.invox_installer_replacement_output(p_job public.invox_installer_replacements) returns jsonb
language sql stable security invoker set search_path='' as $$
  select jsonb_build_object('platform',p_job.platform,'historyId',p_job.history_id,'fileName',p_job.file_name,'size',p_job.size,'kind',p_job.kind,
    'startedAt',p_job.started_at,'completedAt',p_job.completed_at,'replacement',jsonb_build_object('fileName',p_job.replacement_file_name,'size',p_job.replacement_size,'version',p_job.replacement_version));
$$;
create function public.invox_installer_replacement_plan(p_job public.invox_installer_replacements) returns jsonb
language sql stable security invoker set search_path='' as $$
  select jsonb_build_object('replacement',public.invox_installer_replacement_output(p_job),'releasedBytes',p_job.released_bytes,
    'replacementPending',p_job.completed_at is null,'bucket',case when p_job.kind='multipart' then 'invox-installer-parts' else 'invox-installers' end,
    'uploadId',p_job.upload_id,'paths',case when p_job.kind='multipart' then coalesce((select jsonb_agg(path order by part_index) from public.invox_multipart_parts where upload_id=p_job.upload_id),'[]'::jsonb)
      else jsonb_build_array(p_job.path) end);
$$;
create or replace function public.invox_storage_status(p_budget_bytes bigint) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_used bigint;v_reserved bigint;v_cleanup bigint;
begin
  if p_budget_bytes is null or p_budget_bytes not between 1 and 9007199254740991 then raise exception 'Invalid storage budget' using errcode='22023';end if;
  if exists(select 1 from storage.objects where metadata->>'size' is null or metadata->>'size'!~'^[0-9]{1,16}$') then raise exception 'Storage accounting unavailable';end if;
  select coalesce(sum((metadata->>'size')::bigint),0) into v_used from storage.objects;
  with reserved_paths as(
    select 'invox-installer-parts'::text bucket,p.path,20971520::bigint capacity,u.status in('cancelled','retired') cleanup
    from public.invox_multipart_parts p join public.invox_multipart_uploads u on u.id=p.upload_id where u.status<>'purged' and u.storage_released_at is null
    union all
    select 'invox-installers',u.path,52428800::bigint,false from public.invox_uploads u where u.created_at>statement_timestamp()-interval '25 hours'
  ) select coalesce(sum(greatest(r.capacity-coalesce((o.metadata->>'size')::bigint,0),0)),0),
    coalesce(sum(case when r.cleanup then greatest(r.capacity,coalesce((o.metadata->>'size')::bigint,0)) else 0 end),0)
    into v_reserved,v_cleanup from reserved_paths r left join storage.objects o on o.bucket_id=r.bucket and o.name=r.path;
  return jsonb_build_object('capacityBytes',p_budget_bytes,'usedBytes',v_used,'reservedBytes',v_reserved,
    'availableBytes',greatest(p_budget_bytes-v_used-v_reserved,0),'cleanupPendingBytes',v_cleanup);
end; $$;
create function public.invox_prepare_installer_replacement(p_admin_id uuid,p_platform text,p_history_id uuid,p_file_name text,p_size bigint,p_version text,p_budget_bytes bigint) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare i public.invox_installers%rowtype;u public.invox_multipart_uploads%rowtype;j public.invox_installer_replacements%rowtype;
  q jsonb;v_required bigint;v_reclaim bigint;v_count bigint;v_after timestamptz;v_now timestamptz:=clock_timestamp();
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_platform is null or p_platform not in('windows','macos','android') or p_history_id is null or p_file_name is null or char_length(p_file_name) not between 1 and 180 or p_file_name~'[\\/[:cntrl:]]'
    or p_size is null or p_size not between 1 and 1610612736 or p_version is null or char_length(p_version)>64 or p_version!~'^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)*$'
    or not((p_platform='windows' and p_file_name~*'\.(exe|msi|zip)$') or(p_platform='macos' and p_file_name~*'\.(dmg|pkg|zip)$') or(p_platform='android' and p_file_name~*'\.apk$')) then
    raise exception 'Invalid replacement' using errcode='22023';end if;
  perform id from public.invox_site_settings where id=true for update;
  perform pg_advisory_xact_lock(hashtextextended('invox-installer-quota',0));
  select * into j from public.invox_installer_replacements where history_id=p_history_id for update;
  if found then
    if j.platform is distinct from p_platform or j.replacement_file_name is distinct from p_file_name or j.replacement_size is distinct from p_size or j.replacement_version is distinct from p_version then raise exception 'invox_replacement_conflict';end if;
    return public.invox_installer_replacement_plan(j);
  end if;
  select * into i from public.invox_installers where platform=p_platform for update;
  if not found or i.current_history_id is distinct from p_history_id then raise exception 'invox_installer_changed';end if;
  q:=public.invox_storage_status(p_budget_bytes);
  v_required:=case when p_size>52428800 then((p_size+20971519)/20971520)*20971520 else 52428800 end;
  if i.multipart_upload_id is not null then
    select * into strict u from public.invox_multipart_uploads where id=i.multipart_upload_id for update;
    if u.status<>'published' or u.storage_released_at is not null then raise exception 'invox_installer_changed';end if;
    select count(*),coalesce(sum(greatest(20971520,coalesce((o.metadata->>'size')::bigint,0))),0) into v_count,v_reclaim
      from public.invox_multipart_parts p left join storage.objects o on o.bucket_id='invox-installer-parts' and o.name=p.path where p.upload_id=u.id;
    v_after:=greatest(v_now+interval '5 minutes',coalesce(u.last_ticket_at,u.created_at)+interval '25 hours');
  else
    v_count:=1;
    select greatest(coalesce((select(metadata->>'size')::bigint from storage.objects where bucket_id='invox-installers' and name=i.path),0),
      case when exists(select 1 from public.invox_uploads where path=i.path and created_at>statement_timestamp()-interval '25 hours') then 52428800 else 0 end) into v_reclaim;
    v_after:=greatest(v_now+interval '5 minutes',coalesce((select created_at from public.invox_uploads where path=i.path),v_now)+interval '25 hours');
  end if;
  if v_count<1 or p_budget_bytes-(q->>'usedBytes')::bigint-(q->>'reservedBytes')::bigint+v_reclaim-v_count<v_required then raise exception 'invox_storage_quota_exceeded';end if;
  insert into public.invox_installer_replacements(history_id,platform,kind,path,upload_id,file_name,size,replacement_file_name,replacement_size,replacement_version,reservation_bytes,started_at,cleanup_after,created_by)
    values(i.current_history_id,i.platform,case when i.multipart_upload_id is null then 'legacy' else 'multipart' end,i.path,i.multipart_upload_id,i.file_name,i.size,p_file_name,p_size,p_version,v_required,v_now,v_after,p_admin_id) returning * into j;
  delete from public.invox_installers where platform=i.platform and current_history_id=p_history_id;
  if i.multipart_upload_id is not null then update public.invox_multipart_uploads set status='cancelled',cleanup_after=v_after,updated_at=v_now where id=i.multipart_upload_id;
  else delete from public.invox_uploads where path=i.path;end if;
  return public.invox_installer_replacement_plan(j);
end; $$;
create function public.invox_finish_installer_replacement(p_admin_id uuid,p_history_id uuid) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare j public.invox_installer_replacements%rowtype;v_paths jsonb;v_count bigint;
begin
  perform public.invox_multipart_admin(p_admin_id);
  perform pg_advisory_xact_lock(hashtextextended('invox-installer-quota',0));
  select * into strict j from public.invox_installer_replacements where history_id=p_history_id for update;
  if j.completed_at is not null then return public.invox_installer_replacement_plan(j);end if;
  if exists(select 1 from public.invox_installers where multipart_upload_id=j.upload_id or path=j.path) then raise exception 'invox_installer_changed';end if;
  v_paths:=public.invox_installer_replacement_plan(j)->'paths';v_count:=jsonb_array_length(v_paths);
  if v_count<1 or exists(select 1 from jsonb_array_elements_text(v_paths) p left join storage.objects o
    on o.bucket_id=case when j.kind='multipart' then 'invox-installer-parts' else 'invox-installers' end and o.name=p.value
    where o.id is null or(o.metadata->>'size')::bigint is distinct from 1) then return public.invox_installer_replacement_plan(j);end if;
  if j.upload_id is not null then update public.invox_multipart_uploads set storage_released_at=clock_timestamp(),updated_at=clock_timestamp() where id=j.upload_id and status='cancelled';end if;
  update public.invox_installer_replacements set completed_at=clock_timestamp(),released_bytes=greatest(size-v_count,0) where history_id=p_history_id returning * into j;
  return public.invox_installer_replacement_plan(j);
end; $$;
create function public.invox_installer_replacements_list(p_admin_id uuid) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare v_result jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  select coalesce(jsonb_agg(public.invox_installer_replacement_output(j) order by(j.completed_at is not null),j.started_at desc),'[]'::jsonb) into v_result
    from(select * from public.invox_installer_replacements order by(completed_at is not null),started_at desc limit 20)j;
  return v_result;
end; $$;
create function public.invox_assert_code_installer(p_installer jsonb) returns void
language plpgsql stable security invoker set search_path='' as $$
begin
  if exists(select 1 from public.invox_installer_replacements where upload_id=(p_installer->>'multipart_upload_id')::uuid or path=p_installer->>'path') then raise exception 'invox_download_ticket_expired';end if;
  if p_installer->>'multipart_upload_id' is not null then
    if not exists(select 1 from public.invox_multipart_uploads where id=(p_installer->>'multipart_upload_id')::uuid and status in('published','retired'))
      or not public.invox_multipart_complete((p_installer->>'multipart_upload_id')::uuid) then raise exception 'invox_download_ticket_expired';end if;
  elsif not exists(select 1 from storage.objects where bucket_id='invox-installers' and name=p_installer->>'path' and(metadata->>'size')::bigint=(p_installer->>'size')::bigint) then raise exception 'invox_download_ticket_expired';end if;
end; $$;
create or replace function public.invox_code_download_result(p_attempt public.invox_code_downloads) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
begin
  perform public.invox_assert_code_installer(p_attempt.installer);
  return case when p_attempt.installer->>'multipart_upload_id' is not null then
    jsonb_build_object('kind','multipart','fileName',p_attempt.installer->>'file_name','size',(p_attempt.installer->>'size')::bigint,
      'sha256',p_attempt.installer->>'sha256','expiresAt',p_attempt.expires_at,
      'parts',(select jsonb_agg(jsonb_build_object('index',part_index,'size',size,'sha256',sha256) order by part_index)
        from public.invox_multipart_parts where upload_id=(p_attempt.installer->>'multipart_upload_id')::uuid))
    else jsonb_build_object('kind','legacy','fileName',p_attempt.installer->>'file_name','expiresAt',p_attempt.expires_at) end;
end; $$;

create or replace function public.invox_prepare_code_download(p_code_hash text,p_request_id uuid,p_platform text) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare s public.invox_site_settings%rowtype;c public.invox_download_codes%rowtype;a public.invox_code_downloads%rowtype;i jsonb;p jsonb;
begin
  if p_code_hash is null or p_code_hash!~'^[a-f0-9]{64}$' or p_request_id is null or p_platform is null or p_platform not in('windows','macos','android') then
    raise exception 'Invalid code download' using errcode='22023';end if;
  select * into strict s from public.invox_site_settings where id=true;
  if s.visibility<>'private' then raise exception 'invox_download_mode_changed';end if;
  select * into c from public.invox_download_codes where code_hash=p_code_hash;
  if not found then raise exception 'invox_invalid_code';end if;
  select * into a from public.invox_code_downloads where id=p_request_id;
  if found then
    if a.code_id<>c.id or a.platform<>p_platform then raise exception 'invox_code_attempt_conflict';end if;
    if a.expires_at<=statement_timestamp() or a.mode_generation<>s.download_mode_generation then raise exception 'invox_download_ticket_expired';end if;
    i:=a.installer;
    perform public.invox_assert_code_installer(i);
  else
    if c.revoked_at is not null then raise exception 'invox_code_revoked';end if;
    if c.expires_at<=statement_timestamp() then raise exception 'invox_code_expired';end if;
    if c.used_count>=c.max_uses then raise exception 'invox_code_exhausted';end if;
    select jsonb_build_object('platform',platform,'path',path,'file_name',file_name,'size',size,'version',version,
      'multipart_upload_id',multipart_upload_id,'sha256',sha256) into i from public.invox_installers where platform=p_platform;
    if i is null then raise exception 'Installer unavailable' using errcode='P0002';end if;
  end if;
  if i->>'multipart_upload_id' is not null then
    select jsonb_build_object('path',path,'index',part_index,'size',size,'sha256',sha256) into p from public.invox_multipart_parts
      where upload_id=(i->>'multipart_upload_id')::uuid and part_index=0;
    if p is null then raise exception 'Installer unavailable' using errcode='P0002';end if;
  end if;
  return jsonb_build_object('committed',a.id is not null,'codeId',c.id,'requestId',p_request_id,'modeGeneration',s.download_mode_generation,
    'installer',i,'firstPart',p,'ticketHash',a.ticket_hash,'expiresAt',a.expires_at);
end; $$;

do $$ declare f regprocedure;begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=any(array[
    'invox_installer_replacement_output','invox_installer_replacement_plan','invox_prepare_installer_replacement','invox_finish_installer_replacement',
    'invox_installer_replacements_list','invox_assert_code_installer','invox_prepare_code_download','invox_code_download_result','invox_storage_status']) loop
    execute format('revoke all on function %s from public,anon,authenticated',f);
    execute format('grant execute on function %s to service_role',f);
  end loop;
end; $$;
commit;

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

-- Account-owned cosmetics. The service maps stable IDs to built-in game assets.
begin;

create table invox_private.cosmetic_catalogue (
  item_id text collate "C" primary key check (item_id ~ '^[a-z][a-z0-9_-]{0,79}$'),
  slot text not null check (slot in ('shirt', 'outer', 'pants', 'shoes', 'back', 'head', 'face', 'ears', 'weapon_finish', 'knife_shape')),
  native_id text not null check (native_id ~ '^[a-z][a-z0-9_-]{0,79}$'),
  display_name text not null check (char_length(display_name) between 1 and 96),
  rarity text not null check (rarity in ('common', 'uncommon', 'rare', 'epic', 'legendary')),
  unlock_source text not null check (unlock_source in ('starter', 'store', 'achievement', 'event')),
  active boolean not null default true,
  unique (slot, native_id),
  check (unlock_source <> 'starter' or active)
);

create table invox_private.cosmetic_catalogue_revision (
  singleton boolean primary key default true check (singleton),
  revision bigint not null check (revision > 0)
);

insert into invox_private.cosmetic_catalogue_revision (revision) values (1);

create table invox_private.player_cosmetic_inventory (
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  item_id text collate "C" not null references invox_private.cosmetic_catalogue(item_id),
  granted_at timestamptz not null default pg_catalog.statement_timestamp(),
  primary key (player_id, item_id)
);

create index player_cosmetic_inventory_item_idx on invox_private.player_cosmetic_inventory (item_id);

create table invox_private.player_cosmetic_revision (
  player_id uuid primary key references invox_private.player_accounts(user_id) on delete cascade,
  revision bigint not null check (revision > 0)
);

create table invox_private.cosmetic_admin_actions (
  id bigint generated always as identity primary key,
  admin_id uuid references auth.users(id) on delete set null,
  request_id uuid not null,
  player_id uuid references invox_private.player_accounts(user_id) on delete cascade,
  item_id text collate "C" not null references invox_private.cosmetic_catalogue(item_id),
  request jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  unique (admin_id, request_id)
);

create index cosmetic_admin_actions_player_idx on invox_private.cosmetic_admin_actions (player_id);
create index cosmetic_admin_actions_item_idx on invox_private.cosmetic_admin_actions (item_id);

alter table invox_private.cosmetic_catalogue enable row level security;
alter table invox_private.cosmetic_catalogue_revision enable row level security;
alter table invox_private.player_cosmetic_inventory enable row level security;
alter table invox_private.player_cosmetic_revision enable row level security;
alter table invox_private.cosmetic_admin_actions enable row level security;

revoke all on table invox_private.cosmetic_catalogue, invox_private.cosmetic_catalogue_revision,
  invox_private.player_cosmetic_inventory, invox_private.player_cosmetic_revision, invox_private.cosmetic_admin_actions
  from public, anon, authenticated, service_role;

grant select, update (rarity, unlock_source, active) on invox_private.cosmetic_catalogue to service_role;
grant select, update (revision) on invox_private.cosmetic_catalogue_revision to service_role;
grant select, insert (player_id, item_id), delete on invox_private.player_cosmetic_inventory to service_role;
grant select, insert (player_id, revision), update (revision) on invox_private.player_cosmetic_revision to service_role;
grant select (admin_id, request_id, request, result), insert (admin_id, request_id, player_id, item_id, request, result)
  on invox_private.cosmetic_admin_actions to service_role;

create function invox_private.advance_cosmetic_catalogue_revision() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  update invox_private.cosmetic_catalogue_revision set revision = revision + 1 where singleton;
  return null;
end;
$$;

create trigger cosmetic_catalogue_changed
  after insert or update or delete on invox_private.cosmetic_catalogue
  for each statement execute function invox_private.advance_cosmetic_catalogue_revision();

create function invox_private.cosmetic_output(p_item invox_private.cosmetic_catalogue) returns jsonb
language sql immutable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'id', p_item.item_id, 'slot', p_item.slot, 'nativeId', p_item.native_id,
    'name', p_item.display_name, 'rarity', p_item.rarity, 'source', p_item.unlock_source, 'active', p_item.active
  );
$$;

create function invox_private.cosmetic_inventory_revision(p_user_id uuid) returns bigint
language sql stable security invoker set search_path = '' as $$
  select coalesce((select revision from invox_private.player_cosmetic_revision where player_id = p_user_id), 0);
$$;

create function public.invox_player_cosmetics_snapshot(
  p_user_id uuid, p_catalog_revision bigint default null, p_inventory_revision bigint default null
) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_catalog_revision bigint;
  v_inventory_revision bigint;
  v_banned_at timestamptz;
  v_result jsonb;
  v_rows jsonb;
begin
  if invox_private.google_player_display_name(p_user_id) is null then
    return pg_catalog.jsonb_build_object('status', 'google_required');
  end if;
  select banned_at into v_banned_at from invox_private.player_accounts where user_id = p_user_id;
  if not found then
    return pg_catalog.jsonb_build_object('status', 'google_required');
  end if;
  if v_banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;

  select revision into strict v_catalog_revision from invox_private.cosmetic_catalogue_revision where singleton;
  v_inventory_revision := invox_private.cosmetic_inventory_revision(p_user_id);
  v_result := pg_catalog.jsonb_build_object('status', 'active',
    'catalogRevision', v_catalog_revision, 'inventoryRevision', v_inventory_revision);

  if p_catalog_revision is distinct from v_catalog_revision then
    select coalesce(pg_catalog.jsonb_agg(invox_private.cosmetic_output(item) order by item.item_id), '[]'::jsonb)
    into v_rows from invox_private.cosmetic_catalogue item;
    v_result := v_result || pg_catalog.jsonb_build_object('items', v_rows);
  end if;
  if p_inventory_revision is distinct from v_inventory_revision then
    select coalesce(pg_catalog.jsonb_agg(item_id order by item_id), '[]'::jsonb)
    into v_rows from invox_private.player_cosmetic_inventory where player_id = p_user_id;
    v_result := v_result || pg_catalog.jsonb_build_object('ownedItemIds', v_rows);
  end if;
  return v_result;
end;
$$;

create function public.invox_admin_cosmetics_list(
  p_admin_id uuid, p_query text default '', p_limit integer default 50, p_after text default null
) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_limit integer := least(100, greatest(1, coalesce(p_limit, 50)));
  v_query text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_query, '')));
  v_result jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if pg_catalog.char_length(v_query) > 80 or (p_after is not null and p_after !~ '^[a-z][a-z0-9_-]{0,79}$') then
    raise exception 'Invalid catalogue query' using errcode = '22023';
  end if;

  with candidates as (
    select item.item_id, item as item_row
    from invox_private.cosmetic_catalogue item
    where (p_after is null or item.item_id > p_after)
      and (v_query = '' or pg_catalog.strpos(item.item_id, v_query) > 0
        or pg_catalog.strpos(pg_catalog.lower(item.display_name), v_query) > 0)
    order by item.item_id
    limit v_limit + 1
  ), page as (
    select * from candidates order by item_id limit v_limit
  )
  select pg_catalog.jsonb_build_object(
    'catalogRevision', (select revision from invox_private.cosmetic_catalogue_revision where singleton),
    'items', coalesce((select pg_catalog.jsonb_agg(invox_private.cosmetic_output(item_row) order by item_id) from page), '[]'::jsonb),
    'nextCursor', case when (select count(*) from candidates) > v_limit then
      (select item_id from page order by item_id desc limit 1) end
  ) into v_result;
  return v_result;
end;
$$;

create function public.invox_admin_player_cosmetics(p_admin_id uuid, p_user_id uuid) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_result jsonb;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if not exists (select 1 from invox_private.player_accounts where user_id = p_user_id) then
    raise exception 'Player account not found' using errcode = 'P0002';
  end if;

  select pg_catalog.jsonb_build_object(
    'inventoryRevision', invox_private.cosmetic_inventory_revision(p_user_id),
    'ownedItemIds', coalesce(pg_catalog.jsonb_agg(held.item_id order by held.item_id), '[]'::jsonb),
    'items', coalesce(pg_catalog.jsonb_agg(invox_private.cosmetic_output(item) order by held.item_id), '[]'::jsonb)
  ) into v_result
  from invox_private.player_cosmetic_inventory held
  join invox_private.cosmetic_catalogue item on item.item_id = held.item_id
  where held.player_id = p_user_id;
  return v_result;
end;
$$;

-- This lock is acquired before touching any target. The same key cannot apply
-- two commands even when concurrent requests name different players or items.
create function invox_private.replay_cosmetic_admin_action(p_admin_id uuid, p_request_id uuid, p_request jsonb) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_request jsonb;
  v_result jsonb;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'invox-cosmetics:' || p_admin_id::text || ':' || p_request_id::text, 0));
  select request, result into v_request, v_result from invox_private.cosmetic_admin_actions
    where admin_id = p_admin_id and request_id = p_request_id;
  if v_request is distinct from p_request and found then
    raise exception 'invox_request_conflict' using errcode = '23505';
  end if;
  return v_result || '{"replayed":true}'::jsonb;
end;
$$;

create function public.invox_admin_player_cosmetic_set(
  p_admin_id uuid, p_user_id uuid, p_item_id text, p_owned boolean, p_request_id uuid, p_reason text default ''
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_item_source text;
  v_banned_at timestamptz;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_request jsonb;
  v_result jsonb;
  v_changed boolean;
  v_revision bigint;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_user_id is null or p_request_id is null or p_owned is null or p_item_id is null
    or p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$' or pg_catalog.char_length(v_reason) > 240 then
    raise exception 'Invalid inventory action' using errcode = '22023';
  end if;

  v_request := pg_catalog.jsonb_build_object('kind', 'inventory', 'playerId', p_user_id,
    'itemId', p_item_id, 'owned', p_owned, 'reason', v_reason);
  v_result := invox_private.replay_cosmetic_admin_action(p_admin_id, p_request_id, v_request);
  if v_result is not null then return v_result; end if;

  -- Serialize against the account ban and against other grants to this player.
  select banned_at into v_banned_at from invox_private.player_accounts where user_id = p_user_id for no key update;
  if not found then raise exception 'Player account not found' using errcode = 'P0002'; end if;
  if v_banned_at is not null then raise exception 'invox_account_banned' using errcode = '55000'; end if;
  if invox_private.google_player_display_name(p_user_id) is null then
    raise exception 'Player account needs Google authentication' using errcode = '22023';
  end if;

  select unlock_source into v_item_source from invox_private.cosmetic_catalogue where item_id = p_item_id;
  if not found then raise exception 'Cosmetic not found' using errcode = 'P0002'; end if;
  if v_item_source = 'starter' then raise exception 'invox_starter_item' using errcode = '55000'; end if;

  if p_owned then
    insert into invox_private.player_cosmetic_inventory (player_id, item_id) values (p_user_id, p_item_id)
    on conflict (player_id, item_id) do nothing;
    v_changed := found;
  else
    delete from invox_private.player_cosmetic_inventory where player_id = p_user_id and item_id = p_item_id;
    v_changed := found;
  end if;

  if v_changed then
    insert into invox_private.player_cosmetic_revision as versions (player_id, revision) values (p_user_id, 1)
    on conflict (player_id) do update set revision = versions.revision + 1
    returning revision into v_revision;
  else
    v_revision := invox_private.cosmetic_inventory_revision(p_user_id);
  end if;

  v_result := pg_catalog.jsonb_build_object('itemId', p_item_id, 'owned', p_owned,
    'changed', v_changed, 'replayed', false, 'inventoryRevision', v_revision);
  insert into invox_private.cosmetic_admin_actions (admin_id, request_id, player_id, item_id, request, result)
  values (p_admin_id, p_request_id, p_user_id, p_item_id, v_request, v_result);
  return v_result;
end;
$$;

create function public.invox_admin_cosmetic_update(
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
  if (p_source = 'starter') <> (v_item.unlock_source = 'starter') or (p_source = 'starter' and not p_active) then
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

revoke all on function invox_private.advance_cosmetic_catalogue_revision(),
  invox_private.cosmetic_output(invox_private.cosmetic_catalogue), invox_private.cosmetic_inventory_revision(uuid),
  invox_private.replay_cosmetic_admin_action(uuid, uuid, jsonb), public.invox_player_cosmetics_snapshot(uuid, bigint, bigint),
  public.invox_admin_cosmetics_list(uuid, text, integer, text), public.invox_admin_player_cosmetics(uuid, uuid),
  public.invox_admin_player_cosmetic_set(uuid, uuid, text, boolean, uuid, text),
  public.invox_admin_cosmetic_update(uuid, text, text, text, boolean, uuid, text)
  from public, anon, authenticated, service_role;

grant execute on function invox_private.advance_cosmetic_catalogue_revision(),
  invox_private.cosmetic_output(invox_private.cosmetic_catalogue), invox_private.cosmetic_inventory_revision(uuid),
  invox_private.replay_cosmetic_admin_action(uuid, uuid, jsonb), public.invox_player_cosmetics_snapshot(uuid, bigint, bigint),
  public.invox_admin_cosmetics_list(uuid, text, integer, text), public.invox_admin_player_cosmetics(uuid, uuid),
  public.invox_admin_player_cosmetic_set(uuid, uuid, text, boolean, uuid, text),
  public.invox_admin_cosmetic_update(uuid, text, text, text, boolean, uuid, text)
  to service_role;

-- Seed emitted from the native wardrobe and weapon catalogues.
insert into invox_private.cosmetic_catalogue
  (item_id, slot, native_id, display_name, rarity, unlock_source, active)
values
  ('invox_wear_astronaut_back', 'back', 'invox_wear_astronaut_back', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_astronaut_head', 'head', 'invox_wear_astronaut_head', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_astronaut_pants', 'pants', 'invox_wear_astronaut_pants', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_astronaut_shirt', 'shirt', 'invox_wear_astronaut_shirt', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_astronaut_shoes', 'shoes', 'invox_wear_astronaut_shoes', 'Astronauta', 'common', 'starter', true),
  ('invox_wear_aviator_head', 'head', 'invox_wear_aviator_head', 'Aviador', 'common', 'starter', true),
  ('invox_wear_aviator_pants', 'pants', 'invox_wear_aviator_pants', 'Aviador', 'common', 'starter', true),
  ('invox_wear_aviator_shirt', 'shirt', 'invox_wear_aviator_shirt', 'Aviador', 'common', 'starter', true),
  ('invox_wear_aviator_shoes', 'shoes', 'invox_wear_aviator_shoes', 'Aviador', 'common', 'starter', true),
  ('invox_wear_casual_head', 'head', 'invox_wear_casual_head', 'Urbano', 'common', 'starter', true),
  ('invox_wear_casual_pants', 'pants', 'invox_wear_casual_pants', 'Urbano', 'common', 'starter', true),
  ('invox_wear_casual_shirt', 'shirt', 'invox_wear_casual_shirt', 'Urbano', 'common', 'starter', true),
  ('invox_wear_casual_shoes', 'shoes', 'invox_wear_casual_shoes', 'Urbano', 'common', 'starter', true),
  ('invox_wear_explorer_back', 'back', 'invox_wear_explorer_back', 'Explorador', 'common', 'starter', true),
  ('invox_wear_explorer_head', 'head', 'invox_wear_explorer_head', 'Explorador', 'common', 'starter', true),
  ('invox_wear_explorer_pants', 'pants', 'invox_wear_explorer_pants', 'Explorador', 'common', 'starter', true),
  ('invox_wear_explorer_shirt', 'shirt', 'invox_wear_explorer_shirt', 'Explorador', 'common', 'starter', true),
  ('invox_wear_explorer_shoes', 'shoes', 'invox_wear_explorer_shoes', 'Explorador', 'common', 'starter', true),
  ('invox_wear_firefighter_head', 'head', 'invox_wear_firefighter_head', 'Bombeiro', 'common', 'starter', true),
  ('invox_wear_firefighter_pants', 'pants', 'invox_wear_firefighter_pants', 'Bombeiro', 'common', 'starter', true),
  ('invox_wear_firefighter_shirt', 'shirt', 'invox_wear_firefighter_shirt', 'Bombeiro', 'common', 'starter', true),
  ('invox_wear_firefighter_shoes', 'shoes', 'invox_wear_firefighter_shoes', 'Bombeiro', 'common', 'starter', true),
  ('invox_wear_formal_pants', 'pants', 'invox_wear_formal_pants', 'Elegante', 'common', 'starter', true),
  ('invox_wear_formal_shirt', 'shirt', 'invox_wear_formal_shirt', 'Elegante', 'common', 'starter', true),
  ('invox_wear_formal_shoes', 'shoes', 'invox_wear_formal_shoes', 'Elegante', 'common', 'starter', true),
  ('invox_wear_hazmat_back', 'back', 'invox_wear_hazmat_back', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_hazmat_head', 'head', 'invox_wear_hazmat_head', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_hazmat_pants', 'pants', 'invox_wear_hazmat_pants', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_hazmat_shirt', 'shirt', 'invox_wear_hazmat_shirt', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_hazmat_shoes', 'shoes', 'invox_wear_hazmat_shoes', 'Traje radiativo', 'common', 'starter', true),
  ('invox_wear_individual_beanie_head', 'head', 'invox_wear_individual_beanie_head', 'Gorro canelado', 'common', 'starter', true),
  ('invox_wear_individual_bomber_shirt', 'shirt', 'invox_wear_individual_bomber_shirt', 'Jaqueta bomber', 'common', 'starter', true),
  ('invox_wear_individual_bucket_head', 'head', 'invox_wear_individual_bucket_head', 'Chapéu pescador', 'common', 'starter', true),
  ('invox_wear_individual_canvas_shoes', 'shoes', 'invox_wear_individual_canvas_shoes', 'Tênis de lona', 'common', 'starter', true),
  ('invox_wear_individual_cargo_pants', 'pants', 'invox_wear_individual_cargo_pants', 'Calça cargo', 'common', 'starter', true),
  ('invox_wear_individual_city_boot_shoes', 'shoes', 'invox_wear_individual_city_boot_shoes', 'Bota urbana', 'common', 'starter', true),
  ('invox_wear_individual_denim_pants', 'pants', 'invox_wear_individual_denim_pants', 'Jeans reto', 'common', 'starter', true),
  ('invox_wear_individual_flatcap_head', 'head', 'invox_wear_individual_flatcap_head', 'Boné de aba reta', 'common', 'starter', true),
  ('invox_wear_individual_fold_wings_back', 'back', 'invox_wear_individual_fold_wings_back', 'Asas de origami', 'common', 'starter', true),
  ('invox_wear_individual_headphones_head', 'head', 'invox_wear_individual_headphones_head', 'Fones de ouvido', 'common', 'starter', true),
  ('invox_wear_individual_high_top_shoes', 'shoes', 'invox_wear_individual_high_top_shoes', 'Tênis cano alto', 'common', 'starter', true),
  ('invox_wear_individual_hiking_shoes', 'shoes', 'invox_wear_individual_hiking_shoes', 'Bota de trilha', 'common', 'starter', true),
  ('invox_wear_individual_jogger_pants', 'pants', 'invox_wear_individual_jogger_pants', 'Calça jogger', 'common', 'starter', true),
  ('invox_wear_individual_knit_shirt', 'shirt', 'invox_wear_individual_knit_shirt', 'Suéter de gola alta', 'uncommon', 'store', true),
  ('invox_wear_individual_modular_pack_back', 'back', 'invox_wear_individual_modular_pack_back', 'Mochila modular', 'common', 'starter', true),
  ('invox_wear_individual_plaid_shirt', 'shirt', 'invox_wear_individual_plaid_shirt', 'Camisa xadrez', 'common', 'starter', true),
  ('invox_wear_individual_puffer_shirt', 'shirt', 'invox_wear_individual_puffer_shirt', 'Colete acolchoado', 'common', 'starter', true),
  ('invox_wear_individual_runner_shoes', 'shoes', 'invox_wear_individual_runner_shoes', 'Tênis de corrida', 'common', 'starter', true),
  ('invox_wear_individual_shorts_pants', 'pants', 'invox_wear_individual_shorts_pants', 'Bermuda urbana', 'common', 'starter', true),
  ('invox_wear_individual_sling_back', 'back', 'invox_wear_individual_sling_back', 'Bolsa transversal', 'common', 'starter', true),
  ('invox_wear_individual_tailored_pants', 'pants', 'invox_wear_individual_tailored_pants', 'Calça de alfaiataria', 'common', 'starter', true),
  ('invox_wear_individual_tech_case_back', 'back', 'invox_wear_individual_tech_case_back', 'Estojo técnico', 'common', 'starter', true),
  ('invox_wear_individual_tee_shirt', 'shirt', 'invox_wear_individual_tee_shirt', 'Camiseta básica', 'common', 'starter', true),
  ('invox_wear_individual_trail_pack_back', 'back', 'invox_wear_individual_trail_pack_back', 'Mochila de caminhada', 'common', 'starter', true),
  ('invox_wear_individual_visor_head', 'head', 'invox_wear_individual_visor_head', 'Viseira esportiva', 'common', 'starter', true),
  ('invox_wear_mechanic_head', 'head', 'invox_wear_mechanic_head', 'Mecânico', 'common', 'starter', true),
  ('invox_wear_mechanic_pants', 'pants', 'invox_wear_mechanic_pants', 'Mecânico', 'common', 'starter', true),
  ('invox_wear_mechanic_shirt', 'shirt', 'invox_wear_mechanic_shirt', 'Mecânico', 'common', 'starter', true),
  ('invox_wear_mechanic_shoes', 'shoes', 'invox_wear_mechanic_shoes', 'Mecânico', 'common', 'starter', true),
  ('invox_wear_medic_back', 'back', 'invox_wear_medic_back', 'Resgate', 'common', 'starter', true),
  ('invox_wear_medic_pants', 'pants', 'invox_wear_medic_pants', 'Resgate', 'common', 'starter', true),
  ('invox_wear_medic_shirt', 'shirt', 'invox_wear_medic_shirt', 'Resgate', 'common', 'starter', true),
  ('invox_wear_medic_shoes', 'shoes', 'invox_wear_medic_shoes', 'Resgate', 'common', 'starter', true),
  ('invox_wear_ninja_head', 'head', 'invox_wear_ninja_head', 'Ninja', 'common', 'starter', true),
  ('invox_wear_ninja_pants', 'pants', 'invox_wear_ninja_pants', 'Ninja', 'common', 'starter', true),
  ('invox_wear_ninja_shirt', 'shirt', 'invox_wear_ninja_shirt', 'Ninja', 'common', 'starter', true),
  ('invox_wear_ninja_shoes', 'shoes', 'invox_wear_ninja_shoes', 'Ninja', 'common', 'starter', true),
  ('invox_wear_nov14_back_basket_back', 'back', 'invox_wear_nov14_back_basket_back', 'Cesto trançado', 'common', 'starter', true),
  ('invox_wear_nov14_back_bedroll_back', 'back', 'invox_wear_nov14_back_bedroll_back', 'Rolo de acampamento', 'common', 'starter', true),
  ('invox_wear_nov14_back_book_satchel_back', 'back', 'invox_wear_nov14_back_book_satchel_back', 'Pasta de livros', 'common', 'starter', true),
  ('invox_wear_nov14_back_bow_case_back', 'back', 'invox_wear_nov14_back_bow_case_back', 'Estojo curvo', 'common', 'starter', true),
  ('invox_wear_nov14_back_butterfly_wings_back', 'back', 'invox_wear_nov14_back_butterfly_wings_back', 'Asas de borboleta', 'common', 'starter', true),
  ('invox_wear_nov14_back_courier_box_back', 'back', 'invox_wear_nov14_back_courier_box_back', 'Caixa de entregador', 'common', 'starter', true),
  ('invox_wear_nov14_back_display_shield_back', 'back', 'invox_wear_nov14_back_display_shield_back', 'Escudo decorativo', 'common', 'starter', true),
  ('invox_wear_nov14_back_duffel_back', 'back', 'invox_wear_nov14_back_duffel_back', 'Bolsa de viagem', 'common', 'starter', true),
  ('invox_wear_nov14_back_folded_umbrella_back', 'back', 'invox_wear_nov14_back_folded_umbrella_back', 'Guarda-chuva dobrado', 'common', 'starter', true),
  ('invox_wear_nov14_back_framed_canvas_back', 'back', 'invox_wear_nov14_back_framed_canvas_back', 'Quadro de viagem', 'common', 'starter', true),
  ('invox_wear_nov14_back_guitar_case_back', 'back', 'invox_wear_nov14_back_guitar_case_back', 'Capa de violão', 'common', 'starter', true),
  ('invox_wear_nov14_back_kite_back', 'back', 'invox_wear_nov14_back_kite_back', 'Pipa de blocos', 'common', 'starter', true),
  ('invox_wear_nov14_back_lunchbox_back', 'back', 'invox_wear_nov14_back_lunchbox_back', 'Lancheira retrô', 'common', 'starter', true),
  ('invox_wear_nov14_back_messenger_back', 'back', 'invox_wear_nov14_back_messenger_back', 'Bolsa de mensageiro', 'common', 'starter', true),
  ('invox_wear_nov14_back_picnic_back', 'back', 'invox_wear_nov14_back_picnic_back', 'Mochila de piquenique', 'common', 'starter', true),
  ('invox_wear_nov14_back_radio_pack_back', 'back', 'invox_wear_nov14_back_radio_pack_back', 'Mochila de rádio', 'common', 'starter', true),
  ('invox_wear_nov14_back_rolltop_back', 'back', 'invox_wear_nov14_back_rolltop_back', 'Mochila enrolável', 'common', 'starter', true),
  ('invox_wear_nov14_back_round_rucksack_back', 'back', 'invox_wear_nov14_back_round_rucksack_back', 'Mochila arredondada', 'common', 'starter', true),
  ('invox_wear_nov14_back_telescope_case_back', 'back', 'invox_wear_nov14_back_telescope_case_back', 'Estojo de observação', 'common', 'starter', true),
  ('invox_wear_nov14_back_tool_board_back', 'back', 'invox_wear_nov14_back_tool_board_back', 'Painel de ferramentas', 'common', 'starter', true),
  ('invox_wear_nov14_head_antenna_band_head', 'head', 'invox_wear_nov14_head_antenna_band_head', 'Tiara de antenas', 'common', 'starter', true),
  ('invox_wear_nov14_head_beret_head', 'head', 'invox_wear_nov14_head_beret_head', 'Boina', 'common', 'starter', true),
  ('invox_wear_nov14_head_boater_head', 'head', 'invox_wear_nov14_head_boater_head', 'Chapéu de palheta', 'common', 'starter', true),
  ('invox_wear_nov14_head_bowler_head', 'head', 'invox_wear_nov14_head_bowler_head', 'Chapéu-coco', 'common', 'starter', true),
  ('invox_wear_nov14_head_cat_ears_head', 'head', 'invox_wear_nov14_head_cat_ears_head', 'Tiara de orelhas', 'common', 'starter', true),
  ('invox_wear_nov14_head_chef_toque_head', 'head', 'invox_wear_nov14_head_chef_toque_head', 'Toque de chef', 'common', 'starter', true),
  ('invox_wear_nov14_head_cowboy_head', 'head', 'invox_wear_nov14_head_cowboy_head', 'Chapéu de vaqueiro', 'common', 'starter', true),
  ('invox_wear_nov14_head_crown_head', 'head', 'invox_wear_nov14_head_crown_head', 'Coroa de blocos', 'common', 'starter', true),
  ('invox_wear_nov14_head_cycling_helmet_head', 'head', 'invox_wear_nov14_head_cycling_helmet_head', 'Capacete de ciclismo', 'common', 'starter', true),
  ('invox_wear_nov14_head_ear_fins_head', 'head', 'invox_wear_nov14_head_ear_fins_head', 'Aletas laterais', 'common', 'starter', true),
  ('invox_wear_nov14_head_earmuffs_head', 'head', 'invox_wear_nov14_head_earmuffs_head', 'Protetores de orelha', 'common', 'starter', true),
  ('invox_wear_nov14_head_fedora_head', 'head', 'invox_wear_nov14_head_fedora_head', 'Fedora', 'common', 'starter', true),
  ('invox_wear_nov14_head_graduation_head', 'head', 'invox_wear_nov14_head_graduation_head', 'Capelo de formatura', 'common', 'starter', true),
  ('invox_wear_nov14_head_miner_helmet_head', 'head', 'invox_wear_nov14_head_miner_helmet_head', 'Capacete de mineração', 'common', 'starter', true),
  ('invox_wear_nov14_head_mohawk_head', 'head', 'invox_wear_nov14_head_mohawk_head', 'Crista de blocos', 'common', 'starter', true),
  ('invox_wear_nov14_head_sun_hat_head', 'head', 'invox_wear_nov14_head_sun_hat_head', 'Chapéu de sol', 'common', 'starter', true),
  ('invox_wear_nov14_head_tiara_head', 'head', 'invox_wear_nov14_head_tiara_head', 'Tiara estrelada', 'common', 'starter', true),
  ('invox_wear_nov14_head_top_hat_head', 'head', 'invox_wear_nov14_head_top_hat_head', 'Cartola', 'common', 'starter', true),
  ('invox_wear_nov14_head_turban_head', 'head', 'invox_wear_nov14_head_turban_head', 'Turbante dobrado', 'common', 'starter', true),
  ('invox_wear_nov14_head_ushanka_head', 'head', 'invox_wear_nov14_head_ushanka_head', 'Gorro com abas', 'common', 'starter', true),
  ('invox_wear_nov14_pants_biker_pants', 'pants', 'invox_wear_nov14_pants_biker_pants', 'Calça de motociclista', 'common', 'starter', true),
  ('invox_wear_nov14_pants_cropped_pants', 'pants', 'invox_wear_nov14_pants_cropped_pants', 'Calça cropped', 'common', 'starter', true),
  ('invox_wear_nov14_pants_cuffed_chino_pants', 'pants', 'invox_wear_nov14_pants_cuffed_chino_pants', 'Chino com barra dobrada', 'common', 'starter', true),
  ('invox_wear_nov14_pants_drawstring_wide_pants', 'pants', 'invox_wear_nov14_pants_drawstring_wide_pants', 'Calça ampla de cordão', 'common', 'starter', true),
  ('invox_wear_nov14_pants_flared_pants', 'pants', 'invox_wear_nov14_pants_flared_pants', 'Calça boca de sino', 'common', 'starter', true),
  ('invox_wear_nov14_pants_jodhpur_pants', 'pants', 'invox_wear_nov14_pants_jodhpur_pants', 'Calça de montaria', 'common', 'starter', true),
  ('invox_wear_nov14_pants_knee_pads_pants', 'pants', 'invox_wear_nov14_pants_knee_pads_pants', 'Calça com joelheiras', 'common', 'starter', true),
  ('invox_wear_nov14_pants_panel_shorts_pants', 'pants', 'invox_wear_nov14_pants_panel_shorts_pants', 'Bermuda com painéis', 'common', 'starter', true),
  ('invox_wear_nov14_pants_patched_pants', 'pants', 'invox_wear_nov14_pants_patched_pants', 'Calça remendada', 'common', 'starter', true),
  ('invox_wear_nov14_pants_pleated_pants', 'pants', 'invox_wear_nov14_pants_pleated_pants', 'Calça com pregas', 'common', 'starter', true),
  ('invox_wear_nov14_pants_pocket_overall_pants', 'pants', 'invox_wear_nov14_pants_pocket_overall_pants', 'Jardineira utilitária', 'common', 'starter', true),
  ('invox_wear_nov14_pants_reinforced_pants', 'pants', 'invox_wear_nov14_pants_reinforced_pants', 'Calça de trabalho reforçada', 'common', 'starter', true),
  ('invox_wear_nov14_pants_sailor_pants', 'pants', 'invox_wear_nov14_pants_sailor_pants', 'Calça marinheira', 'common', 'starter', true),
  ('invox_wear_nov14_pants_snowboard_pants', 'pants', 'invox_wear_nov14_pants_snowboard_pants', 'Calça de neve', 'common', 'starter', true),
  ('invox_wear_nov14_pants_strap_jogger_pants', 'pants', 'invox_wear_nov14_pants_strap_jogger_pants', 'Jogger com tiras', 'common', 'starter', true),
  ('invox_wear_nov14_pants_track_snap_pants', 'pants', 'invox_wear_nov14_pants_track_snap_pants', 'Calça com botões laterais', 'common', 'starter', true),
  ('invox_wear_nov14_pants_work_apron_pants', 'pants', 'invox_wear_nov14_pants_work_apron_pants', 'Calça com avental', 'common', 'starter', true),
  ('invox_wear_nov14_pants_wrap_kilt_pants', 'pants', 'invox_wear_nov14_pants_wrap_kilt_pants', 'Saia-calça transpassada', 'common', 'starter', true),
  ('invox_wear_nov14_pants_zip_cuff_pants', 'pants', 'invox_wear_nov14_pants_zip_cuff_pants', 'Calça com zíper na barra', 'common', 'starter', true),
  ('invox_wear_nov14_pants_zip_leg_pants', 'pants', 'invox_wear_nov14_pants_zip_leg_pants', 'Calça conversível', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_asym_wrap_shirt', 'shirt', 'invox_wear_nov14_shirt_asym_wrap_shirt', 'Jaqueta assimétrica', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_cardigan_shirt', 'shirt', 'invox_wear_nov14_shirt_cardigan_shirt', 'Cardigã aberto', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_chef_shirt', 'shirt', 'invox_wear_nov14_shirt_chef_shirt', 'Dólmã de cozinha', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_cropped_shirt', 'shirt', 'invox_wear_nov14_shirt_cropped_shirt', 'Jaqueta curta', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_desert_tunic_shirt', 'shirt', 'invox_wear_nov14_shirt_desert_tunic_shirt', 'Túnica de viagem', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_field_vest_shirt', 'shirt', 'invox_wear_nov14_shirt_field_vest_shirt', 'Colete de campo', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_fishing_shirt', 'shirt', 'invox_wear_nov14_shirt_fishing_shirt', 'Colete de pescaria', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_henley_shirt', 'shirt', 'invox_wear_nov14_shirt_henley_shirt', 'Camiseta henley', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_kimono_shirt', 'shirt', 'invox_wear_nov14_shirt_kimono_shirt', 'Casaco kimono', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_lace_hoodie_shirt', 'shirt', 'invox_wear_nov14_shirt_lace_hoodie_shirt', 'Moletom com cordão', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_pea_coat_shirt', 'shirt', 'invox_wear_nov14_shirt_pea_coat_shirt', 'Casaco naval', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_polo_shirt', 'shirt', 'invox_wear_nov14_shirt_polo_shirt', 'Camisa polo', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_poncho_shirt', 'shirt', 'invox_wear_nov14_shirt_poncho_shirt', 'Poncho de viagem', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_racer_shirt', 'shirt', 'invox_wear_nov14_shirt_racer_shirt', 'Jaqueta de corrida', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_raglan_shirt', 'shirt', 'invox_wear_nov14_shirt_raglan_shirt', 'Blusa raglan', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_ribbed_zip_shirt', 'shirt', 'invox_wear_nov14_shirt_ribbed_zip_shirt', 'Blusa canelada com zíper', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_sailor_shirt', 'shirt', 'invox_wear_nov14_shirt_sailor_shirt', 'Blusa marinheira', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_scarf_coat_shirt', 'shirt', 'invox_wear_nov14_shirt_scarf_coat_shirt', 'Casaco com cachecol', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_trench_shirt', 'shirt', 'invox_wear_nov14_shirt_trench_shirt', 'Sobretudo com cinto', 'common', 'starter', true),
  ('invox_wear_nov14_shirt_varsity_shirt', 'shirt', 'invox_wear_nov14_shirt_varsity_shirt', 'Jaqueta universitária', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_basketball_shoes', 'shoes', 'invox_wear_nov14_shoes_basketball_shoes', 'Tênis de basquete', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_biker_shoes', 'shoes', 'invox_wear_nov14_shoes_biker_shoes', 'Bota com proteção', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_buckled_shoes', 'shoes', 'invox_wear_nov14_shoes_buckled_shoes', 'Sapato de fivela', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_chelsea_shoes', 'shoes', 'invox_wear_nov14_shoes_chelsea_shoes', 'Bota elástica', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_clog_shoes', 'shoes', 'invox_wear_nov14_shoes_clog_shoes', 'Tamanco fechado', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_derby_shoes', 'shoes', 'invox_wear_nov14_shoes_derby_shoes', 'Sapato de amarrar', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_loafer_shoes', 'shoes', 'invox_wear_nov14_shoes_loafer_shoes', 'Mocassim de tira', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_moccasin_shoes', 'shoes', 'invox_wear_nov14_shoes_moccasin_shoes', 'Sapato com costura', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_platform_shoes', 'shoes', 'invox_wear_nov14_shoes_platform_shoes', 'Tênis plataforma', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_rainboot_shoes', 'shoes', 'invox_wear_nov14_shoes_rainboot_shoes', 'Galocha alta', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_retro_shoes', 'shoes', 'invox_wear_nov14_shoes_retro_shoes', 'Tênis retrô', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_sandal_shoes', 'shoes', 'invox_wear_nov14_shoes_sandal_shoes', 'Sandália de tiras', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_skate_shoes', 'shoes', 'invox_wear_nov14_shoes_skate_shoes', 'Tênis de skate', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_slipon_shoes', 'shoes', 'invox_wear_nov14_shoes_slipon_shoes', 'Tênis sem cadarço', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_snowboot_shoes', 'shoes', 'invox_wear_nov14_shoes_snowboot_shoes', 'Bota de neve', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_sport_socks_shoes', 'shoes', 'invox_wear_nov14_shoes_sport_socks_shoes', 'Tênis com meia alta', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_strapped_shoes', 'shoes', 'invox_wear_nov14_shoes_strapped_shoes', 'Tênis de velcro', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_tabi_shoes', 'shoes', 'invox_wear_nov14_shoes_tabi_shoes', 'Bota de ponta dividida', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_trailrunner_shoes', 'shoes', 'invox_wear_nov14_shoes_trailrunner_shoes', 'Tênis de trilha', 'common', 'starter', true),
  ('invox_wear_nov14_shoes_wingtip_shoes', 'shoes', 'invox_wear_nov14_shoes_wingtip_shoes', 'Sapato bicolor', 'common', 'starter', true),
  ('invox_wear_pilot_basketball_shirt', 'shirt', 'invox_wear_pilot_basketball_shirt', 'Regata de basquete', 'common', 'starter', true),
  ('invox_wear_pilot_boxy_tee_shirt', 'shirt', 'invox_wear_pilot_boxy_tee_shirt', 'Camiseta boxy', 'common', 'starter', true),
  ('invox_wear_pilot_camp_shirt_shirt', 'shirt', 'invox_wear_pilot_camp_shirt_shirt', 'Camisa de gola aberta', 'uncommon', 'store', true),
  ('invox_wear_raincoat_head', 'head', 'invox_wear_raincoat_head', 'Chuva', 'common', 'starter', true),
  ('invox_wear_raincoat_pants', 'pants', 'invox_wear_raincoat_pants', 'Chuva', 'common', 'starter', true),
  ('invox_wear_raincoat_shirt', 'shirt', 'invox_wear_raincoat_shirt', 'Chuva', 'common', 'starter', true),
  ('invox_wear_raincoat_shoes', 'shoes', 'invox_wear_raincoat_shoes', 'Chuva', 'common', 'starter', true),
  ('invox_wear_short_cape_back', 'back', 'invox_wear_short_cape_back', 'Capa curta', 'common', 'starter', true),
  ('invox_wear_sport_pack_back', 'back', 'invox_wear_sport_pack_back', 'Mochila esportiva', 'common', 'starter', true),
  ('invox_wear_sport_pants', 'pants', 'invox_wear_sport_pants', 'Esportivo', 'common', 'starter', true),
  ('invox_wear_sport_shirt', 'shirt', 'invox_wear_sport_shirt', 'Esportivo', 'common', 'starter', true),
  ('invox_wear_sport_shoes', 'shoes', 'invox_wear_sport_shoes', 'Esportivo', 'common', 'starter', true),
  ('invox_wear_tactical_head', 'head', 'invox_wear_tactical_head', 'Tático', 'common', 'starter', true),
  ('invox_wear_tactical_pants', 'pants', 'invox_wear_tactical_pants', 'Tático', 'common', 'starter', true),
  ('invox_wear_tactical_shirt', 'shirt', 'invox_wear_tactical_shirt', 'Tático', 'common', 'starter', true),
  ('invox_wear_tactical_shoes', 'shoes', 'invox_wear_tactical_shoes', 'Tático', 'common', 'starter', true),
  ('invox_wear_urban_pack_back', 'back', 'invox_wear_urban_pack_back', 'Mochila urbana', 'common', 'starter', true),
  ('invox_wear_wardrobe23_aur_01_ears', 'ears', 'invox_wear_wardrobe23_aur_01_ears', 'Fone compacto sobre a orelha', 'common', 'starter', true),
  ('invox_wear_wardrobe23_aur_02_ears', 'ears', 'invox_wear_wardrobe23_aur_02_ears', 'Fone de estúdio', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_03_ears', 'ears', 'invox_wear_wardrobe23_aur_03_ears', 'Fone gamer angular', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_04_ears', 'ears', 'invox_wear_wardrobe23_aur_04_ears', 'Fone esportivo de arco', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_05_ears', 'ears', 'invox_wear_wardrobe23_aur_05_ears', 'Fone retrô almofadado', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_06_ears', 'ears', 'invox_wear_wardrobe23_aur_06_ears', 'Fone de aviador', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_07_ears', 'ears', 'invox_wear_wardrobe23_aur_07_ears', 'Headset de comunicação decorativo', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_aur_08_ears', 'ears', 'invox_wear_wardrobe23_aur_08_ears', 'Protetor auricular de oficina', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_09_ears', 'ears', 'invox_wear_wardrobe23_aur_09_ears', 'Abafador de frio', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_10_ears', 'ears', 'invox_wear_wardrobe23_aur_10_ears', 'Auricular de um lado', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_11_ears', 'ears', 'invox_wear_wardrobe23_aur_11_ears', 'Antenas robóticas laterais', 'rare', 'store', true),
  ('invox_wear_wardrobe23_aur_12_ears', 'ears', 'invox_wear_wardrobe23_aur_12_ears', 'Acessório lateral de cristal', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ber_01_pants', 'pants', 'invox_wear_wardrobe23_ber_01_pants', 'Bermuda de sarja reta', 'common', 'starter', true),
  ('invox_wear_wardrobe23_ber_02_pants', 'pants', 'invox_wear_wardrobe23_ber_02_pants', 'Bermuda de sarja dobrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_03_pants', 'pants', 'invox_wear_wardrobe23_ber_03_pants', 'Bermuda chino de pregas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_04_pants', 'pants', 'invox_wear_wardrobe23_ber_04_pants', 'Bermuda de linho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_05_pants', 'pants', 'invox_wear_wardrobe23_ber_05_pants', 'Bermuda alfaiatada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_06_pants', 'pants', 'invox_wear_wardrobe23_ber_06_pants', 'Bermuda ampla urbana', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_07_pants', 'pants', 'invox_wear_wardrobe23_ber_07_pants', 'Bermuda jeans clássica', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_08_pants', 'pants', 'invox_wear_wardrobe23_ber_08_pants', 'Bermuda jeans baggy', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_09_pants', 'pants', 'invox_wear_wardrobe23_ber_09_pants', 'Bermuda jeans carpenter', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_10_pants', 'pants', 'invox_wear_wardrobe23_ber_10_pants', 'Bermuda jeans de barra dobrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_11_pants', 'pants', 'invox_wear_wardrobe23_ber_11_pants', 'Bermuda cargo de fole', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_12_pants', 'pants', 'invox_wear_wardrobe23_ber_12_pants', 'Bermuda cargo técnica', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_13_pants', 'pants', 'invox_wear_wardrobe23_ber_13_pants', 'Bermuda de agasalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_14_pants', 'pants', 'invox_wear_wardrobe23_ber_14_pants', 'Bermuda de moletom', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_15_pants', 'pants', 'invox_wear_wardrobe23_ber_15_pants', 'Short de corrida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_16_pants', 'pants', 'invox_wear_wardrobe23_ber_16_pants', 'Short de corrida sobre legging curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_17_pants', 'pants', 'invox_wear_wardrobe23_ber_17_pants', 'Bermuda de basquete', 'common', 'starter', true),
  ('invox_wear_wardrobe23_ber_18_pants', 'pants', 'invox_wear_wardrobe23_ber_18_pants', 'Bermuda de futebol', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_19_pants', 'pants', 'invox_wear_wardrobe23_ber_19_pants', 'Bermuda de ciclismo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_20_pants', 'pants', 'invox_wear_wardrobe23_ber_20_pants', 'Short de tênis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_21_pants', 'pants', 'invox_wear_wardrobe23_ber_21_pants', 'Bermuda de trilha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_22_pants', 'pants', 'invox_wear_wardrobe23_ber_22_pants', 'Bermuda de escalada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_23_pants', 'pants', 'invox_wear_wardrobe23_ber_23_pants', 'Bermuda de trabalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_24_pants', 'pants', 'invox_wear_wardrobe23_ber_24_pants', 'Bermuda de skate', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_25_pants', 'pants', 'invox_wear_wardrobe23_ber_25_pants', 'Bermuda de praia com cordão', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_26_pants', 'pants', 'invox_wear_wardrobe23_ber_26_pants', 'Boardshort de recortes', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_27_pants', 'pants', 'invox_wear_wardrobe23_ber_27_pants', 'Short de praia com viés', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_28_pants', 'pants', 'invox_wear_wardrobe23_ber_28_pants', 'Bermuda impermeável', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_29_pants', 'pants', 'invox_wear_wardrobe23_ber_29_pants', 'Bermuda futurista de painéis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ber_30_pants', 'pants', 'invox_wear_wardrobe23_ber_30_pants', 'Bermuda de aventura com cintas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_01_head', 'head', 'invox_wear_wardrobe23_cab_01_head', 'Boné de aba curva', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cab_02_head', 'head', 'invox_wear_wardrobe23_cab_02_head', 'Boné de aba reta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_03_head', 'head', 'invox_wear_wardrobe23_cab_03_head', 'Boné de cinco painéis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_04_head', 'head', 'invox_wear_wardrobe23_cab_04_head', 'Boné trucker', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_05_head', 'head', 'invox_wear_wardrobe23_cab_05_head', 'Boné de ciclista', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_06_head', 'head', 'invox_wear_wardrobe23_cab_06_head', 'Boné de uniforme', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_07_head', 'head', 'invox_wear_wardrobe23_cab_07_head', 'Gorro canelado de dobra', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_08_head', 'head', 'invox_wear_wardrobe23_cab_08_head', 'Gorro curto de pescador', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_09_head', 'head', 'invox_wear_wardrobe23_cab_09_head', 'Gorro slouch', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_10_head', 'head', 'invox_wear_wardrobe23_cab_10_head', 'Gorro com pompom', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_11_head', 'head', 'invox_wear_wardrobe23_cab_11_head', 'Gorro de neve com abas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_12_head', 'head', 'invox_wear_wardrobe23_cab_12_head', 'Touca esportiva', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_13_head', 'head', 'invox_wear_wardrobe23_cab_13_head', 'Chapéu bucket', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_14_head', 'head', 'invox_wear_wardrobe23_cab_14_head', 'Chapéu boonie', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_15_head', 'head', 'invox_wear_wardrobe23_cab_15_head', 'Chapéu de trilha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_16_head', 'head', 'invox_wear_wardrobe23_cab_16_head', 'Chapéu panamá', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_17_head', 'head', 'invox_wear_wardrobe23_cab_17_head', 'Chapéu fedora', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_18_head', 'head', 'invox_wear_wardrobe23_cab_18_head', 'Chapéu western', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_19_head', 'head', 'invox_wear_wardrobe23_cab_19_head', 'Boina clássica', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_20_head', 'head', 'invox_wear_wardrobe23_cab_20_head', 'Boina de trabalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_21_head', 'head', 'invox_wear_wardrobe23_cab_21_head', 'Quepe de aviador', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_22_head', 'head', 'invox_wear_wardrobe23_cab_22_head', 'Cartola curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_23_head', 'head', 'invox_wear_wardrobe23_cab_23_head', 'Chapéu de cozinheiro', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_24_head', 'head', 'invox_wear_wardrobe23_cab_24_head', 'Chapéu de mago', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_25_head', 'head', 'invox_wear_wardrobe23_cab_25_head', 'Capacete de skate', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_26_head', 'head', 'invox_wear_wardrobe23_cab_26_head', 'Capacete de ciclismo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_27_head', 'head', 'invox_wear_wardrobe23_cab_27_head', 'Capacete de obra', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_28_head', 'head', 'invox_wear_wardrobe23_cab_28_head', 'Capacete de bombeiro', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cab_29_head', 'head', 'invox_wear_wardrobe23_cab_29_head', 'Capacete tático', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cab_30_head', 'head', 'invox_wear_wardrobe23_cab_30_head', 'Capacete de astronauta', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cab_31_head', 'head', 'invox_wear_wardrobe23_cab_31_head', 'Elmo de cavaleiro autoral', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cab_32_head', 'head', 'invox_wear_wardrobe23_cab_32_head', 'Elmo de explorador fantástico', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cab_33_head', 'head', 'invox_wear_wardrobe23_cab_33_head', 'Coroa de metal fosco', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cab_34_head', 'head', 'invox_wear_wardrobe23_cab_34_head', 'Coroa de cristal estilizado', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cab_35_head', 'head', 'invox_wear_wardrobe23_cab_35_head', 'Tiara geométrica', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cab_36_head', 'head', 'invox_wear_wardrobe23_cab_36_head', 'Chapéu de criatura autoral', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cal_01_pants', 'pants', 'invox_wear_wardrobe23_cal_01_pants', 'Jeans reto clássico', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cal_02_pants', 'pants', 'invox_wear_wardrobe23_cal_02_pants', 'Jeans slim', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_03_pants', 'pants', 'invox_wear_wardrobe23_cal_03_pants', 'Jeans baggy', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cal_04_pants', 'pants', 'invox_wear_wardrobe23_cal_04_pants', 'Jeans carpenter', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_05_pants', 'pants', 'invox_wear_wardrobe23_cal_05_pants', 'Jeans de barra dobrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_06_pants', 'pants', 'invox_wear_wardrobe23_cal_06_pants', 'Jeans com painéis de joelho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_07_pants', 'pants', 'invox_wear_wardrobe23_cal_07_pants', 'Chino reto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_08_pants', 'pants', 'invox_wear_wardrobe23_cal_08_pants', 'Chino cropped', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_09_pants', 'pants', 'invox_wear_wardrobe23_cal_09_pants', 'Chino amplo de pregas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_10_pants', 'pants', 'invox_wear_wardrobe23_cal_10_pants', 'Alfaiataria de vinco', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cal_11_pants', 'pants', 'invox_wear_wardrobe23_cal_11_pants', 'Alfaiataria ampla', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_12_pants', 'pants', 'invox_wear_wardrobe23_cal_12_pants', 'Alfaiataria de cintura alta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_13_pants', 'pants', 'invox_wear_wardrobe23_cal_13_pants', 'Cargo clássica', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cal_14_pants', 'pants', 'invox_wear_wardrobe23_cal_14_pants', 'Cargo afunilada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_15_pants', 'pants', 'invox_wear_wardrobe23_cal_15_pants', 'Cargo ampla com fole', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_16_pants', 'pants', 'invox_wear_wardrobe23_cal_16_pants', 'Cargo técnica de fechos', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cal_17_pants', 'pants', 'invox_wear_wardrobe23_cal_17_pants', 'Cargo de expedição', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_18_pants', 'pants', 'invox_wear_wardrobe23_cal_18_pants', 'Cargo com joelheiras', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_19_pants', 'pants', 'invox_wear_wardrobe23_cal_19_pants', 'Jogger de malha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_20_pants', 'pants', 'invox_wear_wardrobe23_cal_20_pants', 'Jogger de sarja', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_21_pants', 'pants', 'invox_wear_wardrobe23_cal_21_pants', 'Jogger com tiras', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_22_pants', 'pants', 'invox_wear_wardrobe23_cal_22_pants', 'Calça de agasalho reta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_23_pants', 'pants', 'invox_wear_wardrobe23_cal_23_pants', 'Calça de botões laterais', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_24_pants', 'pants', 'invox_wear_wardrobe23_cal_24_pants', 'Calça de treino ajustada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_25_pants', 'pants', 'invox_wear_wardrobe23_cal_25_pants', 'Calça de trabalho reforçada', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cal_26_pants', 'pants', 'invox_wear_wardrobe23_cal_26_pants', 'Jardineira utilitária', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_27_pants', 'pants', 'invox_wear_wardrobe23_cal_27_pants', 'Calça de oficina com avental', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_28_pants', 'pants', 'invox_wear_wardrobe23_cal_28_pants', 'Calça de pescador', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_29_pants', 'pants', 'invox_wear_wardrobe23_cal_29_pants', 'Calça de montaria', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_30_pants', 'pants', 'invox_wear_wardrobe23_cal_30_pants', 'Calça de motociclista', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_31_pants', 'pants', 'invox_wear_wardrobe23_cal_31_pants', 'Calça de neve', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_32_pants', 'pants', 'invox_wear_wardrobe23_cal_32_pants', 'Calça impermeável', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_33_pants', 'pants', 'invox_wear_wardrobe23_cal_33_pants', 'Calça de trekking conversível', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_34_pants', 'pants', 'invox_wear_wardrobe23_cal_34_pants', 'Calça ampla de cordão', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_35_pants', 'pants', 'invox_wear_wardrobe23_cal_35_pants', 'Calça flare', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_36_pants', 'pants', 'invox_wear_wardrobe23_cal_36_pants', 'Calça marinheira', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_37_pants', 'pants', 'invox_wear_wardrobe23_cal_37_pants', 'Calça de veludo canelado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_38_pants', 'pants', 'invox_wear_wardrobe23_cal_38_pants', 'Calça de linho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_39_pants', 'pants', 'invox_wear_wardrobe23_cal_39_pants', 'Calça hakama articulada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_40_pants', 'pants', 'invox_wear_wardrobe23_cal_40_pants', 'Calça futurista de placas leves', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_41_pants', 'pants', 'invox_wear_wardrobe23_cal_41_pants', 'Calça de bardo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cal_42_pants', 'pants', 'invox_wear_wardrobe23_cal_42_pants', 'Calça de explorador fantástico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_03_shirt', 'shirt', 'invox_wear_wardrobe23_cam_03_shirt', 'Oversized pesada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_04_shirt', 'shirt', 'invox_wear_wardrobe23_cam_04_shirt', 'Longline de barra curva', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_05_shirt', 'shirt', 'invox_wear_wardrobe23_cam_05_shirt', 'Ajustada de gola V', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_06_shirt', 'shirt', 'invox_wear_wardrobe23_cam_06_shirt', 'Cropped ampla', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_07_shirt', 'shirt', 'invox_wear_wardrobe23_cam_07_shirt', 'Henley de manga curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_08_shirt', 'shirt', 'invox_wear_wardrobe23_cam_08_shirt', 'Raglan de manga três quartos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_09_shirt', 'shirt', 'invox_wear_wardrobe23_cam_09_shirt', 'Ringer de gola espessa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_10_shirt', 'shirt', 'invox_wear_wardrobe23_cam_10_shirt', 'Bolso de peito com fole', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_11_shirt', 'shirt', 'invox_wear_wardrobe23_cam_11_shirt', 'Barra dupla sobreposta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_12_shirt', 'shirt', 'invox_wear_wardrobe23_cam_12_shirt', 'Manga larga de skate', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cam_13_shirt', 'shirt', 'invox_wear_wardrobe23_cam_13_shirt', 'Ombro caído com pala', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_14_shirt', 'shirt', 'invox_wear_wardrobe23_cam_14_shirt', 'Frente cruzada curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_15_shirt', 'shirt', 'invox_wear_wardrobe23_cam_15_shirt', 'Gola canoa estruturada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_16_shirt', 'shirt', 'invox_wear_wardrobe23_cam_16_shirt', 'Corte lateral assimétrico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_17_shirt', 'shirt', 'invox_wear_wardrobe23_cam_17_shirt', 'Painéis diagonais sobrepostos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_18_shirt', 'shirt', 'invox_wear_wardrobe23_cam_18_shirt', 'Manga curta dobrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_19_shirt', 'shirt', 'invox_wear_wardrobe23_cam_19_shirt', 'Corrida com painéis respiráveis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_20_shirt', 'shirt', 'invox_wear_wardrobe23_cam_20_shirt', 'Ciclismo com bolsos traseiros', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_21_shirt', 'shirt', 'invox_wear_wardrobe23_cam_21_shirt', 'Futebol com gola e punhos próprios', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_22_shirt', 'shirt', 'invox_wear_wardrobe23_cam_22_shirt', 'Beisebol com mangas contrastantes', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_23_shirt', 'shirt', 'invox_wear_wardrobe23_cam_23_shirt', 'Rugby de ombros reforçados', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_24_shirt', 'shirt', 'invox_wear_wardrobe23_cam_24_shirt', 'Treino de compressão segmentada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_25_shirt', 'shirt', 'invox_wear_wardrobe23_cam_25_shirt', 'Oficina com reforço de ombro', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_26_shirt', 'shirt', 'invox_wear_wardrobe23_cam_26_shirt', 'Expedição com bolso lateral', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_27_shirt', 'shirt', 'invox_wear_wardrobe23_cam_27_shirt', 'Marinheira de gola barco', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_28_shirt', 'shirt', 'invox_wear_wardrobe23_cam_28_shirt', 'Tecnológica com canais em relevo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_29_shirt', 'shirt', 'invox_wear_wardrobe23_cam_29_shirt', 'Robótica de painéis articulados', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_30_shirt', 'shirt', 'invox_wear_wardrobe23_cam_30_shirt', 'Arcana de barra recortada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_31_shirt', 'shirt', 'invox_wear_wardrobe23_cam_31_shirt', 'Gola aberta com tiras', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_32_shirt', 'shirt', 'invox_wear_wardrobe23_cam_32_shirt', 'Manga curta bufante', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_33_shirt', 'shirt', 'invox_wear_wardrobe23_cam_33_shirt', 'Ombros recortados', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_34_shirt', 'shirt', 'invox_wear_wardrobe23_cam_34_shirt', 'Peitilho plissado curto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_35_shirt', 'shirt', 'invox_wear_wardrobe23_cam_35_shirt', 'Coleção retrô com pala arredondada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cam_36_shirt', 'shirt', 'invox_wear_wardrobe23_cam_36_shirt', 'Utilitária de bolso diagonal', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_01_shirt', 'shirt', 'invox_wear_wardrobe23_cms_01_shirt', 'Oxford clássica', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cms_02_shirt', 'shirt', 'invox_wear_wardrobe23_cms_02_shirt', 'Linho de gola aberta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_05_shirt', 'shirt', 'invox_wear_wardrobe23_cms_05_shirt', 'Jeans western', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_06_shirt', 'shirt', 'invox_wear_wardrobe23_cms_06_shirt', 'Sarja de trabalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_07_shirt', 'shirt', 'invox_wear_wardrobe23_cms_07_shirt', 'Polo de piquê', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_08_shirt', 'shirt', 'invox_wear_wardrobe23_cms_08_shirt', 'Polo com zíper curto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_09_shirt', 'shirt', 'invox_wear_wardrobe23_cms_09_shirt', 'Henley de manga longa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_10_shirt', 'shirt', 'invox_wear_wardrobe23_cms_10_shirt', 'Gola padre', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_11_shirt', 'shirt', 'invox_wear_wardrobe23_cms_11_shirt', 'Social de punho duplo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_12_shirt', 'shirt', 'invox_wear_wardrobe23_cms_12_shirt', 'Social com peitilho oculto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_13_shirt', 'shirt', 'invox_wear_wardrobe23_cms_13_shirt', 'Boliniche retrô', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_14_shirt', 'shirt', 'invox_wear_wardrobe23_cms_14_shirt', 'Safari de manga enrolada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_15_shirt', 'shirt', 'invox_wear_wardrobe23_cms_15_shirt', 'Militar leve de dragonas', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cms_16_shirt', 'shirt', 'invox_wear_wardrobe23_cms_16_shirt', 'Veludo de gola larga', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_17_shirt', 'shirt', 'invox_wear_wardrobe23_cms_17_shirt', 'Pescador com pala ventilada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_18_shirt', 'shirt', 'invox_wear_wardrobe23_cms_18_shirt', 'Marinheira com gola quadrada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_19_shirt', 'shirt', 'invox_wear_wardrobe23_cms_19_shirt', 'Túnica de abertura lateral', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_20_shirt', 'shirt', 'invox_wear_wardrobe23_cms_20_shirt', 'Corte alongado com pala traseira', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_21_shirt', 'shirt', 'invox_wear_wardrobe23_cms_21_shirt', 'Cropped de bolsos quadrados', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_22_shirt', 'shirt', 'invox_wear_wardrobe23_cms_22_shirt', 'Assimétrica de botões laterais', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_23_shirt', 'shirt', 'invox_wear_wardrobe23_cms_23_shirt', 'Transpassada de faixa curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_24_shirt', 'shirt', 'invox_wear_wardrobe23_cms_24_shirt', 'Gola laço em blocos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_25_shirt', 'shirt', 'invox_wear_wardrobe23_cms_25_shirt', 'Dólmã de cozinha', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cms_26_shirt', 'shirt', 'invox_wear_wardrobe23_cms_26_shirt', 'Camisa de mecânico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_27_shirt', 'shirt', 'invox_wear_wardrobe23_cms_27_shirt', 'Uniforme de aviação autoral', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cms_28_shirt', 'shirt', 'invox_wear_wardrobe23_cms_28_shirt', 'Coleção musical com pregas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_29_shirt', 'shirt', 'invox_wear_wardrobe23_cms_29_shirt', 'Cerimonial de gola alta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cms_30_shirt', 'shirt', 'invox_wear_wardrobe23_cms_30_shirt', 'Futurista de fecho magnético', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_cos_01_back', 'back', 'invox_wear_wardrobe23_cos_01_back', 'Mochila urbana compacta', 'common', 'starter', true),
  ('invox_wear_wardrobe23_cos_02_back', 'back', 'invox_wear_wardrobe23_cos_02_back', 'Mochila urbana de rolo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_03_back', 'back', 'invox_wear_wardrobe23_cos_03_back', 'Mochila de estudante', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_04_back', 'back', 'invox_wear_wardrobe23_cos_04_back', 'Mochila de skate', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_05_back', 'back', 'invox_wear_wardrobe23_cos_05_back', 'Mochila esportiva', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_06_back', 'back', 'invox_wear_wardrobe23_cos_06_back', 'Mochila de ciclismo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_07_back', 'back', 'invox_wear_wardrobe23_cos_07_back', 'Mochila de trilha com isolante', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_08_back', 'back', 'invox_wear_wardrobe23_cos_08_back', 'Mochila de expedição', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_09_back', 'back', 'invox_wear_wardrobe23_cos_09_back', 'Mochila tática modular', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cos_10_back', 'back', 'invox_wear_wardrobe23_cos_10_back', 'Mochila de escalada', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_11_back', 'back', 'invox_wear_wardrobe23_cos_11_back', 'Mochila de câmera', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_12_back', 'back', 'invox_wear_wardrobe23_cos_12_back', 'Mochila impermeável', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_13_back', 'back', 'invox_wear_wardrobe23_cos_13_back', 'Mochila de oficina', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cos_14_back', 'back', 'invox_wear_wardrobe23_cos_14_back', 'Mochila de resgate', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_15_back', 'back', 'invox_wear_wardrobe23_cos_15_back', 'Mochila de aviador', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_cos_16_back', 'back', 'invox_wear_wardrobe23_cos_16_back', 'Mochila de astronauta decorativa', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_17_back', 'back', 'invox_wear_wardrobe23_cos_17_back', 'Mochila rígida futurista', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_18_back', 'back', 'invox_wear_wardrobe23_cos_18_back', 'Mochila de entregador', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_19_back', 'back', 'invox_wear_wardrobe23_cos_19_back', 'Bolsa transversal compacta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_20_back', 'back', 'invox_wear_wardrobe23_cos_20_back', 'Bolsa mensageiro', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_21_back', 'back', 'invox_wear_wardrobe23_cos_21_back', 'Bolsa de viagem lateral', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_22_back', 'back', 'invox_wear_wardrobe23_cos_22_back', 'Saco esportivo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_23_back', 'back', 'invox_wear_wardrobe23_cos_23_back', 'Estojo técnico vertical', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_24_back', 'back', 'invox_wear_wardrobe23_cos_24_back', 'Estojo de desenho', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_25_back', 'back', 'invox_wear_wardrobe23_cos_25_back', 'Estojo de guitarra decorativa', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_26_back', 'back', 'invox_wear_wardrobe23_cos_26_back', 'Estojo de violino decorativo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_27_back', 'back', 'invox_wear_wardrobe23_cos_27_back', 'Rádio de expedição decorativo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_28_back', 'back', 'invox_wear_wardrobe23_cos_28_back', 'Tanque de mergulho decorativo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_29_back', 'back', 'invox_wear_wardrobe23_cos_29_back', 'Kit de camping dobrado', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_30_back', 'back', 'invox_wear_wardrobe23_cos_30_back', 'Caixa de ferramentas nas costas', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_31_back', 'back', 'invox_wear_wardrobe23_cos_31_back', 'Capa curta reta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_32_back', 'back', 'invox_wear_wardrobe23_cos_32_back', 'Capa com gola', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_33_back', 'back', 'invox_wear_wardrobe23_cos_33_back', 'Capa de herói recortada', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_34_back', 'back', 'invox_wear_wardrobe23_cos_34_back', 'Manto de viagem', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_35_back', 'back', 'invox_wear_wardrobe23_cos_35_back', 'Manto de mago', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cos_36_back', 'back', 'invox_wear_wardrobe23_cos_36_back', 'Poncho de costas', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cos_37_back', 'back', 'invox_wear_wardrobe23_cos_37_back', 'Asas de origami', 'epic', 'event', true),
  ('invox_wear_wardrobe23_cos_38_back', 'back', 'invox_wear_wardrobe23_cos_38_back', 'Asas mecânicas dobradas', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cos_39_back', 'back', 'invox_wear_wardrobe23_cos_39_back', 'Asas de dragão decorativas', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cos_40_back', 'back', 'invox_wear_wardrobe23_cos_40_back', 'Asas de penas estilizadas', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_cos_41_back', 'back', 'invox_wear_wardrobe23_cos_41_back', 'Pergaminho gigante', 'rare', 'store', true),
  ('invox_wear_wardrobe23_cos_42_back', 'back', 'invox_wear_wardrobe23_cos_42_back', 'Mochila de criatura autoral', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_01_outer', 'outer', 'invox_wear_wardrobe23_ext_01_outer', 'Moletom canguru clássico', 'common', 'starter', true),
  ('invox_wear_wardrobe23_ext_02_outer', 'outer', 'invox_wear_wardrobe23_ext_02_outer', 'Moletom oversized', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_03_outer', 'outer', 'invox_wear_wardrobe23_ext_03_outer', 'Moletom de zíper aberto', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_04_outer', 'outer', 'invox_wear_wardrobe23_ext_04_outer', 'Moletom cropped', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_05_outer', 'outer', 'invox_wear_wardrobe23_ext_05_outer', 'Moletom sem capuz', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_06_outer', 'outer', 'invox_wear_wardrobe23_ext_06_outer', 'Moletom de gola alta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_07_outer', 'outer', 'invox_wear_wardrobe23_ext_07_outer', 'Moletom de meio zíper', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_08_outer', 'outer', 'invox_wear_wardrobe23_ext_08_outer', 'Moletom técnico de painéis', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_09_outer', 'outer', 'invox_wear_wardrobe23_ext_09_outer', 'Moletom sem mangas', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_10_outer', 'outer', 'invox_wear_wardrobe23_ext_10_outer', 'Moletom de capuz amplo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_11_outer', 'outer', 'invox_wear_wardrobe23_ext_11_outer', 'Moletom com faixa lateral', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_12_outer', 'outer', 'invox_wear_wardrobe23_ext_12_outer', 'Moletom de barra assimétrica', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_13_outer', 'outer', 'invox_wear_wardrobe23_ext_13_outer', 'Bomber urbana', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_14_outer', 'outer', 'invox_wear_wardrobe23_ext_14_outer', 'Universitária com mangas contrastantes', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_15_outer', 'outer', 'invox_wear_wardrobe23_ext_15_outer', 'Jaqueta jeans curta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_16_outer', 'outer', 'invox_wear_wardrobe23_ext_16_outer', 'Jaqueta trucker alongada', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_17_outer', 'outer', 'invox_wear_wardrobe23_ext_17_outer', 'Jaqueta de couro biker', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_18_outer', 'outer', 'invox_wear_wardrobe23_ext_18_outer', 'Jaqueta de corrida', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_19_outer', 'outer', 'invox_wear_wardrobe23_ext_19_outer', 'Anorak de bolso frontal', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_20_outer', 'outer', 'invox_wear_wardrobe23_ext_20_outer', 'Corta-vento com pala', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_21_outer', 'outer', 'invox_wear_wardrobe23_ext_21_outer', 'Parka de expedição', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_22_outer', 'outer', 'invox_wear_wardrobe23_ext_22_outer', 'Puffer de gomos largos', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_23_outer', 'outer', 'invox_wear_wardrobe23_ext_23_outer', 'Puffer curta', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_24_outer', 'outer', 'invox_wear_wardrobe23_ext_24_outer', 'Jaqueta impermeável', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_25_outer', 'outer', 'invox_wear_wardrobe23_ext_25_outer', 'Jaqueta tática leve', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_ext_26_outer', 'outer', 'invox_wear_wardrobe23_ext_26_outer', 'Jaqueta de trabalho com reforços', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_ext_27_outer', 'outer', 'invox_wear_wardrobe23_ext_27_outer', 'Aviador com gola forrada', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_ext_28_outer', 'outer', 'invox_wear_wardrobe23_ext_28_outer', 'Jaqueta de snowboard', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_29_outer', 'outer', 'invox_wear_wardrobe23_ext_29_outer', 'Blazer de alfaiataria', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_30_outer', 'outer', 'invox_wear_wardrobe23_ext_30_outer', 'Blazer desconstruído', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_31_outer', 'outer', 'invox_wear_wardrobe23_ext_31_outer', 'Colete acolchoado', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_32_outer', 'outer', 'invox_wear_wardrobe23_ext_32_outer', 'Colete utilitário', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_33_outer', 'outer', 'invox_wear_wardrobe23_ext_33_outer', 'Colete de pescaria', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_34_outer', 'outer', 'invox_wear_wardrobe23_ext_34_outer', 'Colete social', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_35_outer', 'outer', 'invox_wear_wardrobe23_ext_35_outer', 'Colete esportivo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_36_outer', 'outer', 'invox_wear_wardrobe23_ext_36_outer', 'Colete de oficina', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ext_37_outer', 'outer', 'invox_wear_wardrobe23_ext_37_outer', 'Sobretudo com cinto', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ext_38_outer', 'outer', 'invox_wear_wardrobe23_ext_38_outer', 'Casaco naval de lapelas', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ext_39_outer', 'outer', 'invox_wear_wardrobe23_ext_39_outer', 'Trench curto', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_ext_40_outer', 'outer', 'invox_wear_wardrobe23_ext_40_outer', 'Poncho de viagem', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ext_41_outer', 'outer', 'invox_wear_wardrobe23_ext_41_outer', 'Kimono urbano', 'epic', 'event', true),
  ('invox_wear_wardrobe23_ext_42_outer', 'outer', 'invox_wear_wardrobe23_ext_42_outer', 'Manto arcano curto', 'legendary', 'event', true),
  ('invox_wear_wardrobe23_pes_01_shoes', 'shoes', 'invox_wear_wardrobe23_pes_01_shoes', 'Tênis de lona baixo', 'common', 'starter', true),
  ('invox_wear_wardrobe23_pes_02_shoes', 'shoes', 'invox_wear_wardrobe23_pes_02_shoes', 'Tênis de lona alto', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_03_shoes', 'shoes', 'invox_wear_wardrobe23_pes_03_shoes', 'Tênis retrô de corrida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_04_shoes', 'shoes', 'invox_wear_wardrobe23_pes_04_shoes', 'Tênis de corrida leve', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_05_shoes', 'shoes', 'invox_wear_wardrobe23_pes_05_shoes', 'Tênis de corrida com sola segmentada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_06_shoes', 'shoes', 'invox_wear_wardrobe23_pes_06_shoes', 'Tênis de trilha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_07_shoes', 'shoes', 'invox_wear_wardrobe23_pes_07_shoes', 'Tênis de basquete cano alto', 'common', 'starter', true),
  ('invox_wear_wardrobe23_pes_08_shoes', 'shoes', 'invox_wear_wardrobe23_pes_08_shoes', 'Tênis de basquete cano médio', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_09_shoes', 'shoes', 'invox_wear_wardrobe23_pes_09_shoes', 'Tênis de skate robusto', 'common', 'starter', true),
  ('invox_wear_wardrobe23_pes_10_shoes', 'shoes', 'invox_wear_wardrobe23_pes_10_shoes', 'Tênis de skate vulcanizado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_11_shoes', 'shoes', 'invox_wear_wardrobe23_pes_11_shoes', 'Tênis sem cadarço', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_12_shoes', 'shoes', 'invox_wear_wardrobe23_pes_12_shoes', 'Tênis de três fechos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_13_shoes', 'shoes', 'invox_wear_wardrobe23_pes_13_shoes', 'Tênis de couro minimalista', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_14_shoes', 'shoes', 'invox_wear_wardrobe23_pes_14_shoes', 'Tênis de plataforma', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_15_shoes', 'shoes', 'invox_wear_wardrobe23_pes_15_shoes', 'Tênis de malha com cano', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_16_shoes', 'shoes', 'invox_wear_wardrobe23_pes_16_shoes', 'Tênis de quadra clássico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_17_shoes', 'shoes', 'invox_wear_wardrobe23_pes_17_shoes', 'Tênis de treino estável', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_18_shoes', 'shoes', 'invox_wear_wardrobe23_pes_18_shoes', 'Tênis de caminhada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_19_shoes', 'shoes', 'invox_wear_wardrobe23_pes_19_shoes', 'Tênis de futebol de salão', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_20_shoes', 'shoes', 'invox_wear_wardrobe23_pes_20_shoes', 'Tênis de tênis com reforço lateral', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_21_shoes', 'shoes', 'invox_wear_wardrobe23_pes_21_shoes', 'Tênis técnico de amarração rápida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_22_shoes', 'shoes', 'invox_wear_wardrobe23_pes_22_shoes', 'Tênis de sola dividida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_23_shoes', 'shoes', 'invox_wear_wardrobe23_pes_23_shoes', 'Tênis de biqueira reforçada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_24_shoes', 'shoes', 'invox_wear_wardrobe23_pes_24_shoes', 'Tênis de cano dobrado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_25_shoes', 'shoes', 'invox_wear_wardrobe23_pes_25_shoes', 'Tênis com meia esportiva', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_26_shoes', 'shoes', 'invox_wear_wardrobe23_pes_26_shoes', 'Tênis com tira diagonal', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_27_shoes', 'shoes', 'invox_wear_wardrobe23_pes_27_shoes', 'Tênis de painéis multicamada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_28_shoes', 'shoes', 'invox_wear_wardrobe23_pes_28_shoes', 'Tênis retrô de língua larga', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_29_shoes', 'shoes', 'invox_wear_wardrobe23_pes_29_shoes', 'Tênis futurista modular', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_30_shoes', 'shoes', 'invox_wear_wardrobe23_pes_30_shoes', 'Tênis robótico articulado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_31_shoes', 'shoes', 'invox_wear_wardrobe23_pes_31_shoes', 'Tênis com iluminação discreta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_32_shoes', 'shoes', 'invox_wear_wardrobe23_pes_32_shoes', 'Tênis de aventura com polaina', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_33_shoes', 'shoes', 'invox_wear_wardrobe23_pes_33_shoes', 'Bota de trilha', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_pes_34_shoes', 'shoes', 'invox_wear_wardrobe23_pes_34_shoes', 'Bota urbana de amarrar', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_35_shoes', 'shoes', 'invox_wear_wardrobe23_pes_35_shoes', 'Bota Chelsea', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_36_shoes', 'shoes', 'invox_wear_wardrobe23_pes_36_shoes', 'Bota de trabalho', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_37_shoes', 'shoes', 'invox_wear_wardrobe23_pes_37_shoes', 'Coturno tático', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_pes_38_shoes', 'shoes', 'invox_wear_wardrobe23_pes_38_shoes', 'Coturno de paraquedista', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_39_shoes', 'shoes', 'invox_wear_wardrobe23_pes_39_shoes', 'Bota biker', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_40_shoes', 'shoes', 'invox_wear_wardrobe23_pes_40_shoes', 'Bota de motocross', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_41_shoes', 'shoes', 'invox_wear_wardrobe23_pes_41_shoes', 'Bota de neve', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_pes_42_shoes', 'shoes', 'invox_wear_wardrobe23_pes_42_shoes', 'Galocha curta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_43_shoes', 'shoes', 'invox_wear_wardrobe23_pes_43_shoes', 'Galocha alta', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_44_shoes', 'shoes', 'invox_wear_wardrobe23_pes_44_shoes', 'Bota western', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_45_shoes', 'shoes', 'invox_wear_wardrobe23_pes_45_shoes', 'Bota de aviação', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_46_shoes', 'shoes', 'invox_wear_wardrobe23_pes_46_shoes', 'Bota de explorador fantástico', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_47_shoes', 'shoes', 'invox_wear_wardrobe23_pes_47_shoes', 'Bota de ponta dividida', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_48_shoes', 'shoes', 'invox_wear_wardrobe23_pes_48_shoes', 'Bota espacial decorativa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_49_shoes', 'shoes', 'invox_wear_wardrobe23_pes_49_shoes', 'Oxford de biqueira marcada', 'common', 'starter', true),
  ('invox_wear_wardrobe23_pes_50_shoes', 'shoes', 'invox_wear_wardrobe23_pes_50_shoes', 'Derby de cadarço', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_51_shoes', 'shoes', 'invox_wear_wardrobe23_pes_51_shoes', 'Brogue de painéis', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_52_shoes', 'shoes', 'invox_wear_wardrobe23_pes_52_shoes', 'Mocassim de tira', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_53_shoes', 'shoes', 'invox_wear_wardrobe23_pes_53_shoes', 'Mocassim com costura elevada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_54_shoes', 'shoes', 'invox_wear_wardrobe23_pes_54_shoes', 'Sapato de fivela', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_55_shoes', 'shoes', 'invox_wear_wardrobe23_pes_55_shoes', 'Sapato de duas fivelas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_56_shoes', 'shoes', 'invox_wear_wardrobe23_pes_56_shoes', 'Sapato social de salto baixo', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_57_shoes', 'shoes', 'invox_wear_wardrobe23_pes_57_shoes', 'Sandália de tiras', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_58_shoes', 'shoes', 'invox_wear_wardrobe23_pes_58_shoes', 'Sandália de trilha', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_59_shoes', 'shoes', 'invox_wear_wardrobe23_pes_59_shoes', 'Chinelo de tira larga', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_pes_60_shoes', 'shoes', 'invox_wear_wardrobe23_pes_60_shoes', 'Tamanco fechado', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_01_shirt', 'shirt', 'invox_wear_wardrobe23_reg_01_shirt', 'Regata essencial de alça larga', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_02_shirt', 'shirt', 'invox_wear_wardrobe23_reg_02_shirt', 'Regata cavada de treino', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_03_shirt', 'shirt', 'invox_wear_wardrobe23_reg_03_shirt', 'Regata de costas em Y', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_05_shirt', 'shirt', 'invox_wear_wardrobe23_reg_05_shirt', 'Regata canelada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_06_shirt', 'shirt', 'invox_wear_wardrobe23_reg_06_shirt', 'Regata longline', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_07_shirt', 'shirt', 'invox_wear_wardrobe23_reg_07_shirt', 'Top esportivo de faixa dupla', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_08_shirt', 'shirt', 'invox_wear_wardrobe23_reg_08_shirt', 'Top de alças cruzadas', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_09_shirt', 'shirt', 'invox_wear_wardrobe23_reg_09_shirt', 'Regata de corrida com recortes', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_10_shirt', 'shirt', 'invox_wear_wardrobe23_reg_10_shirt', 'Blusa térmica segmentada', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_11_shirt', 'shirt', 'invox_wear_wardrobe23_reg_11_shirt', 'Segunda pele de gola baixa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_12_shirt', 'shirt', 'invox_wear_wardrobe23_reg_12_shirt', 'Malha de manga três quartos', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_13_shirt', 'shirt', 'invox_wear_wardrobe23_reg_13_shirt', 'Suéter de gola V', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_15_shirt', 'shirt', 'invox_wear_wardrobe23_reg_15_shirt', 'Suéter de trama grossa', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_16_shirt', 'shirt', 'invox_wear_wardrobe23_reg_16_shirt', 'Blusa de gola barco', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_17_shirt', 'shirt', 'invox_wear_wardrobe23_reg_17_shirt', 'Malha com meio zíper', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_reg_18_shirt', 'shirt', 'invox_wear_wardrobe23_reg_18_shirt', 'Colete de tricô', 'uncommon', 'store', true),
  ('invox_wear_wardrobe23_ros_01_face', 'face', 'invox_wear_wardrobe23_ros_01_face', 'Óculos de aro redondo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_02_face', 'face', 'invox_wear_wardrobe23_ros_02_face', 'Óculos de aro retangular', 'common', 'starter', true),
  ('invox_wear_wardrobe23_ros_03_face', 'face', 'invox_wear_wardrobe23_ros_03_face', 'Óculos de aro hexagonal', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_04_face', 'face', 'invox_wear_wardrobe23_ros_04_face', 'Óculos aviador', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_05_face', 'face', 'invox_wear_wardrobe23_ros_05_face', 'Óculos esportivos envolventes', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_06_face', 'face', 'invox_wear_wardrobe23_ros_06_face', 'Óculos retrô de meia armação', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_07_face', 'face', 'invox_wear_wardrobe23_ros_07_face', 'Óculos de proteção transparente', 'rare', 'achievement', true),
  ('invox_wear_wardrobe23_ros_08_face', 'face', 'invox_wear_wardrobe23_ros_08_face', 'Óculos de voo sobre o visor', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_09_face', 'face', 'invox_wear_wardrobe23_ros_09_face', 'Monóculo técnico', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_10_face', 'face', 'invox_wear_wardrobe23_ros_10_face', 'Máscara urbana de tecido', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_11_face', 'face', 'invox_wear_wardrobe23_ros_11_face', 'Respirador de oficina decorativo', 'rare', 'store', true),
  ('invox_wear_wardrobe23_ros_12_face', 'face', 'invox_wear_wardrobe23_ros_12_face', 'Máscara de fantasia autoral', 'epic', 'event', true),
  ('knife_shape_rescue', 'knife_shape', 'knife_shape_rescue', 'Lâmina de Resgate', 'rare', 'event', true),
  ('knife_shape_tanto', 'knife_shape', 'knife_shape_tanto', 'Lâmina Chanfrada', 'uncommon', 'store', true),
  ('knife_shape_trailing_point', 'knife_shape', 'knife_shape_trailing_point', 'Lâmina Curva', 'epic', 'achievement', true),
  ('weapon_finish_amethyst', 'weapon_finish', 'weapon_finish_amethyst', 'Ametista', 'legendary', 'event', true),
  ('weapon_finish_arctic', 'weapon_finish', 'weapon_finish_arctic', 'Ártico', 'rare', 'store', true),
  ('weapon_finish_carbon', 'weapon_finish', 'weapon_finish_carbon', 'Carbono', 'common', 'store', true),
  ('weapon_finish_ember', 'weapon_finish', 'weapon_finish_ember', 'Brasa', 'epic', 'achievement', true),
  ('weapon_finish_ocean', 'weapon_finish', 'weapon_finish_ocean', 'Oceano', 'rare', 'achievement', true),
  ('weapon_finish_sand', 'weapon_finish', 'weapon_finish_sand', 'Areia', 'uncommon', 'store', true);

commit;

-- Link the Epic identity verified by invox-api to the existing player UUID.
begin;

alter table invox_private.player_accounts
  add column epic_account_id text collate "C" unique check (epic_account_id ~ '^[0-9a-f]{32}$');

-- Keep the Supabase Auth deletion cascade for existing Google player rows.
-- Epic player UUIDs are owned by INVOX and have no matching auth.users row.
alter table invox_private.player_accounts
  add column legacy_auth_user_id uuid generated always as (
    case when epic_account_id is null then user_id end
  ) stored references auth.users(id) on delete cascade,
  drop constraint player_accounts_user_id_fkey;

create index player_accounts_legacy_auth_user_id_idx
  on invox_private.player_accounts (legacy_auth_user_id) where legacy_auth_user_id is not null;

grant insert (epic_account_id), update (display_name) on invox_private.player_accounts to service_role;

create function public.invox_epic_player_bootstrap(p_epic_account_id text, p_display_name text) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_account invox_private.player_accounts;
  v_display_name text;
begin
  if p_epic_account_id is null or p_epic_account_id !~ '^[0-9a-f]{32}$' then
    raise exception 'Invalid Epic account ID' using errcode = '22023';
  end if;

  v_display_name := nullif(pg_catalog.btrim(pg_catalog.left(pg_catalog.btrim(pg_catalog.regexp_replace(
    pg_catalog.regexp_replace(pg_catalog.left(p_display_name, 160), U&'[\200B-\200F\202A-\202E\2060-\2069\FEFF]', '', 'g'),
    '[[:space:][:cntrl:]]+', ' ', 'g'
  )), 32)), '');

  select * into v_account from invox_private.player_accounts where epic_account_id = p_epic_account_id;
  if not found then
    insert into invox_private.player_accounts (user_id, epic_account_id, display_name)
    values (pg_catalog.gen_random_uuid(), p_epic_account_id, coalesce(v_display_name, 'Jogador Epic'))
    on conflict (epic_account_id) do nothing
    returning * into v_account;
    if not found then
      select * into strict v_account from invox_private.player_accounts where epic_account_id = p_epic_account_id;
    end if;
  end if;

  if v_account.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;
  if v_display_name is not null and v_account.display_name <> v_display_name then
    update invox_private.player_accounts set display_name = v_display_name
    where user_id = v_account.user_id and banned_at is null
    returning * into v_account;
    if not found then
      return pg_catalog.jsonb_build_object('status', 'banned');
    end if;
  end if;
  return pg_catalog.jsonb_build_object(
    'status', 'active',
    'account', pg_catalog.jsonb_build_object(
      'id', v_account.user_id, 'displayName', v_account.display_name, 'createdAt', v_account.created_at
    )
  );
end;
$$;

create function public.invox_epic_player_id(p_epic_account_id text) returns uuid
language sql stable security invoker set search_path = '' as $$
  select user_id from invox_private.player_accounts where epic_account_id = p_epic_account_id;
$$;

revoke all on function public.invox_epic_player_bootstrap(text, text), public.invox_epic_player_id(text)
  from public, anon, authenticated, service_role;
grant execute on function public.invox_epic_player_bootstrap(text, text), public.invox_epic_player_id(text)
  to service_role;

create or replace function public.invox_player_cosmetics_snapshot(
  p_user_id uuid, p_catalog_revision bigint default null, p_inventory_revision bigint default null
) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_catalog_revision bigint;
  v_inventory_revision bigint;
  v_banned_at timestamptz;
  v_epic_account_id text;
  v_result jsonb;
  v_rows jsonb;
begin
  select banned_at, epic_account_id into v_banned_at, v_epic_account_id
  from invox_private.player_accounts where user_id = p_user_id;
  if not found or (v_epic_account_id is null and invox_private.google_player_display_name(p_user_id) is null) then
    return pg_catalog.jsonb_build_object('status', 'google_required');
  end if;
  if v_banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;

  select revision into strict v_catalog_revision from invox_private.cosmetic_catalogue_revision where singleton;
  v_inventory_revision := invox_private.cosmetic_inventory_revision(p_user_id);
  v_result := pg_catalog.jsonb_build_object('status', 'active',
    'catalogRevision', v_catalog_revision, 'inventoryRevision', v_inventory_revision);

  if p_catalog_revision is distinct from v_catalog_revision then
    select coalesce(pg_catalog.jsonb_agg(invox_private.cosmetic_output(item) order by item.item_id), '[]'::jsonb)
    into v_rows from invox_private.cosmetic_catalogue item;
    v_result := v_result || pg_catalog.jsonb_build_object('items', v_rows);
  end if;
  if p_inventory_revision is distinct from v_inventory_revision then
    select coalesce(pg_catalog.jsonb_agg(item_id order by item_id), '[]'::jsonb)
    into v_rows from invox_private.player_cosmetic_inventory where player_id = p_user_id;
    v_result := v_result || pg_catalog.jsonb_build_object('ownedItemIds', v_rows);
  end if;
  return v_result;
end;
$$;

create or replace function public.invox_admin_player_cosmetic_set(
  p_admin_id uuid, p_user_id uuid, p_item_id text, p_owned boolean, p_request_id uuid, p_reason text default ''
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_item_source text;
  v_banned_at timestamptz;
  v_epic_account_id text;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_request jsonb;
  v_result jsonb;
  v_changed boolean;
  v_revision bigint;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_user_id is null or p_request_id is null or p_owned is null or p_item_id is null
    or p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$' or pg_catalog.char_length(v_reason) > 240 then
    raise exception 'Invalid inventory action' using errcode = '22023';
  end if;

  v_request := pg_catalog.jsonb_build_object('kind', 'inventory', 'playerId', p_user_id,
    'itemId', p_item_id, 'owned', p_owned, 'reason', v_reason);
  v_result := invox_private.replay_cosmetic_admin_action(p_admin_id, p_request_id, v_request);
  if v_result is not null then return v_result; end if;

  -- Serialize against the account ban and against other grants to this player.
  select banned_at, epic_account_id into v_banned_at, v_epic_account_id
  from invox_private.player_accounts where user_id = p_user_id for no key update;
  if not found then raise exception 'Player account not found' using errcode = 'P0002'; end if;
  if v_banned_at is not null then raise exception 'invox_account_banned' using errcode = '55000'; end if;
  if v_epic_account_id is null and invox_private.google_player_display_name(p_user_id) is null then
    raise exception 'Player account needs a verified identity' using errcode = '22023';
  end if;

  select unlock_source into v_item_source from invox_private.cosmetic_catalogue where item_id = p_item_id;
  if not found then raise exception 'Cosmetic not found' using errcode = 'P0002'; end if;
  if v_item_source = 'starter' then raise exception 'invox_starter_item' using errcode = '55000'; end if;

  if p_owned then
    insert into invox_private.player_cosmetic_inventory (player_id, item_id) values (p_user_id, p_item_id)
    on conflict (player_id, item_id) do nothing;
    v_changed := found;
  else
    delete from invox_private.player_cosmetic_inventory where player_id = p_user_id and item_id = p_item_id;
    v_changed := found;
  end if;

  if v_changed then
    insert into invox_private.player_cosmetic_revision as versions (player_id, revision) values (p_user_id, 1)
    on conflict (player_id) do update set revision = versions.revision + 1
    returning revision into v_revision;
  else
    v_revision := invox_private.cosmetic_inventory_revision(p_user_id);
  end if;

  v_result := pg_catalog.jsonb_build_object('itemId', p_item_id, 'owned', p_owned,
    'changed', v_changed, 'replayed', false, 'inventoryRevision', v_revision);
  insert into invox_private.cosmetic_admin_actions (admin_id, request_id, player_id, item_id, request, result)
  values (p_admin_id, p_request_id, p_user_id, p_item_id, v_request, v_result);
  return v_result;
end;
$$;

commit;

-- Store progress belongs to the verified Epic player, independent of the device.
begin;

create table invox_private.player_store_progress (
  player_id uuid primary key references invox_private.player_accounts(user_id) on delete cascade,
  coins integer not null default 0 check (coins between 0 and 2000000000),
  level integer not null default 1 check (level >= 1)
);

-- Starter sets are native art and deliberately do not acquire a rarity or a
-- purchase requirement simply because they can be added to the wishlist.
create table invox_private.store_native_outfits (
  item_id text collate "C" primary key check (item_id ~ '^invox_set_[a-z0-9_]{1,69}$')
);
insert into invox_private.store_native_outfits (item_id) values
  ('invox_set_abobora'),
  ('invox_set_adventurer'),
  ('invox_set_agente_secreto'),
  ('invox_set_alienigena'),
  ('invox_set_anao'),
  ('invox_set_arqueiro'),
  ('invox_set_astronauta'),
  ('invox_set_ballet_dancer'),
  ('invox_set_banana'),
  ('invox_set_bruxa'),
  ('invox_set_cavaleiro'),
  ('invox_set_chef'),
  ('invox_set_ciclope'),
  ('invox_set_cientista'),
  ('invox_set_congelado'),
  ('invox_set_cowboy'),
  ('invox_set_dinosaur'),
  ('invox_set_duck'),
  ('invox_set_elfo'),
  ('invox_set_esqueleto'),
  ('invox_set_executive'),
  ('invox_set_firefighter'),
  ('invox_set_flamejante'),
  ('invox_set_footballer'),
  ('invox_set_forcas_especiais'),
  ('invox_set_general'),
  ('invox_set_goblin'),
  ('invox_set_lenda_do_invox'),
  ('invox_set_lobisomem'),
  ('invox_set_lumberjack'),
  ('invox_set_mage'),
  ('invox_set_magician'),
  ('invox_set_necromante'),
  ('invox_set_ninja'),
  ('invox_set_piloto'),
  ('invox_set_pirata'),
  ('invox_set_pizza'),
  ('invox_set_protecao_radioativa'),
  ('invox_set_quimico'),
  ('invox_set_radioativo'),
  ('invox_set_robo'),
  ('invox_set_robo_de_ouro'),
  ('invox_set_samurai'),
  ('invox_set_santa'),
  ('invox_set_street_dance'),
  ('invox_set_unicorn'),
  ('invox_set_urso'),
  ('invox_set_viking'),
  ('invox_set_void'),
  ('invox_set_zumbi');

create table invox_private.player_wishlist (
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  item_id text collate "C" not null check (item_id ~ '^[a-z][a-z0-9_-]{0,79}$'),
  primary key (player_id, item_id)
);

create table invox_private.reward_codes (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  code text collate "C" not null unique check (code ~ '^[A-Z0-9][A-Z0-9_-]{3,31}$'),
  reward_coins integer not null check (reward_coins between 0 and 1000000),
  reward_item_id text collate "C" references invox_private.cosmetic_catalogue(item_id),
  active boolean not null default true,
  expires_at timestamptz,
  max_uses integer check (max_uses between 1 and 1000000),
  uses integer not null default 0 check (uses >= 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  check (reward_coins > 0 or reward_item_id is not null),
  check (max_uses is null or uses <= max_uses)
);

create index reward_codes_page_idx on invox_private.reward_codes (created_at desc, id desc);
create index reward_codes_reward_item_idx on invox_private.reward_codes (reward_item_id) where reward_item_id is not null;
create index reward_codes_created_by_idx on invox_private.reward_codes (created_by) where created_by is not null;

create table invox_private.reward_code_redemptions (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  code_id uuid not null references invox_private.reward_codes(id),
  player_id uuid not null references invox_private.player_accounts(user_id) on delete cascade,
  coins integer not null check (coins between 0 and 1000000),
  reward_item_id text collate "C" references invox_private.cosmetic_catalogue(item_id),
  created_at timestamptz not null default pg_catalog.statement_timestamp(),
  unique (code_id, player_id),
  check (coins > 0 or reward_item_id is not null)
);

create index reward_code_redemptions_page_idx on invox_private.reward_code_redemptions (code_id, created_at desc, id desc);
create index reward_code_redemptions_player_idx on invox_private.reward_code_redemptions (player_id);
create index reward_code_redemptions_item_idx on invox_private.reward_code_redemptions (reward_item_id) where reward_item_id is not null;

alter table invox_private.player_store_progress enable row level security;
alter table invox_private.store_native_outfits enable row level security;
alter table invox_private.player_wishlist enable row level security;
alter table invox_private.reward_codes enable row level security;
alter table invox_private.reward_code_redemptions enable row level security;

revoke all on table invox_private.player_store_progress, invox_private.store_native_outfits,
  invox_private.player_wishlist, invox_private.reward_codes, invox_private.reward_code_redemptions
  from public, anon, authenticated, service_role;
grant select, insert (player_id, coins), update (coins) on invox_private.player_store_progress to service_role;
grant select on invox_private.store_native_outfits to service_role;
grant select, insert (player_id, item_id), delete on invox_private.player_wishlist to service_role;
grant select, insert (code, reward_coins, reward_item_id, active, expires_at, max_uses, created_by),
  update (reward_coins, reward_item_id, active, expires_at, max_uses, uses) on invox_private.reward_codes to service_role;
grant select, insert (code_id, player_id, coins, reward_item_id) on invox_private.reward_code_redemptions to service_role;

create function public.invox_player_store_state(p_player_id uuid) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
  v_progress invox_private.player_store_progress;
  v_wishlist jsonb;
begin
  select * into v_player from invox_private.player_accounts where user_id = p_player_id;
  if not found or v_player.epic_account_id is null then
    return pg_catalog.jsonb_build_object('status', 'account_not_initialized');
  end if;
  if v_player.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;

  select * into v_progress from invox_private.player_store_progress where player_id = p_player_id;
  select coalesce(pg_catalog.jsonb_agg(item_id order by item_id), '[]'::jsonb)
    into v_wishlist from invox_private.player_wishlist where player_id = p_player_id;
  return pg_catalog.jsonb_build_object('status', 'active', 'coins', coalesce(v_progress.coins, 0),
    'level', coalesce(v_progress.level, 1), 'wishlist', v_wishlist);
end;
$$;

create function public.invox_player_wishlist_set(p_player_id uuid, p_item_id text, p_favorite boolean) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
begin
  if p_item_id is null or p_item_id !~ '^[a-z][a-z0-9_-]{0,79}$' or p_favorite is null then
    raise exception 'Invalid wishlist selection' using errcode = '22023';
  end if;

  -- Serializes changes to the same player's list and with account moderation.
  select * into v_player from invox_private.player_accounts where user_id = p_player_id for no key update;
  if not found or v_player.epic_account_id is null then
    return pg_catalog.jsonb_build_object('status', 'account_not_initialized');
  end if;
  if v_player.banned_at is not null then
    return pg_catalog.jsonb_build_object('status', 'banned');
  end if;

  if p_favorite then
    if not exists (select 1 from invox_private.store_native_outfits where item_id = p_item_id)
      and not exists (select 1 from invox_private.cosmetic_catalogue item where item.item_id = p_item_id and (
        item.active or exists (select 1 from invox_private.player_cosmetic_inventory owned
          where owned.player_id = p_player_id and owned.item_id = item.item_id)
      )) then
      return pg_catalog.jsonb_build_object('status', 'item_unavailable');
    end if;
    if not exists (select 1 from invox_private.player_wishlist where player_id = p_player_id and item_id = p_item_id) then
      if (select pg_catalog.count(*) from invox_private.player_wishlist where player_id = p_player_id) >= 2048 then
        return pg_catalog.jsonb_build_object('status', 'wishlist_full');
      end if;
      insert into invox_private.player_wishlist (player_id, item_id) values (p_player_id, p_item_id);
    end if;
  else
    delete from invox_private.player_wishlist where player_id = p_player_id and item_id = p_item_id;
  end if;
  return public.invox_player_store_state(p_player_id);
end;
$$;

create function public.invox_player_redeem_code(p_player_id uuid, p_code text) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_player invox_private.player_accounts;
  v_code invox_private.reward_codes;
  v_awarded_item text;
  v_wallet integer;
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
  if v_code.reward_item_id is not null then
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
  insert into invox_private.reward_code_redemptions (code_id, player_id, coins, reward_item_id)
    values (v_code.id, p_player_id, v_code.reward_coins, v_awarded_item);
  update invox_private.reward_codes set uses = uses + 1 where id = v_code.id;
  return public.invox_player_store_state(p_player_id) ||
    pg_catalog.jsonb_build_object('reward', pg_catalog.jsonb_build_object('coins', v_code.reward_coins, 'itemId', v_awarded_item));
end;
$$;

create function invox_private.reward_code_output(p_record invox_private.reward_codes) returns jsonb
language sql stable security invoker set search_path = '' as $$
  select pg_catalog.jsonb_build_object(
    'id', p_record.id, 'code', p_record.code, 'coins', p_record.reward_coins, 'itemId', p_record.reward_item_id,
    'active', p_record.active, 'expiresAt', p_record.expires_at, 'maxUses', p_record.max_uses,
    'uses', p_record.uses, 'createdAt', p_record.created_at
  );
$$;

create function public.invox_admin_reward_codes_list(p_admin_id uuid, p_cursor uuid, p_limit integer) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_before timestamptz;
  v_page jsonb;
  v_cursor uuid;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_limit is null or p_limit not between 1 and 100 then
    raise exception 'Invalid page size' using errcode = '22023';
  end if;
  if p_cursor is not null then
    select created_at into v_before from invox_private.reward_codes where id = p_cursor;
    if not found then raise exception 'Invalid code cursor' using errcode = '22023'; end if;
  end if;
  with candidates as (
    select code_row as record, id, created_at from invox_private.reward_codes code_row
    where p_cursor is null or (created_at, id) < (v_before, p_cursor)
    order by created_at desc, id desc limit p_limit + 1
  ), page as (
    select * from candidates order by created_at desc, id desc limit p_limit
  )
  select coalesce(pg_catalog.jsonb_agg(invox_private.reward_code_output(record) order by created_at desc, id desc), '[]'::jsonb),
    case when (select pg_catalog.count(*) from candidates) > p_limit
      then (select id from page order by created_at, id limit 1) end
    into v_page, v_cursor from page;
  return pg_catalog.jsonb_build_object('codes', v_page, 'nextCursor', v_cursor);
end;
$$;

create function public.invox_admin_reward_code_save(
  p_admin_id uuid, p_id uuid, p_code text, p_coins integer, p_item_id text,
  p_active boolean, p_expires_at timestamptz, p_max_uses integer
) returns jsonb
language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_saved invox_private.reward_codes;
begin
  perform public.invox_multipart_admin(p_admin_id);
  if p_code is null or p_code !~ '^[A-Z0-9][A-Z0-9_-]{3,31}$' or
    p_active is null or p_coins is null or p_coins not between 0 and 1000000 or
    (p_coins = 0 and p_item_id is null) or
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
    insert into invox_private.reward_codes (code, reward_coins, reward_item_id, active, expires_at, max_uses, created_by)
      values (p_code, p_coins, p_item_id, p_active, p_expires_at, p_max_uses, p_admin_id)
      on conflict (code) do nothing returning * into v_saved;
    if not found then return pg_catalog.jsonb_build_object('status', 'code_conflict'); end if;
  else
    update invox_private.reward_codes set reward_coins = p_coins, reward_item_id = p_item_id,
      active = p_active, expires_at = p_expires_at, max_uses = p_max_uses
      where id = p_id returning * into v_saved;
  end if;
  return pg_catalog.jsonb_build_object('status', 'saved', 'code', invox_private.reward_code_output(v_saved));
end;
$$;

create function public.invox_admin_reward_code_redemptions(p_admin_id uuid, p_code_id uuid, p_cursor uuid, p_limit integer) returns jsonb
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
    select id, player_id, coins, reward_item_id, created_at from invox_private.reward_code_redemptions
    where code_id = p_code_id and (p_cursor is null or (created_at, id) < (v_before, p_cursor))
    order by created_at desc, id desc limit p_limit + 1
  ), page as (
    select * from candidates order by created_at desc, id desc limit p_limit
  )
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id', page.id, 'playerId', page.player_id,
      'displayName', player.display_name, 'coins', page.coins, 'itemId', page.reward_item_id,
      'createdAt', page.created_at) order by page.created_at desc, page.id desc), '[]'::jsonb),
    case when (select pg_catalog.count(*) from candidates) > p_limit
      then (select id from page order by created_at, id limit 1) end
    into v_page, v_cursor from page
    join invox_private.player_accounts player on player.user_id = page.player_id;
  return pg_catalog.jsonb_build_object('status', 'listed', 'redemptions', v_page, 'nextCursor', v_cursor);
end;
$$;

revoke all on function public.invox_player_store_state(uuid), public.invox_player_wishlist_set(uuid, text, boolean),
  public.invox_player_redeem_code(uuid, text), invox_private.reward_code_output(invox_private.reward_codes),
  public.invox_admin_reward_codes_list(uuid, uuid, integer),
  public.invox_admin_reward_code_save(uuid, uuid, text, integer, text, boolean, timestamptz, integer),
  public.invox_admin_reward_code_redemptions(uuid, uuid, uuid, integer)
  from public, anon, authenticated, service_role;

grant execute on function public.invox_player_store_state(uuid), public.invox_player_wishlist_set(uuid, text, boolean),
  public.invox_player_redeem_code(uuid, text), invox_private.reward_code_output(invox_private.reward_codes),
  public.invox_admin_reward_codes_list(uuid, uuid, integer),
  public.invox_admin_reward_code_save(uuid, uuid, text, integer, text, boolean, timestamptz, integer),
  public.invox_admin_reward_code_redemptions(uuid, uuid, uuid, integer)
  to service_role;

commit;
