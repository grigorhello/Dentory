// Test doubles for sender.js under node 22: D1 on node:sqlite, KV on a Map, cloudflare:sockets
// on node:net, and fake iCloud SMTP and IMAP servers (plain TCP; STARTTLS is a no-op here).
import { DatabaseSync } from "node:sqlite";
import net from "node:net";
import { readFileSync } from "node:fs";

export function d1(schemaPath = new URL("./schema.sql", import.meta.url)) {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(schemaPath, "utf8"));
  const wrap = (sql, args = []) => ({
    bind: (...a) => wrap(sql, a),
    async run() {
      const r = db.prepare(sql).run(...args);
      return { meta: { changes: Number(r.changes) } };
    },
    async all() {
      return { results: db.prepare(sql).all(...args) };
    },
    async first() {
      return db.prepare(sql).get(...args) ?? null;
    },
  });
  return { prepare: (sql) => wrap(sql), raw: db };
}

export function kv() {
  const m = new Map();
  return { get: async (k) => m.get(k) ?? null, put: async (k, v) => { m.set(k, v); }, map: m };
}

// connect() for node: routes iCloud host names to local fake servers.
export function connector(ports, counter = { smtp: 0, imap: 0 }) {
  return (address) => {
    const kind = address.hostname.startsWith("smtp") ? "smtp" : "imap";
    counter[kind]++;
    const sock = net.connect(ports[kind], "127.0.0.1");
    const readable = new ReadableStream({
      start(ctrl) {
        sock.on("data", (d) => ctrl.enqueue(new Uint8Array(d)));
        sock.on("end", () => { try { ctrl.close(); } catch { /* closed */ } });
        sock.on("error", (e) => { try { ctrl.error(e); } catch { /* closed */ } });
      },
    });
    const writable = new WritableStream({ write: (chunk) => new Promise((ok, no) => sock.write(chunk, (e) => (e ? no(e) : ok()))) });
    const s = {
      readable,
      writable,
      opened: Promise.resolve({}),
      startTls: () => s,
      close: async () => { sock.end(); sock.destroy(); },
    };
    return s;
  };
}

function lines(sock, onLine) {
  let buf = "";
  let need = 0;
  let lit = "";
  sock.on("data", (d) => {
    buf += d.toString("latin1");
    for (;;) {
      if (need > 0) {
        const take = buf.slice(0, need);
        lit += take;
        buf = buf.slice(take.length);
        need -= take.length;
        if (need > 0) return;
        const done = onLine.literal(lit);
        lit = "";
        if (done) continue;
      }
      const i = buf.indexOf("\r\n");
      if (i < 0) return;
      const l = buf.slice(0, i);
      buf = buf.slice(i + 2);
      const n = onLine(l);
      if (typeof n === "number") need = n;
    }
  });
}

export function fakeSmtp(opts = {}) {
  const state = { messages: [], user: opts.user || "apple@icloud.com", pass: opts.pass || "app-pass", failAuth: false, dropAfterData: false, rejectRcpt: new Set() };
  const server = net.createServer((sock) => {
    let data = null;
    let msg = {};
    const send = (s) => sock.write(`${s}\r\n`);
    send("220 fake iCloud SMTP");
    lines(sock, (l) => {
      if (data !== null) {
        if (l === ".") {
          msg.raw = data.join("\r\n");
          data = null;
          if (state.dropAfterData) { sock.destroy(); return; }
          state.messages.push(msg);
          send("250 2.0.0 queued");
        } else data.push(l.startsWith("..") ? l.slice(1) : l);
        return;
      }
      const cmd = l.split(" ")[0].toUpperCase();
      if (cmd === "EHLO") send("250-fake\r\n250-STARTTLS\r\n250 AUTH LOGIN PLAIN");
      else if (cmd === "STARTTLS") send("220 2.0.0 Ready to start TLS");
      else if (cmd === "AUTH") {
        const [, user, pass] = Buffer.from(l.split(" ")[2], "base64").toString().split("\u0000");
        if (state.failAuth || user !== state.user || pass !== state.pass) send("535 5.7.8 Authentication failed");
        else send("235 2.7.0 ok");
      } else if (cmd === "MAIL") { msg = { from: l }; send("250 ok"); }
      else if (cmd === "RCPT") {
        const to = /<([^>]+)>/.exec(l)[1];
        if (state.rejectRcpt.has(to)) send("550 5.1.1 no such user");
        else { msg.to = to; send("250 ok"); }
      } else if (cmd === "DATA") { data = []; send("354 go ahead"); }
      else if (cmd === "QUIT") { send("221 bye"); sock.end(); }
      else send("500 what");
    });
  });
  return listen(server, state);
}

export function fakeImap(opts = {}) {
  const state = { inbox: [], appended: [], uidvalidity: 7, down: false, logins: 0, user: opts.user || "apple@icloud.com", pass: opts.pass || "app-pass" };
  const server = net.createServer((sock) => {
    if (state.down) { sock.destroy(); return; }
    const send = (s) => sock.write(`${s}\r\n`);
    let appendTag = null;
    send("* OK fake iCloud IMAP");
    const onLine = (l) => {
      const [tag, cmdRaw, ...rest] = l.split(" ");
      const cmd = (cmdRaw || "").toUpperCase();
      if (cmd === "LOGIN") {
        state.logins++;
        const m = /^"(.*)" "(.*)"$/.exec(rest.join(" "));
        send(m && m[1] === state.user && m[2] === state.pass ? `${tag} OK logged in` : `${tag} NO bad login`);
      } else if (cmd === "EXAMINE") {
        send(`* ${state.inbox.length} EXISTS`);
        send(`* OK [UIDVALIDITY ${state.uidvalidity}] ok`);
        send(`${tag} OK [READ-ONLY] done`);
      } else if (cmd === "UID" && rest[0].toUpperCase() === "SEARCH") {
        let uids;
        if (rest[1].toUpperCase() === "UID") {
          const from = Number(rest[2].split(":")[0]);
          uids = state.inbox.filter((m) => m.uid >= from).map((m) => m.uid);
          if (!uids.length && state.inbox.length) uids = [state.inbox[state.inbox.length - 1].uid]; // n:* quirk
        } else uids = state.inbox.map((m) => m.uid);
        send(`* SEARCH${uids.length ? ` ${uids.join(" ")}` : ""}`);
        send(`${tag} OK search done`);
      } else if (cmd === "UID" && rest[0].toUpperCase() === "FETCH") {
        const m = state.inbox.find((x) => x.uid === Number(rest[1]));
        if (m) {
          const body = Buffer.from(m.raw, "utf8").toString("latin1");
          sock.write(`* 1 FETCH (UID ${m.uid} BODY[]<0> {${body.length}}\r\n`);
          sock.write(Buffer.from(body, "latin1"));
          send(")");
        }
        send(`${tag} OK fetch done`);
      } else if (cmd === "APPEND") {
        appendTag = tag;
        send("+ Ready for literal data");
        return Number(/\{(\d+)\}$/.exec(l)[1]) + 2;
      } else if (cmd === "LOGOUT") {
        send("* BYE");
        send(`${tag} OK bye`);
        sock.end();
      } else send(`${tag} BAD what`);
      return undefined;
    };
    onLine.literal = (lit) => {
      state.appended.push(lit.slice(0, -2));
      send(`${appendTag} OK [APPENDUID 1 1] done`);
      return true;
    };
    lines(sock, onLine);
  });
  return listen(server, state);
}

function listen(server, state) {
  return new Promise((ok) => server.listen(0, "127.0.0.1", () => ok({ state, port: server.address().port, close: () => server.close() })));
}
