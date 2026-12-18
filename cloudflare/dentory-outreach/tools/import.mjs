// node tools/import.mjs <Mac Dentory-outreach folder> [imap_since YYYY-MM-DD] > import.sql
// Turns the Mac sender's files (leads.csv, dnc.csv, config.json, templates/email1-4.txt)
// into SQL that replaces the D1 state. config "live" is always written as false: going live
// is a separate, deliberate step (README.md, The switch).
import { readFileSync, existsSync } from "node:fs";
import { join } from "node:path";
import { records } from "./csv.mjs";

const [dir, imapSince] = process.argv.slice(2);
if (!dir) throw new Error("usage: import.mjs <folder> [imap_since]");
const sql = (v) => `'${String(v ?? "").replace(/'/g, "''")}'`;
const out = ["DELETE FROM leads;", "DELETE FROM dnc;", "DELETE FROM templates;", "DELETE FROM outbox;"];
const leads = records(readFileSync(join(dir, "leads.csv"), "utf8"));
const seen = new Set();
leads.forEach((r, i) => {
  if (!r.id || seen.has(r.id)) throw new Error(`missing or repeated id at row ${i + 2}`);
  seen.add(r.id);
  const status = r.status || "new";
  const step = Number(r.step || 0);
  out.push(`INSERT INTO leads (id, ord, clinic, town, neighbourhood, email, first_name, source_url, status, step, last_sent, next_due, thread_id, message_ids, notes, code) VALUES (${[
    r.id, i, r.clinic, r.town, r.neighbourhood, (r.email || "").trim().toLowerCase(), r.first_name, r.source_url, status,
  ].map(sql).join(", ")}, ${step}, ${[r.last_sent, r.next_due, r.thread_id, r.message_ids, r.notes, r.code].map(sql).join(", ")});`);
});
if (existsSync(join(dir, "dnc.csv"))) {
  for (const r of records(readFileSync(join(dir, "dnc.csv"), "utf8"))) {
    if ((r.email || "").includes("@")) out.push(`INSERT OR IGNORE INTO dnc (email, reason, date) VALUES (${[r.email.trim().toLowerCase(), r.reason, r.date].map(sql).join(", ")});`);
  }
}
for (const n of [1, 2, 3, 4]) out.push(`INSERT INTO templates (step, body) VALUES (${n}, ${sql(readFileSync(join(dir, "templates", `email${n}.txt`), "utf8"))});`);
const cfg = JSON.parse(readFileSync(join(dir, "config.json"), "utf8"));
cfg.live = false;
const set = (k, v) => out.push(`INSERT INTO settings (key, value) VALUES (${sql(k)}, ${sql(v)}) ON CONFLICT(key) DO UPDATE SET value = excluded.value;`);
set("config", JSON.stringify(cfg));
for (const k of ["imap_uidvalidity", "imap_last_uid", "last_check_at", "last_ok_check_at", "inbox_backlog", "next_send_at", "failures", "dry_run_date"]) set(k, "");
if (imapSince) set("imap_since", imapSince);
process.stdout.write(`${out.join("\n")}\n`);
console.error(`${leads.length} leads, statuses ${JSON.stringify(leads.reduce((a, r) => ({ ...a, [r.status || "new"]: (a[r.status || "new"] || 0) + 1 }), {}))}`);
