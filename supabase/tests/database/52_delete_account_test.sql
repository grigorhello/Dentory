-- MS-164 · Delete account: the three cases (a member whose clinic keeps going, the only admin refused, the only member
-- whose clinic goes), a case that changed under the function, the "Former teammate" names, the ledger's guards outside
-- a purge, and another clinic left alone.
begin;
select plan(47);

insert into auth.users (id, instance_id, aud, role, email) values
  ('00000000-0000-4000-8000-000000016401', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'sarah@dentory.test'),
  ('00000000-0000-4000-8000-000000016402', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'daniel@dentory.test'),
  ('00000000-0000-4000-8000-000000016403', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'michael@dentory.test'),
  ('00000000-0000-4000-8000-000000016404', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'solo@dentory.test'),
  ('00000000-0000-4000-8000-000000016405', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'lone@dentory.test'),
  ('00000000-0000-4000-8000-000000016406', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'helper@dentory.test');
insert into public.clinics (id, name, country, currency, time_zone, billing_emails, stripe_subscription_id) values
  ('00000000-0000-4000-8000-000000016411', 'Smile Dental', 'CA', 'CAD', 'America/Toronto',
   '{daniel@dentory.test,sarah@dentory.test,books@dentory.test}', null),
  ('00000000-0000-4000-8000-000000016412', 'Solo Dental', 'CA', 'CAD', 'America/Toronto', '{}', 'sub_solo'),
  ('00000000-0000-4000-8000-000000016413', 'Lone Dental', 'CA', 'CAD', 'America/Toronto', '{}', null);
insert into public.profiles (user_id, full_name) values
  ('00000000-0000-4000-8000-000000016401', 'Sarah Mitchell'),
  ('00000000-0000-4000-8000-000000016403', 'Michael Reyes');
insert into public.memberships (id, clinic_id, user_id, email, full_name, role, status, invited_at) values
  ('00000000-0000-4000-8000-000000016421', '00000000-0000-4000-8000-000000016411', '00000000-0000-4000-8000-000000016401', 'sarah@dentory.test', 'Sarah Mitchell', 'admin', 'active', now() - interval '90 days'),
  ('00000000-0000-4000-8000-000000016422', '00000000-0000-4000-8000-000000016411', '00000000-0000-4000-8000-000000016402', 'daniel@dentory.test', 'Daniel Kim', 'admin', 'active', now() - interval '85 days'),
  ('00000000-0000-4000-8000-000000016423', '00000000-0000-4000-8000-000000016411', '00000000-0000-4000-8000-000000016403', 'michael@dentory.test', 'Michael Reyes', 'staff', 'active', now() - interval '80 days'),
  -- Michael worked at Lone Dental before and was removed; that row holds his name and address too.
  ('00000000-0000-4000-8000-000000016424', '00000000-0000-4000-8000-000000016413', '00000000-0000-4000-8000-000000016403', 'michael@dentory.test', 'Michael Reyes', 'staff', 'revoked', now() - interval '200 days'),
  ('00000000-0000-4000-8000-000000016425', '00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016404', 'solo@dentory.test', 'Solo Admin', 'admin', 'active', now() - interval '30 days'),
  ('00000000-0000-4000-8000-000000016426', '00000000-0000-4000-8000-000000016413', '00000000-0000-4000-8000-000000016405', 'lone@dentory.test', 'Lone Admin', 'admin', 'active', now() - interval '60 days'),
  ('00000000-0000-4000-8000-000000016427', '00000000-0000-4000-8000-000000016413', '00000000-0000-4000-8000-000000016406', 'helper@dentory.test', 'Helper Staff', 'staff', 'active', now() - interval '50 days');
-- Solo Dental's pending invitation does not count as a member.
insert into public.memberships (id, clinic_id, email, full_name, role, status, invited_at, invite_token_hash, invite_expires_at) values
  ('00000000-0000-4000-8000-000000016428', '00000000-0000-4000-8000-000000016412', 'new@dentory.test', '', 'staff', 'invited', now() - interval '1 day', 'hash', now() + interval '6 days');
insert into public.push_tokens (user_id, token) values
  ('00000000-0000-4000-8000-000000016403', 'michael-token'),
  ('00000000-0000-4000-8000-000000016402', 'daniel-token');
insert into public.alert_reads (clinic_id, user_id) values
  ('00000000-0000-4000-8000-000000016411', '00000000-0000-4000-8000-000000016403');

-- Stock and history in both clinics: Michael's at Smile Dental, the solo admin's at Solo Dental.
insert into public.products (id, clinic_id, name, unit, minimum, target) values
  ('00000000-0000-4000-8000-000000016431', '00000000-0000-4000-8000-000000016411', 'Septocaine', 'cartridge', 10, 50),
  ('00000000-0000-4000-8000-000000016432', '00000000-0000-4000-8000-000000016412', 'Gloves', 'box', 2, 10),
  ('00000000-0000-4000-8000-000000016433', '00000000-0000-4000-8000-000000016412', 'Old gloves', 'box', 0, 0);
update public.products set archived_at = now() where id = '00000000-0000-4000-8000-000000016433';
insert into public.batches (id, clinic_id, product_id, expiry_month, qty) values
  ('00000000-0000-4000-8000-000000016441', '00000000-0000-4000-8000-000000016411', '00000000-0000-4000-8000-000000016431', null, 40),
  ('00000000-0000-4000-8000-000000016442', '00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016432', null, 1);
insert into public.stock_actions (id, clinic_id, idempotency_key, kind, by_user) values
  ('00000000-0000-4000-8000-000000016451', '00000000-0000-4000-8000-000000016411', gen_random_uuid(), 'adjust', '00000000-0000-4000-8000-000000016403'),
  ('00000000-0000-4000-8000-000000016452', '00000000-0000-4000-8000-000000016412', gen_random_uuid(), 'adjust', '00000000-0000-4000-8000-000000016404');
insert into public.transactions
  (clinic_id, product_id, batch_id, type, delta, qty_before, qty_after, by_user, ref_type, reason, action_id) values
  ('00000000-0000-4000-8000-000000016411', '00000000-0000-4000-8000-000000016431', '00000000-0000-4000-8000-000000016441',
   'adjustment', -2, 42, 40, '00000000-0000-4000-8000-000000016403', 'manual', 'Damaged', '00000000-0000-4000-8000-000000016451'),
  ('00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016432', '00000000-0000-4000-8000-000000016442',
   'adjustment', -1, 2, 1, '00000000-0000-4000-8000-000000016404', 'manual', 'Damaged', '00000000-0000-4000-8000-000000016452');
insert into public.procedure_events (id, clinic_id, name, started_by) values
  ('00000000-0000-4000-8000-000000016461', '00000000-0000-4000-8000-000000016411', 'Filling', '00000000-0000-4000-8000-000000016403'),
  ('00000000-0000-4000-8000-000000016462', '00000000-0000-4000-8000-000000016412', 'Cleaning', '00000000-0000-4000-8000-000000016404');
insert into public.to_buy_items (clinic_id, product_id, qty, status) values
  ('00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016432', 9, 'to_buy');
insert into public.invoices (id, clinic_id, source, status, created_by) values
  ('00000000-0000-4000-8000-000000016471', '00000000-0000-4000-8000-000000016412', 'manual', 'ready', '00000000-0000-4000-8000-000000016404'),
  ('00000000-0000-4000-8000-000000016472', '00000000-0000-4000-8000-000000016412', 'manual', 'discarded', '00000000-0000-4000-8000-000000016404');
insert into storage.objects (bucket_id, name) values
  ('invoices', '00000000-0000-4000-8000-000000016412/00000000-0000-4000-8000-000000016471/page-1.jpg'),
  ('logos', '00000000-0000-4000-8000-000000016412/logo.png'),
  ('logos', '00000000-0000-4000-8000-000000016411/logo.png');

create function pg_temp.act_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
end;
$$;

-- Who may call what.
select ok(not has_function_privilege('anon', 'public.account_deletion_preview()', 'execute'), 'anon cannot preview a deletion');
select ok(has_function_privilege('authenticated', 'public.account_deletion_preview()', 'execute'), 'a member previews their own deletion');
select ok(not has_function_privilege('authenticated', 'public.account_delete(uuid, text)', 'execute'), 'the app cannot delete an account itself');
select ok(not has_function_privilege('authenticated', 'public.account_deletion_plan(uuid)', 'execute'), 'nor read another account''s plan');
select ok(has_function_privilege('service_role', 'public.account_delete(uuid, text)', 'execute'), 'the Edge Function deletes');
select ok(not has_table_privilege('service_role', 'engine.clinic_purges', 'insert'), 'no API role can start a purge');

-- The preview, as each person sees it.
select pg_temp.act_as('00000000-0000-4000-8000-000000016403');
select is(public.account_deletion_preview(), '{"scope": "member", "clinic_name": "Smile Dental"}'::jsonb,
  'Staff: the clinic keeps going');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-000000016401');
select is(public.account_deletion_preview() ->> 'scope', 'member', 'an admin while another admin remains: the clinic keeps going');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-000000016405');
select is(public.account_deletion_preview(), '{"scope": "only_admin", "clinic_name": "Lone Dental"}'::jsonb,
  'the only admin while a teammate remains: refused');
reset role;
select pg_temp.act_as('00000000-0000-4000-8000-000000016404');
select is(
  public.account_deletion_preview(),
  '{"scope": "clinic", "clinic_name": "Solo Dental", "products": 1, "history": 1, "invoices": 1, "invitations": 1,
    "has_subscription": true}'::jsonb,
  'the only member: the clinic goes, with what it holds; a pending invitation is no member'
);
reset role;
select set_config('request.jwt.claims', '', true);
select throws_ok($$select public.account_deletion_preview()$$, '42501', 'Sign in first', 'nobody signed in: refused');

select is(
  public.account_deletion_plan('00000000-0000-4000-8000-000000016404') -> 'files',
  '[{"bucket": "invoices", "name": "00000000-0000-4000-8000-000000016412/00000000-0000-4000-8000-000000016471/page-1.jpg"},
    {"bucket": "logos", "name": "00000000-0000-4000-8000-000000016412/logo.png"}]'::jsonb,
  'the function''s plan names the clinic''s files, and only its own'
);
select is(public.account_deletion_plan('00000000-0000-4000-8000-000000016404') ->> 'stripe_subscription_id', 'sub_solo',
  'and the subscription to cancel');

-- Case 2: refused, here too, and nothing changes.
select throws_ok(
  $$select public.account_delete('00000000-0000-4000-8000-000000016405', 'only_admin')$$,
  '22023', 'You''re the only admin of Lone Dental. Make another teammate an admin in Team first, then delete your account.',
  'the only admin is refused'
);
select is((select status::text from public.memberships where id = '00000000-0000-4000-8000-000000016426'), 'active',
  'and stays the clinic''s admin');

-- A case that changed after the function acted on it is refused with nothing changed.
select throws_ok(
  $$select public.account_delete('00000000-0000-4000-8000-000000016403', 'clinic')$$,
  '22023', 'Your clinic changed while you were deleting your account. Check what goes, then try again.',
  'a case other than the one the function acted on is refused'
);
select is((select count(*)::integer from public.clinics where id = '00000000-0000-4000-8000-000000016411'), 1,
  'and the clinic is still there');

-- The ledger's guards hold outside a purge, for the owner too.
select throws_ok(
  $$delete from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016412'$$,
  '23001', 'transactions is append-only: write a reversal instead of changing history', 'the ledger still refuses a delete'
);
select throws_ok(
  $$update public.transactions set note = 'x' where clinic_id = '00000000-0000-4000-8000-000000016412'$$,
  '23001', 'transactions is append-only: write a reversal instead of changing history', 'and an update'
);
select throws_ok($$truncate public.transactions$$, '23001', null, 'and a truncate');
select throws_ok(
  $$delete from public.products where id = '00000000-0000-4000-8000-000000016432'$$,
  '23001', 'products are archived, never deleted: set archived_at instead', 'products are still archived, never deleted'
);
select throws_ok(
  $$delete from public.clinics where id = '00000000-0000-4000-8000-000000016412'$$,
  '23001', null, 'a clinic cannot be deleted outside the purge'
);
-- A purge of one clinic lets no other clinic's rows go.
insert into engine.clinic_purges (clinic_id) values ('00000000-0000-4000-8000-000000016412');
select throws_ok(
  $$delete from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016411'$$,
  '23001', 'transactions is append-only: write a reversal instead of changing history',
  'a purge of one clinic does not open another''s ledger'
);
delete from engine.clinic_purges;
select pg_temp.act_as('00000000-0000-4000-8000-000000016404');
select throws_ok(
  $$delete from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016412'$$,
  '42501', null, 'the app cannot delete ledger rows'
);
reset role;

-- Case 1: Michael (Staff). His login's data goes; Smile Dental, its stock and its history stay.
select is(
  public.account_delete('00000000-0000-4000-8000-000000016403', 'member'),
  '{"scope": "member", "clinic_id": "00000000-0000-4000-8000-000000016411"}'::jsonb,
  'Staff delete their account'
);
select results_eq(
  $$select status::text, full_name, email from public.memberships
    where user_id = '00000000-0000-4000-8000-000000016403' order by id$$,
  $$values ('revoked', 'Former teammate', 'deleted-00000000-0000-4000-8000-000000016423@deleted.invalid'),
           ('revoked', 'Former teammate', 'deleted-00000000-0000-4000-8000-000000016424@deleted.invalid')$$,
  'every membership they held loses its name and address, the one at a clinic they left too'
);
select is((select count(*)::integer from public.profiles where user_id = '00000000-0000-4000-8000-000000016403'), 0,
  'their profile goes');
select is((select count(*)::integer from public.push_tokens where user_id = '00000000-0000-4000-8000-000000016403'), 0,
  'their device stops getting pushes');
select is((select count(*)::integer from public.alert_reads where user_id = '00000000-0000-4000-8000-000000016403'), 0,
  'their seen marker goes');
select is((select count(*)::integer from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016411'), 1,
  'the ledger keeps their row');
select is((select count(*)::integer from public.push_tokens where user_id = '00000000-0000-4000-8000-000000016402'), 1,
  'a teammate''s device is untouched');

-- Everyone else now reads "Former teammate" where Michael's name was.
select pg_temp.act_as('00000000-0000-4000-8000-000000016401');
select is((select by_name from public.activity_history('00000000-0000-4000-8000-000000016411')), 'Former teammate',
  'History names him "Former teammate"');
select is((select started_by_name from public.procedure_history('00000000-0000-4000-8000-000000016411')), 'Former teammate',
  'and so do the procedures');
select is(public.procedure_event_detail('00000000-0000-4000-8000-000000016461') ->> 'started_by_name', 'Former teammate',
  'and the procedure''s record');
select ok(not exists (select 1 from public.team_members('00000000-0000-4000-8000-000000016411') where user_id = '00000000-0000-4000-8000-000000016403'),
  'Team no longer lists him');
reset role;
select is((select "user" from public.export_transactions('00000000-0000-4000-8000-000000016411')), 'Former teammate',
  'and the CSV export names him "Former teammate"');

-- Case 1, an admin while another remains: Sarah. Her address leaves the receipt copies; the first billing email stays.
select is(public.account_delete('00000000-0000-4000-8000-000000016401', 'member') ->> 'scope', 'member',
  'an admin deletes their account while another admin remains');
select is((select billing_emails from public.clinics where id = '00000000-0000-4000-8000-000000016411'),
  '{daniel@dentory.test,books@dentory.test}'::text[], 'her address no longer gets the clinic''s receipt copies');
select is((select count(*)::integer from public.memberships
  where clinic_id = '00000000-0000-4000-8000-000000016411' and status = 'active' and role = 'admin'), 1,
  'the clinic keeps its other admin');
-- The last admin left at Smile Dental (Daniel, no other member) now deletes the clinic, which is no longer case 1.
select throws_ok(
  $$select public.account_delete('00000000-0000-4000-8000-000000016402', 'member')$$,
  '22023', 'Your clinic changed while you were deleting your account. Check what goes, then try again.',
  'once alone, the last admin''s case is the clinic''s'
);

-- Case 3: the solo admin. The clinic goes with everything in it; Smile Dental and Lone Dental are untouched.
select is(public.account_delete('00000000-0000-4000-8000-000000016404', 'clinic') ->> 'scope', 'clinic',
  'the only member deletes their account and the clinic');
select is((select count(*)::integer from public.clinics where id = '00000000-0000-4000-8000-000000016412'), 0,
  'the clinic is gone');
select is(
  (select count(*)::integer from public.products where clinic_id = '00000000-0000-4000-8000-000000016412')
  + (select count(*)::integer from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016412')
  + (select count(*)::integer from public.stock_actions where clinic_id = '00000000-0000-4000-8000-000000016412')
  + (select count(*)::integer from public.invoices where clinic_id = '00000000-0000-4000-8000-000000016412')
  + (select count(*)::integer from public.procedure_events where clinic_id = '00000000-0000-4000-8000-000000016412')
  + (select count(*)::integer from public.to_buy_items where clinic_id = '00000000-0000-4000-8000-000000016412')
  + (select count(*)::integer from public.memberships where clinic_id = '00000000-0000-4000-8000-000000016412'),
  0, 'with its products, history, invoices, procedures, To buy and invitations'
);
select is((select count(*)::integer from engine.clinic_purges), 0, 'the purge leaves no mark');
select is(
  (select count(*)::integer from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016411')
  + (select count(*)::integer from public.products where clinic_id = '00000000-0000-4000-8000-000000016411'),
  2, 'another clinic keeps its ledger and products'
);
select throws_ok(
  $$delete from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016411'$$,
  '23001', 'transactions is append-only: write a reversal instead of changing history',
  'and the ledger''s guard is back in force in the same transaction'
);
select is((select status::text from public.memberships where id = '00000000-0000-4000-8000-000000016427'), 'active',
  'Lone Dental''s members are untouched');

select * from finish();
rollback;
