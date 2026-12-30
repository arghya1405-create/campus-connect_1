-- Campus Connect backend. Run once in Supabase: SQL Editor > New query > Run.

-- ========== Tables ==========
-- Staff allow-list. Only these mail IDs become faculty. Edit in the dashboard.
create table public.faculty_emails (
  email text primary key check (email = lower(email))
);

-- Optional official student list. Students found here are verified automatically.
create table public.student_roster (
  email text primary key check (email = lower(email)),
  usn text not null unique check (usn ~ '^[A-Z0-9/-]{3,20}$'),
  department text not null
);

create table public.profiles (
  id uuid primary key references auth.users on delete cascade,
  email text not null unique,
  role text not null check (role in ('student','faculty')),
  usn text unique check (usn ~ '^[A-Z0-9/-]{3,20}$'),
  department text check (department in ('ISE','CSE','AIML','ECE','EEE','MECH','MBA','MCA')),
  usn_verified boolean not null default false,
  club_status text not null default 'none' check (club_status in ('none','pending','approved'))
);

create table public.announcements (
  id bigint generated always as identity primary key,
  title text not null check (length(title) between 1 and 200),
  category text not null,
  venue text not null default '',
  event_time text not null default '',
  poster_url text not null default '' check (poster_url = '' or poster_url ~* '^https?://'),
  register_url text not null default '' check (register_url = '' or register_url ~* '^https?://'),
  description text not null default '' check (length(description) <= 4000),
  created_by uuid not null default auth.uid() references public.profiles on delete cascade,
  created_at timestamptz not null default now()
);

create table public.teams (
  id bigint generated always as identity primary key,
  title text not null check (length(title) between 1 and 200),
  skills text not null default 'Open to all',
  link text not null default '' check (link = '' or link ~* '^https?://'),
  posted_by text not null default '',
  created_by uuid not null default auth.uid() references public.profiles on delete cascade,
  created_at timestamptz not null default now()
);

create table public.resources (
  id bigint generated always as identity primary key,
  subject text not null, title text not null, type text not null,
  link text not null default '' check (link = '' or link ~* '^https?://'),
  notes text not null default '',
  created_at timestamptz not null default now()
);

create table public.vtu_exams (
  id bigint generated always as identity primary key,
  sem text not null, subject text not null, exam_date text not null default ''
);

create table public.assignments (
  id uuid primary key default gen_random_uuid(),
  class_sec text not null default 'General',
  subject text not null, title text not null,
  due_date text not null default 'TBA', mode text not null,
  created_at timestamptz not null default now()
);

create table public.submissions (
  assignment_id uuid not null references public.assignments on delete cascade,
  usn text not null check (usn ~ '^[A-Z0-9/-]{3,20}$'),
  soft_copy_url text not null default '' check (soft_copy_url = '' or soft_copy_url ~* '^https?://'),
  soft_copy_at timestamptz,
  hard_copy boolean not null default false,
  hard_copy_at date,
  marks numeric check (marks >= 0),
  primary key (assignment_id, usn)
);

create table public.marks_records (
  usn text not null check (usn ~ '^[A-Z0-9/-]{3,20}$'),
  subject text not null,
  attendance numeric not null default 0 check (attendance between 0 and 100),
  cie1 numeric not null default 0 check (cie1 >= 0),
  cie2 numeric not null default 0 check (cie2 >= 0),
  cie3 numeric not null default 0 check (cie3 >= 0),
  primary key (usn, subject)
);

create table public.faculty_schedules (
  faculty_id uuid primary key default auth.uid() references public.profiles on delete cascade,
  email text not null default '',
  cabin text not null, subject text not null default '', schedule text not null default ''
);

create table public.exchange_items (
  id bigint generated always as identity primary key,
  type text not null check (type in ('Lost Item','Found Item','Book Giveaway')),
  title text not null check (length(title) between 1 and 200),
  loc text not null default 'Campus',
  contact text not null default '',
  created_by uuid not null default auth.uid() references public.profiles on delete cascade,
  created_at timestamptz not null default now()
);

-- ========== Helper functions ==========
create function public.is_faculty() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p join public.faculty_emails f on f.email = p.email
                 where p.id = auth.uid() and p.role = 'faculty')
$$;

create function public.my_usn() returns text
language sql stable security definer set search_path = '' as $$
  select usn from public.profiles where id = auth.uid() and usn_verified
$$;

create function public.can_announce() returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_faculty() or exists
    (select 1 from public.profiles where id = auth.uid() and club_status = 'approved')
$$;

-- ========== Signup: college mail only, role decided by the server ==========
create function public.check_college_mail() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.email is null or lower(new.email) !~ '^[^@]+@cmrit\.ac\.in$' then
    raise exception 'Only @cmrit.ac.in mail IDs are permitted';
  end if;
  return new;
end $$;
create trigger college_mail_only before insert or update of email on auth.users
  for each row execute function public.check_college_mail();

-- Called by the app after every OTP login. Creates the profile the first time.
create function public.ensure_profile(p_usn text default null, p_department text default null)
returns public.profiles
language plpgsql security definer set search_path = '' as $$
declare
  v_email text; v_role text; v_row public.profiles; v_roster public.student_roster;
  v_usn text := nullif(upper(trim(p_usn)), '');
begin
  select lower(email) into v_email from auth.users where id = auth.uid();
  if v_email is null then raise exception 'Not signed in'; end if;
  v_role := case when exists (select 1 from public.faculty_emails where email = v_email)
                 then 'faculty' else 'student' end;
  select * into v_roster from public.student_roster where email = v_email;

  insert into public.profiles (id, email, role) values (auth.uid(), v_email, v_role)
    on conflict (id) do update set role = excluded.role;

  if v_role = 'student' then
    if v_roster.email is not null then
      -- release an unverified claim by someone else on this official USN
      update public.profiles set usn = null where usn = v_roster.usn and id <> auth.uid() and not usn_verified;
      update public.profiles set usn = v_roster.usn, department = v_roster.department, usn_verified = true
        where id = auth.uid();
    elsif v_usn is not null then
      -- a USN can be set once; faculty must verify it before marks are visible
      update public.profiles set usn = v_usn, department = p_department
        where id = auth.uid() and usn is null;
    end if;
  end if;

  select * into v_row from public.profiles where id = auth.uid();
  return v_row;
end $$;

create function public.request_club_access() returns void
language sql security definer set search_path = '' as $$
  update public.profiles set club_status = 'pending'
  where id = auth.uid() and role = 'student' and club_status = 'none'
$$;

create function public.submit_soft_copy(p_assignment uuid, p_url text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_usn text := public.my_usn();
begin
  if v_usn is null then raise exception 'Your USN is not verified yet. Ask a faculty member to verify it.'; end if;
  if p_url !~* '^https?://' then raise exception 'Link must start with http:// or https://'; end if;
  insert into public.submissions (assignment_id, usn, soft_copy_url, soft_copy_at)
  values (p_assignment, v_usn, p_url, now())
  on conflict (assignment_id, usn) do update set soft_copy_url = excluded.soft_copy_url, soft_copy_at = now();
end $$;

-- Stamp the author's identity on the server so it cannot be faked.
create function public.stamp_author() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p public.profiles;
begin
  select * into p from public.profiles where id = auth.uid();
  new.created_by := auth.uid();
  if tg_table_name = 'teams' then new.posted_by := coalesce(case when p.usn_verified then p.usn end, p.email);
  else new.contact := p.email; end if;
  return new;
end $$;
create trigger stamp_team before insert on public.teams for each row execute function public.stamp_author();
create trigger stamp_item before insert on public.exchange_items for each row execute function public.stamp_author();

create function public.stamp_schedule() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.faculty_id := auth.uid();
  select email into new.email from public.profiles where id = auth.uid();
  return new;
end $$;
create trigger stamp_schedule before insert or update on public.faculty_schedules
  for each row execute function public.stamp_schedule();

-- ========== Row Level Security ==========
do $$ declare t text; begin
  foreach t in array array['faculty_emails','student_roster','profiles','announcements','teams','resources',
    'vtu_exams','assignments','submissions','marks_records','faculty_schedules','exchange_items'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
  -- readable by every signed-in user; writable by faculty only
  foreach t in array array['resources','vtu_exams','assignments'] loop
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('create policy "read" on public.%I for select to authenticated using (true)', t);
    execute format('create policy "faculty write" on public.%I for all to authenticated using (public.is_faculty()) with check (public.is_faculty())', t);
  end loop;
end $$;
-- faculty_emails and student_roster have no policies: only the dashboard can touch them.

grant select on public.profiles to authenticated;
grant update (club_status, usn_verified, usn, department) on public.profiles to authenticated;
create policy "own or faculty" on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_faculty());
create policy "faculty update" on public.profiles for update to authenticated
  using (public.is_faculty() and role = 'student') with check (public.is_faculty() and role = 'student');

grant select, insert, delete on public.announcements, public.teams, public.exchange_items to authenticated;
create policy "read" on public.announcements for select to authenticated using (true);
create policy "post" on public.announcements for insert to authenticated
  with check (public.can_announce() and created_by = auth.uid());
create policy "remove" on public.announcements for delete to authenticated
  using (created_by = auth.uid() or public.is_faculty());
create policy "read" on public.teams for select to authenticated using (true);
create policy "post" on public.teams for insert to authenticated with check (created_by = auth.uid());
create policy "remove" on public.teams for delete to authenticated
  using (created_by = auth.uid() or public.is_faculty());
create policy "read" on public.exchange_items for select to authenticated using (true);
create policy "post" on public.exchange_items for insert to authenticated with check (created_by = auth.uid());
create policy "remove" on public.exchange_items for delete to authenticated
  using (created_by = auth.uid() or public.is_faculty());

grant select, insert, update, delete on public.submissions, public.marks_records to authenticated;
create policy "own or faculty" on public.submissions for select to authenticated
  using (usn = public.my_usn() or public.is_faculty());
create policy "faculty write" on public.submissions for all to authenticated
  using (public.is_faculty()) with check (public.is_faculty());
create policy "own or faculty" on public.marks_records for select to authenticated
  using (usn = public.my_usn() or public.is_faculty());
create policy "faculty write" on public.marks_records for all to authenticated
  using (public.is_faculty()) with check (public.is_faculty());

grant select, insert, update on public.faculty_schedules to authenticated;
create policy "read" on public.faculty_schedules for select to authenticated using (true);
create policy "own insert" on public.faculty_schedules for insert to authenticated
  with check (public.is_faculty() and faculty_id = auth.uid());
create policy "own update" on public.faculty_schedules for update to authenticated
  using (public.is_faculty() and faculty_id = auth.uid()) with check (faculty_id = auth.uid());

grant usage on all sequences in schema public to authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.is_faculty(), public.my_usn(), public.can_announce(),
  public.ensure_profile(text,text), public.request_club_access(), public.submit_soft_copy(uuid,text)
  to authenticated;
