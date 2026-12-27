-- TapBook cloud sync: the tables each device pushes to and pulls from.
--
-- Every row belongs to one login (user_id) and row-level security lets a login read and write only
-- its own rows. Rows are never removed by the app: a delete sets deleted_at. Each write gets a new
-- server_rev from one sequence, so a device can ask for "everything after N". An update whose
-- updated_at is older than the stored row is skipped, so a device that was offline can't
-- overwrite a newer edit made elsewhere.

create sequence if not exists public.tapbook_rev_seq;

create table if not exists public.wallets (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  id text not null check (length(id) between 1 and 64),
  name text not null check (length(name) between 1 and 80),
  emoji text not null check (length(emoji) between 1 and 32),
  color_hex text not null check (color_hex ~ '^[0-9A-F]{6}$'),
  sort_order integer not null default 0,
  is_archived boolean not null default false,
  is_default boolean not null default false,
  budget_amount numeric check (budget_amount is null or budget_amount > 0),
  created_at timestamptz not null,
  updated_at timestamptz not null,
  deleted_at timestamptz,
  server_rev bigint not null default nextval('public.tapbook_rev_seq'),
  primary key (user_id, id)
);

create table if not exists public.categories (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  id text not null check (length(id) between 1 and 64),
  name text not null check (length(name) between 1 and 80),
  emoji text not null check (length(emoji) between 1 and 32),
  color_hex text not null check (color_hex ~ '^[0-9A-F]{6}$'),
  sort_order integer not null default 0,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  deleted_at timestamptz,
  server_rev bigint not null default nextval('public.tapbook_rev_seq'),
  primary key (user_id, id)
);

-- No foreign keys to wallets or categories: a device can send an expense before the wallet it
-- uses arrives in a later batch. The app checks the links when it pulls.
create table if not exists public.transactions (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  id text not null check (length(id) between 1 and 64),
  wallet_id text not null,
  category_id text not null,
  amount numeric not null check (amount > 0),
  is_credit boolean not null default false,
  note text not null default '' check (length(note) <= 2000),
  occurred_at timestamptz not null,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  source text not null default 'app',
  deleted_at timestamptz,
  server_rev bigint not null default nextval('public.tapbook_rev_seq'),
  primary key (user_id, id)
);

-- One row per login. preferences holds per-category limits and tap templates.
create table if not exists public.settings (
  user_id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  currency_code text not null default 'INR' check (currency_code ~ '^[A-Z]{3}$'),
  monthly_budget numeric check (monthly_budget is null or monthly_budget >= 0),
  cycle_start_day integer not null default 1 check (cycle_start_day between 1 and 31),
  budget_scope text not null default 'overall' check (budget_scope in ('overall', 'perWallet')),
  preferences jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null,
  server_rev bigint not null default nextval('public.tapbook_rev_seq')
);

create index if not exists wallets_user_rev on public.wallets (user_id, server_rev);
create index if not exists categories_user_rev on public.categories (user_id, server_rev);
create index if not exists transactions_user_rev on public.transactions (user_id, server_rev);
create index if not exists settings_user_rev on public.settings (user_id, server_rev);

-- Runs before every insert and update. The per-login lock makes revisions commit in the order
-- they were handed out, so a device reading "after N" never skips a row still being written.
create or replace function public.tapbook_stamp()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    if new.updated_at < old.updated_at then
      return null; -- the stored row is newer: keep it, the device pulls it next
    end if;
    new.user_id := old.user_id;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(new.user_id::text, 0));
  new.server_rev := nextval('public.tapbook_rev_seq');
  return new;
end;
$$;

drop trigger if exists wallets_stamp on public.wallets;
create trigger wallets_stamp before insert or update on public.wallets
  for each row execute function public.tapbook_stamp();
drop trigger if exists categories_stamp on public.categories;
create trigger categories_stamp before insert or update on public.categories
  for each row execute function public.tapbook_stamp();
drop trigger if exists transactions_stamp on public.transactions;
create trigger transactions_stamp before insert or update on public.transactions
  for each row execute function public.tapbook_stamp();
drop trigger if exists settings_stamp on public.settings;
create trigger settings_stamp before insert or update on public.settings
  for each row execute function public.tapbook_stamp();

-- Row-level security: only the signed-in owner, and no hard deletes from the app.
alter table public.wallets enable row level security;
alter table public.categories enable row level security;
alter table public.transactions enable row level security;
alter table public.settings enable row level security;

do $$
declare
  t text;
begin
  foreach t in array array['wallets', 'categories', 'transactions', 'settings'] loop
    execute format('drop policy if exists "owner reads" on public.%I', t);
    execute format('drop policy if exists "owner adds" on public.%I', t);
    execute format('drop policy if exists "owner edits" on public.%I', t);
    execute format(
      'create policy "owner reads" on public.%I for select to authenticated using (user_id = (select auth.uid()))', t);
    execute format(
      'create policy "owner adds" on public.%I for insert to authenticated with check (user_id = (select auth.uid()))', t);
    execute format(
      'create policy "owner edits" on public.%I for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()))', t);
    execute format('revoke all on table public.%I from anon', t);
    execute format('revoke delete, truncate on table public.%I from authenticated', t);
    execute format('grant select, insert, update on table public.%I to authenticated', t);
  end loop;
end;
$$;

revoke all on sequence public.tapbook_rev_seq from anon;
grant usage on sequence public.tapbook_rev_seq to authenticated;
revoke execute on function public.tapbook_stamp() from public, anon;
