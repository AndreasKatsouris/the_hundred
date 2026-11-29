-- The Hundred: the one-line bio is written by mates, not by the player. One line per author per player.

alter table public.profiles drop column if exists bio;

create table if not exists public.player_bios (
  subject_id uuid not null references auth.users(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  line text not null check (char_length(line) between 1 and 140),
  updated_at timestamptz not null default now(),
  primary key (subject_id, author_id),
  check (subject_id <> author_id)
);
create index if not exists player_bios_subject_idx on public.player_bios (subject_id, updated_at desc);

alter table public.player_bios enable row level security;

create or replace function public.owns_league_with(other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.league_members o
    join public.league_members s on s.league_id = o.league_id
    where o.user_id = auth.uid() and o.role = 'owner' and s.user_id = other
  );
$$;
revoke all on function public.owns_league_with(uuid) from public, anon;
grant execute on function public.owns_league_with(uuid) to authenticated;

drop policy if exists player_bios_select on public.player_bios;
drop policy if exists player_bios_insert on public.player_bios;
drop policy if exists player_bios_update on public.player_bios;
drop policy if exists player_bios_delete on public.player_bios;

create policy player_bios_select on public.player_bios for select to authenticated
  using (subject_id = auth.uid() or public.shares_league(subject_id));
create policy player_bios_insert on public.player_bios for insert to authenticated
  with check (author_id = auth.uid() and subject_id <> auth.uid() and public.shares_league(subject_id));
create policy player_bios_update on public.player_bios for update to authenticated
  using (author_id = auth.uid())
  with check (author_id = auth.uid() and subject_id <> auth.uid() and public.shares_league(subject_id));
create policy player_bios_delete on public.player_bios for delete to authenticated
  using (author_id = auth.uid() or public.owns_league_with(subject_id));

create or replace function public.cap_bio_rows() returns trigger
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  select count(*) into n from public.player_bios where author_id = new.author_id;
  if n >= 200 then raise exception 'Too many lines written'; end if;
  return new;
end $$;
drop trigger if exists player_bios_cap on public.player_bios;
create trigger player_bios_cap before insert on public.player_bios
  for each row execute function public.cap_bio_rows();
revoke all on function public.cap_bio_rows() from public, anon, authenticated;
