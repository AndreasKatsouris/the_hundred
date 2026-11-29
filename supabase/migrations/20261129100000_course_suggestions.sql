-- The Hundred: suggest a correction (29 Nov 2026). Idempotent, re-runnable.
-- Members suggest a pin move, name fix or other correction. Only app admins approve.
-- Approved pin moves go live for everyone; approved name/other fixes are folded into the next release.

create table if not exists public.app_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.app_admins enable row level security;
drop policy if exists app_admins_self on public.app_admins;
create policy app_admins_self on public.app_admins for select to authenticated using (user_id = auth.uid());

create or replace function public.is_app_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.app_admins where user_id = auth.uid());
$$;
revoke all on function public.is_app_admin() from public, anon;
grant execute on function public.is_app_admin() to authenticated;

create table if not exists public.course_suggestions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  course_kind text not null check (course_kind in ('top','other')),
  course_key text not null check (char_length(course_key) between 1 and 160),
  course_name text not null check (char_length(course_name) between 1 and 120),
  kind text not null check (kind in ('pin','name','other')),
  new_lat double precision,
  new_lng double precision,
  new_text text check (new_text is null or char_length(new_text) <= 200),
  note text check (note is null or char_length(note) <= 400),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  review_note text check (review_note is null or char_length(review_note) <= 400),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  check (kind <> 'pin' or (new_lat is not null and new_lng is not null and new_lat between -35.0 and -22.0 and new_lng between 16.3 and 33.0)),
  check (kind = 'pin' or new_text is not null)
);
create index if not exists course_suggestions_status_idx on public.course_suggestions (status, created_at);
create index if not exists course_suggestions_user_idx on public.course_suggestions (user_id, created_at desc);
create index if not exists course_suggestions_course_idx on public.course_suggestions (course_kind, course_key, kind, status, reviewed_at desc);

alter table public.course_suggestions enable row level security;
drop policy if exists cs_select_own on public.course_suggestions;
create policy cs_select_own on public.course_suggestions for select to authenticated using (user_id = auth.uid());
-- no insert/update/delete policies: all writes go through the functions below

create or replace function public.submit_course_suggestion(
  p_course_kind text, p_course_key text, p_course_name text, p_kind text,
  p_lat double precision, p_lng double precision, p_text text, p_note text
) returns uuid
language plpgsql security definer set search_path = public as $$
declare nid uuid; t text := nullif(btrim(coalesce(p_text, '')), ''); n text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if (select count(*) from public.course_suggestions where user_id = auth.uid() and status = 'pending') >= 25 then
    raise exception 'too many pending suggestions';
  end if;
  if p_kind = 'pin' and (p_lat is null or p_lng is null) then raise exception 'pin needs coordinates'; end if;
  delete from public.course_suggestions
   where user_id = auth.uid() and status = 'pending'
     and course_kind = p_course_kind and course_key = p_course_key and kind = p_kind;
  insert into public.course_suggestions (user_id, course_kind, course_key, course_name, kind, new_lat, new_lng, new_text, note)
  values (auth.uid(), p_course_kind, p_course_key, left(btrim(p_course_name), 120), p_kind,
          case when p_kind = 'pin' then p_lat end, case when p_kind = 'pin' then p_lng end,
          case when p_kind = 'pin' then null else t end, n)
  returning id into nid;
  return nid;
end $$;
revoke all on function public.submit_course_suggestion(text,text,text,text,double precision,double precision,text,text) from public, anon;
grant execute on function public.submit_course_suggestion(text,text,text,text,double precision,double precision,text,text) to authenticated;

create or replace function public.admin_course_suggestions(p_status text default 'pending')
returns table (id uuid, course_kind text, course_key text, course_name text, kind text,
               new_lat double precision, new_lng double precision, new_text text, note text,
               proposer text, created_at timestamptz, status text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_app_admin() then raise exception 'admins only'; end if;
  return query
    select s.id, s.course_kind, s.course_key, s.course_name, s.kind, s.new_lat, s.new_lng, s.new_text, s.note,
           coalesce(p.display_name, 'A member'), s.created_at, s.status
    from public.course_suggestions s left join public.profiles p on p.id = s.user_id
    where s.status = p_status
    order by s.created_at;
end $$;
revoke all on function public.admin_course_suggestions(text) from public, anon;
grant execute on function public.admin_course_suggestions(text) to authenticated;

create or replace function public.review_course_suggestion(p_id uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_app_admin() then raise exception 'admins only'; end if;
  update public.course_suggestions
     set status = case when p_approve then 'approved' else 'rejected' end,
         review_note = nullif(left(btrim(coalesce(p_note, '')), 400), ''),
         reviewed_by = auth.uid(), reviewed_at = now()
   where id = p_id and status = 'pending';
  if not found then raise exception 'not pending'; end if;
end $$;
revoke all on function public.review_course_suggestion(uuid, boolean, text) from public, anon;
grant execute on function public.review_course_suggestion(uuid, boolean, text) to authenticated;

-- Latest approved pin per course, applied by every signed-in client.
create or replace function public.approved_course_pins()
returns table (course_kind text, course_key text, new_lat double precision, new_lng double precision)
language sql stable security definer set search_path = public as $$
  select distinct on (s.course_kind, s.course_key) s.course_kind, s.course_key, s.new_lat, s.new_lng
  from public.course_suggestions s
  where s.kind = 'pin' and s.status = 'approved'
  order by s.course_kind, s.course_key, s.reviewed_at desc;
$$;
revoke all on function public.approved_course_pins() from public, anon;
grant execute on function public.approved_course_pins() to authenticated;

-- Admin management: admins can list, add (by sign-in email) and remove other admins.
create or replace function public.list_app_admins()
returns table (user_id uuid, name text, email text, is_me boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_app_admin() then raise exception 'admins only'; end if;
  return query
    select a.user_id, coalesce(p.display_name, 'A member'), u.email::text, a.user_id = auth.uid()
    from public.app_admins a join auth.users u on u.id = a.user_id left join public.profiles p on p.id = a.user_id
    order by a.created_at;
end $$;
revoke all on function public.list_app_admins() from public, anon;
grant execute on function public.list_app_admins() to authenticated;

create or replace function public.add_app_admin(p_email text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid;
begin
  if not public.is_app_admin() then raise exception 'admins only'; end if;
  select id into uid from auth.users where lower(email) = lower(btrim(coalesce(p_email, ''))) limit 1;
  if uid is null then raise exception 'no account with that email'; end if;
  insert into public.app_admins (user_id) values (uid) on conflict do nothing;
end $$;
revoke all on function public.add_app_admin(text) from public, anon;
grant execute on function public.add_app_admin(text) to authenticated;

create or replace function public.remove_app_admin(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_app_admin() then raise exception 'admins only'; end if;
  if p_user = auth.uid() then raise exception 'cannot remove yourself'; end if;
  delete from public.app_admins where user_id = p_user;
end $$;
revoke all on function public.remove_app_admin(uuid) from public, anon;
grant execute on function public.remove_app_admin(uuid) to authenticated;

-- Member picker for admins: names only (no emails), non-admins only.
create or replace function public.find_members(p_q text default '')
returns table (user_id uuid, name text, joined timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_app_admin() then raise exception 'admins only'; end if;
  return query
    select p.id, coalesce(p.display_name, 'A member'), u.created_at
    from public.profiles p join auth.users u on u.id = p.id
    where not exists (select 1 from public.app_admins a where a.user_id = p.id)
      and (btrim(coalesce(p_q, '')) = '' or coalesce(p.display_name, '') ilike '%' || btrim(p_q) || '%')
    order by coalesce(p.display_name, ''), u.created_at
    limit 40;
end $$;
revoke all on function public.find_members(text) from public, anon;
grant execute on function public.find_members(text) to authenticated;

create or replace function public.add_app_admin_by_id(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_app_admin() then raise exception 'admins only'; end if;
  if not exists (select 1 from auth.users where id = p_user) then raise exception 'no such member'; end if;
  insert into public.app_admins (user_id) values (p_user) on conflict do nothing;
end $$;
revoke all on function public.add_app_admin_by_id(uuid) from public, anon;
grant execute on function public.add_app_admin_by_id(uuid) to authenticated;

-- First admin (safe to re-run; does nothing if the email has no account yet).
insert into public.app_admins (user_id) select id from auth.users where lower(email) = lower('andreas@sparksclub.co.za') on conflict do nothing;
