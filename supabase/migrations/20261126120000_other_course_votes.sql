-- The Hundred: up/down votes on courses outside the Top 100.
-- Votes are private per user; everyone signed in sees only the totals (via course_vote_totals).

create table public.other_course_votes (
  user_id uuid not null references auth.users(id) on delete cascade,
  course_key text not null check (char_length(course_key) between 3 and 120 and course_key ~ '^[a-z0-9-]+\|[a-z-]+$'),
  vote smallint not null check (vote in (-1, 1)),
  updated_at timestamptz not null default now(),
  primary key (user_id, course_key)
);

alter table public.other_course_votes enable row level security;

create policy "read own votes" on public.other_course_votes
  for select to authenticated using (user_id = auth.uid());

revoke all on public.other_course_votes from anon, authenticated;
grant select on public.other_course_votes to authenticated;

-- p_vote: 1 = up, -1 = down, 0 = clear. Capped at 450 courses per user.
create or replace function public.cast_course_vote(p_key text, p_vote smallint)
returns void language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Not signed in'; end if;
  if p_vote not in (-1, 0, 1) then raise exception 'Bad vote'; end if;
  if p_vote = 0 then
    delete from public.other_course_votes where user_id = uid and course_key = p_key;
    return;
  end if;
  if not exists (select 1 from public.other_course_votes where user_id = uid and course_key = p_key)
     and (select count(*) from public.other_course_votes where user_id = uid) >= 450 then
    raise exception 'Vote limit reached';
  end if;
  insert into public.other_course_votes (user_id, course_key, vote)
  values (uid, p_key, p_vote)
  on conflict (user_id, course_key) do update set vote = excluded.vote, updated_at = now();
end $$;

create or replace function public.course_vote_totals()
returns table (course_key text, ups bigint, downs bigint)
language sql stable security definer set search_path = public as $$
  select course_key, count(*) filter (where vote = 1), count(*) filter (where vote = -1)
  from public.other_course_votes group by course_key;
$$;

revoke all on function public.cast_course_vote(text, smallint) from public, anon;
revoke all on function public.course_vote_totals() from public, anon;
grant execute on function public.cast_course_vote(text, smallint) to authenticated;
grant execute on function public.course_vote_totals() to authenticated;
