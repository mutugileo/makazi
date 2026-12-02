-- Support tickets raised by Makazi landlords and property managers from PropAdmin.
--
-- Lifecycle:
--   received -> todo -> in_progress -> done -> completed
--
-- Reporters raise tickets in `received` state scoped to their company_id (text).
-- The Codzure Control Panel advances tickets through `todo`, `in_progress` and
-- `done` (with an optional `resolution_note`). Once marked `done`, the company
-- admin reviews the fix and marks it `completed`.
--
-- Screenshots live in the private `support-ticket-attachments` bucket at
-- `<company_id>/<uuid>.<ext>`. 5 MB cap; JPEG, PNG or WebP.
--
-- Safe to re-run.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'support-ticket-attachments',
  'support-ticket-attachments',
  false,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'storage' and tablename = 'objects' and policyname = 'support_ticket_attachments_select'
  ) then
    create policy support_ticket_attachments_select on storage.objects
      for select to authenticated
      using (
        bucket_id = 'support-ticket-attachments'
        and (storage.foldername(name))[1] in (select y::text from app.admin_company_ids() y)
      );
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'storage' and tablename = 'objects' and policyname = 'support_ticket_attachments_insert'
  ) then
    create policy support_ticket_attachments_insert on storage.objects
      for insert to authenticated
      with check (
        bucket_id = 'support-ticket-attachments'
        and (storage.foldername(name))[1] in (select y::text from app.admin_company_ids() y)
      );
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'storage' and tablename = 'objects' and policyname = 'support_ticket_attachments_delete'
  ) then
    create policy support_ticket_attachments_delete on storage.objects
      for delete to authenticated
      using (
        bucket_id = 'support-ticket-attachments'
        and (storage.foldername(name))[1] in (select y::text from app.admin_company_ids() y)
      );
  end if;
end $$;

create table if not exists public.support_tickets (
  id uuid primary key default gen_random_uuid(),
  ticket_code text not null unique,
  product_slug text not null default 'makazi'
    check (product_slug = 'makazi'),
  company_id text not null references public.companies(id) on delete cascade,
  tenant_name text,
  reporter_user_id text,
  reporter_name text not null check (length(trim(reporter_name)) >= 1),
  reporter_email text,
  reporter_phone text,
  reporter_role text not null default 'manager',
  title text not null check (length(trim(title)) between 3 and 160),
  description text not null check (length(trim(description)) between 5 and 4000),
  category text not null default 'bug'
    check (category in ('bug', 'billing', 'payments', 'account', 'feature', 'other')),
  priority text not null default 'normal'
    check (priority in ('low', 'normal', 'high', 'urgent')),
  status text not null default 'received'
    check (status in ('received', 'todo', 'in_progress', 'done', 'completed')),
  attachment_path text,
  screen_context text,
  app_version text,
  resolution_note text,
  reporter_feedback text,
  done_at timestamptz,
  completed_at timestamptz,
  completed_by_email text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_support_tickets_company_created
  on public.support_tickets (company_id, created_at desc);

create index if not exists idx_support_tickets_status_created
  on public.support_tickets (status, created_at desc);

create or replace function public.support_tickets_before_write()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  prefix text;
  remainder text;
begin
  new.updated_at := now();

  if new.attachment_path is not null then
    prefix := new.company_id || '/';
    if left(new.attachment_path, length(prefix)) <> prefix then
      raise exception 'attachment_path must live in this company''s own folder'
        using errcode = '22023';
    end if;
    remainder := substr(new.attachment_path, length(prefix) + 1);
    if remainder !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg|webp)$' then
      raise exception 'attachment_path must reference a valid image filename'
        using errcode = '22023';
    end if;
  end if;

  if tg_op = 'UPDATE' and new.status = 'done' and old.status is distinct from 'done' then
    new.done_at := coalesce(new.done_at, now());
  end if;

  return new;
end;
$$;

do $$
begin
  if not exists (
    select 1 from pg_trigger where tgname = 'support_tickets_before_write'
  ) then
    create trigger support_tickets_before_write
      before insert or update on public.support_tickets
      for each row execute function public.support_tickets_before_write();
  end if;
end $$;

alter table public.support_tickets enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'support_tickets' and policyname = 'support_tickets_select'
  ) then
    create policy support_tickets_select on public.support_tickets
      for select to authenticated
      using (company_id in (select app.admin_company_ids()));
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'support_tickets' and policyname = 'support_tickets_insert'
  ) then
    create policy support_tickets_insert on public.support_tickets
      for insert to authenticated
      with check (
        company_id in (select app.admin_company_ids())
        and product_slug = 'makazi'
        and status = 'received'
        and resolution_note is null
        and done_at is null
        and completed_at is null
        and completed_by_email is null
      );
  end if;
end $$;

create or replace function public.confirm_support_ticket_completed(
  p_ticket_id uuid,
  p_company_id text,
  p_completed_by_email text default null,
  p_feedback text default null
)
returns public.support_tickets
language plpgsql
security definer
set search_path = ''
as $$
declare
  updated_row public.support_tickets;
begin
  if coalesce(auth.role(), '') <> 'service_role'
     and (auth.uid() is null or p_company_id not in (select app.admin_company_ids())) then
    raise exception 'You do not have access to this company.' using errcode = '42501';
  end if;

  update public.support_tickets
  set status = 'completed',
      reporter_feedback = nullif(trim(coalesce(p_feedback, '')), ''),
      completed_at = now(),
      completed_by_email = nullif(trim(coalesce(p_completed_by_email, '')), ''),
      updated_at = now()
  where id = p_ticket_id
    and company_id = p_company_id
    and status = 'done'
  returning * into updated_row;

  if updated_row.id is null then
    raise exception 'Ticket must be marked Done before you can confirm it as Completed.'
      using errcode = '22023';
  end if;

  return updated_row;
end;
$$;

revoke all on function public.confirm_support_ticket_completed(uuid, text, text, text) from public, anon;
grant execute on function public.confirm_support_ticket_completed(uuid, text, text, text) to authenticated, service_role;
