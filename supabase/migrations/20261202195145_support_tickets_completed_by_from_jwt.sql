-- completed_by_email comes from the caller's verified JWT. A caller-supplied
-- email is accepted only from the service role.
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
      completed_by_email = case
        when coalesce(auth.role(), '') = 'service_role'
          then nullif(trim(coalesce(p_completed_by_email, '')), '')
        else nullif(auth.jwt() ->> 'email', '')
      end,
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
