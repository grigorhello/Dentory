// Dentory web: serves dentory.ca from site/ and app.dentory.ca from applinks/,
// straight from this repository on GitHub, so a merge to the default branch is a
// deploy. See cloudflare/dentory-web/README.md.

const REPO_RAW = "https://raw.githubusercontent.com/grigorhello/dentory";

const TYPES = {
  html: "text/html; charset=utf-8",
  css: "text/css; charset=utf-8",
  js: "text/javascript; charset=utf-8",
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  webp: "image/webp",
  svg: "image/svg+xml",
  ico: "image/x-icon",
  txt: "text/plain; charset=utf-8",
  pdf: "application/pdf",
  mp4: "video/mp4",
  xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  xml: "application/xml; charset=utf-8",
};

const AASA = "/.well-known/apple-app-site-association";

// Short addresses the app or the listing use. Account's Help opens /help (MS-137).
const ALIASES = { site: { "/help": "/support" } };

// Which folder of the repository a host serves. Any other host (the workers.dev
// preview) serves site/, and applinks/ under /_app/.
function route(host, path) {
  if (host === "www.dentory.ca") return { redirect: `https://dentory.ca${path}` };
  if (host === "app.dentory.ca") return { folder: "applinks", path };
  if (host === "dentory.ca") return { folder: "site", path };
  if (path === "/_app" || path.startsWith("/_app/")) return { folder: "applinks", path: path.slice(5) || "/" };
  return { folder: "site", path };
}

// The repository files a clean path may be, in order. null means not served.
export function candidates(folder, path) {
  if (path.includes("..") || path.includes("//") || /\/[._]/.test(path.replace(AASA, ""))) return null;
  if (folder === "applinks" && path === AASA) return [{ file: AASA, type: "application/json" }];
  const ext = (path.match(/\.([a-z0-9]+)$/i) || [])[1];
  if (ext) {
    const type = TYPES[ext.toLowerCase()];
    return type ? [{ file: path, type }] : null;
  }
  const base = path.replace(/\/+$/, "");
  const html = TYPES.html;
  return base === "" ? [{ file: "/index.html", type: html }] : [{ file: `${base}.html`, type: html }, { file: `${base}/index.html`, type: html }];
}

// A byte range of a file of `size` bytes: { start, end } (inclusive), null to send
// the whole file (no header, or a form we do not serve such as several ranges), or
// "invalid" for 416. Safari plays a video only when this works (it asks bytes=0-1 first).
export function byteRange(header, size) {
  const m = /^bytes=(\d*)-(\d*)$/.exec((header || "").trim());
  if (!m || (m[1] === "" && m[2] === "")) return null;
  let start;
  let end;
  if (m[1] === "") {
    const suffix = Number(m[2]);
    if (suffix === 0) return "invalid";
    start = Math.max(0, size - suffix);
    end = size - 1;
  } else {
    start = Number(m[1]);
    end = m[2] === "" ? size - 1 : Math.min(Number(m[2]), size - 1);
  }
  if (start > end || start >= size) return "invalid";
  return { start, end };
}

// Video goes out whole or as the requested byte range.
async function video(request, upstream, headers) {
  const body = await upstream.arrayBuffer();
  const size = body.byteLength;
  headers.set("accept-ranges", "bytes");
  const range = byteRange(request.headers.get("range"), size);
  if (range === "invalid") return new Response(null, { status: 416, headers: { "content-range": `bytes */${size}`, "accept-ranges": "bytes" } });
  const head = request.method === "HEAD";
  if (!range) {
    headers.set("content-length", String(size));
    return new Response(head ? null : body, { status: 200, headers });
  }
  headers.set("content-range", `bytes ${range.start}-${range.end}/${size}`);
  headers.set("content-length", String(range.end - range.start + 1));
  return new Response(head ? null : body.slice(range.start, range.end + 1), { status: 206, headers });
}

// Outreach tracking (2026-11-29): each clinic in Lucy's outreach emails gets a code.
// /d/<code> opens the demo, /b/<code> the booking page, and both are counted per code
// in the OUTREACH KV namespace, together with what the Mac sender reports (sent,
// replied, stopped, bounced), video plays from the demo page and Cal.com bookings.
// Codes are random and carry no personal data; nothing here identifies a person.
export const CODE = /^[a-z0-9]{6,12}$/;
const BOOKING = "https://cal.com/dentory/demo";
const SENDER_EVENTS = new Set(["sent1", "sent2", "sent3", "sent4", "replied", "stopped", "bounced"]);
const MAX_PER_EVENT = 25;
const WATCH_MARKS = new Set(["25", "50", "75", "100"]);

// Mail scanners open links before people do; their visits are kept but marked.
export function isBot(ua) {
  return !ua || /bot|crawl|spider|preview|scanner|safelinks|proofpoint|mimecast|barracuda|python|curl|wget|headless|go-http|java\//i.test(ua);
}

export async function record(env, code, event, ua) {
  if (!env.OUTREACH || !CODE.test(code || "")) return;
  const key = `c:${code}`;
  const cur = JSON.parse((await env.OUTREACH.get(key)) || "{}");
  const list = cur[event] || [];
  list.push(ua === undefined ? Date.now() : { t: Date.now(), bot: isBot(ua) });
  cur[event] = list.slice(-MAX_PER_EVENT);
  await env.OUTREACH.put(key, JSON.stringify(cur));
}

// The code a Cal.com webhook carries: the booking link passes metadata[clinic].
export function calCode(body) {
  const p = (body && body.payload) || {};
  const c = (p.metadata && p.metadata.clinic) || (p.responses && p.responses.clinic && p.responses.clinic.value) || "";
  return String(c).toLowerCase();
}

async function outreach(request, url, env, ctx) {
  const parts = url.pathname.split("/").filter(Boolean);
  const later = (promise) => (ctx && ctx.waitUntil ? ctx.waitUntil(promise) : promise);
  if (request.method === "GET" && parts.length === 2 && (parts[0] === "d" || parts[0] === "b")) {
    const code = parts[1].toLowerCase();
    if (!CODE.test(code)) return Response.redirect(`${url.origin}${parts[0] === "d" ? "/demo" : "/"}`, 302);
    later(record(env, code, parts[0] === "d" ? "demo" : "book", request.headers.get("user-agent") || ""));
    const to = parts[0] === "d" ? `${url.origin}/demo?c=${code}` : `${BOOKING}?metadata%5Bclinic%5D=${code}`;
    return new Response(null, { status: 302, headers: { location: to, "cache-control": "no-store" } });
  }
  if (request.method !== "POST" || parts[0] !== "o" || parts.length !== 2) return null;
  const text = (await request.text()).slice(0, 20000);
  if (parts[1] === "play") {
    // "<code>" when the video starts, "<code> 25|50|75|100" as it reaches each mark.
    const words = text.trim().toLowerCase().split(/\s+/);
    const [code, mark] = words;
    const event = words.length === 1 ? "play" : words.length === 2 && WATCH_MARKS.has(mark) ? `w${mark}` : null;
    if (event) await record(env, code, event, request.headers.get("user-agent") || "");
    return new Response(null, { status: 204 });
  }
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return new Response(null, { status: 400 });
  }
  if (parts[1] === "event") {
    const code = String(body.code || "").toLowerCase();
    if (!CODE.test(code) || !SENDER_EVENTS.has(body.event)) return new Response(null, { status: 400 });
    await record(env, code, body.event);
    return new Response(null, { status: 204 });
  }
  if (parts[1] === "cal") {
    const code = calCode(body);
    if (CODE.test(code) && /BOOKING_CREATED/.test(String(body.triggerEvent || ""))) await record(env, code, "booked");
    return new Response(null, { status: 204 });
  }
  return new Response(null, { status: 404 });
}

// Pages and downloads counted per day (2026-12-28: the free inventory template), so
// the funnel can show how many people found the page and took the file. People only:
// a visit whose user agent looks like a crawler or a scanner is not counted. Key
// `s:<name>` holds { "<yyyy-mm-dd>": count }, at most 400 days.
export const COUNTED = {
  "/dental-supply-inventory-template": "template-page",
  "/downloads/dental-supply-inventory-template.xlsx": "template-download",
};
const MAX_DAYS = 400;

export async function count(env, name, day) {
  if (!env.OUTREACH) return;
  const key = `s:${name}`;
  const cur = JSON.parse((await env.OUTREACH.get(key)) || "{}");
  cur[day] = (cur[day] || 0) + 1;
  const days = Object.keys(cur).sort();
  for (const d of days.slice(0, Math.max(0, days.length - MAX_DAYS))) delete cur[d];
  await env.OUTREACH.put(key, JSON.stringify(cur));
}

function page(status, title, text) {
  const body = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Dentory · ${title}</title><style>body{font-family:Inter,system-ui,sans-serif;color:#1c1b1a;background:#fffefb;max-width:720px;margin:0 auto;padding:24px;line-height:1.5}a{color:#2457f5}</style></head><body><p><a href="https://dentory.ca/">Dentory</a></p><h1>${title}</h1><p>${text}</p></body></html>`;
  return new Response(body, { status, headers: { "content-type": TYPES.html, "cache-control": "no-store" } });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const r = route(url.hostname, url.pathname);
    if (!r.redirect && r.folder === "site") {
      const tracked = await outreach(request, url, env, ctx);
      if (tracked) return tracked;
    }
    if (request.method !== "GET" && request.method !== "HEAD") return new Response(null, { status: 405, headers: { allow: "GET, HEAD" } });

    if (r.redirect) return Response.redirect(r.redirect + url.search, 301);

    const prefix = url.pathname.slice(0, url.pathname.length - r.path.length);
    const alias = ALIASES[r.folder]?.[r.path.replace(/\/+$/, "")];
    if (alias) return Response.redirect(`${url.origin}${prefix}${alias}${url.search}`, 302);

    // /privacy.html becomes /privacy, so App Store links and the pages agree.
    if (r.path.endsWith(".html")) {
      const clean = r.path.replace(/(index)?\.html$/, "");
      return Response.redirect(`${url.origin}${prefix}${clean}${url.search}`, 301);
    }

    const list = candidates(r.folder, r.path);
    if (!list) return page(404, "Page not found", "This page does not exist.");

    const ref = env.REF || "HEAD";
    const ttl = Number(env.CACHE_SECONDS || 300);
    for (const c of list) {
      const upstream = await fetch(`${REPO_RAW}/${ref}/${r.folder}${c.file}`, { cf: { cacheTtl: ttl, cacheEverything: true } });
      if (upstream.status === 404) continue;
      if (!upstream.ok) return page(502, "Try again in a minute", "The page could not be loaded just now.");
      // A fresh set of headers: GitHub's own (text/plain, nosniff, a sandbox CSP) must not reach the browser.
      const headers = new Headers({ "content-type": c.type, "cache-control": `public, max-age=${ttl}`, "x-content-type-options": "nosniff" });
      if (c.type.startsWith("video/")) return video(request, upstream, headers);
      if (r.folder === "site" && r.path.startsWith("/downloads/")) headers.set("content-disposition", `attachment; filename="${c.file.split("/").pop()}"`);
      const counted = r.folder === "site" && COUNTED[r.path.replace(/\/+$/, "")];
      if (counted && request.method === "GET" && !isBot(request.headers.get("user-agent") || "") && ctx && ctx.waitUntil) {
        ctx.waitUntil(count(env, counted, new Date().toISOString().slice(0, 10)));
      }
      return new Response(request.method === "HEAD" ? null : upstream.body, { status: 200, headers });
    }
    return page(404, "Page not found", "This page does not exist.");
  },
};
