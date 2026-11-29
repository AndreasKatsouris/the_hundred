-- Round witnessing: a player shares a single-use link, another signed-in Hundred member confirms the round.
-- gold = witness belongs to the round's league, green = any other member. Badge only, no effect on points.
alter table public.rounds
  add column if not exists witness_id uuid references auth.users(id) on delete set null,
  add column if not exists witness_tier text check (witness_tier in ('gold','green')),
  add column if not exists witness_name text,
  add column if not exists witnessed_at timestamptz;

create table if not exists public.round_witness_tokens (
  token text primary key,
  round_id uuid not null references public.rounds(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '14 days',
  used_at timestamptz
);
create index if not exists round_witness_tokens_round_idx on public.round_witness_tokens (round_id);
alter table public.round_witness_tokens enable row level security;
revoke all on public.round_witness_tokens from anon, authenticated;

-- Clients may never set witness columns on insert.
create or replace function public.rounds_clear_witness_ins() returns trigger
language plpgsql set search_path = public as $$
begin
  new.witness_id := null; new.witness_tier := null; new.witness_name := null; new.witnessed_at := null;
  return new;
end $$;
drop trigger if exists rounds_clear_witness_ins on public.rounds;
create trigger rounds_clear_witness_ins before insert on public.rounds
  for each row execute function public.rounds_clear_witness_ins();

-- Editing what was witnessed clears the badge.
create or replace function public.rounds_clear_witness_upd() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.played_on is distinct from old.played_on
     or new.course_name is distinct from old.course_name
     or new.course_rank is distinct from old.course_rank
     or new.gross is distinct from old.gross
     or new.points is distinct from old.points then
    new.witness_id := null; new.witness_tier := null; new.witness_name := null; new.witnessed_at := null;
  end if;
  return new;
end $$;
drop trigger if exists rounds_clear_witness_upd on public.rounds;
create trigger rounds_clear_witness_upd before update on public.rounds
  for each row execute function public.rounds_clear_witness_upd();

-- Player creates a link for their own, still unwitnessed, round.
create or replace function public.create_witness_link(p_round uuid) returns text
language plpgsql security definer set search_path = public as $$
declare r public.rounds; tok text;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select * into r from public.rounds where id = p_round;
  if not found or r.user_id <> auth.uid() then raise exception 'not your round'; end if;
  if r.witness_id is not null then raise exception 'already witnessed'; end if;
  delete from public.round_witness_tokens where round_id = p_round and used_at is null;
  tok := public.gen_invite_code() || public.gen_invite_code();
  insert into public.round_witness_tokens (token, round_id, created_by) values (tok, p_round, auth.uid());
  return tok;
end $$;

-- Anyone with the link may see what they are being asked to confirm (no sign-in needed).
create or replace function public.peek_witness_link(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare t public.round_witness_tokens; r public.rounds; pn text;
begin
  select * into t from public.round_witness_tokens where token = p_token;
  if not found then return json_build_object('ok', false, 'reason', 'invalid'); end if;
  select * into r from public.rounds where id = t.round_id;
  if not found then return json_build_object('ok', false, 'reason', 'invalid'); end if;
  if t.used_at is not null or r.witness_id is not null then return json_build_object('ok', false, 'reason', 'used'); end if;
  if t.expires_at < now() then return json_build_object('ok', false, 'reason', 'expired'); end if;
  select display_name into pn from public.profiles where id = r.user_id;
  return json_build_object('ok', true, 'player', coalesce(pn, 'A Hundred member'), 'course', r.course_name,
    'played_on', r.played_on, 'gross', r.gross, 'points', r.points,
    'own', (auth.uid() is not null and auth.uid() = r.user_id));
end $$;

-- Signed-in member confirms. The score they saw must still match.
create or replace function public.confirm_witness(p_token text, p_gross int, p_points int) returns text
language plpgsql security definer set search_path = public as $$
declare t public.round_witness_tokens; r public.rounds; tier text; nm text;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select * into t from public.round_witness_tokens where token = p_token for update;
  if not found then raise exception 'invalid link'; end if;
  if t.used_at is not null then raise exception 'link already used'; end if;
  if t.expires_at < now() then raise exception 'link expired'; end if;
  select * into r from public.rounds where id = t.round_id for update;
  if not found then raise exception 'invalid link'; end if;
  if r.witness_id is not null then raise exception 'link already used'; end if;
  if r.user_id = auth.uid() then raise exception 'you cannot witness your own round'; end if;
  if r.gross is distinct from p_gross or r.points is distinct from p_points then raise exception 'score changed, ask for a new link'; end if;
  tier := case when exists (select 1 from public.league_members where league_id = r.league_id and user_id = auth.uid())
               then 'gold' else 'green' end;
  select display_name into nm from public.profiles where id = auth.uid();
  update public.rounds set witness_id = auth.uid(), witness_tier = tier, witness_name = coalesce(nm, 'A Hundred member'),
    witnessed_at = now() where id = r.id;
  update public.round_witness_tokens set used_at = now() where token = p_token;
  return tier;
end $$;

revoke all on function public.create_witness_link(uuid), public.confirm_witness(text, int, int), public.peek_witness_link(text) from public, anon, authenticated;
grant execute on function public.create_witness_link(uuid), public.confirm_witness(text, int, int) to authenticated;
grant execute on function public.peek_witness_link(text) to anon, authenticated;
