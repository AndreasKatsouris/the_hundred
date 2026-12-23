-- The Hundred: yardage coin collection. One row per player per Top 100 course.
--   a coin           no_coin = false; photos are optional (front is the crest, back the yardages)
--   no coin sold     no_coin = true, the player's own note that this club has no coin to collect
-- "Played, no coin yet" is not stored: it is a played course without a row here.
-- Photos live in the private `coins` bucket as <user id>/<rank>-<f|b>-<random>.jpg. League mates can see them.

create table if not exists public.coins (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  course_rank int not null check (course_rank between 1 and 100),
  collected_on date,
  no_coin boolean not null default false,
  front_path text,
  back_path text,
  created_at timestamptz not null default now(),
  primary key (user_id, course_rank),
  constraint coins_front_own check (front_path is null or front_path like user_id::text || '/' || course_rank || '-f-%.jpg'),
  constraint coins_back_own check (back_path is null or back_path like user_id::text || '/' || course_rank || '-b-%.jpg'),
  constraint coins_none_empty check (not no_coin or (front_path is null and back_path is null and collected_on is null))
);
create index if not exists coins_rank_idx on public.coins (course_rank);

alter table public.coins enable row level security;
drop policy if exists coins_select on public.coins;
drop policy if exists coins_insert on public.coins;
drop policy if exists coins_update on public.coins;
drop policy if exists coins_delete on public.coins;
create policy coins_select on public.coins for select to authenticated using (user_id = auth.uid() or public.shares_league(user_id));
create policy coins_insert on public.coins for insert to authenticated with check (user_id = auth.uid());
create policy coins_update on public.coins for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy coins_delete on public.coins for delete to authenticated using (user_id = auth.uid());
revoke all on public.coins from anon;
grant select, insert, update, delete on public.coins to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('coins', 'coins', false, 1048576, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = 1048576, allowed_mime_types = array['image/jpeg'];

-- avatar_owner() (20261128180000_player_card.sql) reads the user id from the first folder of a path.
drop policy if exists coins_obj_select on storage.objects;
drop policy if exists coins_obj_insert on storage.objects;
drop policy if exists coins_obj_delete on storage.objects;
create policy coins_obj_select on storage.objects for select to authenticated
  using (bucket_id = 'coins' and (public.avatar_owner(name) = auth.uid() or public.shares_league(public.avatar_owner(name))));
create policy coins_obj_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'coins' and name ~ ('^' || auth.uid()::text || '/[0-9]{1,3}-[fb]-[a-z0-9-]+\.jpg$'));
create policy coins_obj_delete on storage.objects for delete to authenticated
  using (bucket_id = 'coins' and public.avatar_owner(name) = auth.uid());
