-- =====================================================================
-- Fix My Campus - Supabase schema
-- Run this whole file once in: Supabase Dashboard -> SQL Editor -> New query
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------- Tables ---------------------------------------------------

create table if not exists public.departments (
  id          uuid primary key default gen_random_uuid(),
  name        text not null unique,
  description text,
  created_at  timestamptz not null default now()
);

create table if not exists public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  full_name  text not null default '',
  email      text,
  student_id text,
  role       text not null default 'student' check (role in ('student','admin')),
  created_at timestamptz not null default now()
);

create sequence if not exists public.issue_code_seq start 1001;

create table if not exists public.issues (
  id            uuid primary key default gen_random_uuid(),
  issue_code    text not null unique default ('FMC-' || nextval('public.issue_code_seq')::text),
  title         text not null check (char_length(title) between 5 and 150),
  description   text not null check (char_length(description) >= 10),
  category      text not null check (category in (
                  'Classroom Issues','Electricity Problems','Water Supply','Washroom Cleanliness',
                  'Wi-Fi and Internet','Hostel Problems','Library Issues','Sports Facilities',
                  'Furniture Damage','Other')),
  location      text not null,
  priority      text not null default 'Medium' check (priority in ('Low','Medium','High')),
  status        text not null default 'Submitted' check (status in
                  ('Submitted','Under Review','In Progress','Resolved','Rejected')),
  image_url     text,
  department_id uuid references public.departments(id) on delete set null,
  reporter_id   uuid not null references public.profiles(id) on delete cascade,
  is_anonymous  boolean not null default false,
  remarks       text,
  resolved_at   timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index if not exists issues_reporter_idx on public.issues(reporter_id);
create index if not exists issues_status_idx   on public.issues(status);
create index if not exists issues_created_idx  on public.issues(created_at desc);

create table if not exists public.issue_updates (
  id         uuid primary key default gen_random_uuid(),
  issue_id   uuid not null references public.issues(id) on delete cascade,
  status     text not null,
  remark     text,
  updated_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists issue_updates_issue_idx on public.issue_updates(issue_id, created_at);

create table if not exists public.notifications (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  issue_id   uuid references public.issues(id) on delete cascade,
  message    text not null,
  is_read    boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists notifications_user_idx on public.notifications(user_id, created_at desc);

create table if not exists public.feedback (
  id         uuid primary key default gen_random_uuid(),
  issue_id   uuid not null unique references public.issues(id) on delete cascade,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  rating     int  not null check (rating between 1 and 5),
  comment    text,
  created_at timestamptz not null default now()
);

create table if not exists public.contact_messages (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 2 and 100),
  email      text not null check (char_length(email) between 5 and 200),
  message    text not null check (char_length(message) between 10 and 2000),
  created_at timestamptz not null default now()
);

-- ---------- Helper functions ----------------------------------------

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin');
$$;

-- Create a profile automatically for every new auth user (always a student)
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, full_name, email, student_id)
  values (new.id,
          coalesce(new.raw_user_meta_data->>'full_name', ''),
          new.email,
          new.raw_user_meta_data->>'student_id');
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Students can never promote themselves. (SQL editor / service role has auth.uid() = null.)
create or replace function public.profiles_guard_role()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.role is distinct from old.role and auth.uid() is not null and not public.is_admin() then
    raise exception 'You are not allowed to change roles';
  end if;
  return new;
end $$;

drop trigger if exists profiles_guard_role on public.profiles;
create trigger profiles_guard_role before update on public.profiles
  for each row execute function public.profiles_guard_role();

-- ---------- Issue triggers ------------------------------------------

create or replace function public.issues_before_insert()
returns trigger language plpgsql as $$
begin
  new.issue_code    := 'FMC-' || nextval('public.issue_code_seq')::text;
  new.status        := 'Submitted';
  new.remarks       := null;
  new.department_id := null;
  new.resolved_at   := null;
  return new;
end $$;

drop trigger if exists issues_before_insert on public.issues;
create trigger issues_before_insert before insert on public.issues
  for each row execute function public.issues_before_insert();

create or replace function public.issues_after_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.issue_updates (issue_id, status, remark, updated_by)
  values (new.id, 'Submitted', 'Issue submitted', new.reporter_id);

  insert into public.notifications (user_id, issue_id, message)
  select p.id, new.id, 'New issue ' || new.issue_code || ' reported: ' || new.title
  from public.profiles p where p.role = 'admin';
  return new;
end $$;

drop trigger if exists issues_after_insert on public.issues;
create trigger issues_after_insert after insert on public.issues
  for each row execute function public.issues_after_insert();

create or replace function public.issues_before_update()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  if new.status = 'Resolved' and old.status is distinct from 'Resolved' then
    new.resolved_at := now();
  elsif new.status <> 'Resolved' then
    new.resolved_at := null;
  end if;
  -- immutable fields
  new.issue_code  := old.issue_code;
  new.reporter_id := old.reporter_id;
  return new;
end $$;

drop trigger if exists issues_before_update on public.issues;
create trigger issues_before_update before update on public.issues
  for each row execute function public.issues_before_update();

-- Every status / department / remark change is logged and the reporter is notified.
create or replace function public.issues_after_update()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  dept text;
  rem  text;
  msg  text;
begin
  if new.status is distinct from old.status
     or new.department_id is distinct from old.department_id
     or new.remarks is distinct from old.remarks then

    select name into dept from public.departments where id = new.department_id;

    if new.remarks is distinct from old.remarks then
      rem := new.remarks;
    end if;

    if new.status is distinct from old.status then
      rem := coalesce(rem, 'Status changed to ' || new.status);
      if new.department_id is distinct from old.department_id and dept is not null then
        rem := rem || ' (assigned to ' || dept || ')';
      end if;
      msg := 'Your issue ' || new.issue_code || ' is now "' || new.status || '".';
    elsif new.department_id is distinct from old.department_id then
      rem := coalesce(rem, 'Assigned to ' || coalesce(dept, 'no department'));
      msg := 'Your issue ' || new.issue_code || ' was assigned to ' || coalesce(dept, 'a department') || '.';
    else
      msg := 'There is a new update on your issue ' || new.issue_code || '.';
    end if;

    insert into public.issue_updates (issue_id, status, remark, updated_by)
    values (new.id, new.status, rem, auth.uid());

    insert into public.notifications (user_id, issue_id, message)
    values (new.reporter_id, new.id, msg);
  end if;
  return new;
end $$;

drop trigger if exists issues_after_update on public.issues;
create trigger issues_after_update after update on public.issues
  for each row execute function public.issues_after_update();

-- ---------- Public RPCs ---------------------------------------------

-- Landing-page statistics (aggregates only, no personal data)
create or replace function public.public_stats()
returns json language sql stable security definer set search_path = public as $$
  select json_build_object(
    'total',       count(*),
    'resolved',    count(*) filter (where status = 'Resolved'),
    'in_progress', count(*) filter (where status = 'In Progress'),
    'avg_hours',   coalesce(round((avg(extract(epoch from (resolved_at - created_at)) / 3600)
                     filter (where status = 'Resolved' and resolved_at is not null))::numeric, 1), 0)
  ) from public.issues;
$$;
grant execute on function public.public_stats() to anon, authenticated;

-- Duplicate detection: open issues in the same place + category (no reporter info)
create or replace function public.find_similar_issues(p_category text, p_location text)
returns table (issue_code text, title text, status text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select i.issue_code, i.title, i.status, i.created_at
  from public.issues i
  where i.category = p_category
    and lower(trim(i.location)) = lower(trim(p_location))
    and i.status in ('Submitted','Under Review','In Progress')
  order by i.created_at desc
  limit 10;
$$;
revoke all on function public.find_similar_issues(text, text) from public, anon;
grant execute on function public.find_similar_issues(text, text) to authenticated;

-- ---------- Row Level Security --------------------------------------

alter table public.departments      enable row level security;
alter table public.profiles         enable row level security;
alter table public.issues           enable row level security;
alter table public.issue_updates    enable row level security;
alter table public.notifications    enable row level security;
alter table public.feedback         enable row level security;
alter table public.contact_messages enable row level security;

-- departments
drop policy if exists "departments_read"  on public.departments;
drop policy if exists "departments_admin" on public.departments;
create policy "departments_read"  on public.departments for select to authenticated using (true);
create policy "departments_admin" on public.departments for all    to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- profiles
drop policy if exists "profiles_read"   on public.profiles;
drop policy if exists "profiles_update" on public.profiles;
create policy "profiles_read"   on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_admin());
create policy "profiles_update" on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- issues: students see/create only their own, admins see/manage everything
drop policy if exists "issues_read"   on public.issues;
drop policy if exists "issues_insert" on public.issues;
drop policy if exists "issues_update" on public.issues;
drop policy if exists "issues_delete" on public.issues;
create policy "issues_read"   on public.issues for select to authenticated
  using (reporter_id = auth.uid() or public.is_admin());
create policy "issues_insert" on public.issues for insert to authenticated
  with check (reporter_id = auth.uid());
create policy "issues_update" on public.issues for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "issues_delete" on public.issues for delete to authenticated
  using (public.is_admin());

-- issue_updates: read-only for clients (written by triggers)
drop policy if exists "issue_updates_read" on public.issue_updates;
create policy "issue_updates_read" on public.issue_updates for select to authenticated
  using (exists (select 1 from public.issues i where i.id = issue_updates.issue_id));

-- notifications: each user only sees / updates / deletes their own
drop policy if exists "notifications_read"   on public.notifications;
drop policy if exists "notifications_update" on public.notifications;
drop policy if exists "notifications_delete" on public.notifications;
create policy "notifications_read"   on public.notifications for select to authenticated using (user_id = auth.uid());
create policy "notifications_update" on public.notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "notifications_delete" on public.notifications for delete to authenticated using (user_id = auth.uid());

-- feedback: only the reporter, only once the issue is resolved
drop policy if exists "feedback_read"   on public.feedback;
drop policy if exists "feedback_insert" on public.feedback;
create policy "feedback_read" on public.feedback for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
create policy "feedback_insert" on public.feedback for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (select 1 from public.issues i
                where i.id = feedback.issue_id and i.reporter_id = auth.uid() and i.status = 'Resolved')
  );

-- contact form: anyone can send, only admins can read
drop policy if exists "contact_insert" on public.contact_messages;
drop policy if exists "contact_read"   on public.contact_messages;
create policy "contact_insert" on public.contact_messages for insert to anon, authenticated with check (true);
create policy "contact_read"   on public.contact_messages for select to authenticated using (public.is_admin());

-- ---------- Storage (issue photos) ----------------------------------

insert into storage.buckets (id, name, public)
values ('issue-images', 'issue-images', true)
on conflict (id) do nothing;

drop policy if exists "issue_images_read"   on storage.objects;
drop policy if exists "issue_images_upload" on storage.objects;
drop policy if exists "issue_images_delete" on storage.objects;
create policy "issue_images_read" on storage.objects for select
  using (bucket_id = 'issue-images');
create policy "issue_images_upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'issue-images' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "issue_images_delete" on storage.objects for delete to authenticated
  using (bucket_id = 'issue-images' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

-- ---------- Realtime -------------------------------------------------
do $$ begin
  alter publication supabase_realtime add table public.issues;
exception when others then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.issue_updates;
exception when others then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.notifications;
exception when others then null; end $$;

-- ---------- Seed: departments --------------------------------------
insert into public.departments (name, description) values
  ('Maintenance',          'General repairs, buildings and civil work'),
  ('Electrical',           'Power supply, wiring, lights, fans and ACs'),
  ('IT & Network',         'Wi-Fi, computer labs, projectors and internet'),
  ('Housekeeping',         'Cleanliness of washrooms, classrooms and corridors'),
  ('Plumbing & Water',     'Drinking water, taps, pipes and drainage'),
  ('Hostel Administration','Hostel rooms, mess and warden-related issues'),
  ('Library Administration','Library facilities, seating and resources'),
  ('Sports Department',    'Grounds, courts, gym and equipment'),
  ('Carpentry',            'Benches, desks, doors and other furniture')
on conflict (name) do nothing;

-- =====================================================================
-- Make yourself an admin: first register normally in the app, then run:
--   update public.profiles set role = 'admin' where email = 'you@college.edu';
-- =====================================================================
