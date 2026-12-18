# dentory-outreach (Cloudflare Worker)

Sends Lucy's clinic outreach emails from Cloudflare instead of Grigor's Mac, so a sleeping or offline Mac no longer holds anything up. It replaces the Mac sender `~/Dentory-outreach/outreach.py` (LaunchAgent `ca.dentory.outreach`) and keeps its rules:

- It sends the same 4-email sequence from `lucy@dentory.ca` through iCloud Mail (`smtp.mail.me.com:587`, STARTTLS), so emails still leave from Apple's servers, signed for dentory.ca. Follow-ups are replies in the same thread, and each clinic gets its own `dentory.ca/d/<code>` and `/b/<code>` links.
- Follow-ups go out on days 0, 5, 10 and 18 (`day_offsets`), keeping the planned gap after a late send. The limits are 30 first emails and 60 follow-ups a day.
- It sends between 9:30 AM and 4 PM Toronto time on weekdays, never during a `pauses` range (Dec 20 to Jan 4), with a random gap of 2 to 6 minutes between emails.
- It reads the inbox (`imap.mail.me.com:993`, read-only):
  - A reply marks the clinic `replied`.
  - A stop word (stop, unsubscribe, remove me, take me off, do not contact or email) in the first lines or the subject marks it `stopped` and adds the address to `dnc`.
  - A mailer-daemon or postmaster message naming the address marks it `bounced`.
  - In each case, nothing more goes to that clinic.
- It files each sent email in Sent Messages and reports `sent1` to `sent4`, `replied`, `stopped` and `bounced` to the funnel. This goes straight into the `OUTREACH` KV namespace, in the same format as `dentory-web`'s `record()`.

## How a run works

A Cron Trigger (`* 12-22 * * MON-FRI`, UTC, so about 7 AM to 6 PM in Toronto; Cloudflare counts weekdays 1 = Sunday, so use the names) runs `tick()` every minute on weekdays. Each run takes a lock in D1, does at most one network step and stops, which keeps it inside the free plan's CPU limit of 10 ms a run. The step is the first of these that applies:

1. **File** emails sent since the last run into Sent Messages (`outbox`).
2. **Read the inbox**, if 30 minutes have passed since the last read (`check_minutes`), or more messages are waiting. It reads 5 new messages a run, by UID, and nothing is marked read.
3. **Send one email**, if one is due and the gap since the last send has passed.

A clinic is never emailed twice:

- Before it sends, the run claims the clinic in one `UPDATE … WHERE status = <as read>`, moving it to `sending`.
- If iCloud refuses the email before it has the message (connection, sign-in, sender or recipient), the clinic goes back to its previous status. After 3 such failures in a day, sending stops until the next day.
- If the connection drops after the whole email was handed over (`data-sent`), nobody knows whether it went out. The clinic stays `sending` with a note, and it is never retried automatically. A person checks with the recipient side or the funnel, then sets it right by hand.
- A refused address (5xx at `RCPT`) is marked `failed`.
- Sending also waits while the inbox has not been read for 3 hours (`max_check_age_minutes`), so a stop request is never missed.

## Where things live

| What | Where |
|---|---|
| Code | `worker.js` (entry) and `sender.js` (all logic), deployed as two modules |
| State | D1 database `dentory-outreach` (id `14202f98-0e73-422f-b61a-2010e292b9b5`), tables in `schema.sql`: `leads` (the Mac's leads.csv columns plus `ord`, `sending_since`, `prev_status`), `dnc`, `templates` (email1 to email4, first line `Subject: …`), `settings`, `sends`, `outbox`, `log` |
| Settings | `settings.config` is the Mac's `config.json`, plus `live`, `send_from` (`"09:30"`), `check_minutes`, `max_check_age_minutes`, `max_failures_per_day` and `enabled` |
| Mail sign-in | Worker **secrets** `ICLOUD_USER` (the Apple ID that owns lucy@dentory.ca) and `ICLOUD_APP_PASSWORD` (an app-specific password, `dentory-cloud`). Grigor types them in the Cloudflare dashboard (Workers, dentory-outreach, Settings, Variables and Secrets). They are never in the repo, a chat, a file or memory, and Cloudflare never shows a secret again. |
| Funnel | KV binding `OUTREACH`, namespace `dentory-outreach` (`31af2eccabc643aaaa9914c7d897cb82`) |

## Operating it (Cloudflare connector, D1 query API)

- **Status:** `SELECT status, COUNT(*) FROM leads GROUP BY status`, `SELECT * FROM sends ORDER BY id DESC LIMIT 20`, `SELECT * FROM log ORDER BY id DESC LIMIT 50`.
- **Turn sending off:** set `live` to false in `settings.config`. Nothing is sent, and once a day the log lists what would have gone. `"enabled": false` stops every step, including inbox reads. Removing the Cron Trigger also stops it.
- **Test email to one address (never a clinic):** `INSERT INTO settings (key, value) VALUES ('test_to', '<address>') ON CONFLICT(key) DO UPDATE SET value = excluded.value`, and optionally `test_step`. The next run sends it with the sample code `test0001` and files it in Sent Messages, then writes the result to `log`.
- **A clinic left `sending`:** find out whether the email arrived, then set `status`, `step`, `last_sent`, `next_due` and `message_ids` by hand, as the Mac script would have.
- **Who goes out on a day:** export `leads`, `dnc` and `config` as JSON and run `node tools/plan.mjs leads.json dnc.json config.json 2027-01-05`.

## The switch from the Mac

1. Grigor gives his own words in the outreach thread. The Mac sender is then turned off for good: the LaunchAgent is booted out and `outreach.py` is renamed, so nothing on the Mac can send.
2. The Mac's folder (`leads.csv`, `dnc.csv`, `config.json`, `templates/`) is copied over. `node tools/import.mjs <folder> <date of the Mac's last inbox check> > import.sql` turns it into SQL, which runs through the D1 query API. It replaces leads, dnc and templates, and always writes `live: false`. Counts are compared with the Mac's `status` output.
3. `tools/plan.mjs` lists the next sending day. It is checked against the Mac's state.
4. `live` is set to true.

**Rollback:** set `live` to false. `node tools/export.mjs leads.json dnc.json <folder>` writes `leads.csv` and `dnc.csv` in the Mac's format (`sending` rows become `active`, with a note). Put the Mac sender back.

## Deploying

Upload `worker.js` and `sender.js` as ES modules with `main_module: "worker.js"`, `compatibility_date: "2026-12-01"`, and bindings `DB` (D1 above) and `OUTREACH` (KV above). Then set the schedule with `PUT /accounts/{account_id}/workers/scripts/dentory-outreach/schedules` to `[{ "cron": "* 12-22 * * MON-FRI" }]`. Secrets survive a redeploy. `wrangler.jsonc` holds the same settings for `npx wrangler deploy`. The Worker has no public routes: `fetch` answers 404, and `workers_dev` is off.

## Testing

`node --test cloudflare/dentory-outreach/sender.test.mjs` (node 22) runs the whole sender against fake iCloud SMTP and IMAP servers (`testkit.mjs`), with D1 on `node:sqlite`. It covers a full day, the pause and weekends, the inbox gate, dry runs, failures before and after the email is handed over, the lock and a test email. Follow-up dates were also checked against `outreach.py`'s `schedule_next` on 500 random cases.
