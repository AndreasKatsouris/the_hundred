-- The Hundred: member-reported visitor green fees, and a daily cap for the AI trip brief.

create table if not exists public.course_fee_reports (
  user_id uuid not null references auth.users(id) on delete cascade,
  rank int not null check (rank between 1 and 100),
  fee int not null check (fee between 100 and 10000),
  seen_on date not null default current_date check (seen_on <= current_date + 1),
  updated_at timestamptz not null default now(),
  primary key (user_id, rank)
);
create index if not exists course_fee_reports_rank_idx on public.course_fee_reports (rank, seen_on desc);

alter table public.course_fee_reports enable row level security;
drop policy if exists cfr_select on public.course_fee_reports;
drop policy if exists cfr_insert on public.course_fee_reports;
drop policy if exists cfr_update on public.course_fee_reports;
drop policy if exists cfr_delete on public.course_fee_reports;
create policy cfr_select on public.course_fee_reports for select to authenticated using (user_id = auth.uid());
create policy cfr_insert on public.course_fee_reports for insert to authenticated with check (user_id = auth.uid());
create policy cfr_update on public.course_fee_reports for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy cfr_delete on public.course_fee_reports for delete to authenticated using (user_id = auth.uid());

-- Only reports from the last 24 months count. Returns one row per course with at least one report.
create or replace function public.course_fee_summary()
returns table (rank int, median_fee numeric, reports bigint, last_seen date)
language sql stable security definer set search_path = public as $$
  select r.rank,
         percentile_cont(0.5) within group (order by r.fee)::numeric,
         count(*),
         max(r.seen_on)
  from public.course_fee_reports r
  where r.seen_on >= current_date - interval '24 months'
  group by r.rank;
$$;
revoke all on function public.course_fee_summary() from public, anon;
grant execute on function public.course_fee_summary() to authenticated;

-- AI trip brief: a per-user daily counter, written only by the edge function (service role).
create table if not exists public.tour_brief_usage (
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null default current_date,
  n int not null default 0,
  primary key (user_id, day)
);
alter table public.tour_brief_usage enable row level security;
