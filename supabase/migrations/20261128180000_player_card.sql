-- The Hundred: player card (photo, nickname, bio, favourites). Private bucket, league mates can see.

alter table public.profiles
  add column if not exists nickname text check (nickname is null or char_length(nickname) <= 24),
  add column if not exists fav_drink text check (fav_drink is null or char_length(fav_drink) <= 40),
  add column if not exists fav_course text check (fav_course is null or char_length(fav_course) <= 80),
  add column if not exists avatar_path text,
  add column if not exists avatar_style text check (avatar_style is null or avatar_style in ('highlands','plain')),
  add column if not exists avatar_at timestamptz;

alter table public.profiles drop constraint if exists profiles_avatar_path_own;
alter table public.profiles add constraint profiles_avatar_path_own
  check (avatar_path is null or avatar_path = id::text || '/avatar.jpg');

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', false, 1048576, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = 1048576, allowed_mime_types = array['image/jpeg'];

create or replace function public.avatar_owner(p text) returns uuid
language plpgsql immutable set search_path = public as $$
begin
  return split_part(p, '/', 1)::uuid;
exception when others then
  return null;
end $$;
grant execute on function public.avatar_owner(text) to authenticated;

drop policy if exists avatars_select on storage.objects;
drop policy if exists avatars_insert on storage.objects;
drop policy if exists avatars_update on storage.objects;
drop policy if exists avatars_delete on storage.objects;

create policy avatars_select on storage.objects for select to authenticated
  using (bucket_id = 'avatars' and (public.avatar_owner(name) = auth.uid() or public.shares_league(public.avatar_owner(name))));
create policy avatars_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and name = auth.uid()::text || '/avatar.jpg');
create policy avatars_update on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and name = auth.uid()::text || '/avatar.jpg')
  with check (bucket_id = 'avatars' and name = auth.uid()::text || '/avatar.jpg');
create policy avatars_delete on storage.objects for delete to authenticated
  using (bucket_id = 'avatars' and name = auth.uid()::text || '/avatar.jpg');
