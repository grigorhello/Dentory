// node --test cloudflare/dentory-outreach/   (node 22; fake iCloud servers, no network)
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  local, rfc2822, scheduleNext, dueLeads, queue, qp, readMessage, classify, render, buildMessage, tick, decodeWords,
} from "./sender.js";
import { d1, kv, connector, fakeSmtp, fakeImap } from "./testkit.mjs";

const CFG = {
  live: true,
  from_name: "Lucy",
  from_email: "lucy@dentory.ca",
  mailing_address: "2727 Steeles Ave West, Unit 103-188, Toronto, ON M3J 3G9, Canada",
  video_link: "https://dentory.ca/demo",
  booking_link: "https://cal.com/dentory/demo",
  spots_left: 10,
  day_offsets: [0, 5, 10, 18],
  max_new_per_day: 30,
  max_followups_per_day: 60,
  send_from_hour: 9,
  send_until_hour: 16,
  min_gap_seconds: 120,
  max_gap_seconds: 360,
  pauses: [["2026-12-20", "2027-01-04"]],
  start_date: "2026-11-30",
};
const TEMPLATES = {
  1: "Subject: Supplies at {clinic}\n\nHi {first_name},\n\nI'm Lucy from Dentory. Video: {video_link}\nBook: {booking_link}\n\nLucy\nDentory · {from_email} · dentory.ca\n{mailing_address}\n\nReply stop and I won't write again.\n",
  2: "Subject: Supplies at {clinic}\n\nHi {first_name},\n\n{spots_left} of 10 founding spots are still open. {booking_link}\n.leading dot line\n",
  3: "Subject: Supplies at {clinic}\n\nThird.\n",
  4: "Subject: Supplies at {clinic}\n\nFourth.\n",
};

const lead = (o) => ({
  id: "x", clinic: "Clinic", town: "", neighbourhood: "", email: "a@x.ca", first_name: "", source_url: "",
  status: "new", step: 0, last_sent: "", next_due: "", thread_id: "", message_ids: "", notes: "", code: "abcd1234",
  sending_since: "", prev_status: "", ...o,
});

test("Toronto time, both sides of daylight saving", () => {
  assert.deepEqual(
    { ...local(new Date("2027-01-05T14:31:00Z")) },
    { date: "2027-01-05", hour: 9, minute: 31, weekday: 2, offsetMin: -300 },
  );
  assert.equal(local(new Date("2027-07-05T13:30:00Z")).hour, 9);
  assert.equal(rfc2822(new Date("2027-01-05T14:31:02Z")), "Tue, 05 Jan 2027 09:31:02 -0500");
  assert.equal(rfc2822(new Date("2027-07-05T13:30:00Z")), "Mon, 05 Jul 2027 09:30:00 -0400");
  assert.equal(local(new Date("2027-01-06T04:30:00Z")).date, "2027-01-05"); // 11:30 PM the day before in UTC terms
});

test("follow-up dates keep the planned gap after a late send (as outreach.py)", () => {
  const l = lead({ step: 1, thread_id: "<a@d>|2026-12-15" });
  scheduleNext(CFG, l, "2026-12-15");
  assert.equal(l.next_due, "2026-12-21"); // Dec 20 is a Sunday
  const late = lead({ step: 2, thread_id: "<a@d>|2026-12-15" });
  scheduleNext(CFG, late, "2027-01-05"); // email 2 went late, after the pause
  assert.equal(late.next_due, "2027-01-11"); // 5-day gap from Jan 5 beats Dec 25, then Monday
  const last = lead({ step: 4, thread_id: "<a@d>|2026-11-30" });
  scheduleNext(CFG, last, "2026-12-18");
  assert.equal(last.status, "done");
  assert.equal(last.next_due, "");
});

test("who is due: follow-ups first, closed and do-not-contact skipped, daily limits", () => {
  const leads = [
    lead({ id: "n1", email: "n1@x.ca" }),
    lead({ id: "f1", email: "f1@x.ca", status: "active", step: 1, next_due: "2027-01-05" }),
    lead({ id: "f2", email: "f2@x.ca", status: "active", step: 2, next_due: "2027-01-06" }),
    lead({ id: "r1", email: "r1@x.ca", status: "replied", step: 1, next_due: "" }),
    lead({ id: "s1", email: "s1@x.ca", status: "sending", step: 1, next_due: "2027-01-05" }),
    lead({ id: "d1", email: "dnc@x.ca" }),
    lead({ id: "n2", email: "n2@x.ca" }),
  ];
  const q = queue(CFG, leads, new Set(["dnc@x.ca"]), "2027-01-05");
  assert.deepEqual(q.map(([r, s]) => `${r.id}:${s}`), ["f1:2", "n1:1", "n2:1"]);
  const capped = dueLeads({ ...CFG, max_new_per_day: 2 }, [...leads, lead({ id: "t", email: "t@x.ca", status: "active", step: 1, last_sent: "2027-01-05" })], new Set(), "2027-01-05");
  assert.equal(capped.fresh.length, 1);
});

test("message: quoted-printable body, threading headers, per-clinic links", () => {
  const l = lead({ status: "active", step: 1, message_ids: "<first@dentory.ca>", clinic: "Café Dental" });
  const m = buildMessage(CFG, TEMPLATES, l, 2, new Date("2027-01-05T14:31:00Z"), () => 0.5);
  assert.match(m.raw, /^From: Lucy <lucy@dentory\.ca>\r\nTo: a@x\.ca\r\nSubject: =\?utf-8\?b\?/);
  assert.match(m.raw, /\r\nIn-Reply-To: <first@dentory\.ca>\r\nReferences: <first@dentory\.ca>\r\n/);
  assert.match(m.raw, /List-Unsubscribe: <mailto:lucy@dentory\.ca\?subject=stop>/);
  assert.equal(decodeWords(/Subject: (.*)/.exec(m.raw)[1]), "Re: Supplies at Café Dental");
  assert.ok(m.raw.includes("https://dentory.ca/b/abcd1234"));
  assert.ok(m.raw.split("\r\n").every((x) => x.length <= 998));
  const body = m.raw.split("\r\n\r\n").slice(1).join("\r\n\r\n");
  assert.ok(body.split("\r\n").every((x) => x.length <= 76));
  const one = render(CFG, TEMPLATES[1], lead({ code: "" }));
  assert.equal(one.subject, "Supplies at Clinic");
  assert.ok(one.body.startsWith("Hi there,"));
  assert.ok(one.body.includes("https://dentory.ca/demo"));
  assert.equal(qp("a\u00b7b = c "), "a=C2=B7b =3D c=20");
});

test("reading replies, stop requests and bounces", () => {
  const leads = [
    lead({ id: "a", email: "a@x.ca", status: "active", message_ids: "<m1@dentory.ca>" }),
    lead({ id: "b", email: "b@x.ca", status: "active", message_ids: "<m2@dentory.ca>" }),
  ];
  const reply = readMessage("From: Dr A <A@X.ca>\r\nSubject: Re: Supplies\r\n\r\nSounds good, call me.\r\n> Reply stop and I won't write again.\r\n");
  assert.deepEqual(classify(reply, leads).map((c) => [c.lead.id, c.change]), [["a", "replied"]]);
  const stop = readMessage([
    "From: office@other.ca", "Subject: Re: Supplies", "In-Reply-To: <m2@dentory.ca>", "Content-Type: multipart/alternative; boundary=\"zz\"", "",
    "--zz", "Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: base64", "", Buffer.from("Please remove me from your list.").toString("base64"),
    "--zz", "Content-Type: text/html", "", "<p>Please remove me</p>", "--zz--", "",
  ].join("\r\n"));
  const s = classify(stop, leads);
  assert.equal(s[0].lead.id, "b");
  assert.equal(s[0].change, "stopped");
  assert.equal(s[0].extraDnc, "office@other.ca");
  const bounce = readMessage("From: MAILER-DAEMON@icloud.com\r\nSubject: Undeliverable\r\nContent-Type: multipart/report; boundary=b\r\n\r\n--b\r\nContent-Type: text/plain\r\n\r\nDelivery failed.\r\n--b\r\nContent-Type: message/delivery-status\r\n\r\nFinal-Recipient: rfc822; b@x.ca\r\n--b--\r\n");
  assert.deepEqual(classify(bounce, leads).map((c) => [c.lead.id, c.change]), [["b", "bounced"]]);
  const other = readMessage("From: news@vendor.com\r\nSubject: Sale\r\n\r\nstop by our booth\r\n");
  assert.deepEqual(classify(other, leads), []);
});

// ---------- whole runs against fake iCloud ----------

async function setup({ cfg = {}, leads = [], creds = true } = {}) {
  const smtp = await fakeSmtp();
  const imap = await fakeImap();
  const counter = { smtp: 0, imap: 0 };
  const DB = d1();
  const OUTREACH = kv();
  const env = { DB, OUTREACH, ...(creds ? { ICLOUD_USER: "apple@icloud.com", ICLOUD_APP_PASSWORD: "app-pass" } : {}) };
  await DB.prepare("INSERT INTO settings (key, value) VALUES ('config', ?)").bind(JSON.stringify({ ...CFG, ...cfg })).run();
  for (const [k, v] of Object.entries(TEMPLATES)) await DB.prepare("INSERT INTO templates (step, body) VALUES (?, ?)").bind(Number(k), v).run();
  let ord = 0;
  for (const l of leads) {
    const r = lead(l);
    const cols = Object.keys(r);
    await DB.prepare(`INSERT INTO leads (ord, ${cols.join(", ")}) VALUES (?, ${cols.map(() => "?").join(", ")})`).bind(ord++, ...cols.map((c) => r[c])).run();
  }
  let now = new Date("2027-01-05T14:00:00Z"); // 9:00 AM Toronto, Tuesday after the pause
  const deps = { connect: connector({ smtp: smtp.port, imap: imap.port }, counter), now: () => now, random: () => 0 };
  const run = async (minutes = 1) => {
    const r = await tick(env, deps);
    now = new Date(now.getTime() + minutes * 60000);
    return r;
  };
  const row = async (id) => DB.prepare("SELECT * FROM leads WHERE id = ?").bind(id).first();
  const logs = async () => (await DB.prepare("SELECT msg FROM log ORDER BY id").all()).results.map((r) => r.msg);
  const done = () => { smtp.close(); imap.close(); };
  return { smtp: smtp.state, imap: imap.state, counter, DB, OUTREACH, env, run, row, logs, done, at: (iso) => { now = new Date(iso); } };
}

test("a day: read the inbox first, then one email per gap, each filed in Sent, nobody twice", async () => {
  const t = await setup({
    leads: [
      { id: "f1", email: "f1@x.ca", status: "active", step: 1, last_sent: "2026-12-15", next_due: "2027-01-05", thread_id: "<t1@dentory.ca>|2026-12-15", message_ids: "<t1@dentory.ca>", code: "fffff111" },
      { id: "s1", email: "s1@x.ca", status: "active", step: 1, last_sent: "2026-12-15", next_due: "2027-01-05", thread_id: "<t2@dentory.ca>|2026-12-15", message_ids: "<t2@dentory.ca>", code: "sssss111" },
      { id: "n1", email: "n1@x.ca", code: "nnnnn111" },
      { id: "n2", email: "n2@x.ca", code: "nnnnn222" },
    ],
  });
  try {
    t.imap.inbox.push({ uid: 3, raw: "From: s1@x.ca\r\nSubject: Re: Supplies\r\nIn-Reply-To: <t2@dentory.ca>\r\n\r\nStop emailing us.\r\n" });
    assert.equal(await t.run(), "checked"); // 9:00, before the window: the inbox is read
    assert.equal((await t.row("s1")).status, "stopped");
    assert.ok(await t.DB.prepare("SELECT 1 FROM dnc WHERE email = 's1@x.ca'").first());
    assert.deepEqual(JSON.parse(t.OUTREACH.map.get("c:sssss111")).stopped.length, 1);
    assert.equal(await t.run(), "outside-window");
    t.at("2027-01-05T14:30:00Z");
    const results = [];
    for (let i = 0; i < 40; i++) results.push(await t.run());
    assert.equal(t.smtp.messages.length, 3); // f1 email 2, then n1 and n2 email 1; s1 stopped
    assert.deepEqual(t.smtp.messages.map((m) => m.to), ["f1@x.ca", "n1@x.ca", "n2@x.ca"]);
    assert.equal(t.imap.appended.length, 3);
    const f1 = await t.row("f1");
    assert.equal(f1.step, 2);
    assert.equal(f1.next_due, "2027-01-11");
    assert.match(t.smtp.messages[0].raw, /In-Reply-To: <t1@dentory\.ca>/);
    assert.match(t.smtp.messages[0].raw, /\r\n=2Eleading dot line|\r\n\.leading dot line/);
    const n1 = await t.row("n1");
    assert.equal(n1.status, "active");
    assert.match(n1.thread_id, /\|2027-01-05$/);
    assert.equal(n1.next_due, "2027-01-11"); // day 0 + 5 = Sunday Jan 10, so Monday
    assert.equal(JSON.parse(t.OUTREACH.map.get("c:nnnnn111")).sent1.length, 1);
    const times = (await t.DB.prepare("SELECT at FROM sends ORDER BY id").all()).results.map((r) => Date.parse(r.at));
    assert.ok(times[1] - times[0] >= 120000 && times[2] - times[1] >= 120000);
    // An inbox check comes around again every 30 minutes, and the rest of the day sends nothing more.
    assert.ok(results.filter((r) => r === "checked").length >= 1);
    assert.equal(results[results.length - 1], "nothing-due");
  } finally {
    t.done();
  }
});

test("a send cut off after the email was handed over is never retried by itself", async () => {
  const t = await setup({ leads: [{ id: "n1", email: "n1@x.ca" }] });
  try {
    t.at("2027-01-05T14:30:00Z");
    t.smtp.dropAfterData = true;
    assert.equal(await t.run(), "failed");
    const r = await t.row("n1");
    assert.equal(r.status, "sending");
    assert.match(r.notes, /email1 unknown 2027-01-05/);
    t.smtp.dropAfterData = false;
    for (let i = 0; i < 20; i++) await t.run();
    assert.equal(t.smtp.messages.length, 0);
    assert.ok((await t.logs()).some((m) => m.startsWith("CHECK: email1 to n1@x.ca")));
  } finally {
    t.done();
  }
});

test("failures before the email is handed over put the clinic back; 3 in a day stop sending", async () => {
  const t = await setup({ leads: [{ id: "n1", email: "n1@x.ca" }, { id: "bad", email: "bad@x.ca" }] });
  try {
    t.at("2027-01-05T14:30:00Z");
    t.smtp.failAuth = true;
    const r = [];
    for (let i = 0; i < 8; i++) r.push(await t.run());
    assert.equal(r.filter((x) => x === "failed").length, 3);
    assert.equal(r[r.length - 1], "stopped-for-today");
    assert.equal((await t.row("n1")).status, "new");
    t.smtp.failAuth = false;
    t.smtp.rejectRcpt.add("n1@x.ca");
    t.at("2027-01-06T14:29:00Z");
    await t.run(); // inbox
    assert.equal(await t.run(), "failed");
    assert.equal((await t.row("n1")).status, "failed");
    await t.run(); // nothing to file
    for (let i = 0; i < 5; i++) await t.run();
    assert.deepEqual(t.smtp.messages.map((m) => m.to), ["bad@x.ca"]);
  } finally {
    t.done();
  }
});

test("no sending while the inbox cannot be read, on weekends, in the pause, or with sending off", async () => {
  const t = await setup({ leads: [{ id: "f1", email: "f1@x.ca", status: "active", step: 1, last_sent: "2026-12-15", next_due: "2027-01-05", thread_id: "<t1@dentory.ca>|2026-12-15", message_ids: "<t1@dentory.ca>" }] });
  try {
    t.imap.down = true;
    t.at("2027-01-05T14:31:00Z");
    assert.equal(await t.run(), "checked");
    assert.equal(await t.run(), "inbox-stale");
    t.imap.down = false;
    t.at("2027-01-09T15:00:00Z"); // Saturday
    await t.DB.prepare("UPDATE settings SET value = ? WHERE key = 'config'").bind(JSON.stringify({ ...CFG, live: true })).run();
    assert.equal(await t.run(), "checked"); // the inbox is still read
    assert.equal(await t.run(), "weekend-or-pause");
    t.at("2026-12-22T15:00:00Z");
    await t.run();
    assert.equal(await t.run(), "weekend-or-pause");
    await t.DB.prepare("UPDATE settings SET value = ? WHERE key = 'config'").bind(JSON.stringify({ ...CFG, live: false })).run();
    t.at("2027-01-05T15:00:00Z");
    assert.equal(await t.run(), "dry-run");
    assert.equal(await t.run(), "dry-run");
    const dry = (await t.logs()).filter((m) => m.startsWith("dry run"));
    assert.deepEqual(dry, ["dry run 2027-01-05: would send email2 f1"]);
    assert.equal(t.smtp.messages.length, 0);
    assert.equal(t.counter.smtp, 0);
  } finally {
    t.done();
  }
});

test("no credentials, a held lock, and a test email to one address", async () => {
  const t = await setup({ creds: false, leads: [{ id: "n1", email: "n1@x.ca" }] });
  try {
    t.at("2027-01-05T14:31:00Z");
    assert.equal(await t.run(), "no-credentials");
    t.env.ICLOUD_USER = "apple@icloud.com";
    t.env.ICLOUD_APP_PASSWORD = "app-pass";
    await t.DB.prepare("UPDATE settings SET value = ? WHERE key = 'lock'").bind(String(Date.parse("2027-01-05T14:40:00Z"))).run();
    assert.equal(await t.run(), "locked");
    await t.DB.prepare("UPDATE settings SET value = '0' WHERE key = 'lock'").run();
    await t.DB.prepare("INSERT INTO settings (key, value) VALUES ('test_to', 'Grigor-test@example.com')").run();
    assert.equal(await t.run(), "test-sent");
    assert.deepEqual(t.smtp.messages.map((m) => m.to), ["grigor-test@example.com"]);
    assert.ok(t.smtp.messages[0].raw.includes("https://dentory.ca/d/test0001"));
    assert.equal(t.imap.appended.length, 1);
    assert.equal((await t.row("n1")).status, "new");
  } finally {
    t.done();
  }
});
