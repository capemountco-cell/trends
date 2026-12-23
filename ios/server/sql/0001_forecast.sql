-- Forecast iOS backend. Additive only: every object is prefixed forecast_ and nothing else is touched.
-- All tables are reachable only by the forecast-api edge function (service role). RLS is on with no client policies.

create table public.forecast_settings (key text primary key, value jsonb not null, updated_at timestamptz not null default now());
create table public.forecast_accounts (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text,
  pin_salt text not null,
  pin_hash text not null,
  failed_attempts int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);
create table public.forecast_sessions (
  token_hash text primary key,
  role text not null check (role in ('user','admin')),
  account_id uuid references public.forecast_accounts(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  check ((role = 'user') = (account_id is not null))
);
create table public.forecast_dashboards (
  account_id uuid not null references public.forecast_accounts(id) on delete cascade,
  id uuid not null,
  name text not null,
  payload jsonb not null,
  created_at timestamptz not null,
  updated_at timestamptz not null default now(),
  primary key (account_id, id)
);
create table public.forecast_searches (
  id bigint generated always as identity primary key,
  keywords text[] not null,
  keyword_count int not null,
  cached boolean not null default false,
  created_at timestamptz not null default now()
);
create index forecast_searches_created on public.forecast_searches (created_at);
create table public.forecast_trials (subject text primary key, used int not null default 0, credits int not null default 0, updated_at timestamptz not null default now());
create table public.forecast_entitlements (
  account_id uuid primary key references public.forecast_accounts(id) on delete cascade,
  plan text not null check (plan in ('weekly','monthly','yearly')),
  expires_at timestamptz not null,
  source text not null,
  transaction_id text not null unique,
  updated_at timestamptz not null default now()
);
create table public.forecast_shares (
  id text primary key,
  params jsonb not null,
  snapshot jsonb,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '1 year'
);
create table public.forecast_api_keys (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  secret_id uuid,
  env_name text,
  last_four text not null default '',
  priority int not null default 100,
  is_default boolean not null default false,
  used int not null default 0,
  reset_day int not null default 1 check (reset_day between 1 and 28),
  period_start date not null default date_trunc('month', now() at time zone 'utc')::date,
  exhausted boolean not null default false,
  last_error text,
  created_at timestamptz not null default now(),
  check ((secret_id is null) <> (env_name is null))
);
create unique index forecast_api_keys_one_default on public.forecast_api_keys (is_default) where is_default;
create table public.forecast_audit (id bigint generated always as identity primary key, action text not null, detail jsonb not null default '{}', created_at timestamptz not null default now());
create table public.forecast_cache (key text primary key, response jsonb not null, created_at timestamptz not null default now());
create table public.forecast_rate (bucket text not null, window_start timestamptz not null, hits int not null, primary key (bucket, window_start));

do $$ declare t text; begin
  foreach t in array array['settings','accounts','sessions','dashboards','searches','trials','entitlements','shares','api_keys','audit','cache','rate'] loop
    execute format('alter table public.forecast_%I enable row level security', t);
    execute format('revoke all on public.forecast_%I from anon, authenticated', t);
    execute format('comment on table public.forecast_%I is %L', t, 'forecast: Forecast iOS app. Service role only, via the forecast-api edge function; no client policies.');
  end loop;
end $$;

insert into public.forecast_settings (key, value) values
  ('paywall_enabled', 'false'), ('free_searches', '1'), ('trial_override_enabled', 'true'), ('share_base_url', 'null'), ('key_threshold', '249');

-- Atomic rate limit: true while the caller is within the limit.
create function public.forecast_rate_hit(p_bucket text, p_limit int, p_seconds int) returns boolean
language plpgsql security definer set search_path = '' as $$
declare w timestamptz := to_timestamp(floor(extract(epoch from now()) / p_seconds) * p_seconds); n int;
begin
  insert into public.forecast_rate values (p_bucket, w, 1)
    on conflict (bucket, window_start) do update set hits = public.forecast_rate.hits + 1 returning hits into n;
  if random() < 0.01 then delete from public.forecast_rate where window_start < now() - interval '2 days'; end if;
  return n <= p_limit;
end $$;

-- The current usage period of a key that resets on a given day of the month (UTC).
create function public.forecast_period(p_day int) returns date language sql stable set search_path = '' as $$
  select (case when extract(day from now() at time zone 'utc') >= p_day
    then date_trunc('month', now() at time zone 'utc')
    else date_trunc('month', now() at time zone 'utc') - interval '1 month' end + make_interval(days => p_day - 1))::date
$$;

create function public.forecast_roll_periods() returns void language sql security definer set search_path = '' as $$
  update public.forecast_api_keys set used = 0, exhausted = false, last_error = null, period_start = public.forecast_period(reset_day)
  where period_start < public.forecast_period(reset_day)
$$;

-- Picks the next key and counts one search in the same transaction. The lock serializes concurrent batches,
-- so two requests can't both take the last search below the threshold.
create function public.forecast_reserve_key(p_override boolean, p_exclude uuid[]) returns table (id uuid, name text, secret text, env_name text)
language plpgsql security definer set search_path = '' as $$
declare k public.forecast_api_keys; lim int;
begin
  perform pg_advisory_xact_lock(hashtext('forecast_keys'));
  perform public.forecast_roll_periods();
  select coalesce((s.value #>> '{}')::int, 249) into lim from public.forecast_settings s where s.key = 'key_threshold';
  select * into k from public.forecast_api_keys a
    where not (a.id = any (p_exclude)) and (p_override or (a.used < coalesce(lim, 249) and not a.exhausted))
    order by a.is_default desc, a.priority, a.created_at, a.id limit 1;
  if not found then return; end if;
  update public.forecast_api_keys a set used = a.used + 1 where a.id = k.id;
  return query select k.id, k.name,
    (select v.decrypted_secret from vault.decrypted_secrets v where v.id = k.secret_id), k.env_name;
end $$;

-- Gives a reservation back when the provider didn't run a search, and records why.
create function public.forecast_release_key(p_id uuid, p_error text, p_exhausted boolean) returns void
language sql security definer set search_path = '' as $$
  update public.forecast_api_keys set used = greatest(used - 1, 0), last_error = coalesce(p_error, last_error), exhausted = exhausted or p_exhausted where id = p_id
$$;

create function public.forecast_save_key(p_id uuid, p_name text, p_secret text, p_env text, p_priority int, p_reset_day int) returns uuid
language plpgsql security definer set search_path = '' as $$
declare k public.forecast_api_keys; sid uuid; kid uuid := coalesce(p_id, gen_random_uuid());
begin
  perform pg_advisory_xact_lock(hashtext('forecast_keys'));
  if p_id is not null then
    select * into k from public.forecast_api_keys where id = p_id;
    if not found then raise exception 'not_found'; end if;
    sid := k.secret_id;
    if p_secret is not null then
      if sid is null then sid := vault.create_secret(p_secret, 'forecast_serpapi_' || kid);
      else perform vault.update_secret(sid, p_secret); end if;
    end if;
    update public.forecast_api_keys set name = coalesce(p_name, name), priority = coalesce(p_priority, priority), reset_day = coalesce(p_reset_day, reset_day),
      period_start = public.forecast_period(coalesce(p_reset_day, reset_day)),
      secret_id = sid, env_name = case when p_secret is null then env_name end,
      last_four = case when p_secret is null then last_four else right(p_secret, 4) end,
      exhausted = case when p_secret is null then exhausted else false end, last_error = case when p_secret is null then last_error end
    where id = p_id;
    return p_id;
  end if;
  if p_secret is not null then sid := vault.create_secret(p_secret, 'forecast_serpapi_' || kid); end if;
  insert into public.forecast_api_keys (id, name, secret_id, env_name, last_four, priority, reset_day, period_start, is_default)
  values (kid, p_name, sid, case when p_secret is null then p_env end, coalesce(right(p_secret, 4), ''), coalesce(p_priority, 100), coalesce(p_reset_day, 1),
    public.forecast_period(coalesce(p_reset_day, 1)), not exists (select 1 from public.forecast_api_keys where is_default));
  return kid;
end $$;

create function public.forecast_reveal_key(p_id uuid) returns text language sql security definer set search_path = '' as $$
  select v.decrypted_secret from public.forecast_api_keys k join vault.decrypted_secrets v on v.id = k.secret_id where k.id = p_id
$$;

create function public.forecast_delete_key(p_id uuid) returns void language plpgsql security definer set search_path = '' as $$
declare k public.forecast_api_keys;
begin
  perform pg_advisory_xact_lock(hashtext('forecast_keys'));
  delete from public.forecast_api_keys where id = p_id returning * into k;
  if k.secret_id is not null then delete from vault.secrets where id = k.secret_id; end if;
  if k.is_default then
    update public.forecast_api_keys set is_default = true where id = (select id from public.forecast_api_keys order by priority, created_at, id limit 1);
  end if;
end $$;

create function public.forecast_default_key(p_id uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('forecast_keys'));
  if not exists (select 1 from public.forecast_api_keys where id = p_id) then raise exception 'not_found'; end if;
  update public.forecast_api_keys set is_default = false where is_default;
  update public.forecast_api_keys set is_default = true where id = p_id;
end $$;

-- Takes one free search or purchased credit. False when neither is left.
create function public.forecast_trial_take(p_subject text, p_free int) returns text language plpgsql security definer set search_path = '' as $$
begin
  insert into public.forecast_trials (subject) values (p_subject) on conflict do nothing;
  update public.forecast_trials set used = used + 1, updated_at = now() where subject = p_subject and used < p_free;
  if found then return 'free'; end if;
  update public.forecast_trials set credits = credits - 1, updated_at = now() where subject = p_subject and credits > 0;
  if found then return 'credit'; end if;
  return null;
end $$;
create function public.forecast_trial_refund(p_subject text, p_kind text) returns void language sql security definer set search_path = '' as $$
  update public.forecast_trials set used = case when p_kind = 'free' then greatest(used - 1, 0) else used end,
    credits = case when p_kind = 'credit' then credits + 1 else credits end where subject = p_subject
$$;

-- One failed PIN. Five in a row lock the account for 15 minutes.
create function public.forecast_pin_failed(p_id uuid) returns void language sql security definer set search_path = '' as $$
  update public.forecast_accounts set
    locked_until = case when failed_attempts + 1 >= 5 then now() + interval '15 minutes' else locked_until end,
    failed_attempts = case when failed_attempts + 1 >= 5 then 0 else failed_attempts + 1 end where id = p_id
$$;

-- Complete aggregates over all rows, in the viewer's time zone. Weeks start on Monday.
create function public.forecast_analytics(p_tz text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare tz text := coalesce((select z.name from pg_catalog.pg_timezone_names z where z.name = p_tz limit 1), 'UTC');
  today timestamp := date_trunc('day', now() at time zone tz);
begin
  return (
    with s as (select created_at at time zone tz as t, keyword_count k from public.forecast_searches),
    p(name, a, b, o) as (values
      ('Today', today, today + interval '1 day', 1), ('Yesterday', today - interval '1 day', today, 2),
      ('This Week', date_trunc('week', today), today + interval '1 day', 3), ('This Month', date_trunc('month', today), today + interval '1 day', 4),
      ('All Time', '-infinity'::timestamp, 'infinity'::timestamp, 5))
    select jsonb_build_object('timeZone', tz,
      'periods', (select jsonb_agg(jsonb_build_object('name', p.name, 'searches', (select count(*) from s where t >= a and t < b), 'keywords', (select coalesce(sum(k), 0) from s where t >= a and t < b)) order by o) from p),
      'topKeywords', (select coalesce(jsonb_agg(x), '[]') from (select kw as keyword, count(*) as searches from public.forecast_searches, unnest(keywords) kw group by kw order by count(*) desc, kw limit 10) x)));
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'forecast\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
end $$;
