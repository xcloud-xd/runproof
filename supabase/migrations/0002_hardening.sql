create schema if not exists runproof;
-- Runproof 0002: seeding, admin, quotas, entitlement fixes

alter table runproof.entries add column if not exists permissions_source text not null default 'declared';
alter table runproof.entries add column if not exists replaces_slug text;
alter table runproof.entries add column if not exists quality_score int not null default 0;
alter table runproof.entries add column if not exists readme_excerpt text;

alter table runproof.test_runs add column if not exists evidence jsonb;
alter table runproof.generations add column if not exists spec jsonb;
alter table runproof.generations add column if not exists validation jsonb;
alter table runproof.subscribers add column if not exists email_alerts boolean not null default true;

create index if not exists entries_score_idx on runproof.entries (quality_score desc, stars desc nulls last);
create index if not exists entries_status_idx on runproof.entries (test_status, tested_at desc);

-- entitlement must respect the paid period
create or replace function public.entitlement(p_token text)
returns text language plpgsql stable security definer set search_path = runproof, public as $$
declare h text; s record;
begin
  if p_token is null or length(p_token) < 16 then return 'free'; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  select status, current_period_end into s from subscribers where pro_token_hash = h;
  if s.status is null then return 'free'; end if;
  if s.status not in ('active','trialing','past_due') then return 'free'; end if;
  if s.current_period_end is not null and s.current_period_end < now() - interval '1 day' then return 'free'; end if;
  return 'pro';
end $$;

-- quota is per billing window, not lifetime
drop function if exists public.count_generations(text);
create or replace function public.count_generations(p_token text, p_since timestamptz default null)
returns int language plpgsql stable security definer set search_path = runproof, public as $$
declare h text;
begin
  if p_token is null or length(p_token) < 16 then return 0; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  return (
    select count(*)::int from generations
    where visitor_hash = h
      and (p_since is null or created_at >= p_since)
  );
end $$;

create or replace function public.get_entries_by_slugs(p_slugs text[])
returns setof runproof.entries
language sql stable security definer set search_path = runproof, public as $$
  select e.* from entries e where e.slug = any (coalesce(p_slugs, '{}'));
$$;

create or replace function public.list_entries_by_category(p_category text, p_lim int default 60)
returns setof runproof.entries
language sql stable security definer set search_path = runproof, public as $$
  select e.* from entries e
  where e.category_slug = p_category
  order by (e.test_status = 'pass') desc, e.quality_score desc, e.stars desc nulls last
  limit greatest(1, least(coalesce(p_lim, 60), 100));
$$;

create or replace function public.recent_tested(p_lim int default 6)
returns setof runproof.entries
language sql stable security definer set search_path = runproof, public as $$
  select e.* from entries e
  where e.test_status in ('pass','partial') and e.tested_at is not null
  order by e.tested_at desc
  limit greatest(1, least(coalesce(p_lim, 6), 24));
$$;

-- ---------- seeding (secret-gated) ----------

create or replace function public.upsert_category(
  p_secret text, p_slug text, p_name text, p_blurb text, p_sort int
) returns void language plpgsql security definer set search_path = runproof, public as $$
begin
  perform assert_rpc_secret(p_secret);
  insert into categories (slug, name, blurb, sort) values (p_slug, p_name, coalesce(p_blurb,''), coalesce(p_sort,0))
  on conflict (slug) do update set name = excluded.name, blurb = excluded.blurb, sort = excluded.sort;
end $$;

create or replace function public.upsert_entry(p_secret text, p_entry jsonb)
returns text language plpgsql security definer set search_path = runproof, public as $$
declare s text;
begin
  perform assert_rpc_secret(p_secret);
  s := p_entry->>'slug';
  if s is null or length(s) < 2 then raise exception 'slug required'; end if;

  insert into entries (
    slug, kind, category_slug, name, vendor, summary, repo_url, homepage_url,
    package_name, package_registry, remote_url, license_spdx, stars, last_commit_at,
    archived, permissions, permissions_source, clients, install_configs, known_gaps,
    readme_excerpt, test_status, tested_at, tested_version, test_duration_ms,
    tool_count, tools, verified, source, source_id, replaces_slug, quality_score
  ) values (
    s,
    coalesce(p_entry->>'kind','mcp_server'),
    p_entry->>'category_slug',
    p_entry->>'name',
    p_entry->>'vendor',
    coalesce(p_entry->>'summary',''),
    p_entry->>'repo_url',
    p_entry->>'homepage_url',
    p_entry->>'package_name',
    p_entry->>'package_registry',
    p_entry->>'remote_url',
    p_entry->>'license_spdx',
    (p_entry->>'stars')::int,
    (p_entry->>'last_commit_at')::timestamptz,
    coalesce((p_entry->>'archived')::boolean, false),
    coalesce(array(select jsonb_array_elements_text(p_entry->'permissions')), '{}'),
    coalesce(p_entry->>'permissions_source','declared'),
    coalesce(array(select jsonb_array_elements_text(p_entry->'clients')), '{}'),
    coalesce(p_entry->'install_configs', '{}'::jsonb),
    coalesce(array(select jsonb_array_elements_text(p_entry->'known_gaps')), '{}'),
    left(p_entry->>'readme_excerpt', 600),
    coalesce(p_entry->>'test_status','untested'),
    (p_entry->>'tested_at')::timestamptz,
    p_entry->>'tested_version',
    (p_entry->>'test_duration_ms')::int,
    (p_entry->>'tool_count')::int,
    p_entry->'tools',
    coalesce((p_entry->>'verified')::boolean, false),
    coalesce(p_entry->>'source','manual'),
    p_entry->>'source_id',
    p_entry->>'replaces_slug',
    coalesce((p_entry->>'quality_score')::int, 0)
  )
  on conflict (slug) do update set
    kind = excluded.kind,
    category_slug = excluded.category_slug,
    name = excluded.name,
    vendor = excluded.vendor,
    summary = excluded.summary,
    repo_url = excluded.repo_url,
    homepage_url = excluded.homepage_url,
    package_name = excluded.package_name,
    package_registry = excluded.package_registry,
    remote_url = excluded.remote_url,
    license_spdx = excluded.license_spdx,
    stars = excluded.stars,
    last_commit_at = excluded.last_commit_at,
    archived = excluded.archived,
    permissions = excluded.permissions,
    permissions_source = excluded.permissions_source,
    clients = excluded.clients,
    install_configs = excluded.install_configs,
    known_gaps = excluded.known_gaps,
    readme_excerpt = excluded.readme_excerpt,
    test_status = case when excluded.test_status = 'untested' then entries.test_status else excluded.test_status end,
    tested_at = coalesce(excluded.tested_at, entries.tested_at),
    tested_version = coalesce(excluded.tested_version, entries.tested_version),
    test_duration_ms = coalesce(excluded.test_duration_ms, entries.test_duration_ms),
    tool_count = coalesce(excluded.tool_count, entries.tool_count),
    tools = coalesce(excluded.tools, entries.tools),
    verified = excluded.verified,
    source = excluded.source,
    source_id = excluded.source_id,
    replaces_slug = excluded.replaces_slug,
    quality_score = excluded.quality_score,
    updated_at = now();
  return s;
end $$;

-- ---------- admin (secret-gated) ----------

create or replace function public.admin_list_reports(p_secret text, p_status text default 'open', p_lim int default 50)
returns setof runproof.reports language plpgsql stable security definer set search_path = runproof, public as $$
begin
  perform assert_rpc_secret(p_secret);
  return query select * from reports r
    where (p_status is null or r.status = p_status)
    order by r.created_at desc limit greatest(1, least(coalesce(p_lim,50), 200));
end $$;

create or replace function public.resolve_report(p_secret text, p_id uuid, p_status text, p_note text)
returns void language plpgsql security definer set search_path = runproof, public as $$
begin
  perform assert_rpc_secret(p_secret);
  update reports set status = p_status where id = p_id;
  insert into events (kind, payload) values ('report_resolved', jsonb_build_object('id', p_id, 'status', p_status, 'note', left(coalesce(p_note,''),500)));
end $$;

create or replace function public.admin_hide_entry(p_secret text, p_slug text, p_reason text)
returns void language plpgsql security definer set search_path = runproof, public as $$
begin
  perform assert_rpc_secret(p_secret);
  update entries set archived = true, test_status = 'blocked', known_gaps = array_append(known_gaps, 'Hidden: ' || left(coalesce(p_reason,'takedown'),200)), updated_at = now()
  where slug = p_slug;
  insert into events (kind, payload) values ('entry_hidden', jsonb_build_object('slug', p_slug, 'reason', left(coalesce(p_reason,''),500)));
end $$;

-- ---------- housekeeping ----------

create or replace function public.prune_rate_limits(p_older_than_hours int default 48)
returns int language sql security definer set search_path = runproof, public as $$
  with gone as (delete from rate_limits where window_start < now() - make_interval(hours => coalesce(p_older_than_hours,48)) returning 1)
  select count(*)::int from gone;
$$;

create or replace function public.set_email_alerts(p_token text, p_enabled boolean)
returns void language plpgsql security definer set search_path = runproof, public as $$
declare h text;
begin
  if p_token is null or length(p_token) < 16 then raise exception 'bad token'; end if;
  h := encode(digest(p_token, 'sha256'), 'hex');
  update subscribers set email_alerts = coalesce(p_enabled, true), updated_at = now() where pro_token_hash = h;
end $$;

grant execute on function
  public.count_generations(text, timestamptz),
  public.get_entries_by_slugs(text[]),
  public.list_entries_by_category(text, int),
  public.recent_tested(int),
  public.set_email_alerts(text, boolean)
to anon, authenticated;
