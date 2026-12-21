-- Activity review actions. Notes are append-only; activity metadata still expires at 48h.
create table if not exists public.activity_review_notes (
  id uuid primary key default gen_random_uuid(),
  activity_id uuid not null references public.activity_records(id) on delete cascade,
  owner_id uuid not null references public.owners(id) on delete cascade,
  location_id uuid not null,
  actor_id uuid not null,
  note text not null check (char_length(note) between 1 and 2000),
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade
);
create index if not exists activity_review_notes_activity on public.activity_review_notes(activity_id, created_at);
alter table public.activity_review_notes enable row level security;
revoke all on public.activity_review_notes from anon, authenticated;

create table if not exists public.activity_audit_log (
  id uuid primary key default gen_random_uuid(),
  activity_id uuid not null references public.activity_records(id) on delete cascade,
  owner_id uuid not null references public.owners(id) on delete cascade,
  location_id uuid not null,
  actor_id uuid not null,
  action text not null check (action in ('acknowledged','resolved','note_added')),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade
);
create index if not exists activity_audit_log_activity on public.activity_audit_log(activity_id, created_at);
alter table public.activity_audit_log enable row level security;
revoke all on public.activity_audit_log from anon, authenticated;

-- Owner RPCs: caller must own the activity. Employee actions require explicit JWT grants.
create or replace function public.review_activity(p_activity_id uuid, p_action text, p_note text default null)
returns void language plpgsql security definer set search_path = public, auth
as $$
declare a public.activity_records%rowtype; actor uuid; role_name text; grants jsonb;
begin
  actor := auth.uid(); role_name := coalesce(auth.jwt()->>'app_role',''); grants := coalesce(auth.jwt()->'permissions','[]'::jsonb);
  if actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_action not in ('acknowledged','resolved','note_added') then raise exception 'Invalid action' using errcode='22023'; end if;
  select * into a from public.activity_records where id=p_activity_id and occurred_at > now()-interval '48 hours' for update;
  if not found then raise exception 'Activity unavailable' using errcode='P0002'; end if;
  if role_name = 'employee' then
    if a.location_id::text <> coalesce(auth.jwt()->>'location_id','') then raise exception 'Forbidden' using errcode='42501'; end if;
    if p_action = 'acknowledged' and not (grants ? 'activities.acknowledge') then raise exception 'Forbidden' using errcode='42501'; end if;
    if p_action = 'resolved' and not (grants ? 'activities.resolve') then raise exception 'Forbidden' using errcode='42501'; end if;
    if p_action = 'note_added' and not (grants ? 'activities.note') then raise exception 'Forbidden' using errcode='42501'; end if;
  elsif role_name = 'super_admin' then raise exception 'Forbidden' using errcode='42501';
  elsif not exists(select 1 from public.owners o where o.id=actor and o.id=a.owner_id) then raise exception 'Forbidden' using errcode='42501';
  end if;
  if p_action = 'acknowledged' then update public.activity_records set resolution_status='acknowledged' where id=a.id and resolution_status='open';
  elsif p_action = 'resolved' then
    if p_note is null or char_length(trim(p_note))=0 then raise exception 'A resolution note is required' using errcode='22023'; end if;
    update public.activity_records set resolution_status='resolved', resolved_at=now() where id=a.id;
  end if;
  if p_action in ('resolved','note_added') then
    if p_note is null or char_length(trim(p_note))=0 then raise exception 'A note is required' using errcode='22023'; end if;
    insert into public.activity_review_notes(activity_id,owner_id,location_id,actor_id,note) values(a.id,a.owner_id,a.location_id,actor,trim(p_note));
  end if;
  insert into public.activity_audit_log(activity_id,owner_id,location_id,actor_id,action,details)
  values(a.id,a.owner_id,a.location_id,actor,p_action,case when p_note is null then '{}'::jsonb else jsonb_build_object('note',left(p_note,2000)) end);
end;
$$;
revoke all on function public.review_activity(uuid,text,text) from public, anon;
grant execute on function public.review_activity(uuid,text,text) to authenticated;
