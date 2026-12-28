// node --test cloudflare/dentory-web/worker.test.mjs   (node 22; no network: GitHub is stubbed)
import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { byteRange, candidates, count } from "./worker.js";

test("byteRange", () => {
  assert.deepEqual(byteRange("bytes=0-1", 100), { start: 0, end: 1 });
  assert.deepEqual(byteRange("bytes=10-", 100), { start: 10, end: 99 });
  assert.deepEqual(byteRange("bytes=-10", 100), { start: 90, end: 99 });
  assert.deepEqual(byteRange("bytes=-500", 100), { start: 0, end: 99 });
  assert.deepEqual(byteRange("bytes=50-500", 100), { start: 50, end: 99 });
  assert.equal(byteRange("bytes=100-", 100), "invalid");
  assert.equal(byteRange("bytes=5-2", 100), "invalid");
  assert.equal(byteRange("bytes=-0", 100), "invalid");
  assert.equal(byteRange("bytes=0-1,5-6", 100), null);
  assert.equal(byteRange(null, 100), null);
});

test("candidates", () => {
  assert.deepEqual(candidates("site", "/media/demo.mp4"), [{ file: "/media/demo.mp4", type: "video/mp4" }]);
  assert.equal(candidates("site", "/media/demo.mov"), null);
});

test("video is served whole or by range", async () => {
  const bytes = new Uint8Array(1000).map((_, i) => i % 256);
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (u) => (String(u).endsWith("/site/media/demo.mp4") ? new Response(bytes) : new Response("", { status: 404 }));
  try {
    const get = (range) => worker.fetch(new Request("https://dentory.ca/media/demo.mp4", range ? { headers: { range } } : {}), {});
    let r = await get("bytes=0-1");
    assert.equal(r.status, 206);
    assert.equal(r.headers.get("content-range"), "bytes 0-1/1000");
    assert.equal(r.headers.get("content-type"), "video/mp4");
    assert.deepEqual([...new Uint8Array(await r.arrayBuffer())], [0, 1]);
    r = await get();
    assert.equal(r.status, 200);
    assert.equal(r.headers.get("accept-ranges"), "bytes");
    assert.equal((await r.arrayBuffer()).byteLength, 1000);
    r = await get("bytes=1000-");
    assert.equal(r.status, 416);
    assert.equal(r.headers.get("content-range"), "bytes */1000");
  } finally {
    globalThis.fetch = realFetch;
  }
});

// Outreach tracking: a KV stand-in that keeps values in a Map.
function kv() {
  const m = new Map();
  return { m, get: async (k) => (m.has(k) ? m.get(k) : null), put: async (k, v) => void m.set(k, v) };
}
const human = { "user-agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148" };

test("demo and booking links count per clinic code and redirect", async () => {
  const OUTREACH = kv();
  let r = await worker.fetch(new Request("https://dentory.ca/d/k3x9q2", { headers: human }), { OUTREACH });
  assert.equal(r.status, 302);
  assert.equal(r.headers.get("location"), "https://dentory.ca/demo?c=k3x9q2");
  r = await worker.fetch(new Request("https://dentory.ca/b/K3X9Q2", { headers: { "user-agent": "Mimecast URL scanner" } }), { OUTREACH });
  assert.equal(r.headers.get("location"), "https://cal.com/dentory/demo?metadata%5Bclinic%5D=k3x9q2");
  const saved = JSON.parse(OUTREACH.m.get("c:k3x9q2"));
  assert.equal(saved.demo[0].bot, false);
  assert.equal(saved.book[0].bot, true);
  r = await worker.fetch(new Request("https://dentory.ca/d/no!"), { OUTREACH });
  assert.equal(r.headers.get("location"), "https://dentory.ca/demo");
  assert.equal(OUTREACH.m.size, 1);
});

test("sender events, video plays and Cal.com bookings are recorded", async () => {
  const OUTREACH = kv();
  const post = (path, body) => worker.fetch(new Request(`https://dentory.ca${path}`, { method: "POST", body, headers: human }), { OUTREACH });
  assert.equal((await post("/o/event", JSON.stringify({ code: "abc123", event: "sent1" }))).status, 204);
  assert.equal((await post("/o/event", JSON.stringify({ code: "abc123", event: "hacked" }))).status, 400);
  assert.equal((await post("/o/event", "not json")).status, 400);
  assert.equal((await post("/o/play", "abc123")).status, 204);
  assert.equal((await post("/o/play", "abc123 50")).status, 204);
  assert.equal((await post("/o/play", "abc123 100")).status, 204);
  assert.equal((await post("/o/play", "abc123 33")).status, 204);
  assert.equal((await post("/o/play", "  ABC123   75 ")).status, 204);
  assert.equal((await post("/o/play", "abc123 25 junk")).status, 204);
  assert.equal((await post("/o/play", "no! 25")).status, 204);
  const cal = { triggerEvent: "BOOKING_CREATED", payload: { metadata: { clinic: "abc123" } } };
  assert.equal((await post("/o/cal", JSON.stringify(cal))).status, 204);
  const saved = JSON.parse(OUTREACH.m.get("c:abc123"));
  assert.equal(saved.sent1.length, 1);
  assert.equal(saved.play.length, 1);
  assert.equal(saved.w50.length, 1);
  assert.equal(saved.w100.length, 1);
  assert.equal(saved.w33, undefined);
  assert.equal(saved.w75.length, 1);
  assert.equal(saved.w25, undefined);
  assert.equal(saved.booked.length, 1);
  assert.equal(saved.hacked, undefined);
});
// Writes for one code are read-modify-write, so the demo page sends one beacon at a
// time (its marks are seconds apart); beacons from separate page views can still
// collide and lose one, which the funnel accepts.

test("other POSTs are still refused and pages still load without KV", async () => {
  const r = await worker.fetch(new Request("https://dentory.ca/privacy", { method: "POST", body: "x" }), {});
  assert.equal(r.status, 405);
  const d = await worker.fetch(new Request("https://dentory.ca/d/k3x9q2"), {});
  assert.equal(d.status, 302);
});

test("the inventory template downloads as a file and is counted per day, people only", async () => {
  assert.deepEqual(candidates("site", "/downloads/dental-supply-inventory-template.xlsx"), [
    { file: "/downloads/dental-supply-inventory-template.xlsx", type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" },
  ]);
  assert.deepEqual(candidates("site", "/sitemap.xml"), [{ file: "/sitemap.xml", type: "application/xml; charset=utf-8" }]);
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (u) =>
    /\/site\/(downloads\/dental-supply-inventory-template\.xlsx|dental-supply-inventory-template\.html)$/.test(String(u)) ? new Response("x") : new Response("", { status: 404 });
  try {
    const OUTREACH = kv();
    const waits = [];
    const ctx = { waitUntil: (p) => waits.push(p) };
    const get = (path, headers = human) => worker.fetch(new Request(`https://dentory.ca${path}`, { headers }), { OUTREACH }, ctx);
    let r = await get("/downloads/dental-supply-inventory-template.xlsx");
    assert.equal(r.status, 200);
    assert.equal(r.headers.get("content-disposition"), 'attachment; filename="dental-supply-inventory-template.xlsx"');
    r = await get("/dental-supply-inventory-template");
    assert.equal(r.headers.get("content-type"), "text/html; charset=utf-8");
    assert.equal(r.headers.get("content-disposition"), null);
    await get("/dental-supply-inventory-template", { "user-agent": "Mozilla/5.0 (compatible; Googlebot/2.1)" });
    await worker.fetch(new Request("https://dentory.ca/downloads/dental-supply-inventory-template.xlsx", { method: "HEAD", headers: human }), { OUTREACH }, ctx);
    await Promise.all(waits);
    const day = new Date().toISOString().slice(0, 10);
    assert.deepEqual(JSON.parse(OUTREACH.m.get("s:template-download")), { [day]: 1 });
    assert.deepEqual(JSON.parse(OUTREACH.m.get("s:template-page")), { [day]: 1 });
  } finally {
    globalThis.fetch = realFetch;
  }
});

test("daily counts keep the last 400 days", async () => {
  const OUTREACH = kv();
  const old = {};
  for (let i = 0; i < 400; i++) old[`2025-${String(i).padStart(4, "0")}`] = 1;
  OUTREACH.m.set("s:x", JSON.stringify(old));
  await count({ OUTREACH }, "x", "2026-12-28");
  await count({ OUTREACH }, "x", "2026-12-28");
  const saved = JSON.parse(OUTREACH.m.get("s:x"));
  assert.equal(Object.keys(saved).length, 400);
  assert.equal(saved["2026-12-28"], 2);
  assert.equal(saved["2025-0000"], undefined);
});
