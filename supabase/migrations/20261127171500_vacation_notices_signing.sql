-- Dual-signed Notice to Vacate workflow (public.vacation_notices).
-- Tenants submit and sign via submit_vacation_notice / sign_vacation_notice_tenant
-- and withdraw via withdraw_vacation_notice. Staff countersign or decline via
-- review_vacation_notice (service_role only).

create table if not exists public.vacation_notices (
  id uuid primary key default gen_random_uuid(),
  company_id text not null references public.companies (id),
  tenancy_id text not null,
  vacating_date date not null,
  inspection_date date not null,
  inspection_slot text not null check (char_length(inspection_slot) between 1 and 80),
  reason text not null check (char_length(reason) between 1 and 120),
  reason_details text check (char_length(reason_details) <= 500),
  deposit_refund_phone text not null check (char_length(deposit_refund_phone) between 7 and 20),
  status text not null default 'pending_landlord'
    check (status in ('pending_landlord', 'pending_tenant', 'countersigned', 'withdrawn', 'declined')),
  tenant_signature_type text check (tenant_signature_type in ('draw', 'type')),
  tenant_signature_data text check (char_length(tenant_signature_data) <= 32000),
  tenant_signed_at timestamptz,
  landlord_signature_type text check (landlord_signature_type in ('draw', 'type')),
  landlord_signature_data text check (char_length(landlord_signature_data) <= 32000),
  landlord_signed_by text,
  landlord_signed_at timestamptz,
  decline_note text check (char_length(decline_note) <= 300),
  created_at timestamptz not null default now(),
  foreign key (company_id, tenancy_id) references public.tenancies (company_id, id) on delete cascade
);

create unique index if not exists vacation_notices_one_active
  on public.vacation_notices (tenancy_id)
  where status in ('pending_landlord', 'pending_tenant', 'countersigned');

create index if not exists vacation_notices_company_status
  on public.vacation_notices (company_id, status, created_at desc);

alter table public.vacation_notices enable row level security;
revoke all on public.vacation_notices from anon, authenticated;
grant select on public.vacation_notices to authenticated;

drop policy if exists vacation_notices_read on public.vacation_notices;
create policy vacation_notices_read on public.vacation_notices
  for select to authenticated
  using (
    company_id in (select app.admin_company_ids())
    or tenancy_id in (select app.tenant_tenancy_ids())
  );

-- Tenant submits and signs a Notice to Vacate for their current tenancy.
create or replace function public.submit_vacation_notice(
  p_tenancy_id text,
  p_vacating_date date,
  p_inspection_date date,
  p_inspection_slot text,
  p_reason text,
  p_reason_details text default null,
  p_deposit_refund_phone text default null,
  p_signature_type text default 'type',
  p_signature_data text default null
)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_tenancy public.tenancies%rowtype;
  v_tenant public.tenants%rowtype;
  v_sig_type text := lower(trim(coalesce(p_signature_type, '')));
  v_sig_data text := trim(coalesce(p_signature_data, ''));
  v_phone text := trim(coalesce(p_deposit_refund_phone, ''));
  v_reason text := trim(coalesce(p_reason, ''));
  v_slot text := trim(coalesce(p_inspection_slot, ''));
  v_details text := nullif(trim(coalesce(p_reason_details, '')), '');
  v_notice public.vacation_notices%rowtype;
begin
  if v_sig_type not in ('draw', 'type') or char_length(v_sig_data) = 0 then
    raise exception 'Please add your signature before sending.' using errcode = '22023';
  end if;
  if char_length(v_sig_data) > 32000 then
    raise exception 'Signature is too large. Please sign again.' using errcode = '22023';
  end if;
  if v_reason = '' or v_slot = '' then
    raise exception 'Choose a reason and inspection slot.' using errcode = '22023';
  end if;
  if p_vacating_date is null or p_inspection_date is null then
    raise exception 'Select both a vacating date and inspection date.' using errcode = '22023';
  end if;
  if p_inspection_date > p_vacating_date then
    raise exception 'Inspection date must be on or before the vacating date.' using errcode = '22023';
  end if;

  select t.* into v_tenancy
  from public.tenancies t
  where t.id = p_tenancy_id and t.id in (select app.tenant_current_tenancy_ids());
  if v_tenancy.id is null then
    raise exception 'No active tenancy found for this account.' using errcode = '42501';
  end if;

  select tn.* into v_tenant from public.tenants tn where tn.id = v_tenancy.tenant_id;
  if v_phone = '' then
    v_phone := coalesce(v_tenant.phone, '');
  end if;

  begin
    insert into public.vacation_notices (
      company_id, tenancy_id, vacating_date, inspection_date, inspection_slot,
      reason, reason_details, deposit_refund_phone, status,
      tenant_signature_type, tenant_signature_data, tenant_signed_at
    ) values (
      v_tenancy.company_id, v_tenancy.id, p_vacating_date, p_inspection_date, v_slot,
      left(v_reason, 120), left(v_details, 500), left(v_phone, 20), 'pending_landlord',
      v_sig_type, v_sig_data, now()
    )
    returning * into v_notice;
  exception when unique_violation then
    raise exception 'You already have an active Notice to Vacate.' using errcode = '23505';
  end;

  return to_jsonb(v_notice);
end $$;

revoke all on function public.submit_vacation_notice(text, date, date, text, text, text, text, text, text) from public, anon;
grant execute on function public.submit_vacation_notice(text, date, date, text, text, text, text, text, text) to authenticated;

-- Tenant withdraws an un-countersigned notice.
create or replace function public.withdraw_vacation_notice(p_notice_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_notice public.vacation_notices%rowtype;
begin
  update public.vacation_notices
  set status = 'withdrawn'
  where id = p_notice_id
    and tenancy_id in (select app.tenant_current_tenancy_ids())
    and status in ('pending_landlord', 'pending_tenant')
  returning * into v_notice;

  if v_notice.id is null then
    raise exception 'Active notice not found or already countersigned.' using errcode = 'P0002';
  end if;
  return to_jsonb(v_notice);
end $$;

revoke all on function public.withdraw_vacation_notice(uuid) from public, anon;
grant execute on function public.withdraw_vacation_notice(uuid) to authenticated;

-- Staff countersign or decline a tenant's Notice to Vacate (admin server only).
create or replace function public.review_vacation_notice(
  p_company_id text,
  p_notice_id uuid,
  p_action text,
  p_signer text,
  p_signature_type text default null,
  p_signature_data text default null,
  p_note text default null
)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_notice public.vacation_notices%rowtype;
  v_sig_type text := lower(trim(coalesce(p_signature_type, '')));
  v_sig_data text := trim(coalesce(p_signature_data, ''));
  v_note text := nullif(trim(coalesce(p_note, '')), '');
begin
  select n.* into v_notice
  from public.vacation_notices n
  where n.id = p_notice_id and n.company_id = p_company_id
  for update;

  if v_notice.id is null then
    raise exception 'Notice to vacate not found.' using errcode = 'P0002';
  end if;
  if v_notice.status <> 'pending_landlord' then
    raise exception 'This notice has already been reviewed.' using errcode = '55000';
  end if;

  if p_action = 'decline' then
    if v_note is null then
      raise exception 'Provide a reason for declining this notice.' using errcode = '22023';
    end if;
    update public.vacation_notices
    set status = 'declined',
        decline_note = left(v_note, 300),
        landlord_signed_by = p_signer
    where id = v_notice.id;

    insert into public.notifications (company_id, tenancy_id, kind, title, body)
    values (
      v_notice.company_id,
      v_notice.tenancy_id,
      'general',
      'Notice to vacate declined',
      left(v_note, 900)
    );

    return jsonb_build_object('status', 'declined', 'tenancyId', v_notice.tenancy_id);
  end if;

  if p_action <> 'countersign' then
    raise exception 'Unknown action.' using errcode = '22023';
  end if;
  if v_sig_type not in ('draw', 'type') or char_length(v_sig_data) = 0 then
    raise exception 'Add your signature to countersign.' using errcode = '22023';
  end if;
  if char_length(v_sig_data) > 32000 then
    raise exception 'Signature is too large.' using errcode = '22023';
  end if;

  update public.vacation_notices
  set status = 'countersigned',
      landlord_signature_type = v_sig_type,
      landlord_signature_data = v_sig_data,
      landlord_signed_by = p_signer,
      landlord_signed_at = now()
  where id = v_notice.id;

  insert into public.notifications (company_id, tenancy_id, kind, title, body)
  values (
    v_notice.company_id,
    v_notice.tenancy_id,
    'general',
    'Notice to vacate countersigned',
    format('Your notice to vacate on %s has been countersigned.', to_char(v_notice.vacating_date, 'DD Mon YYYY'))
  );

  return jsonb_build_object(
    'status', 'countersigned',
    'tenancyId', v_notice.tenancy_id,
    'vacatingDate', v_notice.vacating_date
  );
end $$;

revoke all on function public.review_vacation_notice(text, uuid, text, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.review_vacation_notice(text, uuid, text, text, text, text, text)
  to service_role;
