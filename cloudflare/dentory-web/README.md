# dentory-web (Cloudflare Worker)

One Worker on Grigor's Cloudflare account serves the public web for Dentory:

| Host | Serves | Notes |
|---|---|---|
| `https://dentory.ca` | `site/` | `/` is `index.html`, `/privacy` is `privacy.html`, `/support` is `support.html` (the App Store Connect URLs). `/privacy.html` redirects to `/privacy`; `/help` (Account's Help in the app, MS-137) redirects to `/support`. |
| `https://www.dentory.ca` | redirect | 301 to the same path on `https://dentory.ca`. |
| `https://app.dentory.ca` | `applinks/` | `/.well-known/apple-app-site-association` as `application/json` (universal links, team `886B9D4D6M`), `/invite`, `/reset-password`, `/open`, `/billing/done`. |
| `https://dentory-web.ggrigorgrigoryan.workers.dev` | preview | `site/`, and `applinks/` under `/_app/`. |

## How it works

`worker.js` fetches each file from this repository on GitHub (`raw.githubusercontent.com/grigorhello/dentory/<REF>/…`), caches it at Cloudflare's edge for `CACHE_SECONDS` (300), and answers with its own content type and headers. `REF` is `HEAD`, which GitHub resolves to the default branch, so **merging a change to `site/` or `applinks/` publishes it within about 5 minutes**. Nothing to build or upload. It only serves `.html`, images, CSS, JS, `.txt`, `.xml`, `.pdf`, `.mp4`, `.xlsx` and the association file (files under `site/downloads/` go out as attachments); never Markdown, dotfiles or anything outside those two folders.

`.mp4` files answer byte-range requests (206, `Accept-Ranges: bytes`), which Safari on iPhone needs before it plays a video. The demo video at `/demo` is `site/media/demo-v3.mp4`, about 3.4 MB; keep videos small (H.264, 720 px wide, no audio track; give a new cut a new file name so caches do not serve the old one) since each one lives in git and the Worker reads it whole before slicing a range.

## Changing the Worker itself

Only `worker.js` needs a redeploy. A thread does it with the Cloudflare connector (`PUT /accounts/{account_id}/workers/scripts/dentory-web`, multipart with `metadata` `{ "main_module": "worker.js", "compatibility_date": "2026-11-01", "bindings": [{ "type": "plain_text", "name": "REF", "text": "HEAD" }, { "type": "plain_text", "name": "CACHE_SECONDS", "text": "300" }] }` and the module). Grigor can instead run `npx wrangler deploy` in this folder after `npx wrangler login`; `wrangler.jsonc` holds the same settings. To preview a branch, deploy with `REF` set to the branch name and open the workers.dev URL, then set it back to `HEAD`.

The hostnames are Worker custom domains (`PUT /accounts/{account_id}/workers/domains`), which create the DNS records and certificates themselves. The zone's other records (Resend's `send`, `rsend`, `resend._domainkey`, and the Email Routing MX and TXT records) are independent of the Worker.

## Outreach tracking

Lucy's outreach emails give each clinic a random code (6 to 12 lowercase letters and digits, no personal data). The Worker counts, per code, in the KV namespace bound as `OUTREACH` (key `c:<code>`, a JSON object of event lists, at most 25 entries each):

| Route | Event | Then |
|---|---|---|
| `GET /d/<code>` | `demo`, with `bot: true` when the user agent looks like a mail scanner | 302 to `/demo?c=<code>` |
| `GET /b/<code>` | `book`, same bot flag | 302 to `https://cal.com/dentory/demo?metadata[clinic]=<code>` |
| `POST /o/play` (body: the code, or the code, a space and `25`, `50`, `75` or `100`) | `play` when the video starts, `w25`..`w100` as that share of it has actually played (skipped parts do not count; 100 at 95 percent), each sent once per page view by `site/demo.html`, so a reload counts again | 204 |
| `POST /o/event` (JSON `{code, event}`) | `sent1`..`sent4`, `replied`, `stopped`, `bounced`, sent by the outreach script on the Mac (the `dentory-outreach` Worker writes the same events straight into KV) | 204, or 400 for anything else |
| `POST /o/cal` (Cal.com webhook, `BOOKING_CREATED`) | `booked`, from the booking's `metadata.clinic` | 204 |

Each write reads, changes and writes back the code's key, so two events for one code in the same moment can lose one; the demo page sends one beacon at a time, and at outreach volumes the rare loss is accepted. The write routes take no key on purpose: no secret has to live on the Mac or in the Worker, codes are random, only the events above are accepted, and the worst a stranger can do is add noise to the counts. Without the `OUTREACH` binding the routes still redirect and record nothing. The funnel is read from KV through the Cloudflare API (`GET /accounts/{account_id}/storage/kv/namespaces/{id}/values/c:<code>`).

The deploy metadata then also carries `{ "type": "kv_namespace", "name": "OUTREACH", "namespace_id": "31af2eccabc643aaaa9914c7d897cb82" }` (namespace `dentory-outreach`).

## Page and download counts

`/dental-supply-inventory-template` and `/downloads/dental-supply-inventory-template.xlsx` are counted per day in the same `OUTREACH` namespace, under `s:template-page` and `s:template-download` (JSON `{ "<yyyy-mm-dd>": count }`, the last 400 days). GET requests from people only: a user agent that `isBot` flags (crawlers, mail scanners, no user agent) is not counted. Read them with `GET /accounts/{account_id}/storage/kv/namespaces/{id}/values/s:template-download`. To count another page, add its path to `COUNTED` in `worker.js`.

## Testing locally

`node --test cloudflare/dentory-web/worker.test.mjs` checks the byte ranges and file types without the network.

`node` 22 can run the Worker against GitHub: import `worker.js`, call `worker.fetch(new Request("https://dentory.ca/privacy"), { REF: "<branch>" })` and check status, content type and body (set `NODE_USE_ENV_PROXY=1` behind a proxy).
