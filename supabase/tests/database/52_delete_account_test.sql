-- MS-164 · Delete account: the three cases (a member whose clinic keeps going, the only admin refused, the only member
-- whose clinic goes), a case that changed under the function, the "Former teammate" names, the ledger's guards outside
-- a purge, the start of a clinic's deletion that closes it to new members before any file goes, the purge of a clinic
-- with a row in every table (an invoice confirmed through the engine among them), and every other clinic left alone.
begin;
select plan(69);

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

-- Case 3 goes through account_delete_begin first, and only for the clinic's only member.
select throws_ok(
  $$select public.account_delete('00000000-0000-4000-8000-000000016404', 'clinic')$$,
  '55000', 'account_delete_begin must run before a clinic is deleted', 'a clinic goes only once its deletion began'
);
select throws_ok(
  $$select public.account_delete_begin('00000000-0000-4000-8000-000000016405')$$,
  '22023', 'Your clinic changed while you were deleting your account. Check what goes, then try again.',
  'a clinic that does not go with the account is not closed'
);
select is((select count(*)::integer from engine.clinic_deletions), 0, 'and nothing is marked');
select ok(not has_function_privilege('authenticated', 'public.account_delete_begin(uuid)', 'execute'),
  'the app cannot begin a deletion itself');

-- Solo Dental, as a clinic that has been used: a row in every table a clinic has, the engine's through its own
-- functions (a procedure with a new bottle opened, an adjustment undone, an invoice confirmed and received on an
-- Ordered line), so the purge meets every reference between them.
insert into public.categories (id, clinic_id, name) values
  ('00000000-0000-4000-8000-000000016501', '00000000-0000-4000-8000-000000016412', 'Barriers');
update public.products set category_id = '00000000-0000-4000-8000-000000016501', supplier = 'Patterson'
where id = '00000000-0000-4000-8000-000000016432';
insert into public.products (id, clinic_id, name, unit, tracking, minimum, target, supplier) values
  ('00000000-0000-4000-8000-000000016502', '00000000-0000-4000-8000-000000016412', 'Disinfectant', 'bottles', 'multi_use', 0, 4, 'Patterson');
insert into public.batches (id, clinic_id, product_id, expiry_month, lot, qty) values
  ('00000000-0000-4000-8000-000000016503', '00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016502', '2027-06-01', 'D1', 3);
insert into public.procedure_templates (id, clinic_id, name) values
  ('00000000-0000-4000-8000-000000016504', '00000000-0000-4000-8000-000000016412', 'Cleaning');
insert into public.procedure_template_items (clinic_id, template_id, product_id, default_qty, position) values
  ('00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016504', '00000000-0000-4000-8000-000000016432', 1, 0),
  ('00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016504', '00000000-0000-4000-8000-000000016502', 0, 1);
update public.to_buy_items set status = 'ordered', ordered_at = now() - interval '1 day', ordered_by = '00000000-0000-4000-8000-000000016404'
where clinic_id = '00000000-0000-4000-8000-000000016412';
insert into public.invoices (id, clinic_id, storage_path, source, status, supplier, number, total, currency, created_by, file_kind, file_count) values
  ('00000000-0000-4000-8000-000000016505', '00000000-0000-4000-8000-000000016412',
   '00000000-0000-4000-8000-000000016412/00000000-0000-4000-8000-000000016505', 'camera', 'ready', 'Patterson', 'INV-77', 40.80, 'CAD',
   '00000000-0000-4000-8000-000000016404', 'jpg', 1);
insert into public.invoice_lines (clinic_id, invoice_id, n, raw, qty, unit, unit_price, line_total, kind, state, read_state, product_id, lot, expiry_month) values
  ('00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016505', 1, 'NITRILE GLOVES M', 4, 'box', 9, 36, 'product',
   'matched', 'matched', '00000000-0000-4000-8000-000000016432', 'G7', '2028-01-01'),
  ('00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016505', 2, 'FUEL SURCHARGE', 1, null, 4.80, 4.80, 'fee',
   'skipped', 'needs_review', null, null, null);
insert into public.alerts (clinic_id, kind, invoice_id) values
  ('00000000-0000-4000-8000-000000016412', 'invoice_ready', '00000000-0000-4000-8000-000000016505');

select pg_temp.act_as('00000000-0000-4000-8000-000000016404');
select lives_ok($$
  select public.stock_procedure_start(
    '00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016504', 'Cleaning',
    '[{"product_id":"00000000-0000-4000-8000-000000016432","qty":1},{"product_id":"00000000-0000-4000-8000-000000016502","qty":0}]',
    array['00000000-0000-4000-8000-000000016502']::uuid[], '00000000-0000-4000-8000-000000016591')
$$, 'Solo Dental performs a procedure, a new bottle opened');
select set_config('test.adjust', public.stock_adjust('00000000-0000-4000-8000-000000016432', 6, 'Data correction', null,
  '00000000-0000-4000-8000-000000016592')::text, true);
select lives_ok($$ select public.undo_action(current_setting('test.adjust')::uuid, '00000000-0000-4000-8000-000000016593') $$,
  'adjusts a product and undoes it');
select lives_ok($$ select public.invoice_confirm('00000000-0000-4000-8000-000000016505', '00000000-0000-4000-8000-000000016594') $$,
  'and confirms and receives an invoice');
reset role;
insert into public.alert_reads (clinic_id, user_id) values
  ('00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016404');
insert into public.digest_sends (clinic_id, week, sent_at, recipients) values
  ('00000000-0000-4000-8000-000000016412', date_trunc('week', now())::date, now(), 1);
insert into public.export_jobs (clinic_id, requested_by, status, file_path, finished_at) values
  ('00000000-0000-4000-8000-000000016412', '00000000-0000-4000-8000-000000016404', 'done',
   '00000000-0000-4000-8000-000000016412/export.zip', now());
insert into public.invitation_sends (clinic_id, email) values
  ('00000000-0000-4000-8000-000000016412', 'new@dentory.test');
insert into public.billing_invoices (clinic_id, stripe_invoice_id, number, issued_at, amount_cents, currency, status) values
  ('00000000-0000-4000-8000-000000016412', 'in_solo', 'SOLO-0001', now() - interval '20 days', 1900, 'cad', 'paid');
insert into public.clinic_billing (clinic_id, card_brand, card_last4) values
  ('00000000-0000-4000-8000-000000016412', 'visa', '4242');
insert into public.push_outbox (clinic_id, alert_id, kind, invoice_id)
select a.clinic_id, a.id, a.kind, a.invoice_id from public.alerts a
where a.clinic_id = '00000000-0000-4000-8000-000000016412' and a.kind = 'invoice_ready';

-- Rows of a clinic in every public table that holds a clinic's rows, by table.
create function pg_temp.clinic_rows(p_clinic uuid, p_other boolean default false) returns table (tbl text, n bigint)
language plpgsql as $$
declare
  v_table text;
begin
  for v_table in
    select c.table_name from information_schema.columns c
    join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name
    where c.table_schema = 'public' and c.column_name = 'clinic_id' and t.table_type = 'BASE TABLE'
    order by c.table_name
  loop
    tbl := v_table;
    execute format('select count(*) from public.%I where (clinic_id = $1) <> $2', v_table) into n using p_clinic, p_other;
    return next;
  end loop;
  tbl := 'clinics';
  select count(*) into n from public.clinics c where (c.id = p_clinic) <> p_other;
  return next;
end;
$$;
-- A table added later without a row here fails this, so the purge's order gets checked against it too.
select is(
  (select string_agg(tbl, ', ') from pg_temp.clinic_rows('00000000-0000-4000-8000-000000016412') where n = 0), null,
  'Solo Dental has rows in every table a clinic has'
);
select ok((select confirm_action_id is not null and status = 'confirmed' from public.invoices
  where id = '00000000-0000-4000-8000-000000016505'), 'among them an invoice confirmed by an engine action');
select ok(exists (select 1 from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016412' and reverses_id is not null)
  and exists (select 1 from public.transactions where clinic_id = '00000000-0000-4000-8000-000000016412' and open_item_id is not null),
  'and ledger rows that reverse another and that name an open bottle');

-- Case 3 begins: the clinic takes no new member from here.
select is(
  public.account_delete_begin('00000000-0000-4000-8000-000000016404') - 'files',
  public.account_deletion_plan('00000000-0000-4000-8000-000000016404') - 'files' - 'invitations' || '{"invitations": 1}'::jsonb,
  'the deletion begins with the plan as it is now'
);
select is(jsonb_array_length(public.account_deletion_plan('00000000-0000-4000-8000-000000016404') -> 'files'), 2,
  'with the files to delete');
select results_eq(
  $$select status::text, invite_token_hash, invite_expires_at from public.memberships where id = '00000000-0000-4000-8000-000000016428'$$,
  $$values ('revoked', null::text, null::timestamptz)$$,
  'its pending invitation is revoked'
);
select ok(engine.clinic_deleting('00000000-0000-4000-8000-000000016412'), 'the clinic is marked as being deleted');
select ok(not engine.clinic_deleting('00000000-0000-4000-8000-000000016411'), 'and no other clinic');
select throws_ok(
  $$select * from public.invitation_create('00000000-0000-4000-8000-000000016412', 'late@dentory.test', 'staff', '',
    '00000000-0000-4000-8000-000000016404')$$,
  '22023', 'Your clinic is being deleted with your account, so nobody can be invited.', 'no invitation is made for it'
);
-- An invitation made a moment before the deletion began, after its invitations were revoked, is not accepted.
insert into auth.users (id, instance_id, aud, role, email) values
  ('00000000-0000-4000-8000-000000016407', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'late@dentory.test');
insert into public.memberships (id, clinic_id, email, full_name, role, status, invited_at, invite_token_hash, invite_expires_at) values
  ('00000000-0000-4000-8000-000000016429', '00000000-0000-4000-8000-000000016412', 'late@dentory.test', '', 'staff', 'invited', now(),
   encode(extensions.digest('late-token-0123456789abcdef', 'sha256'), 'hex'), now() + interval '7 days');
select throws_ok(
  $$select public.invitation_accept('late-token-0123456789abcdef', '00000000-0000-4000-8000-000000016407', 'Late Staff')$$,
  '22023', 'This invitation has expired. Ask your admin to resend.', 'nor is one accepted'
);
select is((select status::text from public.memberships where id = '00000000-0000-4000-8000-000000016429'), 'invited',
  'so the clinic still has only one member');
select is(public.account_delete_begin('00000000-0000-4000-8000-000000016404') ->> 'scope', 'clinic',
  'a deletion that stopped part way begins again');
select is((select count(*)::integer from engine.clinic_deletions), 1, 'with one mark');
select is((select status::text from public.memberships where id = '00000000-0000-4000-8000-000000016429'), 'revoked',
  'and revokes what was left open');
update engine.clinic_deletions set started_at = now() - interval '61 minutes';
select ok(not engine.clinic_deleting('00000000-0000-4000-8000-000000016412'), 'a mark lapses after an hour, if the deletion is given up');
update engine.clinic_deletions set started_at = now();

-- Case 3 ends: the clinic goes with everything in it; Smile Dental and Lone Dental are untouched.
create temp table other_rows as select * from pg_temp.clinic_rows('00000000-0000-4000-8000-000000016412', true);
select is(public.account_delete('00000000-0000-4000-8000-000000016404', 'clinic') ->> 'scope', 'clinic',
  'the only member deletes their account and the clinic');
select is((select count(*)::integer from public.clinics where id = '00000000-0000-4000-8000-000000016412'), 0,
  'the clinic is gone');
select is(
  (select string_agg(tbl || ' ' || n, ', ') from pg_temp.clinic_rows('00000000-0000-4000-8000-000000016412') where n <> 0), null,
  'with its rows in every table: products, history, invoices, procedures, To buy, invitations, alerts, billing and the rest'
);
select is((select count(*)::integer from engine.clinic_purges) + (select count(*)::integer from engine.clinic_deletions), 0,
  'the purge and the deletion leave no mark');
select results_eq(
  $$select tbl, n from pg_temp.clinic_rows('00000000-0000-4000-8000-000000016412', true) order by tbl$$,
  $$select tbl, n from other_rows order by tbl$$,
  'every other clinic keeps every row'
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
