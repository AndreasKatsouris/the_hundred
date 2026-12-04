-- The Hundred: phone push alerts.
-- A league member's phone gets an alert when someone else in the league pins a round on the
-- 19th Hole, logs a match, or joins a round they pinned.
--
-- How it fits together:
--   push_subscriptions  one row per phone that switched alerts on (written through the RPCs below)
--   push_log            dedupe keys, so a burst of inserts sends one alert
--   notify_push()       AFTER INSERT trigger: posts the new row to the push-notify edge function via pg_net
--
-- The trigger reads its shared secret from Supabase Vault (name: push_webhook_secret). Until that
-- secret exists the trigger does nothing, and it never blocks or fails the insert.

create extension if not exists pg_net with schema extensions;

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique check (char_length(endpoint) between 10 and 1000 and endpoint like 'https://%'),
  p256dh text not null check (char_length(p256dh) between 40 and 200),
  auth text not null check (char_length(auth) between 10 and 100),
  user_agent text check (user_agent is null or char_length(user_agent) <= 300),
  created_at timestamptz not null default now(),
  last_ok_at timestamptz
);
create index if not exists push_subscriptions_user_idx on public.push_subscriptions (user_id);

alter table public.push_subscriptions enable row level security;
drop policy if exists push_subs_select on public.push_subscriptions;
create policy push_subs_select on public.push_subscriptions for select to authenticated using (user_id = auth.uid());
drop policy if exists push_subs_delete on public.push_subscriptions;
create policy push_subs_delete on public.push_subscriptions for delete to authenticated using (user_id = auth.uid());
-- No insert/update policy: writes go through save_push_subscription so a phone that changes
-- hands (log out, someone else logs in) moves to the new user instead of failing on the unique endpoint.

create or replace function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text, p_ua text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent)
  values (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_ua, 300))
  on conflict (endpoint) do update
    set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth,
        user_agent = excluded.user_agent, created_at = now();
  -- Cap phones per person so a bug cannot fan out endlessly.
  delete from public.push_subscriptions
  where user_id = auth.uid() and id not in (
    select id from public.push_subscriptions where user_id = auth.uid() order by created_at desc limit 10);
end $$;

create or replace function public.remove_push_subscription(p_endpoint text)
returns void language sql security definer set search_path = public as $$
  delete from public.push_subscriptions where endpoint = p_endpoint and user_id = auth.uid();
$$;

revoke all on function public.save_push_subscription(text, text, text, text), public.remove_push_subscription(text) from public, anon;
grant execute on function public.save_push_subscription(text, text, text, text), public.remove_push_subscription(text) to authenticated;

-- Dedupe log, only touched by the edge function (service role). RLS on with no policies.
create table if not exists public.push_log (
  key text primary key,
  sent_at timestamptz not null default now()
);
alter table public.push_log enable row level security;

create or replace function public.notify_push() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare s text;
begin
  select decrypted_secret into s from vault.decrypted_secrets where name = 'push_webhook_secret' limit 1;
  if s is null then return new; end if;
  perform net.http_post(
    url := 'https://uqyseljsxwdeikmoapxu.supabase.co/functions/v1/push-notify',
    body := jsonb_build_object('table', tg_table_name, 'record', to_jsonb(new)),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', s),
    timeout_milliseconds := 5000
  );
  return new;
exception when others then
  return new; -- alerts are best effort; never block a booking or a match
end $$;
revoke all on function public.notify_push() from public, anon, authenticated;

drop trigger if exists push_on_booking on public.bookings;
create trigger push_on_booking after insert on public.bookings for each row execute function public.notify_push();
drop trigger if exists push_on_match on public.matches;
create trigger push_on_match after insert on public.matches for each row execute function public.notify_push();
drop trigger if exists push_on_booking_player on public.booking_players;
create trigger push_on_booking_player after insert on public.booking_players for each row execute function public.notify_push();
