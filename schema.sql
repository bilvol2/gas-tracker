-- Gas Tracker schema. Paste into Supabase > SQL Editor and Run. Safe to run once on a new project.

-- ---------- tables ----------
create table public.lists (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('driver','location')),
  name text not null,
  active boolean not null default true,
  unique (kind, name)
);

create table public.fillups (
  id bigint generated always as identity primary key,
  fill_date date,
  driver text not null,
  location text not null,
  gallons numeric(7,2) not null check (gallons > 0 and gallons < 500),
  mileage integer check (mileage is null or (mileage > 0 and mileage < 5000000)),
  truck text check (truck is null or char_length(truck) <= 40),
  price numeric(6,3),                 -- old price/gal, kept for the 4 priced rows
  entered_by text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.staff (
  email text primary key,
  role text not null check (role in ('admin','viewer'))
);

create table public.audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  who text not null,
  action text not null,
  fillup_id bigint,
  old_row jsonb,
  new_row jsonb
);

alter table public.lists enable row level security;
alter table public.fillups enable row level security;
alter table public.staff enable row level security;
alter table public.audit_log enable row level security;

-- ---------- helpers ----------
create function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from public.staff where lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))
$$;

-- ---------- change log trigger ----------
create function public.log_fillup_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  who_ text := coalesce(nullif(auth.jwt() ->> 'email', ''),
                        case when auth.role() = 'anon' then 'driver form (no login)' else 'system' end);
begin
  if tg_op = 'INSERT' then
    new.entered_by := coalesce(nullif(auth.jwt() ->> 'email', ''), new.entered_by, 'driver form');
    insert into public.audit_log(who, action, fillup_id, new_row) values (who_, 'added', new.id, to_jsonb(new));
    return new;
  elsif tg_op = 'UPDATE' then
    new.updated_at := now();
    insert into public.audit_log(who, action, fillup_id, old_row, new_row) values (who_, 'edited', new.id, to_jsonb(old), to_jsonb(new));
    return new;
  else
    insert into public.audit_log(who, action, fillup_id, old_row) values (who_, 'deleted', old.id, to_jsonb(old));
    return old;
  end if;
end $$;

create trigger fillups_before before insert or update on public.fillups
  for each row execute function public.log_fillup_change();
-- delete needs its own trigger (BEFORE DELETE)
create trigger fillups_before_delete before delete on public.fillups
  for each row execute function public.log_fillup_change();

-- ---------- who can do what ----------
-- Drivers (no login) can ADD a fill-up and read the driver/location lists. Nothing else.
-- Staff (logged in) can read everything. Admins can edit/delete and manage lists and staff.
grant usage on schema public to anon, authenticated;
grant select on public.lists to anon, authenticated;
grant insert on public.fillups to anon, authenticated;
grant select, update, delete on public.fillups to authenticated;
grant insert, update, delete on public.lists to authenticated;
grant select on public.audit_log to authenticated;
grant select, insert, update, delete on public.staff to authenticated;

create policy lists_read on public.lists for select to anon, authenticated using (true);
create policy lists_admin_write on public.lists for all to authenticated
  using (public.my_role() = 'admin') with check (public.my_role() = 'admin');

create policy fillups_add on public.fillups for insert to anon, authenticated
  with check (
    exists (select 1 from public.lists l where l.kind = 'driver'   and l.name = driver   and l.active)
and exists (select 1 from public.lists l where l.kind = 'location' and l.name = location and l.active)
  );
create policy fillups_staff_read on public.fillups for select to authenticated
  using (public.my_role() in ('admin','viewer'));
create policy fillups_admin_edit on public.fillups for update to authenticated
  using (public.my_role() = 'admin') with check (public.my_role() = 'admin');
create policy fillups_admin_delete on public.fillups for delete to authenticated
  using (public.my_role() = 'admin');

create policy audit_admin_read on public.audit_log for select to authenticated
  using (public.my_role() = 'admin');

create policy staff_self_or_admin_read on public.staff for select to authenticated
  using (public.my_role() = 'admin' or lower(email) = lower(coalesce(auth.jwt() ->> 'email','')));
create policy staff_admin_write on public.staff for all to authenticated
  using (public.my_role() = 'admin') with check (public.my_role() = 'admin');

-- Starting drivers/locations and imported rows are loaded separately (not kept in this public repo).
