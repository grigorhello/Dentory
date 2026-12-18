// node tools/plan.mjs <leads.json> <dnc.json> <config.json> <YYYY-MM-DD>
// Lists who gets which email on that day, by the same rules as the Worker (sender.js).
import { readFileSync } from "node:fs";
import { queue, DEFAULTS, inPause, weekday } from "../sender.js";

const [leadsJson, dncJson, cfgJson, day] = process.argv.slice(2);
const cfg = { ...DEFAULTS, ...JSON.parse(readFileSync(cfgJson, "utf8")) };
const leads = JSON.parse(readFileSync(leadsJson, "utf8")).map((r) => ({ ...r, email: String(r.email).trim().toLowerCase(), step: Number(r.step) }));
const dnc = new Set(JSON.parse(readFileSync(dncJson, "utf8")).map((r) => String(r.email).trim().toLowerCase()));
if (weekday(day) === 0 || weekday(day) === 6 || inPause(cfg, day)) console.log(`${day}: weekend or pause, nothing goes out`);
else {
  const q = queue(cfg, leads, dnc, day);
  const by = q.reduce((a, [, s]) => ({ ...a, [`email${s}`]: (a[`email${s}`] || 0) + 1 }), {});
  console.log(`${day}: ${q.length} email(s) ${JSON.stringify(by)}`);
  for (const [r, s] of q) console.log(`  email${s}  ${r.id}  ${r.email}  ${r.clinic}`);
}
