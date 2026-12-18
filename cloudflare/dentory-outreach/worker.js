// Entry point for the dentory-outreach Worker: a Cron Trigger runs one small step a minute.
// All logic is in sender.js (tested with node); see README.md.
import { connect } from "cloudflare:sockets";
import { tick } from "./sender.js";

export default {
  async scheduled(controller, env, ctx) {
    await tick(env, { connect, now: () => new Date(), random: Math.random });
  },
  async fetch() {
    return new Response("Not found", { status: 404 });
  },
};
