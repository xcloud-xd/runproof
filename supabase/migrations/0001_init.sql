-- Runproof 0001_init
-- All access goes through SECURITY DEFINER functions; tables are not readable by anon directly.
create extension if not exists pg_trgm;
create extension if not exists pgcrypto;
create schema if not exists runproof;

create table if not exists runproof.categories (
  slug  text primary key,
  name  text not null,
  blurb text not null default '',
  sort  int  not null default 0
);

create table if not exists runproof.entries (
  id               uuid primary key default gen_random_uuid(),
  slug             text not null unique,
  kind             text not null check (kind in ('skill','mcp_server','plugin')),
  category_slug    text references runproof.categories(slug),
  name             text not null,
  vendor           text,
  summary          text not null,
  repo_url         text,
  homepage_url     text,
  package_name     text,
  package_registry text check (package_registry in ('npm','pypi')),
  remote_url       text,
  license_spdx     text,
  stars            int,
  last_commit_at   timestamptz,
  archived         boolean not null default false,
  permissions      text[] not null default '{}',
  clients          text[] not null default '{}',
  install_configs  jsonb  not null default '{}'::jsonb,
  known_gaps       text[] not null default '{}',
  test_status      text not null default 'untested' check (test_status in ('untested','pass','partial','fail','blocked')),
  tested_at        timestamptz,
  tested_version   text,
  test_duration_ms int,
  tool_count       int,
  tools            jsonb,
  verified         boolean not null default false,
  source           text not null default 'manual',
  source_id        text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create index if not exists entries_search_idx on runproof.entries using gin (
  (setweight(to_tsvector('english', name), 'A') || setweight(to_tsvector('english', summary), 'B'))
);
create index if not exists entries_trgm_idx on runproof.entries using gin ((name || ' ' || summary) gin_trgm_ops);
create index if not exists entries_kind_idx on runproof.entries (kind);
create index if not exists entries_cat_idx on runproof.entries (category_slug);
create index if not exists entries_perms_idx on runproof.entries using gin (permissions);

create table if not exists runproof.test_runs (
  id              uuid primary key default gen_random_uuid(),
  entry_slug      text not null,
  version         text,
  runner          text not null default 'local',
  status          text not null,
  failure_class   text,
  duration_ms     int,
  tool_count      int,
  tools           jsonb,
  log_excerpt     text,
  created_at      timestamptz not null default now()
);
create index if not exists test_runs_slug_idx on runproof.test_runs (entry_slug, created_at desc);

create table if not exists runproof.visitors (
  token_hash text primary key,
  created_at timestamptz not null default now(),
  last_seen  timestamptz not null default now()
);

create table if not exists runproof.stacks (
  visitor_hash text primary key references runproof.visitors(token_hash) on delete cascade,
  entry_slugs  text[] not null default '{}',
  updated_at   timestamptz not null default now()
);

create table if not exists runproof.generations (
  id           uuid primary key default gen_random_uuid(),
  visitor_hash text,
  kind         text not null,
  language     text not null,
  name         text not null,
  description  text not null default '',
  file_count   int not null default 0,
  bytes        int not null default 0,
  zip          bytea not null,
  created_at   timestamptz not null default now()
);
create index if not exists generations_visitor_idx on runproof.generations (visitor_hash, created_at desc);

create table if not exists runproof.subscribers (
  id                     uuid primary key default gen_random_uuid(),
  email                  text unique,
  stripe_customer_id     text unique,
  stripe_subscription_id text unique,
  plan                   text not null default 'free',
  status                 text not null default 'inactive',
  current_period_end     timestamptz,
  pro_token_hash         text unique,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);

create table if not exists runproof.reports (
  id             uuid primary key default gen_random_uuid(),
  entry_slug     text not null,
  reason         text not null check (reason in ('broken','outdated','malicious','license','other')),
  body           text not null default '',
  reporter_email text,
  status         text not null default 'open' check (status in ('open','resolved','dismissed')),
  created_at     timestamptz not null default now()
);

create table if not exists runproof.rate_limits (
  key          text primary key,
  window_start timestamptz not null default now(),
  count        int not null default 0
);

create table if not exists runproof.events (
  id         bigserial primary key,
  kind       text not null,
  payload    jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists events_kind_idx on runproof.events (kind, created_at desc);

create table if not exists runproof.app_secrets (
  name  text primary key,
  value text not null
);
insert into runproof.app_secrets (name, value)
values ('rpc_secret', encode(gen_random_bytes(24), 'hex'))
on conflict (name) do nothing;

-- Lock everything down: anon/authenticated get no table privileges.
alter table runproof.categories  enable row level security;
alter table runproof.entries     enable row level security;
alter table runproof.test_runs   enable row level security;
alter table runproof.visitors    enable row level security;
alter table runproof.stacks      enable row level security;
alter table runproof.generations enable row level security;
alter table runproof.subscribers enable row level security;
alter table runproof.reports     enable row level security;
alter table runproof.rate_limits enable row level security;
alter table runproof.events      enable row level security;
alter table runproof.app_secrets enable row level security;

revoke all on all tables in schema runproof from anon, authenticated;
revoke all on all sequences in schema runproof from anon, authenticated;
alter default privileges in schema runproof revoke all on tables from anon, authenticated;

create or replace function public.assert_rpc_secret(p_secret text)
returns void language plpgsql security definer set search_path = runproof, public as $$
begin
  if p_secret is null or p_secret <> (select value from app_secrets where name = 'rpc_secret') then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
end $$;

-- ---------- read paths ----------

create or replace function public.search_entries(
  q text default '',
  kinds text[] default null,
  perms text[] default null,
  only_tested boolean default false,
  lim int default 30
) returns setof runproof.entries
language sql stable security definer set search_path = runproof, public as $$
  select e.*
  from entries e
  where (kinds is null or e.kind = any (kinds))
    and (perms is null or e.permissions @> perms)
    and (not only_tested or e.test_status = 'pass')
    and (
      coalesce(btrim(q), '') = ''
      or (setweight(to_tsvector('english', e.name), 'A') || setweight(to_tsvector('english', e.summary), 'B'))
         @@ websearch_to_tsquery('english', q)
      or e.name ilike '%' || q || '%'
      or e.summary ilike '%' || q || '%'
      or word_similarity(q, e.name || ' ' || e.summary) > 0.25
    )
  order by
    case when coalesce(btrim(q), '') = '' then 0 else
      ts_rank(
        setweight(to_tsvector('english', e.name), 'A') || setweight(to_tsvector('english', e.summary), 'B'),
        websearch_to_tsquery('english', q)
      )
    end desc,
    (e.test_status = 'pass') desc,
    e.verified desc,
    e.stars desc nulls last,
    e.name asc
  limit greatest(1, least(coalesce(lim, 30), 100));
$$;

create or replace function public.get_entry(p_slug text)
returns setof runproof.entries
language sql stable security definer set search_path = runproof, public as $$
  select * from entries where slug = p_slug limit 1;
$$;

create or replace function public.list_categories()
returns table (slug text, name text, blurb text, entry_count bigint)
language sql stable security definer set search_path = runproof, public as $$
  select c.slug, c.name, c.blurb, count(e.id)
  from categories c left join entries e on e.category_slug = c.slug
  group by c.slug, c.name, c.blurb, c.sort
  order by c.sort, c.name;
$$;

create or replace function public.catalog_stats()
returns jsonb language sql stable security definer set search_path = runproof, public as $$
  select jsonb_build_object(
    'entries', (select count(*) from entries),
    'tested', (select count(*) from entries where test_status = 'pass'),
    'tested_30d', (select count(*) from entries where tested_at > now() - interval '30 days'),
    'categories', (select count(*) from categories),
    'last_test', (select max(tested_at) from entries)
  );
$$;

-- ---------- visitor state ----------

create or replace function public.save_stack(p_token text, p_slugs text[])
returns void language plpgsql security definer set search_path = runproof, public as $$
declare h text;
begin
  if p_token is null or length(p_token) < 16 then raise exception 'bad token'; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  insert into visitors (token_hash) values (h)
  on conflict (token_hash) do update set last_seen = now();
  insert into stacks (visitor_hash, entry_slugs, updated_at) values (h, coalesce(p_slugs, '{}'), now())
  on conflict (visitor_hash) do update set entry_slugs = excluded.entry_slugs, updated_at = now();
end $$;

create or replace function public.get_stack(p_token text)
returns text[] language plpgsql stable security definer set search_path = runproof, public as $$
declare h text; s text[];
begin
  if p_token is null or length(p_token) < 16 then return '{}'; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  select entry_slugs into s from stacks where visitor_hash = h;
  return coalesce(s, '{}');
end $$;

create or replace function public.count_generations(p_token text)
returns int language plpgsql stable security definer set search_path = runproof, public as $$
declare h text;
begin
  if p_token is null or length(p_token) < 16 then return 0; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  return (select count(*)::int from generations where visitor_hash = h);
end $$;

create or replace function public.create_generation(
  p_token text, p_payload jsonb, p_zip_b64 text
) returns uuid language plpgsql security definer set search_path = runproof, public as $$
declare h text; new_id uuid;
begin
  if p_token is null or length(p_token) < 16 then raise exception 'bad token'; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  insert into visitors (token_hash) values (h) on conflict (token_hash) do update set last_seen = now();
  insert into generations (visitor_hash, kind, language, name, description, file_count, bytes, zip)
  values (
    h,
    p_payload->>'kind',
    p_payload->>'language',
    p_payload->>'name',
    coalesce(p_payload->>'description', ''),
    coalesce((p_payload->>'file_count')::int, 0),
    coalesce((p_payload->>'bytes')::int, 0),
    decode(p_zip_b64, 'base64')
  ) returning id into new_id;
  return new_id;
end $$;

create or replace function public.get_generation(p_id uuid, p_token text)
returns jsonb language plpgsql stable security definer set search_path = runproof, public as $$
declare h text; g record;
begin
  if p_token is null or length(p_token) < 16 then return null; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  select * into g from generations where id = p_id and visitor_hash = h;
  if g.id is null then return null; end if;
  return jsonb_build_object(
    'id', g.id, 'kind', g.kind, 'language', g.language, 'name', g.name,
    'description', g.description, 'file_count', g.file_count, 'bytes', g.bytes,
    'created_at', g.created_at, 'zip_b64', encode(g.zip, 'base64')
  );
end $$;

-- ---------- rate limit ----------

create or replace function public.bump_rate(p_key text, p_window_seconds int)
returns int language plpgsql security definer set search_path = runproof, public as $$
declare v int;
begin
  insert into rate_limits (key, window_start, count) values (p_key, now(), 1)
  on conflict (key) do update set
    count = case when rate_limits.window_start < now() - make_interval(secs => p_window_seconds)
                 then 1 else rate_limits.count + 1 end,
    window_start = case when rate_limits.window_start < now() - make_interval(secs => p_window_seconds)
                        then now() else rate_limits.window_start end
  returning count into v;
  return v;
end $$;

-- ---------- pro entitlement ----------

create or replace function public.issue_pro_token(p_secret text, p_email text, p_customer_id text, p_subscription_id text, p_status text, p_period_end timestamptz, p_token text)
returns void language plpgsql security definer set search_path = runproof, public as $$
declare h text;
begin
  perform assert_rpc_secret(p_secret);
  if p_token is null or length(p_token) < 16 then raise exception 'bad token'; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  insert into subscribers (email, stripe_customer_id, stripe_subscription_id, plan, status, current_period_end, pro_token_hash)
  values (lower(p_email), p_customer_id, p_subscription_id, 'pro', coalesce(p_status, 'active'), p_period_end, h)
  on conflict (email) do update set
    stripe_customer_id = coalesce(excluded.stripe_customer_id, subscribers.stripe_customer_id),
    stripe_subscription_id = coalesce(excluded.stripe_subscription_id, subscribers.stripe_subscription_id),
    plan = 'pro', status = excluded.status,
    current_period_end = coalesce(excluded.current_period_end, subscribers.current_period_end),
    pro_token_hash = excluded.pro_token_hash, updated_at = now();
end $$;

create or replace function public.set_subscriber_status(p_secret text, p_customer_id text, p_status text, p_period_end timestamptz)
returns void language plpgsql security definer set search_path = runproof, public as $$
begin
  perform assert_rpc_secret(p_secret);
  update subscribers set status = p_status,
    current_period_end = coalesce(p_period_end, current_period_end), updated_at = now()
  where stripe_customer_id = p_customer_id;
end $$;

create or replace function public.entitlement(p_token text)
returns text language plpgsql stable security definer set search_path = runproof, public as $$
declare h text; s record;
begin
  if p_token is null or length(p_token) < 16 then return 'free'; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  select status, current_period_end into s from subscribers where pro_token_hash = h;
  if s.status is null then return 'free'; end if;
  if s.status in ('active','trialing','past_due') then return 'pro'; end if;
  return 'free';
end $$;

-- ---------- reports / events ----------

create or replace function public.report_entry(p_slug text, p_reason text, p_body text, p_email text)
returns uuid language plpgsql security definer set search_path = runproof, public as $$
declare new_id uuid;
begin
  insert into reports (entry_slug, reason, body, reporter_email)
  values (p_slug, p_reason, left(coalesce(p_body, ''), 2000), left(p_email, 200))
  returning id into new_id;
  return new_id;
end $$;

create or replace function public.log_event(p_kind text, p_payload jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = runproof, public as $$
begin
  insert into events (kind, payload) values (left(p_kind, 60), coalesce(p_payload, '{}'::jsonb));
end $$;

-- ---------- CI test callback ----------

create or replace function public.record_test(
  p_secret text, p_slug text, p_version text, p_status text, p_failure_class text,
  p_duration_ms int, p_tools jsonb, p_log text
) returns void language plpgsql security definer set search_path = runproof, public as $$
begin
  perform assert_rpc_secret(p_secret);
  insert into test_runs (entry_slug, version, runner, status, failure_class, duration_ms, tool_count, tools, log_excerpt)
  values (p_slug, p_version, 'ci', p_status, p_failure_class, p_duration_ms,
          coalesce(jsonb_array_length(p_tools), 0), p_tools, left(coalesce(p_log, ''), 4000));
  update entries set
    test_status = p_status,
    tested_at = now(),
    tested_version = coalesce(p_version, tested_version),
    test_duration_ms = p_duration_ms,
    tool_count = coalesce(jsonb_array_length(p_tools), tool_count),
    tools = coalesce(p_tools, tools),
    updated_at = now()
  where slug = p_slug;
end $$;

-- ---------- grants ----------
grant usage on schema public to anon, authenticated;
grant execute on function
  public.search_entries(text, text[], text[], boolean, int),
  public.get_entry(text),
  public.list_categories(),
  public.catalog_stats(),
  public.save_stack(text, text[]),
  public.get_stack(text),
  public.count_generations(text),
  public.create_generation(text, jsonb, text),
  public.get_generation(uuid, text),
  public.bump_rate(text, int),
  public.entitlement(text),
  public.report_entry(text, text, text, text),
  public.log_event(text, jsonb)
to anon, authenticated;
