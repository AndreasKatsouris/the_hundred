-- The Hundred: played and wish list for courses outside the Top 100.
-- Separate from public.played / public.wishlist so Top 100 progress, badges and share cards stay unchanged.

create table public.other_played (
  user_id uuid not null references auth.users(id) on delete cascade,
  course_key text not null check (char_length(course_key) between 3 and 120 and course_key ~ '^[a-z0-9-]+\|[a-z-]+$'),
  played_on date,
  created_at timestamptz not null default now(),
  primary key (user_id, course_key)
);

create table public.other_wishlist (
  user_id uuid not null references auth.users(id) on delete cascade,
  course_key text not null check (char_length(course_key) between 3 and 120 and course_key ~ '^[a-z0-9-]+\|[a-z-]+$'),
  created_at timestamptz not null default now(),
  primary key (user_id, course_key)
);

alter table public.other_played enable row level security;
alter table public.other_wishlist enable row level security;

create policy other_played_select on public.other_played for select to authenticated
  using (user_id = auth.uid() or public.shares_league(user_id));
create policy other_played_insert on public.other_played for insert to authenticated with check (user_id = auth.uid());
create policy other_played_update on public.other_played for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy other_played_delete on public.other_played for delete to authenticated using (user_id = auth.uid());

create policy other_wishlist_all on public.other_wishlist for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

revoke all on public.other_played, public.other_wishlist from anon;

-- Keys are free text, so cap rows per user (394 courses exist today).
create or replace function public.cap_other_rows() returns trigger
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  execute format('select count(*) from public.%I where user_id = $1', tg_table_name) into n using new.user_id;
  if n >= 450 then raise exception 'Too many courses saved'; end if;
  return new;
end $$;

create trigger other_played_cap before insert on public.other_played
  for each row execute function public.cap_other_rows();
create trigger other_wishlist_cap before insert on public.other_wishlist
  for each row execute function public.cap_other_rows();
revoke all on function public.cap_other_rows() from public, anon, authenticated;
