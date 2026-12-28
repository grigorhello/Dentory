-- MS-164 · Delete account in the app (Apple's App Review Guideline 5.1.1(v); product decisions in the decisions log,
-- 2026-12-28). Account's Delete account asks account_deletion_preview which of three cases applies, then the
-- delete_account Edge Function checks the password; when the clinic goes, account_delete_begin closes it to new members
-- (its pending invitations are revoked and no invitation is made or accepted for it), and only then does the function
-- cancel its Stripe subscription and delete its files through the Storage API, so the files go only with a clinic that
-- will go. account_delete below then deletes the data in one transaction, and the login goes last with GoTrue's soft
-- delete, which keeps the auth.users row (every by_user, started_by, … and the append-only ledger stay valid) but clears
-- its email, phone, password, metadata, identities and sessions.
--
--   member      Their clinic keeps going (Staff, or an admin while another active admin remains), or they have none.
--               The clinic, its stock and its history stay; what they recorded reads "Former teammate".
--   only_admin  The only active admin while other active members remain: refused, here and in the app, until another
--               teammate is an admin (memberships_keep_an_admin's rule, under the same per-clinic lock).
--   clinic      The clinic's only active member (pending invitations do not count): the clinic goes with all its rows.
--
-- A person keeps their place in the history as a revoked membership named "Former teammate" whose address is a
-- placeholder, so every screen, the CSV export and the weekly digest, which name people through the membership, say
-- "Former teammate" without a change, and the same address can be invited again as a new person.

-- Clinic purges --------------------------------------------------------------------------------------------------
-- The clinics account_delete is deleting in the current transaction. Only that function writes here (no API role has
-- any right on the table), so the ledger's, the catalog's and the last admin's guards let a clinic's rows go only
-- inside it, and only that clinic's.
create table engine.clinic_purges (
  clinic_id uuid not null,
  txid bigint not null default txid_current(),
  primary key (clinic_id, txid)
);
revoke all on engine.clinic_purges from public, anon, authenticated, service_role;

create function engine.purging(p_clinic_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from engine.clinic_purges p where p.clinic_id = p_clinic_id and p.txid = txid_current()
  );
$$;
revoke execute on function engine.purging(uuid) from public;

-- Clinic deletions ---------------------------------------------------------------------------------------------------
-- A clinic whose only member started deleting their account and the clinic with it (account_delete_begin). For an hour
-- from the last start, far longer than one run of the delete_account Edge Function, the clinic takes no new member: no
-- invitation is made for it and none is accepted. Then the mark lapses, so a deletion given up part way leaves a clinic
-- that can invite again. It goes with the clinic.
create table engine.clinic_deletions (
  clinic_id uuid primary key references public.clinics (id) on delete cascade,
  user_id uuid not null,
  started_at timestamptz not null default now()
);
revoke all on engine.clinic_deletions from public, anon, authenticated, service_role;

create function engine.clinic_deleting(p_clinic_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from engine.clinic_deletions d
    where d.clinic_id = p_clinic_id and d.started_at > now() - interval '1 hour'
  );
$$;
revoke execute on function engine.clinic_deleting(uuid) from public;

-- MS-104's guards, unchanged but for the purge: TRUNCATE, an update and any other delete are still refused.
create or replace function public.transactions_append_only()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' and engine.purging(old.clinic_id) then
    return old;
  end if;
  raise exception 'transactions is append-only: write a reversal instead of changing history'
    using errcode = 'restrict_violation';
end;
$$;

create or replace function public.products_archive_only()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' and engine.purging(old.clinic_id) then
    return old;
  end if;
  raise exception 'products are archived, never deleted: set archived_at instead'
    using errcode = 'restrict_violation';
end;
$$;

-- MS-105's rule, unchanged but for the purge, where the clinic goes with its last admin.
create or replace function public.memberships_keep_an_admin()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' and engine.purging(old.clinic_id) then
    return old;
  end if;
  -- Serialise admin changes per clinic, so two admins stepping down at once cannot both pass the check.
  perform pg_advisory_xact_lock(hashtext('memberships_keep_an_admin'), hashtext(old.clinic_id::text));
  if old.role = 'admin' and old.status = 'active'
     and (tg_op = 'DELETE' or new.role <> 'admin' or new.status <> 'active')
     and not exists (
       select 1 from public.memberships m
       where m.clinic_id = old.clinic_id and m.role = 'admin' and m.status = 'active' and m.id <> old.id
     )
  then
    raise exception 'a clinic needs at least one active admin'
      using errcode = 'restrict_violation';
  end if;
  return coalesce(new, old);
end;
$$;

-- The plan ----------------------------------------------------------------------------------------------------------

-- What deleting p_user_id's account does, as the data stands now: the case, the clinic, and for a clinic that goes,
-- what goes with it (what the clinic sees: products not archived, history rows, invoices not discarded, invitations
-- still open), its Stripe subscription and the files it keeps in Storage.
create function engine.account_deletion_plan(p_user_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_member public.memberships;
  v_clinic public.clinics;
  v_others integer;
  v_other_admins integer;
begin
  select * into v_member from public.memberships m
  where m.user_id = p_user_id and m.status = 'active'
  order by m.created_at, m.id
  limit 1;
  if v_member.id is null then
    return jsonb_build_object('scope', 'member', 'clinic_id', null, 'clinic_name', null);
  end if;
  select * into v_clinic from public.clinics c where c.id = v_member.clinic_id;
  select count(*) filter (where m.user_id <> p_user_id),
         count(*) filter (where m.user_id <> p_user_id and m.role = 'admin')
  into v_others, v_other_admins
  from public.memberships m
  where m.clinic_id = v_clinic.id and m.status = 'active';

  if v_others = 0 then
    return jsonb_build_object(
      'scope', 'clinic',
      'clinic_id', v_clinic.id,
      'clinic_name', v_clinic.name,
      'products', (select count(*) from public.products p where p.clinic_id = v_clinic.id and p.archived_at is null),
      'history', (select count(*) from public.transactions t where t.clinic_id = v_clinic.id),
      'invoices', (select count(*) from public.invoices i where i.clinic_id = v_clinic.id and i.status <> 'discarded'),
      'invitations', (
        select count(*) from public.memberships m where m.clinic_id = v_clinic.id and m.status = 'invited'
      ),
      'stripe_subscription_id', v_clinic.stripe_subscription_id,
      'files', coalesce((
        select jsonb_agg(jsonb_build_object('bucket', o.bucket_id, 'name', o.name) order by o.bucket_id, o.name)
        from storage.objects o
        where o.bucket_id in ('invoices', 'logos', 'exports') and o.name like v_clinic.id::text || '/%'
      ), '[]'::jsonb)
    );
  end if;
  if v_member.role = 'admin' and v_other_admins = 0 then
    return jsonb_build_object('scope', 'only_admin', 'clinic_id', v_clinic.id, 'clinic_name', v_clinic.name);
  end if;
  return jsonb_build_object('scope', 'member', 'clinic_id', v_clinic.id, 'clinic_name', v_clinic.name);
end;
$$;
revoke execute on function engine.account_deletion_plan(uuid) from public;

-- What Account's Delete account shows before it asks for the password: the signed-in member's case, the clinic's
-- name and, when the clinic goes, how much goes with it and whether a paid plan is cancelled. Read-only mode does not
-- matter here.
create function public.account_deletion_preview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_plan jsonb;
begin
  if auth.uid() is null then
    raise exception 'Sign in first' using errcode = '42501';
  end if;
  v_plan := engine.account_deletion_plan(auth.uid());
  return (v_plan - 'files' - 'stripe_subscription_id' - 'clinic_id')
    || case when v_plan ->> 'scope' = 'clinic'
         then jsonb_build_object('has_subscription', v_plan ->> 'stripe_subscription_id' is not null)
         else '{}'::jsonb
       end;
end;
$$;
revoke execute on function public.account_deletion_preview() from public, anon;
grant execute on function public.account_deletion_preview() to authenticated, service_role;

-- The same plan for the delete_account Edge Function, with the subscription to cancel and the files to delete before
-- account_delete runs.
create function public.account_deletion_plan(p_user_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select engine.account_deletion_plan(p_user_id);
$$;
revoke execute on function public.account_deletion_plan(uuid) from public, anon, authenticated;
grant execute on function public.account_deletion_plan(uuid) to service_role;

-- The deletion ------------------------------------------------------------------------------------------------------

-- For the clinic's only member, before anything outside the database is deleted: under the clinic's admin lock, which
-- invitation_accept takes too, the case is decided again; a clinic that no longer goes with the account is refused
-- with nothing changed. Otherwise the clinic is marked as being deleted and its pending invitations are revoked, so
-- nobody joins it between now and account_delete, and the plan comes back with the subscription to cancel and the
-- files to delete. Running it again, after a deletion that stopped part way, marks the clinic anew.
create function public.account_delete_begin(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_plan jsonb;
begin
  select m.clinic_id into v_clinic_id from public.memberships m
  where m.user_id = p_user_id and m.status = 'active'
  order by m.created_at, m.id
  limit 1;
  if v_clinic_id is not null then
    perform pg_advisory_xact_lock(hashtext('memberships_keep_an_admin'), hashtext(v_clinic_id::text));
  end if;
  v_plan := engine.account_deletion_plan(p_user_id);
  if v_plan ->> 'scope' is distinct from 'clinic' or (v_plan ->> 'clinic_id')::uuid is distinct from v_clinic_id then
    raise exception 'Your clinic changed while you were deleting your account. Check what goes, then try again.'
      using errcode = '22023', hint = 'changed';
  end if;

  insert into engine.clinic_deletions (clinic_id, user_id) values (v_clinic_id, p_user_id)
  on conflict (clinic_id) do update set user_id = excluded.user_id, started_at = now();
  update public.memberships
  set status = 'revoked', invite_token_hash = null, invite_expires_at = null
  where clinic_id = v_clinic_id and status = 'invited';
  return v_plan;
end;
$$;
revoke execute on function public.account_delete_begin(uuid) from public, anon, authenticated;
grant execute on function public.account_delete_begin(uuid) to service_role;

-- Deletes p_user_id's data in one transaction, once the Edge Function has checked their password: the case is decided
-- again under the clinic's admin lock (memberships_keep_an_admin's), so two admins deleting at once cannot leave the
-- clinic without one, and a case other than p_scope, the one the function acted on, is refused with nothing changed.
-- A clinic goes only after account_delete_begin marked it for this person. The login itself is the Edge Function's to
-- delete, after this.
create function public.account_delete(p_user_id uuid, p_scope text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_plan jsonb;
  v_email text;
begin
  select m.clinic_id into v_clinic_id from public.memberships m
  where m.user_id = p_user_id and m.status = 'active'
  order by m.created_at, m.id
  limit 1;
  if v_clinic_id is not null then
    perform pg_advisory_xact_lock(hashtext('memberships_keep_an_admin'), hashtext(v_clinic_id::text));
  end if;
  -- Read again now that the lock is held: a teammate who joined, left or changed role meanwhile counts.
  v_plan := engine.account_deletion_plan(p_user_id);

  if v_plan ->> 'scope' = 'only_admin' then
    raise exception using
      message = format(
        'You''re the only admin of %s. Make another teammate an admin in Team first, then delete your account.',
        v_plan ->> 'clinic_name'
      ),
      errcode = '22023',
      hint = 'only_admin';
  end if;
  if p_scope is distinct from v_plan ->> 'scope' or (v_plan ->> 'clinic_id')::uuid is distinct from v_clinic_id then
    raise exception 'Your clinic changed while you were deleting your account. Check what goes, then try again.'
      using errcode = '22023', hint = 'changed';
  end if;

  if v_plan ->> 'scope' = 'clinic' and not exists (
    select 1 from engine.clinic_deletions d where d.clinic_id = v_clinic_id and d.user_id = p_user_id
  ) then
    raise exception 'account_delete_begin must run before a clinic is deleted' using errcode = '55000';
  end if;

  if v_plan ->> 'scope' = 'clinic' then
    -- The clinic and everything in it, in the order its references allow (every foreign key into a clinic's rows that
    -- does not cascade: transactions → batches, open items, products and the clinic, restrict; stock_actions → the
    -- clinic, restrict; invoices.confirm_action_id → stock_actions and invoice_lines.read_product_id → products, no
    -- action): the ledger first; To buy before its products (a removed line marks its product, MS-128); the invoices,
    -- with their lines and alerts, before the engine's actions they were confirmed by; the products, with their
    -- batches, open items, procedure lines, aliases and alerts, before their categories would set them null; then the
    -- clinic, whose delete cascades to every other row of it.
    insert into engine.clinic_purges (clinic_id) values (v_clinic_id);
    delete from public.transactions where clinic_id = v_clinic_id;
    delete from public.to_buy_items where clinic_id = v_clinic_id;
    delete from public.invoices where clinic_id = v_clinic_id;
    delete from public.stock_actions where clinic_id = v_clinic_id;
    delete from public.products where clinic_id = v_clinic_id;
    delete from public.clinics where id = v_clinic_id;
    delete from engine.clinic_purges where clinic_id = v_clinic_id and txid = txid_current();
  end if;

  select u.email::text into v_email from auth.users u where u.id = p_user_id;
  -- Their address no longer gets the receipt copies of a clinic they belonged to; the first billing email, the one the
  -- Stripe customer was created with, stays the clinic's until an admin changes it at Stripe (MS-141).
  update public.clinics c
  set billing_emails = c.billing_emails[1:1] || coalesce(array(
    select e from unnest(c.billing_emails[2:]) with ordinality as x (e, n)
    where lower(e) <> lower(v_email)
    order by n
  ), '{}')
  where v_email is not null
    and lower(v_email) = any (select lower(e) from unnest(c.billing_emails[2:]) e)
    and c.id in (select m.clinic_id from public.memberships m where m.user_id = p_user_id);

  -- Every membership they held, here and in clinics they left before: no name, no address, no access.
  update public.memberships
  set status = 'revoked',
      full_name = 'Former teammate',
      email = 'deleted-' || id::text || '@deleted.invalid',
      invite_token_hash = null,
      invite_expires_at = null
  where user_id = p_user_id;
  delete from public.profiles where user_id = p_user_id;
  delete from public.push_tokens where user_id = p_user_id;
  delete from public.alert_reads where user_id = p_user_id;

  return jsonb_build_object('scope', v_plan ->> 'scope', 'clinic_id', v_clinic_id);
end;
$$;
revoke execute on function public.account_delete(uuid, text) from public, anon, authenticated;
grant execute on function public.account_delete(uuid, text) to service_role;

-- MS-143's export start, unchanged but for an export a deleted account started in the last 10 minutes: it is named
-- "Former teammate" going to "their email", never the address GoTrue's soft delete left in auth.users.
create or replace function public.export_job_start(p_clinic_id uuid, p_user_id uuid)
returns table (job_id uuid, email text, clinic_name text, day text, local_time text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member_email text;
  v_recent_by uuid;
  v_recent_name text;
  v_recent_email text;
  v_job uuid;
begin
  select m.email into v_member_email
  from public.memberships m
  where m.clinic_id = p_clinic_id and m.user_id = p_user_id and m.role = 'admin' and m.status = 'active';
  if v_member_email is null then
    perform engine.fail('42501', 'Only an admin can export the clinic''s data');
  end if;
  -- One start at a time per clinic: a second call waits here, then sees the first one's job.
  perform pg_advisory_xact_lock(hashtext('export_job_start'), hashtext(p_clinic_id::text));
  select j.requested_by into v_recent_by
  from public.export_jobs j
  where j.clinic_id = p_clinic_id and j.status <> 'failed' and j.created_at > now() - interval '10 minutes'
  order by j.created_at desc
  limit 1;
  if found then
    if v_recent_by = p_user_id then
      perform engine.fail('22023', 'An export started less than 10 minutes ago. It is on its way to your email.');
    end if;
    -- Another admin's export went to their address: say whose, and where.
    select case when u.deleted_at is null then coalesce(u.email::text, m.email) end,
           coalesce(nullif(pr.full_name, ''), nullif(m.full_name, ''))
    into v_recent_email, v_recent_name
    from public.memberships m
    left join auth.users u on u.id = m.user_id
    left join public.profiles pr on pr.user_id = m.user_id
    where m.clinic_id = p_clinic_id and m.user_id = v_recent_by;
    perform engine.fail('22023', format(
      '%s started an export less than 10 minutes ago. It goes to %s.',
      coalesce(v_recent_name, 'Another admin'), coalesce(v_recent_email, 'their email')
    ));
  end if;
  insert into public.export_jobs (clinic_id, requested_by, status)
  values (p_clinic_id, p_user_id, 'running')
  returning id into v_job;
  return query
  select v_job, coalesce((select u.email::text from auth.users u where u.id = p_user_id), v_member_email), c.name,
         to_char(now() at time zone c.time_zone, 'YYYY-MM-DD'),
         to_char(now() at time zone c.time_zone, 'YYYY-MM-DD"T"HH24:MI:SS')
  from public.clinics c
  where c.id = p_clinic_id;
end;
$$;

-- Invitations to a clinic being deleted ----------------------------------------------------------------------------

-- MS-112's acceptance, unchanged but for a clinic being deleted (account_delete_begin): the clinic's admin lock comes
-- first, before the invitation's row, so an acceptance and the start of a deletion take turns, and the second one sees
-- the first. An invitation to a clinic being deleted reads as expired, as a revoked one does.
create or replace function public.invitation_accept(p_token text, p_user_id uuid, p_full_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.memberships%rowtype;
  v_name text := btrim(coalesce(p_full_name, ''));
  v_clinic uuid;
begin
  if length(v_name) > 120 then
    raise exception 'The name is too long' using errcode = '22023';
  end if;
  select m.clinic_id into v_clinic
  from public.memberships m
  where m.status = 'invited'
    and m.invite_token_hash is not null
    and p_token is not null
    and length(p_token) between 20 and 200
    and m.invite_token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
  if v_clinic is not null then
    perform pg_advisory_xact_lock(hashtext('memberships_keep_an_admin'), hashtext(v_clinic::text));
    if engine.clinic_deleting(v_clinic) then
      raise exception 'This invitation has expired. Ask your admin to resend.' using errcode = '22023';
    end if;
  end if;
  -- Then lock the row, so two accepts of one token cannot both pass the check.
  select m.* into v_row
  from public.memberships m
  where m.status = 'invited'
    and m.invite_token_hash is not null
    and p_token is not null
    and length(p_token) between 20 and 200
    and m.invite_token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
  for update;
  v_clinic := public.invitation_check(p_token, p_user_id);

  update public.memberships
  set user_id = p_user_id,
      status = 'active',
      full_name = case when v_name <> '' then v_name else full_name end,
      invite_token_hash = null,
      invite_expires_at = null
  where id = v_row.id;

  insert into public.profiles (user_id, full_name)
  values (p_user_id, case when v_name <> '' then v_name else v_row.full_name end)
  on conflict (user_id) do update set full_name = excluded.full_name where excluded.full_name <> '';

  return v_clinic;
end;
$$;

-- MS-112's invitation (as MS-151's security review left it), unchanged but for a clinic being deleted, which invites
-- nobody until the deletion's mark lapses.
create or replace function public.invitation_create(
  p_clinic_id uuid,
  p_email text,
  p_role text,
  p_full_name text,
  p_invited_by uuid
)
returns table (
  membership_id uuid,
  token text,
  clinic_name text,
  invited_by_name text,
  member_role text,
  expires_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_name text := btrim(coalesce(p_full_name, ''));
  v_role_text text := coalesce(nullif(btrim(p_role), ''), 'staff');
  v_role public.membership_role;
  v_token text;
  v_id uuid;
  v_expires timestamptz := now() + interval '7 days';
begin
  if p_invited_by is null or not exists (
    select 1 from public.memberships m
    where m.clinic_id = p_clinic_id and m.user_id = p_invited_by and m.role = 'admin' and m.status = 'active'
  ) then
    raise exception 'Only an admin can invite' using errcode = '42501';
  end if;
  if not coalesce(public.clinic_can_write(p_clinic_id), false) then
    raise exception 'The clinic is read-only until a payment method is added' using errcode = '42501';
  end if;
  if engine.clinic_deleting(p_clinic_id) then
    raise exception 'Your clinic is being deleted with your account, so nobody can be invited.' using errcode = '22023';
  end if;
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'Enter a valid email' using errcode = '22023';
  end if;
  if v_role_text not in ('staff', 'admin') then
    raise exception 'Role must be Staff or Admin' using errcode = '22023';
  end if;
  v_role := v_role_text::public.membership_role;
  if length(v_name) > 120 then
    raise exception 'The name is too long' using errcode = '22023';
  end if;
  if exists (
    select 1 from public.memberships m
    where m.clinic_id = p_clinic_id and lower(m.email) = v_email and m.status = 'active'
  ) then
    raise exception '% is already on the team', v_email using errcode = '23505';
  end if;

  -- One invitation at a time per clinic, so two at once cannot both pass the limits.
  perform pg_advisory_xact_lock(hashtext('invitation_create'), hashtext(p_clinic_id::text));
  delete from public.invitation_sends s where s.clinic_id = p_clinic_id and s.sent_at <= now() - interval '1 hour';
  if (select count(*) from public.invitation_sends s where s.clinic_id = p_clinic_id) >= 30 then
    raise exception 'Your clinic sent 30 invitations in the last hour. Try again in an hour.' using errcode = '22023';
  end if;
  if (select count(*) from public.invitation_sends s where s.clinic_id = p_clinic_id and s.email = v_email) >= 3 then
    raise exception 'This address got 3 invitations in the last hour. Try again in an hour.'
      using errcode = '22023';
  end if;

  -- 32 random bytes as URL-safe base64: the secret that only the email carries.
  v_token := translate(rtrim(encode(extensions.gen_random_bytes(32), 'base64'), '='), '+/', '-_');

  insert into public.memberships (
    clinic_id, email, full_name, role, status, invited_by, invited_at, invite_token_hash, invite_expires_at
  )
  values (
    p_clinic_id, v_email, v_name, v_role, 'invited', p_invited_by, now(),
    encode(extensions.digest(v_token, 'sha256'), 'hex'), v_expires
  )
  on conflict (clinic_id, lower(email)) do update
    set role = excluded.role,
        status = 'invited',
        full_name = case when excluded.full_name <> '' then excluded.full_name else public.memberships.full_name end,
        invited_by = excluded.invited_by,
        invited_at = excluded.invited_at,
        invite_token_hash = excluded.invite_token_hash,
        invite_expires_at = excluded.invite_expires_at
    where public.memberships.status <> 'active'
  returning id into v_id;
  if v_id is null then
    raise exception '% is already on the team', v_email using errcode = '23505';
  end if;
  insert into public.invitation_sends (clinic_id, email) values (p_clinic_id, v_email);

  return query
    select v_id, v_token, c.name, public.member_display_name(p_clinic_id, p_invited_by), v_role::text, v_expires
    from public.clinics c
    where c.id = p_clinic_id;
end;
$$;
