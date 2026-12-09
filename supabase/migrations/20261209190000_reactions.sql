-- The Hundred: emoji reactions on league rounds and matches.
-- One reaction per person per round or match (picking another emoji swaps it, picking the same one
-- takes it off). The fixed set lives in the check below; the app shows them as emoji.
--
--   reactions        one row per (round or match, person)
--   set_reaction()   swap / add / remove in one call, under the caller's own RLS
--   push_on_reaction AFTER INSERT -> notify_push() (20261204090000_push_alerts.sql), so the player
--                    whose round it is, or the other players in the match, get a phone alert.

create table if not exists public.reactions (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  round_id uuid references public.rounds(id) on delete cascade,
  match_id uuid references public.matches(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  emoji text not null check (emoji in ('fire','clap','flag','haha','ouch','beer')),
  created_at timestamptz not null default now(),
  check (num_nonnulls(round_id, match_id) = 1),
  unique (round_id, user_id),
  unique (match_id, user_id)
);
create index if not exists reactions_league_idx on public.reactions (league_id);

-- league_id always comes from the round or match, never from the client.
create or replace function public.reaction_fill_league() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.round_id is not null then
    select league_id into new.league_id from public.rounds where id = new.round_id;
  else
    select league_id into new.league_id from public.matches where id = new.match_id;
  end if;
  if new.league_id is null then raise exception 'round or match not found'; end if;
  return new;
end $$;
revoke all on function public.reaction_fill_league() from public, anon, authenticated;
drop trigger if exists reaction_fill_league on public.reactions;
create trigger reaction_fill_league before insert on public.reactions for each row execute function public.reaction_fill_league();

alter table public.reactions enable row level security;
drop policy if exists reactions_select on public.reactions;
create policy reactions_select on public.reactions for select to authenticated using (public.is_league_member(league_id));
drop policy if exists reactions_insert on public.reactions;
create policy reactions_insert on public.reactions for insert to authenticated
  with check (user_id = auth.uid() and public.is_league_member(league_id));
drop policy if exists reactions_delete on public.reactions;
create policy reactions_delete on public.reactions for delete to authenticated using (user_id = auth.uid());
-- No update: a change of emoji is a delete plus an insert.
revoke update on public.reactions from authenticated, anon;

-- p_emoji null = take my reaction off. Runs as the caller, so the policies above apply.
create or replace function public.set_reaction(p_round uuid, p_match uuid, p_emoji text)
returns void language plpgsql security invoker set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if num_nonnulls(p_round, p_match) <> 1 then raise exception 'pick a round or a match'; end if;
  delete from public.reactions where user_id = auth.uid()
    and (round_id = p_round or match_id = p_match);
  if p_emoji is not null then
    insert into public.reactions (round_id, match_id, user_id, emoji) values (p_round, p_match, auth.uid(), p_emoji);
  end if;
end $$;
revoke all on function public.set_reaction(uuid, uuid, text) from public, anon;
grant execute on function public.set_reaction(uuid, uuid, text) to authenticated;

do $$ begin alter publication supabase_realtime add table public.reactions; exception when others then null; end $$;

drop trigger if exists push_on_reaction on public.reactions;
create trigger push_on_reaction after insert on public.reactions for each row execute function public.notify_push();
