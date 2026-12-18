-- D1 database "dentory-outreach": the state of Lucy's clinic outreach (see README.md).
-- Same columns as the Mac sender's leads.csv, plus ord (the CSV order) and the
-- columns that guard a send in flight.
CREATE TABLE IF NOT EXISTS leads (
  id TEXT PRIMARY KEY,
  ord INTEGER NOT NULL,
  clinic TEXT NOT NULL DEFAULT '',
  town TEXT NOT NULL DEFAULT '',
  neighbourhood TEXT NOT NULL DEFAULT '',
  email TEXT NOT NULL DEFAULT '',
  first_name TEXT NOT NULL DEFAULT '',
  source_url TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'new',   -- new, active, done, replied, stopped, bounced, sending, failed
  step INTEGER NOT NULL DEFAULT 0,
  last_sent TEXT NOT NULL DEFAULT '',
  next_due TEXT NOT NULL DEFAULT '',
  thread_id TEXT NOT NULL DEFAULT '',
  message_ids TEXT NOT NULL DEFAULT '',
  notes TEXT NOT NULL DEFAULT '',
  code TEXT NOT NULL DEFAULT '',
  sending_since TEXT NOT NULL DEFAULT '',  -- set while a send is in flight
  prev_status TEXT NOT NULL DEFAULT ''      -- status to restore if that send surely failed
);
CREATE INDEX IF NOT EXISTS leads_email ON leads(email);

-- Do-not-contact addresses, never emailed again.
CREATE TABLE IF NOT EXISTS dnc (email TEXT PRIMARY KEY, reason TEXT NOT NULL DEFAULT '', date TEXT NOT NULL DEFAULT '');

-- email1 .. email4: the first line is "Subject: ...", then a blank line and the body.
CREATE TABLE IF NOT EXISTS templates (step INTEGER PRIMARY KEY, body TEXT NOT NULL);

-- config (JSON, same keys as the Mac's config.json) and the sender's own bookkeeping.
CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL DEFAULT '');

-- Every email handed to iCloud (live = 1), test emails (live = 2).
CREATE TABLE IF NOT EXISTS sends (id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, lead_id TEXT NOT NULL, email TEXT NOT NULL, step INTEGER NOT NULL, message_id TEXT NOT NULL, live INTEGER NOT NULL);

-- Sent emails waiting to be filed in Sent Messages (done on the next run).
CREATE TABLE IF NOT EXISTS outbox (message_id TEXT PRIMARY KEY, raw TEXT NOT NULL, at TEXT NOT NULL);

CREATE TABLE IF NOT EXISTS log (id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, msg TEXT NOT NULL);

INSERT OR IGNORE INTO settings (key, value) VALUES ('lock', '0');
