-- Albanian and English only. Customers with another language get Albanian.
create or replace function private.mail_languages() returns text[] language sql immutable as $$ select array['sq','en'] $$;
alter table public.tenant_accounts drop constraint if exists tenant_accounts_language_check;
update public.tenant_accounts set language = 'sq' where language not in ('sq','en');
alter table public.tenant_accounts alter column language set default 'sq';
alter table public.tenant_accounts add constraint tenant_accounts_language_check check (language in ('sq','en'));

create or replace function public.mail_person(p_user uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', u.id, 'email', u.email, 'name', coalesce(nullif(o.display_name, ''), nullif(u.raw_user_meta_data ->> 'name', ''), split_part(u.email, '@', 1)), 'language', coalesce(t.language, 'sq'),
    'timezone', coalesce((select l.timezone from public.locations l where l.owner_id = u.id order by l.created_at limit 1), 'UTC'))
  from auth.users u left join public.owners o on o.id = u.id left join public.tenant_accounts t on t.owner_id = u.id where u.id = p_user $$;
