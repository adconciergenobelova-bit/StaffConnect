create table if not exists public.employee_profiles (
    id uuid primary key references auth.users (id) on delete cascade,
    employee_id text not null,
    full_name text not null check (char_length(btrim(full_name)) > 0),
    department text not null default 'General',
    created_at timestamptz not null default now()
);

create unique index if not exists employee_profiles_employee_id_lower_uidx
    on public.employee_profiles (lower(btrim(employee_id)));

create table if not exists public.clock_events (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.employee_profiles (id) on delete cascade,
    action text not null check (action in ('IN', 'OUT')),
    automatic boolean not null default false,
    occurred_at timestamptz not null default now(),
    latitude double precision not null check (latitude between -90 and 90),
    longitude double precision not null check (longitude between -180 and 180),
    accuracy double precision not null check (accuracy >= 0),
    created_at timestamptz not null default now()
);

create index if not exists clock_events_user_time_idx
    on public.clock_events (user_id, occurred_at desc);
create index if not exists clock_events_time_idx
    on public.clock_events (occurred_at desc);

alter table public.employee_profiles enable row level security;
alter table public.clock_events enable row level security;

grant select on public.employee_profiles to authenticated;
grant select, insert on public.clock_events to authenticated;
grant usage on schema public to authenticated;

drop policy if exists "Employees and admins can read profiles" on public.employee_profiles;
create policy "Employees and admins can read profiles"
    on public.employee_profiles
    for select
    to authenticated
    using (
        id = (select auth.uid())
        or coalesce((select auth.jwt() -> 'app_metadata' ->> 'role'), '') = 'admin'
    );

drop policy if exists "Employees and admins can read clock events" on public.clock_events;
create policy "Employees and admins can read clock events"
    on public.clock_events
    for select
    to authenticated
    using (
        user_id = (select auth.uid())
        or coalesce((select auth.jwt() -> 'app_metadata' ->> 'role'), '') = 'admin'
    );

drop policy if exists "Employees can submit their own clock events" on public.clock_events;
create policy "Employees can submit their own clock events"
    on public.clock_events
    for insert
    to authenticated
    with check (user_id = (select auth.uid()));

create or replace function public.stamp_clock_event_time()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    new.occurred_at := pg_catalog.clock_timestamp();
    return new;
end;
$$;

drop trigger if exists stamp_clock_event_time_before_insert on public.clock_events;
create trigger stamp_clock_event_time_before_insert
    before insert on public.clock_events
    for each row execute function public.stamp_clock_event_time();

create or replace function public.create_employee_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.employee_profiles (id, employee_id, full_name, department)
    values (
        new.id,
        btrim(new.raw_user_meta_data ->> 'employee_id'),
        btrim(new.raw_user_meta_data ->> 'full_name'),
        coalesce(nullif(btrim(new.raw_user_meta_data ->> 'department'), ''), 'General')
    );
    return new;
end;
$$;

drop trigger if exists create_employee_profile_after_signup on auth.users;
create trigger create_employee_profile_after_signup
    after insert on auth.users
    for each row execute function public.create_employee_profile();

-- Register the designated admin through Supabase Auth first, then run this in the
-- Supabase SQL editor using that account's email. Admin status is stored in
-- app_metadata, which employees cannot change from this app.
-- update auth.users
-- set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"role":"admin"}'::jsonb
-- where lower(email) = lower('admin@example.com');
