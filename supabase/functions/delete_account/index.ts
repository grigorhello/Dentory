// POST /functions/v1/delete_account { password } as the signed-in member (MS-164, Account › Delete account). The
// password is checked by signing in with it; then, for the clinic's only member, account_delete_begin closes the clinic
// to new members, its Stripe subscription is cancelled (when STRIPE_SECRET_KEY is set) and its files leave Storage,
// whose objects SQL may not delete (MS-146); account_delete deletes the data in one transaction, and the login goes
// with GoTrue's soft delete, which keeps the auth.users row the history points at and clears its email, phone,
// password and identities. The only admin of a clinic with other members is refused before anything is checked or
// deleted.
//
// Answers { scope: "member" | "clinic" }; refuses with 400 and field "password" for a wrong password, 409 "only_admin"
// or "changed" with the sentence to show, 401 without a session.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { errorResponse, json, readJSON } from "../_shared/http.ts";
import { reportLater } from "../_shared/sentry.ts";
import { cancelSubscription } from "../_shared/stripe.ts";
import { caller, rpcError, serviceClient } from "../_shared/supabase.ts";
import {
  deleteAccount,
  deleteDataError,
  deletionFailed,
  type DeletionPlan,
  type DeletionSteps,
  type PasswordCheck,
} from "./deletion.ts";

const fn = "delete_account";

Deno.serve(async (req) => {
  try {
    const body = await readJSON(req);
    const password = typeof body.password === "string" ? body.password : "";
    const person = await caller(req);
    const db = serviceClient();

    const steps: DeletionSteps = {
      async plan() {
        const { data, error } = await db.rpc("account_deletion_plan", { p_user_id: person.id });
        if (error) throw rpcError(error);
        return data as DeletionPlan;
      },

      checkPassword: (candidate) => checkPassword(person.email, candidate),

      async beginClinicDeletion() {
        const { data, error } = await db.rpc("account_delete_begin", { p_user_id: person.id });
        if (error) throw deleteDataError(error, rpcError);
        return data as DeletionPlan;
      },

      async cancelSubscription(subscriptionID) {
        const secretKey = Deno.env.get("STRIPE_SECRET_KEY");
        if (!secretKey) {
          // The local stack and a project without billing: nothing to cancel there, but say so.
          console.warn("delete_account: STRIPE_SECRET_KEY is not set, the clinic's subscription was not cancelled");
          reportLater({ fn, kind: "subscription_not_cancelled" });
          return;
        }
        await cancelSubscription(secretKey, subscriptionID);
      },

      async removeFiles(bucket, names) {
        const { error } = await db.storage.from(bucket).remove(names);
        if (error) {
          console.error("delete_account: storage remove failed", bucket, error.message);
          throw deletionFailed();
        }
      },

      async deleteData(scope) {
        const { error } = await db.rpc("account_delete", { p_user_id: person.id, p_scope: scope });
        if (error) throw deleteDataError(error, rpcError);
      },

      async deleteLogin() {
        const { error } = await db.auth.admin.deleteUser(person.id, true);
        if (error) {
          console.error("delete_account: deleteUser failed", error.code, error.message);
          throw deletionFailed();
        }
      },
    };

    const scope = await deleteAccount(password, steps);
    return json({ scope });
  } catch (error) {
    return errorResponse(error, fn);
  }
});

/**
 * Signs in with the address and the typed password on a client that keeps nothing, then signs that one session out
 * again, so the check leaves no session behind if a later step fails.
 */
async function checkPassword(email: string, password: string): Promise<PasswordCheck> {
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const anon = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data, error } = await anon.auth.signInWithPassword({ email, password });
  if (error) {
    if (error.code === "invalid_credentials") return "wrong";
    if (error.status === 429 || error.code === "over_request_rate_limit") return "too_many";
    console.error("delete_account: password check failed", error.code, error.message);
    throw deletionFailed();
  }
  if (data.session) await anon.auth.signOut({ scope: "local" }).catch((e) => console.error(e));
  return "ok";
}
