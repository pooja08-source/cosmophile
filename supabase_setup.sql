-- ============================================================
-- COSMOPHILE PHOTOGRAPHY CONTEST — FREE SUPABASE SETUP SQL
-- Run this once in Supabase Dashboard -> SQL Editor -> New Query
-- ============================================================

-- 1. Registrations Table (max 1,000 participants: COS0001 - COS1000)
create table if not exists public.registrations (
  id bigint generated always as identity primary key,
  participant_id text unique not null,
  password text not null,
  full_name text not null,
  email text not null,
  city text default '',
  category text default 'Scenery',
  utr text not null,
  payment_status text not null default 'Pending', -- 'Pending' | 'Paid' | 'Rejected'
  registered_at timestamptz not null default now()
);

-- 2. Private Photo Submissions Table
create table if not exists public.submissions (
  id uuid default gen_random_uuid() primary key,
  participant_id text not null references public.registrations(participant_id) on delete cascade,
  title text not null,
  category text not null,
  location text default '',
  camera text default '',
  storage_path text not null,
  review_status text not null default 'Pending Review', -- 'Pending Review' | 'Approved' | 'Flagged' | 'Winner'
  submitted_at timestamptz not null default now()
);

-- 3. Auto-generate sequential COS0001..COS1000 safely (prevents duplicate IDs)
create sequence if not exists public.cosmophile_id_seq start 1 maxvalue 1000;

create or replace function public.register_participant(
  p_name text,
  p_email text,
  p_city text,
  p_category text,
  p_utr text,
  p_password text
)
returns table(participant_id text, password text, payment_status text)
language plpgsql
security definer
as $$
declare
  v_seq bigint;
  v_cos_id text;
begin
  v_seq := nextval('public.cosmophile_id_seq');
  v_cos_id := 'COS' || lpad(v_seq::text, 4, '0');

  insert into public.registrations (participant_id, password, full_name, email, city, category, utr)
  values (v_cos_id, p_password, p_name, lower(p_email), coalesce(p_city, ''), coalesce(p_category, 'Scenery'), p_utr);

  return query select v_cos_id, p_password, 'Pending'::text;
end;
$$;

-- 4. Verify participant login (returns only their own record, never others)
create or replace function public.verify_participant_login(
  p_participant_id text,
  p_password text
)
returns table(participant_id text, full_name text, city text, payment_status text)
language plpgsql
security definer
as $$
begin
  return query
  select r.participant_id, r.full_name, r.city, r.payment_status
  from public.registrations r
  where upper(r.participant_id) = upper(p_participant_id)
    and r.password = p_password
  limit 1;
end;
$$;

-- 5. Count total registrations (public safe number only — no names/emails/photos)
create or replace function public.get_registration_count()
returns bigint
language sql
security definer
as $$
  select count(*) from public.registrations;
$$;

-- 6. Participant fetches ONLY their own submissions
create or replace function public.get_my_submissions(
  p_participant_id text,
  p_password text
)
returns table(id uuid, title text, category text, location text, camera text, storage_path text, review_status text, submitted_at timestamptz)
language plpgsql
security definer
as $$
begin
  if not exists (
    select 1 from public.registrations
    where upper(participant_id) = upper(p_participant_id) and password = p_password
  ) then
    return;
  end if;

  return query
  select s.id, s.title, s.category, s.location, s.camera, s.storage_path, s.review_status, s.submitted_at
  from public.submissions s
  where upper(s.participant_id) = upper(p_participant_id)
  order by s.submitted_at desc;
end;
$$;

-- 7. Row-Level Security (RLS) — ONLY razz818178@gmail.com can read/update all rows
alter table public.registrations enable row level security;
alter table public.submissions enable row level security;

drop policy if exists "Admin full access registrations" on public.registrations;
create policy "Admin full access registrations"
  on public.registrations
  for all
  to authenticated
  using (lower(auth.jwt() ->> 'email') = 'razz818178@gmail.com')
  with check (lower(auth.jwt() ->> 'email') = 'razz818178@gmail.com');

drop policy if exists "Admin full access submissions" on public.submissions;
create policy "Admin full access submissions"
  on public.submissions
  for all
  to authenticated
  using (lower(auth.jwt() ->> 'email') = 'razz818178@gmail.com')
  with check (lower(auth.jwt() ->> 'email') = 'razz818178@gmail.com');

drop policy if exists "Public insert submissions via valid COS ID" on public.submissions;
create policy "Public insert submissions via valid COS ID"
  on public.submissions
  for insert
  to anon
  with check (exists (select 1 from public.registrations r where r.participant_id = participant_id));

-- 8. Private Storage Bucket for Uploaded Photos (NO public browsing!)
insert into storage.buckets (id, name, public)
values ('contest-photos', 'contest-photos', false)
on conflict (id) do update set public = false;

drop policy if exists "Anyone can upload to contest-photos" on storage.objects;
create policy "Anyone can upload to contest-photos"
  on storage.objects
  for insert
  to anon, authenticated
  with check (bucket_id = 'contest-photos');

drop policy if exists "Only admin can view contest-photos" on storage.objects;
create policy "Only admin can view contest-photos"
  on storage.objects
  for select
  to authenticated
  using (
    bucket_id = 'contest-photos'
    and lower(auth.jwt() ->> 'email') = 'razz818178@gmail.com'
  );

drop policy if exists "Only admin can delete contest-photos" on storage.objects;
create policy "Only admin can delete contest-photos"
  on storage.objects
  for delete
  to authenticated
  using (
    bucket_id = 'contest-photos'
    and lower(auth.jwt() ->> 'email') = 'razz818178@gmail.com'
  );
