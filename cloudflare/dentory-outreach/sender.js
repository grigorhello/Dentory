// Dentory clinic outreach, run by a Cloudflare Cron Trigger every minute on weekdays.
// A port of the Mac sender (~/Dentory-outreach/outreach.py): same 4-email sequence from
// lucy@dentory.ca through iCloud, same limits, gaps, pauses, stop words and funnel events.
// Each run does at most one network step (file sent emails, read the inbox, or send one
// email), so a run stays small. See README.md.
//
// deps: { connect(address, options) -> Socket (cloudflare:sockets), now() -> Date, random() -> [0,1) }

export const TZ = "America/Toronto";
export const SITE = "https://dentory.ca";
export const SMTP = { hostname: "smtp.mail.me.com", port: 587 };
export const IMAP = { hostname: "imap.mail.me.com", port: 993 };
export const STOP_WORDS = /\b(stop|unsubscribe|remove me|take me off|do not (contact|email))\b/i;
const CODE = /^[a-z0-9]{6,12}$/;
const IO_TIMEOUT_MS = 30000;
const LOCK_MS = 10 * 60 * 1000;
const FETCH_PER_RUN = 5;

export const DEFAULTS = {
  live: false,
  send_from: "09:30",
  send_until_hour: 16,
  check_minutes: 30, // read the inbox this often
  max_check_age_minutes: 180, // never send unless the inbox was read this recently
  max_failures_per_day: 3,
  spots_left: 10,
};

// ---------- dates (America/Toronto) ----------

export function local(date) {
  const f = new Intl.DateTimeFormat("en-CA", {
    timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  });
  const p = Object.fromEntries(f.formatToParts(date).map((x) => [x.type, x.value]));
  const iso = `${p.year}-${p.month}-${p.day}`;
  const asUtc = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second);
  return { date: iso, hour: +p.hour, minute: +p.minute, weekday: weekday(iso), offsetMin: Math.round((asUtc - date.getTime()) / 60000) };
}

export function weekday(iso) {
  return new Date(`${iso}T12:00:00Z`).getUTCDay(); // 0 Sunday .. 6 Saturday
}

export function addDays(iso, n) {
  const d = new Date(`${iso}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

export function nextWorkingDay(iso) {
  let d = iso;
  while (weekday(d) === 0 || weekday(d) === 6) d = addDays(d, 1);
  return d;
}

export function inPause(cfg, iso) {
  return (cfg.pauses || []).some(([a, b]) => a <= iso && iso <= b);
}

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

export function rfc2822(date) {
  const l = local(date);
  const t = new Date(date.getTime() + l.offsetMin * 60000);
  const pad = (n) => String(n).padStart(2, "0");
  const off = Math.abs(l.offsetMin);
  return `${DAYS[t.getUTCDay()]}, ${pad(t.getUTCDate())} ${MONTHS[t.getUTCMonth()]} ${t.getUTCFullYear()} ` +
    `${pad(t.getUTCHours())}:${pad(t.getUTCMinutes())}:${pad(t.getUTCSeconds())} ${l.offsetMin < 0 ? "-" : "+"}${pad(Math.floor(off / 60))}${pad(off % 60)}`;
}

function imapDate(iso) {
  const [y, m, d] = iso.split("-");
  return `${d}-${MONTHS[+m - 1]}-${y}`;
}

// ---------- the sequence (same rules as outreach.py) ----------

const CLOSED = new Set(["replied", "stopped", "bounced", "done", "sending", "failed"]);

// Who is due today: follow-ups first, then first emails, within the daily limits.
export function dueLeads(cfg, leads, dnc, today) {
  const offsets = cfg.day_offsets;
  const fresh = [];
  const follow = [];
  for (const r of leads) {
    if (dnc.has(r.email) || CLOSED.has(r.status)) continue;
    const step = Number(r.step);
    if (step === 0 && r.status === "new" && r.email) fresh.push(r);
    else if (step >= 1 && step < offsets.length && r.next_due && r.next_due <= today) follow.push(r);
  }
  const sentNew = leads.filter((r) => r.last_sent === today && Number(r.step) === 1).length;
  const sentFollow = leads.filter((r) => r.last_sent === today && Number(r.step) > 1).length;
  return {
    follow: follow.slice(0, Math.max(0, cfg.max_followups_per_day - sentFollow)),
    fresh: fresh.slice(0, Math.max(0, cfg.max_new_per_day - sentNew)),
  };
}

export function queue(cfg, leads, dnc, today) {
  const { follow, fresh } = dueLeads(cfg, leads, dnc, today);
  return [...follow.map((r) => [r, Number(r.step) + 1]), ...fresh.map((r) => [r, 1])];
}

// After email `lead.step` went out today: when the next one is due. Keeps the planned
// gap after a late send (pause, missed day), so follow-ups never bunch up.
export function scheduleNext(cfg, lead, today) {
  const step = Number(lead.step);
  const offsets = cfg.day_offsets;
  if (step >= offsets.length) {
    lead.status = "done";
    lead.next_due = "";
    return;
  }
  const first = lead.thread_id.includes("|") ? lead.thread_id.split("|")[1] : today;
  const gap = step >= 1 ? offsets[step] - offsets[step - 1] : offsets[step];
  const a = addDays(first, offsets[step]);
  const b = addDays(today, gap);
  lead.next_due = nextWorkingDay(a > b ? a : b);
}

export function render(cfg, template, lead) {
  const values = {
    first_name: (lead.first_name || "").trim() || "there",
    clinic: (lead.clinic || "").trim(),
    spots_left: String(cfg.spots_left ?? 10),
    video_link: lead.code ? `${SITE}/d/${lead.code}` : cfg.video_link,
    booking_link: lead.code ? `${SITE}/b/${lead.code}` : cfg.booking_link,
    mailing_address: cfg.mailing_address,
    from_name: cfg.from_name,
    from_email: cfg.from_email,
  };
  let text = template.replace(/\r\n/g, "\n");
  for (const [k, v] of Object.entries(values)) text = text.split(`{${k}}`).join(v);
  const nl = text.indexOf("\n");
  const first = nl < 0 ? text : text.slice(0, nl);
  const body = nl < 0 ? "" : text.slice(nl + 1).replace(/^\n+/, "");
  return { subject: first.replace(/^Subject:/, "").trim(), body };
}

// ---------- MIME ----------

const enc = new TextEncoder();

export function qp(text) {
  return text.replace(/\r\n/g, "\n").split("\n").map((line) => {
    const bytes = enc.encode(line);
    const out = [];
    let cur = "";
    bytes.forEach((b, i) => {
      const plain = (b >= 33 && b <= 126 && b !== 61) || ((b === 32 || b === 9) && i < bytes.length - 1);
      const tok = plain ? String.fromCharCode(b) : `=${b.toString(16).toUpperCase().padStart(2, "0")}`;
      if (cur.length + tok.length > 75) {
        out.push(`${cur}=`);
        cur = "";
      }
      cur += tok;
    });
    out.push(cur);
    return out.join("\r\n");
  }).join("\r\n");
}

function b64(str) {
  let bin = "";
  for (const b of enc.encode(str)) bin += String.fromCharCode(b);
  return btoa(bin);
}

export function encodeHeader(value) {
  if (!/[^\x20-\x7e]/.test(value)) return value;
  const words = [];
  let chunk = "";
  for (const ch of value) {
    if (enc.encode(chunk + ch).length > 45) {
      words.push(chunk);
      chunk = "";
    }
    chunk += ch;
  }
  if (chunk) words.push(chunk);
  return words.map((w) => `=?utf-8?b?${b64(w)}?=`).join("\r\n ");
}

function displayAddress(name, address) {
  if (/^[\w .'-]*$/.test(name)) return name ? `${name} <${address}>` : address;
  return `${encodeHeader(name)} <${address}>`;
}

export function newMessageId(cfg, now, random) {
  const domain = cfg.from_email.split("@")[1];
  const rand = Array.from({ length: 16 }, () => "abcdefghijklmnopqrstuvwxyz0123456789"[Math.floor(random() * 36)]).join("");
  return `<${now.getTime()}.${rand}@${domain}>`;
}

export function buildMessage(cfg, templates, lead, step, now, random) {
  const { subject, body } = render(cfg, templates[step], lead);
  const messageId = newMessageId(cfg, now, random);
  const headers = [
    `From: ${displayAddress(cfg.from_name, cfg.from_email)}`,
    `To: ${lead.email}`,
    `Subject: ${encodeHeader(step === 1 ? subject : `Re: ${subject}`)}`,
    `Date: ${rfc2822(now)}`,
    `Message-ID: ${messageId}`,
    `List-Unsubscribe: <mailto:${cfg.from_email}?subject=stop>`,
  ];
  const ids = (lead.message_ids || "").split(/\s+/).filter(Boolean);
  if (step > 1 && ids.length) {
    headers.push(`In-Reply-To: ${ids[ids.length - 1]}`);
    headers.push(`References: ${ids.join("\r\n ")}`);
  }
  headers.push("MIME-Version: 1.0", 'Content-Type: text/plain; charset="utf-8"', "Content-Transfer-Encoding: quoted-printable");
  return { raw: `${headers.join("\r\n")}\r\n\r\n${qp(body)}\r\n`, messageId, subject };
}

// ---------- sockets ----------

function withTimeout(promise, ms, what) {
  let t;
  return Promise.race([promise, new Promise((_, no) => { t = setTimeout(() => no(new Error(`timed out: ${what}`)), ms); })])
    .finally(() => clearTimeout(t));
}

// Reads lines and literals as binary strings (one char per byte).
class Reader {
  constructor(readable) {
    this.reader = readable.getReader();
    this.buf = "";
  }
  async more(what) {
    const { value, done } = await withTimeout(this.reader.read(), IO_TIMEOUT_MS, what);
    if (done) throw new Error(`connection closed: ${what}`);
    let s = "";
    for (let i = 0; i < value.length; i += 8192) s += String.fromCharCode(...value.subarray(i, i + 8192));
    this.buf += s;
  }
  async line(what = "line") {
    let i;
    while ((i = this.buf.indexOf("\r\n")) < 0) await this.more(what);
    const l = this.buf.slice(0, i);
    this.buf = this.buf.slice(i + 2);
    return l;
  }
  async bytes(n, what = "literal") {
    while (this.buf.length < n) await this.more(what);
    const s = this.buf.slice(0, n);
    this.buf = this.buf.slice(n);
    return s;
  }
  release() {
    try { this.reader.releaseLock(); } catch { /* already released */ }
  }
}

function binBytes(s) {
  const u = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) u[i] = s.charCodeAt(i) & 255;
  return u;
}

class Conn {
  constructor(socket) {
    this.socket = socket;
    this.rd = new Reader(socket.readable);
    this.w = socket.writable.getWriter();
  }
  write(text) {
    return withTimeout(this.w.write(binBytes(text)), IO_TIMEOUT_MS, "write");
  }
  upgrade() {
    this.rd.release();
    this.w.releaseLock();
    const tls = this.socket.startTls();
    this.extra = this.socket;
    this.socket = tls;
    this.rd = new Reader(tls.readable);
    this.w = tls.writable.getWriter();
  }
  async close() {
    for (const s of [this.socket, this.extra]) {
      try { if (s) await withTimeout(s.close(), 5000, "close"); } catch { /* closing anyway */ }
    }
  }
}

// ---------- SMTP ----------

export class SmtpError extends Error {
  constructor(message, stage, code) {
    super(message);
    this.stage = stage; // where it failed; "data-sent" means iCloud may have taken the email
    this.code = code;
  }
}

async function smtpReply(c, stage) {
  const lines = [];
  for (;;) {
    const l = await c.rd.line(`smtp ${stage}`);
    lines.push(l);
    if (!/^\d{3}-/.test(l)) break;
  }
  const last = lines[lines.length - 1];
  return { code: Number(last.slice(0, 3)), text: lines.join(" | ") };
}

async function smtpStep(c, stage, command, ok) {
  if (command !== null) await c.write(`${command}\r\n`);
  const r = await smtpReply(c, stage);
  if (!ok.includes(r.code)) throw new SmtpError(`${stage}: ${r.text}`, stage, r.code);
  return r;
}

export function dotStuff(raw) {
  return raw.replace(/\r\n\./g, "\r\n..").replace(/^\./, "..");
}

// Sends one email. Throws SmtpError; only stage "data-sent" leaves it unknown whether
// iCloud took the email.
export async function smtpSend(connect, { user, pass, from, to, raw }) {
  let stage = "connect";
  let c;
  try {
    c = new Conn(connect(SMTP, { secureTransport: "starttls" }));
    await smtpStep(c, stage, null, [220]);
    stage = "ehlo";
    await smtpStep(c, stage, "EHLO dentory.ca", [250]);
    stage = "starttls";
    await smtpStep(c, stage, "STARTTLS", [220]);
    c.upgrade();
    stage = "ehlo-tls";
    await smtpStep(c, stage, "EHLO dentory.ca", [250]);
    stage = "auth";
    await smtpStep(c, stage, `AUTH PLAIN ${b64(`\u0000${user}\u0000${pass}`)}`, [235]);
    stage = "mail";
    await smtpStep(c, stage, `MAIL FROM:<${from}>`, [250]);
    stage = "rcpt";
    await smtpStep(c, stage, `RCPT TO:<${to}>`, [250, 251]);
    stage = "data";
    await smtpStep(c, stage, "DATA", [354]);
    // The body is ASCII (quoted-printable, encoded headers), so a char is a byte.
    await c.write(`${dotStuff(raw.endsWith("\r\n") ? raw : `${raw}\r\n`)}.\r\n`);
    stage = "data-sent";
    await smtpStep(c, stage, null, [250]);
    stage = "quit";
    try { await smtpStep(c, stage, "QUIT", [221]); } catch { /* the email went out; a failed goodbye does not matter */ }
  } catch (e) {
    if (e instanceof SmtpError) throw e;
    throw new SmtpError(`${stage}: ${e.message}`, stage, 0);
  } finally {
    if (c) await c.close();
  }
}

// ---------- IMAP ----------

function quote(s) {
  return `"${String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"')}"`;
}

class Imap {
  constructor(connect) {
    this.c = new Conn(connect(IMAP, { secureTransport: "on" }));
    this.n = 0;
  }
  async greet() {
    const l = await this.c.rd.line("imap greeting");
    if (!/^\* (OK|PREAUTH)/i.test(l)) throw new Error(`imap greeting: ${l}`);
  }
  // Returns untagged responses as { text, literals }.
  async cmd(command, literal) {
    const tag = `a${++this.n}`;
    const out = [];
    await this.c.write(`${tag} ${command}\r\n`);
    for (;;) {
      let l = await this.c.rd.line(`imap ${command.split(" ")[0]}`);
      if (l.startsWith("+") && literal !== undefined) {
        await this.c.write(`${literal}\r\n`);
        literal = undefined;
        continue;
      }
      if (l.startsWith(`${tag} `)) {
        if (!/^\S+ OK/i.test(l)) throw new Error(`imap ${command.split(" ")[0]}: ${l}`);
        return out;
      }
      const item = { text: "", literals: [] };
      let m;
      while ((m = /\{(\d+)\}$/.exec(l))) {
        item.text += l;
        item.literals.push(await this.c.rd.bytes(Number(m[1])));
        l = await this.c.rd.line("imap literal tail");
      }
      item.text += l;
      out.push(item);
    }
  }
  async login(user, pass) {
    await this.greet();
    await this.cmd(`LOGIN ${quote(user)} ${quote(pass)}`);
  }
  async logout() {
    try { await this.cmd("LOGOUT"); } catch { /* closing anyway */ }
    await this.c.close();
  }
}

export async function imapAppend(connect, { user, pass }, raws) {
  const imap = new Imap(connect);
  try {
    await imap.login(user, pass);
    for (const raw of raws) await imap.cmd(`APPEND "Sent Messages" (\\Seen) {${raw.length}}`, raw);
  } finally {
    await imap.logout();
  }
}

// Reads new inbox messages (read-only, nothing marked read). Returns raw messages in UID order.
export async function imapFetchNew(connect, { user, pass }, { uidvalidity, lastUid, since, max }) {
  const imap = new Imap(connect);
  try {
    await imap.login(user, pass);
    const sel = await imap.cmd("EXAMINE INBOX");
    const uv = (sel.map((x) => /\[UIDVALIDITY (\d+)\]/i.exec(x.text)).find(Boolean) || [])[1] || "";
    const fresh = !lastUid || String(uv) !== String(uidvalidity);
    const search = await imap.cmd(fresh ? `UID SEARCH SINCE ${imapDate(since)}` : `UID SEARCH UID ${Number(lastUid) + 1}:*`);
    const uids = search
      .filter((x) => /^\* SEARCH/i.test(x.text))
      .flatMap((x) => x.text.replace(/^\* SEARCH/i, "").trim().split(/\s+/).filter(Boolean).map(Number))
      .filter((u) => fresh || u > Number(lastUid))
      .sort((a, b) => a - b);
    const messages = [];
    for (const uid of uids.slice(0, max)) {
      const r = await imap.cmd(`UID FETCH ${uid} (BODY.PEEK[]<0.40000>)`);
      const lit = r.flatMap((x) => x.literals)[0] || "";
      messages.push({ uid, raw: lit });
    }
    return { uidvalidity: uv, messages, remaining: Math.max(0, uids.length - max) };
  } finally {
    await imap.logout();
  }
}

// ---------- reading a message ----------

function decodeBytes(bytes, charset) {
  try {
    return new TextDecoder(charset || "utf-8").decode(bytes);
  } catch {
    return new TextDecoder("utf-8").decode(bytes);
  }
}

function unqp(s) {
  const t = s.replace(/=\r?\n/g, "");
  const out = [];
  for (let i = 0; i < t.length; i++) {
    if (t[i] === "=" && /^[0-9A-Fa-f]{2}$/.test(t.slice(i + 1, i + 3))) {
      out.push(parseInt(t.slice(i + 1, i + 3), 16));
      i += 2;
    } else out.push(t.charCodeAt(i) & 255);
  }
  return new Uint8Array(out);
}

function unb64(s) {
  try {
    return binBytes(atob(s.replace(/[^A-Za-z0-9+/=]/g, "")));
  } catch {
    return new Uint8Array();
  }
}

export function decodeWords(value) {
  return (value || "").replace(/=\?([^?]+)\?([bqBQ])\?([^?]*)\?=(\s+(?==\?))?/g, (_, cs, kind, data) => {
    const bytes = kind.toUpperCase() === "B" ? unb64(data) : unqp(data.replace(/_/g, " "));
    return decodeBytes(bytes, cs);
  });
}

function splitMessage(bin) {
  const m = /\r?\n\r?\n/.exec(bin);
  const head = m ? bin.slice(0, m.index) : bin;
  const body = m ? bin.slice(m.index + m[0].length) : "";
  const headers = {};
  for (const line of head.replace(/\r?\n[ \t]+/g, " ").split(/\r?\n/)) {
    const i = line.indexOf(":");
    if (i <= 0) continue;
    const k = line.slice(0, i).trim().toLowerCase();
    if (!(k in headers)) headers[k] = line.slice(i + 1).trim();
  }
  return { headers, body };
}

function param(value, name) {
  const m = new RegExp(`${name}\\s*=\\s*("([^"]*)"|[^;\\s]+)`, "i").exec(value || "");
  return m ? (m[2] !== undefined ? m[2] : m[1]) : "";
}

// Text parts as [{ type, text }], at most a few levels deep.
function textParts(part, depth = 0) {
  const ct = (part.headers["content-type"] || "text/plain").toLowerCase();
  const type = ct.split(";")[0].trim();
  if (type.startsWith("multipart/") && depth < 4) {
    const boundary = param(part.headers["content-type"], "boundary");
    if (!boundary) return [];
    const pieces = part.body.split(`--${boundary}`).slice(1);
    return pieces
      .filter((p) => !p.startsWith("--"))
      .flatMap((p) => textParts(splitMessage(p.replace(/^\r?\n/, "")), depth + 1));
  }
  if (!(type.startsWith("text/") || type === "message/delivery-status")) return [];
  const cte = (part.headers["content-transfer-encoding"] || "").toLowerCase();
  const bytes = cte.includes("base64") ? unb64(part.body) : cte.includes("quoted") ? unqp(part.body) : binBytes(part.body);
  return [{ type, text: decodeBytes(bytes, param(part.headers["content-type"], "charset")) }];
}

export function readMessage(bin) {
  const msg = splitMessage(bin);
  const parts = textParts(msg);
  let plain = parts.filter((p) => p.type === "text/plain").map((p) => p.text).join("\n");
  if (!plain) {
    plain = parts.filter((p) => p.type === "text/html").map((p) => p.text.replace(/<br\s*\/?>|<\/p>|<\/div>/gi, "\n").replace(/<[^>]+>/g, "").replace(/&nbsp;/g, " ")).join("\n");
  }
  const addr = (v) => {
    const m = /<([^>]+)>/.exec(v || "");
    return (m ? m[1] : (v || "").trim()).toLowerCase();
  };
  return {
    from: addr(decodeWords(msg.headers.from)),
    subject: decodeWords(msg.headers.subject || ""),
    refs: `${msg.headers["in-reply-to"] || ""} ${msg.headers.references || ""}`.split(/\s+/).filter(Boolean),
    plain,
    all: parts.map((p) => p.text).join("\n"),
  };
}

// What one inbox message means for the leads: [{ lead, change: "bounced"|"stopped"|"replied", extraDnc }].
export function classify(m, leads) {
  const byEmail = new Map(leads.filter((r) => r.email).map((r) => [r.email, r]));
  if (/^(mailer-daemon|postmaster)/.test(m.from)) {
    const body = m.all.toLowerCase();
    return leads.filter((r) => r.email && r.status !== "bounced" && body.includes(r.email)).map((lead) => ({ lead, change: "bounced" }));
  }
  let lead = byEmail.get(m.from);
  if (!lead) {
    const byId = new Map();
    for (const r of leads) for (const id of (r.message_ids || "").split(/\s+/).filter(Boolean)) byId.set(id, r);
    lead = m.refs.map((x) => byId.get(x)).find(Boolean);
  }
  if (!lead || lead.status === "replied" || lead.status === "stopped") return [];
  const firstLines = m.plain.split(/\r?\n/).slice(0, 8).filter((l) => !l.startsWith(">")).join("\n");
  if (STOP_WORDS.test(firstLines) || STOP_WORDS.test(m.subject)) {
    return [{ lead, change: "stopped", extraDnc: m.from !== lead.email ? m.from : "" }];
  }
  return [{ lead, change: "replied" }];
}

// ---------- state (D1) ----------

const LEAD_COLS = ["status", "step", "last_sent", "next_due", "thread_id", "message_ids", "notes", "sending_since", "prev_status"];

class State {
  constructor(env, deps) {
    this.db = env.DB;
    this.env = env;
    this.deps = deps;
  }
  nowIso() {
    return this.deps.now().toISOString();
  }
  async get(key, fallback = "") {
    const r = await this.db.prepare("SELECT value FROM settings WHERE key = ?").bind(key).first();
    return r ? r.value : fallback;
  }
  async set(key, value) {
    await this.db.prepare("INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value").bind(key, String(value)).run();
  }
  async log(msg) {
    console.log(msg);
    await this.db.prepare("INSERT INTO log (at, msg) VALUES (?, ?)").bind(this.nowIso(), msg).run();
  }
  async config() {
    const cfg = { ...DEFAULTS, ...JSON.parse((await this.get("config")) || "{}") };
    for (const k of ["from_name", "from_email", "mailing_address", "video_link", "booking_link", "day_offsets", "max_new_per_day", "max_followups_per_day"]) {
      if (cfg[k] === undefined || cfg[k] === "") throw new Error(`config is missing ${k}`);
    }
    return cfg;
  }
  async leads() {
    const { results } = await this.db.prepare("SELECT * FROM leads ORDER BY ord").all();
    return results.map((r) => ({ ...r, email: String(r.email || "").trim().toLowerCase(), step: Number(r.step) }));
  }
  async dnc() {
    const { results } = await this.db.prepare("SELECT email FROM dnc").all();
    return new Set(results.map((r) => String(r.email).trim().toLowerCase()));
  }
  async templates() {
    const { results } = await this.db.prepare("SELECT step, body FROM templates").all();
    return Object.fromEntries(results.map((r) => [Number(r.step), r.body]));
  }
  async save(lead) {
    await this.db.prepare(`UPDATE leads SET ${LEAD_COLS.map((c) => `${c} = ?`).join(", ")} WHERE id = ?`)
      .bind(...LEAD_COLS.map((c) => lead[c] ?? ""), lead.id).run();
  }
  // Marks the lead as being sent, only if nobody else changed it since it was read.
  async claim(lead) {
    const r = await this.db.prepare("UPDATE leads SET status = 'sending', prev_status = status, sending_since = ? WHERE id = ? AND status = ? AND step = ?")
      .bind(this.nowIso(), lead.id, lead.status, lead.step).run();
    return r.meta.changes === 1;
  }
  async addDnc(email, reason, today) {
    await this.db.prepare("INSERT OR IGNORE INTO dnc (email, reason, date) VALUES (?, ?, ?)").bind(email.toLowerCase(), reason, today).run();
    await this.log(`do-not-contact ${email} (${reason})`);
  }
  async lock() {
    const now = this.deps.now().getTime();
    const r = await this.db.prepare("UPDATE settings SET value = ? WHERE key = 'lock' AND CAST(value AS INTEGER) < ?").bind(String(now + LOCK_MS), now).run();
    return r.meta.changes === 1;
  }
  async unlock() {
    await this.db.prepare("UPDATE settings SET value = '0' WHERE key = 'lock'").run();
  }
}

// Funnel counts on dentory.ca, the same KV format as dentory-web's record().
export async function report(env, code, event, now) {
  if (!env.OUTREACH || !CODE.test(code || "")) return;
  try {
    const key = `c:${code}`;
    const cur = JSON.parse((await env.OUTREACH.get(key)) || "{}");
    cur[event] = [...(cur[event] || []), now.getTime()].slice(-25);
    await env.OUTREACH.put(key, JSON.stringify(cur));
  } catch (e) {
    console.log(`funnel: could not report ${event} for ${code}: ${e}`);
  }
}

function credentials(env) {
  const user = (env.ICLOUD_USER || "").trim();
  const pass = (env.ICLOUD_APP_PASSWORD || "").trim();
  return user && pass ? { user, pass } : null;
}

// ---------- one run ----------

export async function tick(env, deps) {
  const st = new State(env, deps);
  if (!(await st.lock())) return "locked";
  try {
    return await step(env, deps, st);
  } catch (e) {
    await st.log(`run failed: ${e && e.stack ? e.stack.split("\n").slice(0, 3).join(" ") : e}`);
    return "error";
  } finally {
    await st.unlock();
  }
}

async function step(env, deps, st) {
  const cfg = await st.config();
  if (cfg.enabled === false) return "disabled";
  const now = deps.now();
  const l = local(now);
  const today = l.date;
  const creds = credentials(env);

  // A test email a thread asked for (settings test_to, test_step): never a clinic.
  const testTo = await st.get("test_to");
  if (testTo) {
    await st.set("test_to", "");
    if (!creds) return st.log("test: no iCloud credentials set").then(() => "test-skipped");
    return runTest(env, deps, st, cfg, creds, testTo, Number(await st.get("test_step", "1")) || 1);
  }
  if (cfg.live && !creds) {
    if ((await st.get("warned_no_creds")) !== today) {
      await st.set("warned_no_creds", today);
      await st.log("not sending: the Worker has no iCloud credentials (ICLOUD_USER, ICLOUD_APP_PASSWORD)");
    }
    return "no-credentials";
  }

  // 1. File sent emails in Sent Messages.
  if (cfg.live) {
    const { results: pending } = await st.db.prepare("SELECT message_id, raw FROM outbox ORDER BY at LIMIT 5").all();
    if (pending.length) {
      try {
        await imapAppend(deps.connect, creds, pending.map((p) => p.raw));
        for (const p of pending) await st.db.prepare("DELETE FROM outbox WHERE message_id = ?").bind(p.message_id).run();
      } catch (e) {
        await st.log(`could not file ${pending.length} email(s) in Sent Messages: ${e.message}`);
        // Give up on ones older than a day so a broken folder never blocks sending.
        await st.db.prepare("DELETE FROM outbox WHERE at < ?").bind(new Date(now.getTime() - 86400000).toISOString()).run();
      }
      return "filed";
    }
  }

  // 2. Read the inbox: replies, stop requests, bounces.
  const leads = await st.leads();
  const sentDates = leads.map((r) => r.last_sent).filter(Boolean).sort();
  if (cfg.live && sentDates.length) {
    const last = Date.parse((await st.get("last_check_at")) || "1970-01-01T00:00:00Z");
    const backlog = (await st.get("inbox_backlog")) === "1";
    if (backlog || now.getTime() - last >= cfg.check_minutes * 60000) {
      await st.set("last_check_at", now.toISOString());
      await checkInbox(env, deps, st, cfg, creds, leads, sentDates[0], today);
      return "checked";
    }
  }

  // 3. Send one email, if one is due.
  return sendOne(env, deps, st, cfg, creds, leads, now, l);
}

async function checkInbox(env, deps, st, cfg, creds, leads, firstSent, today) {
  let got;
  try {
    got = await imapFetchNew(deps.connect, creds, {
      uidvalidity: await st.get("imap_uidvalidity"),
      lastUid: await st.get("imap_last_uid"),
      since: (await st.get("imap_since")) || firstSent, // set at the switch: the Mac's last inbox check
      max: FETCH_PER_RUN,
    });
  } catch (e) {
    await st.log(`check: failed (${e.message})`);
    return;
  }
  let changed = 0;
  const now = deps.now();
  for (const { uid, raw } of got.messages) {
    for (const { lead, change, extraDnc } of classify(readMessage(raw), leads)) {
      if (lead.status === "sending") {
        await st.log(`check: ${change} for ${lead.email} arrived while an email to them was in flight; recorded in notes only`);
        lead.notes = `${lead.notes ? `${lead.notes}; ` : ""}${change} ${today}`;
        await st.save(lead);
        continue;
      }
      lead.status = change;
      lead.next_due = "";
      await st.save(lead);
      await report(env, lead.code, change, now);
      if (change === "bounced") await st.log(`bounce ${lead.email} (${lead.clinic})`);
      if (change === "stopped") {
        await st.addDnc(lead.email, "asked to stop", today);
        if (extraDnc) await st.addDnc(extraDnc, "asked to stop", today);
      }
      if (change === "replied") await st.log(`REPLY from ${lead.email} (${lead.clinic})`);
      changed++;
    }
    await st.set("imap_last_uid", uid);
  }
  await st.set("imap_uidvalidity", got.uidvalidity);
  await st.set("inbox_backlog", got.remaining > 0 ? "1" : "0");
  await st.set("last_ok_check_at", now.toISOString());
  await st.log(`check: ${got.messages.length} message(s) read, ${changed} lead(s) updated${got.remaining ? `, ${got.remaining} more next run` : ""}`);
}

function inWindow(cfg, l) {
  const [h, m] = String(cfg.send_from).split(":").map(Number);
  const mins = l.hour * 60 + l.minute;
  return mins >= h * 60 + (m || 0) && l.hour < cfg.send_until_hour;
}

async function sendOne(env, deps, st, cfg, creds, leads, now, l) {
  const today = l.date;
  if (cfg.start_date && today < cfg.start_date) return "before-start";
  if (l.weekday === 0 || l.weekday === 6 || inPause(cfg, today)) return "weekend-or-pause";
  if (!inWindow(cfg, l)) return "outside-window";
  if (now.getTime() < Date.parse((await st.get("next_send_at")) || "1970-01-01T00:00:00Z")) return "waiting";
  const fails = (await st.get("failures")).split(":");
  if (fails[0] === today && Number(fails[1]) >= cfg.max_failures_per_day) return "stopped-for-today";

  const dnc = await st.dnc();
  const q = queue(cfg, leads, dnc, today);
  if (!cfg.live) {
    if (q.length && (await st.get("dry_run_date")) !== today) {
      await st.set("dry_run_date", today);
      await st.log(`dry run ${today}: would send ${q.map(([r, s]) => `email${s} ${r.id}`).join(", ")}`);
    }
    return "dry-run";
  }
  if (!q.length) return "nothing-due";
  // Once anything has gone out, a reply or stop could be waiting: the inbox must be fresh.
  const lastOk = Date.parse((await st.get("last_ok_check_at")) || "1970-01-01T00:00:00Z");
  if (leads.some((r) => r.last_sent) && now.getTime() - lastOk > cfg.max_check_age_minutes * 60000) {
    if ((await st.get("warned_stale_check")) !== today) {
      await st.set("warned_stale_check", today);
      await st.log(`not sending: the inbox has not been read since ${new Date(lastOk).toISOString()}, so a reply or stop could be missed`);
    }
    return "inbox-stale";
  }

  const [lead, stepNo] = q[0];
  const templates = await st.templates();
  if (!templates[stepNo]) throw new Error(`no template email${stepNo}`);
  const msg = buildMessage(cfg, templates, lead, stepNo, now, deps.random);
  if (!(await st.claim(lead))) return "claimed-elsewhere";

  try {
    await smtpSend(deps.connect, { ...creds, from: cfg.from_email, to: lead.email, raw: msg.raw });
  } catch (e) {
    if (e.stage === "data-sent") {
      // iCloud may have taken it: never send this one again by itself.
      lead.notes = `${lead.notes ? `${lead.notes}; ` : ""}email${stepNo} unknown ${today} ${msg.messageId}`;
      await st.db.prepare("UPDATE leads SET notes = ? WHERE id = ?").bind(lead.notes, lead.id).run();
      await st.log(`CHECK: email${stepNo} to ${lead.email} (${lead.clinic}) may or may not have gone (${e.message}); left as "sending" for a person to resolve`);
    } else if (e.stage === "rcpt" && e.code >= 500) {
      await st.db.prepare("UPDATE leads SET status = 'failed', sending_since = '', notes = ? WHERE id = ?")
        .bind(`${lead.notes ? `${lead.notes}; ` : ""}refused ${today}: ${e.message}`.slice(0, 500), lead.id).run();
      await st.log(`FAILED email${stepNo} to ${lead.email} (${lead.clinic}): address refused, ${e.message}`);
    } else {
      await st.db.prepare("UPDATE leads SET status = prev_status, sending_since = '' WHERE id = ? AND status = 'sending'").bind(lead.id).run();
      const count = fails[0] === today ? Number(fails[1]) + 1 : 1;
      await st.set("failures", `${today}:${count}`);
      await st.set("next_send_at", new Date(now.getTime() + 60000).toISOString());
      await st.log(`FAILED email${stepNo} to ${lead.email} (${lead.clinic}): ${e.message}${count >= cfg.max_failures_per_day ? `; ${count} failures today, no more sends until tomorrow` : ""}`);
    }
    return "failed";
  }

  lead.message_ids = `${lead.message_ids || ""} ${msg.messageId}`.trim();
  if (stepNo === 1) lead.thread_id = `${msg.messageId}|${today}`;
  lead.step = stepNo;
  lead.status = "active";
  lead.last_sent = today;
  lead.sending_since = "";
  lead.prev_status = "";
  scheduleNext(cfg, lead, today);
  await st.save(lead);
  const gap = cfg.min_gap_seconds + Math.floor(deps.random() * (cfg.max_gap_seconds - cfg.min_gap_seconds + 1));
  await st.set("next_send_at", new Date(now.getTime() + gap * 1000).toISOString());
  await st.db.prepare("INSERT INTO sends (at, lead_id, email, step, message_id, live) VALUES (?, ?, ?, ?, ?, 1)")
    .bind(now.toISOString(), lead.id, lead.email, stepNo, msg.messageId).run();
  await st.db.prepare("INSERT OR IGNORE INTO outbox (message_id, raw, at) VALUES (?, ?, ?)").bind(msg.messageId, msg.raw, now.toISOString()).run();
  await st.log(`sent email${stepNo} to ${lead.email} (${lead.clinic})`);
  await report(env, lead.code, `sent${stepNo}`, now);
  return "sent";
}

async function runTest(env, deps, st, cfg, creds, to, stepNo) {
  const now = deps.now();
  const templates = await st.templates();
  const sample = (await st.leads()).find((r) => r.status === "new") || { clinic: "Sample Dental", first_name: "", message_ids: "" };
  const lead = { ...sample, email: to.toLowerCase(), message_ids: "", code: "test0001" };
  const msg = buildMessage(cfg, templates, lead, stepNo, now, deps.random);
  try {
    await smtpSend(deps.connect, { ...creds, from: cfg.from_email, to: lead.email, raw: msg.raw });
  } catch (e) {
    await st.log(`test email${stepNo} to ${to} FAILED: ${e.message}`);
    return "test-failed";
  }
  await st.db.prepare("INSERT INTO sends (at, lead_id, email, step, message_id, live) VALUES (?, 'test', ?, ?, ?, 2)").bind(now.toISOString(), lead.email, stepNo, msg.messageId).run();
  let filed = "filed in Sent Messages";
  try {
    await imapAppend(deps.connect, creds, [msg.raw]);
  } catch (e) {
    filed = `not filed in Sent Messages (${e.message})`;
  }
  await st.log(`test email${stepNo} to ${to} sent (sample clinic ${lead.clinic}), ${filed}`);
  return "test-sent";
}
