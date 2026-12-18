// node tools/export.mjs <leads.json> <dnc.json> <out folder>
// Writes leads.csv and dnc.csv in the Mac sender's format from D1 query results
// (SELECT * FROM leads ORDER BY ord; SELECT * FROM dnc), for a rollback to the Mac.
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { toCsv } from "./csv.mjs";

const [leadsJson, dncJson, outDir] = process.argv.slice(2);
const LEAD_FIELDS = ["id", "clinic", "town", "neighbourhood", "email", "first_name", "source_url", "status", "step", "last_sent", "next_due", "thread_id", "message_ids", "notes", "code"];
const leads = JSON.parse(readFileSync(leadsJson, "utf8")).map((r) => (r.status === "sending" ? { ...r, notes: `${r.notes}; was sending`.replace(/^; /, ""), status: "active" } : r));
writeFileSync(join(outDir, "leads.csv"), toCsv(LEAD_FIELDS, leads));
writeFileSync(join(outDir, "dnc.csv"), toCsv(["email", "reason", "date"], JSON.parse(readFileSync(dncJson, "utf8"))));
console.error(`wrote ${leads.length} leads`);
