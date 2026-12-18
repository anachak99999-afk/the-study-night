-- The Study Night: accounts, wallet and progress on Supabase.
-- Run this whole file once in Supabase: SQL Editor > New query > paste > Run.
-- Running it again is safe: it only creates what is missing and replaces the functions.
--
-- Money rule: the browser can never change a balance or a Plus date by itself.
-- Balances move only inside the functions below:
--   request_topup  a signed-in user asks to top up; the request waits as "pending"
--   admin_decide   an admin checks the bank app and confirms (adds the money) or rejects
--   buy_item       spends the balance on Plus or coins, all in one transaction

-- ---------- tables ----------

create table if not exists public.profiles (
  id           uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Player01' check (char_length(display_name) between 1 and 40),
  progress     jsonb not null default '{}'::jsonb check (pg_column_size(progress) < 200000),
  balance      integer not null default 0 check (balance >= 0),
  plus_until   timestamptz,
  parent_ok    boolean not null default false,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create table if not exists public.wallet_tx (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles(id) on delete cascade,
  kind        text not null check (kind in ('topup', 'buy')),
  amount      integer not null,            -- baht: plus for a top-up, minus for a purchase
  item        text,
  ref         text unique,
  status      text not null default 'done' check (status in ('pending', 'done', 'rejected', 'cancelled')),
  created_at  timestamptz not null default now(),
  decided_at  timestamptz,
  decided_by  uuid
);
alter table public.wallet_tx add column if not exists slip_path text;
create index if not exists wallet_tx_user_idx on public.wallet_tx (user_id, created_at desc);
create index if not exists wallet_tx_pending_idx on public.wallet_tx (status) where status = 'pending';

create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

-- ---------- row level security ----------

alter table public.profiles  enable row level security;
alter table public.wallet_tx enable row level security;
alter table public.admins    enable row level security;   -- no policies: nobody reads it directly

drop policy if exists "read own profile" on public.profiles;
create policy "read own profile" on public.profiles for select using (auth.uid() = id);
drop policy if exists "update own profile" on public.profiles;
create policy "update own profile" on public.profiles for update using (auth.uid() = id) with check (auth.uid() = id);
drop policy if exists "read own tx" on public.wallet_tx;
create policy "read own tx" on public.wallet_tx for select using (auth.uid() = user_id);

revoke all on public.profiles, public.wallet_tx, public.admins from anon, authenticated;
grant select on public.profiles, public.wallet_tx to authenticated;
-- only these columns can be written from the browser: never balance or plus_until
grant update (display_name, progress, updated_at) on public.profiles to authenticated;

-- ---------- a profile for every new account ----------

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id) values (new.id) on conflict do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- wallet functions ----------

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

create or replace function public.request_topup(p_amount integer, p_parent boolean)
returns json language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); r text; n int;
begin
  if uid is null then raise exception 'not signed in'; end if;
  if p_amount not in (20, 50, 100, 300) then raise exception 'bad amount'; end if;
  if not coalesce(p_parent, false) then raise exception 'parent consent needed'; end if;
  insert into public.profiles (id) values (uid) on conflict do nothing;
  select count(*) into n from public.wallet_tx where user_id = uid and status = 'pending';
  if n >= 3 then raise exception 'too many pending top-ups'; end if;
  update public.profiles set parent_ok = true where id = uid;
  loop
    r := 'SN' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 6));
    exit when not exists (select 1 from public.wallet_tx where ref = r);
  end loop;
  insert into public.wallet_tx (user_id, kind, amount, item, ref, status)
    values (uid, 'topup', p_amount, 'topup', r, 'pending');
  return json_build_object('ref', r, 'amount', p_amount);
end $$;

create or replace function public.cancel_topup(p_ref text) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.wallet_tx set status = 'cancelled', decided_at = now()
   where ref = p_ref and user_id = auth.uid() and status = 'pending';
end $$;

create or replace function public.attach_slip(p_ref text, p_path text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'not signed in'; end if;
  if p_path is null or p_path not like uid::text || '/%' then raise exception 'bad slip path'; end if;
  update public.wallet_tx set slip_path = p_path
   where ref = p_ref and user_id = uid and status = 'pending';
  if not found then raise exception 'no pending top-up with that ref'; end if;
end $$;

create or replace function public.buy_item(p_item text) returns json
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  price int; add_coins int := 0; prof public.profiles;
  season_end timestamptz := '2027-03-15 23:59:00+07';
  base timestamptz; new_until timestamptz; coins int;
begin
  if uid is null then raise exception 'not signed in'; end if;
  case p_item
    when 'plus30' then price := 59;
    when 'season' then price := 199;
    when 'c50'    then price := 19; add_coins := 50;
    when 'c150'   then price := 49; add_coins := 150;
    when 'c400'   then price := 99; add_coins := 400;
    else raise exception 'unknown item';
  end case;
  select * into prof from public.profiles where id = uid for update;
  if not found then raise exception 'no profile'; end if;
  if prof.balance < price then raise exception 'not enough balance'; end if;

  new_until := prof.plus_until;
  base := greatest(now(), coalesce(prof.plus_until, now()));
  if p_item = 'plus30' then new_until := base + interval '30 days';
  elsif p_item = 'season' then new_until := greatest(base, season_end);
  end if;

  update public.profiles set
    balance = balance - price,
    plus_until = new_until,
    progress = case when add_coins > 0 then
      jsonb_set(
        case when jsonb_typeof(progress -> 'learn') = 'object' then progress
             else jsonb_set(progress, '{learn}', '{}'::jsonb) end,
        '{learn,coins}',
        to_jsonb(coalesce((progress #>> '{learn,coins}')::int, 0) + add_coins))
      else progress end,
    updated_at = case when add_coins > 0 then now() else updated_at end
  where id = uid
  returning * into prof;

  insert into public.wallet_tx (user_id, kind, amount, item) values (uid, 'buy', -price, p_item);
  coins := coalesce((prof.progress #>> '{learn,coins}')::int, 0);
  return json_build_object('balance', prof.balance, 'plus_until', prof.plus_until, 'coins', coins, 'added_coins', add_coins);
end $$;

-- ---------- admin functions ----------

drop function if exists public.admin_pending();
create or replace function public.admin_pending()
returns table (ref text, amount int, created_at timestamptz, email text, display_name text, slip_path text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  return query
    select t.ref, t.amount, t.created_at, u.email::text, p.display_name, t.slip_path
      from public.wallet_tx t
      join public.profiles p on p.id = t.user_id
      join auth.users u on u.id = t.user_id
     where t.status = 'pending'
     order by t.created_at;
end $$;

create or replace function public.admin_decide(p_ref text, p_ok boolean) returns json
language plpgsql security definer set search_path = public as $$
declare tx public.wallet_tx;
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  select * into tx from public.wallet_tx where ref = p_ref and status = 'pending' for update;
  if not found then raise exception 'no pending top-up with that ref'; end if;
  update public.wallet_tx
     set status = case when p_ok then 'done' else 'rejected' end, decided_at = now(), decided_by = auth.uid()
   where id = tx.id;
  if p_ok then
    update public.profiles set balance = balance + tx.amount where id = tx.user_id;
  end if;
  return json_build_object('ref', tx.ref, 'amount', tx.amount, 'status', case when p_ok then 'done' else 'rejected' end);
end $$;

revoke execute on function public.is_admin(), public.request_topup(integer, boolean), public.cancel_topup(text),
  public.buy_item(text), public.admin_pending(), public.admin_decide(text, boolean), public.handle_new_user(),
  public.attach_slip(text, text)
  from public, anon;
grant execute on function public.is_admin(), public.request_topup(integer, boolean), public.cancel_topup(text),
  public.buy_item(text), public.admin_pending(), public.admin_decide(text, boolean),
  public.attach_slip(text, text)
  to authenticated;

-- ---------- transfer slips (Supabase Storage, private bucket) ----------
-- Each user uploads only into a folder named after their own id; only they and admins can open the files.

insert into storage.buckets (id, name, public) values ('slips', 'slips', false) on conflict (id) do nothing;

drop policy if exists "slips: upload own" on storage.objects;
create policy "slips: upload own" on storage.objects for insert to authenticated
  with check (bucket_id = 'slips' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "slips: read own or admin" on storage.objects;
create policy "slips: read own or admin" on storage.objects for select to authenticated
  using (bucket_id = 'slips' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

-- ---------- make yourself admin (run once, after you have signed up on the site) ----------
-- insert into public.admins (user_id) select id from auth.users where email = 'YOUR-EMAIL-HERE';
