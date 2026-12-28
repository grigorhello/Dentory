// deno test supabase/functions (make functions-check): the order of an account's deletion and its refusals, on fakes.
import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { HttpError } from "../_shared/http.ts";
import { cancelSubscription } from "../_shared/stripe.ts";
import {
  deleteAccount,
  deleteDataError,
  type DeletionPlan,
  type DeletionSteps,
  filesPerCall,
  type PasswordCheck,
} from "./deletion.ts";

/** Records each step it is asked for, in order. */
function fakeSteps(plan: DeletionPlan, password: PasswordCheck = "ok", failing?: string, begun: DeletionPlan = plan) {
  const calls: string[] = [];
  const step = (name: string) => {
    calls.push(name);
    if (name.startsWith(failing ?? "-")) throw new HttpError(500, "unknown", "Couldn't delete your account. Try again.");
  };
  const steps: DeletionSteps = {
    plan: () => Promise.resolve(plan),
    checkPassword: () => {
      step("password");
      return Promise.resolve(password);
    },
    beginClinicDeletion: () => {
      step("begin");
      return Promise.resolve(begun);
    },
    cancelSubscription: (id) => Promise.resolve(step(`cancel ${id}`)),
    removeFiles: (bucket, names) => Promise.resolve(step(`remove ${bucket} ${names.length}`)),
    deleteData: (scope) => Promise.resolve(step(`data ${scope}`)),
    deleteLogin: () => Promise.resolve(step("login")),
  };
  return { steps, calls };
}

const clinicPlan: DeletionPlan = {
  scope: "clinic",
  clinic_name: "Solo Dental",
  stripe_subscription_id: "sub_1",
  files: [
    { bucket: "invoices", name: "c/i/page-1.jpg" },
    { bucket: "logos", name: "c/logo.png" },
    { bucket: "invoices", name: "c/i/page-2.jpg" },
  ],
};

Deno.test("a member's data, then the login; the clinic's subscription and files are left alone", async () => {
  const { steps, calls } = fakeSteps({ scope: "member", clinic_name: "Smile Dental" });
  assertEquals(await deleteAccount("secret123", steps), "member");
  assertEquals(calls, ["password", "data member", "login"]);
});

Deno.test("the only member: the clinic closes to new members, then its subscription, files, data and login go", async () => {
  const { steps, calls } = fakeSteps(clinicPlan);
  assertEquals(await deleteAccount("secret123", steps), "clinic");
  assertEquals(calls, ["password", "begin", "cancel sub_1", "remove invoices 2", "remove logos 1", "data clinic", "login"]);
});

Deno.test("the subscription and files are the ones account_delete_begin answers, as they are now", async () => {
  const begun: DeletionPlan = {
    ...clinicPlan,
    stripe_subscription_id: "sub_2",
    files: [{ bucket: "exports", name: "c/x.zip" }],
  };
  const { steps, calls } = fakeSteps(clinicPlan, "ok", undefined, begun);
  await deleteAccount("secret123", steps);
  assertEquals(calls, ["password", "begin", "cancel sub_2", "remove exports 1", "data clinic", "login"]);
});

Deno.test("someone who joined before the clinic was closed stops it before anything leaves Stripe or Storage", async () => {
  const { steps, calls } = fakeSteps(clinicPlan, "ok", "begin");
  await assertRejects(() => deleteAccount("secret123", steps), HttpError);
  assertEquals(calls, ["password", "begin"]);
});

Deno.test("a clinic without a subscription has nothing to cancel", async () => {
  const { steps, calls } = fakeSteps({ ...clinicPlan, stripe_subscription_id: null, files: [] });
  await deleteAccount("secret123", steps);
  assertEquals(calls, ["password", "begin", "data clinic", "login"]);
});

Deno.test("files go in calls of at most 100", async () => {
  const files = Array.from({ length: filesPerCall * 2 + 5 }, (_, n) => ({ bucket: "invoices", name: `c/${n}.jpg` }));
  const { steps, calls } = fakeSteps({ ...clinicPlan, stripe_subscription_id: null, files });
  await deleteAccount("secret123", steps);
  assertEquals(calls.filter((call) => call.startsWith("remove")), [
    "remove invoices 100",
    "remove invoices 100",
    "remove invoices 5",
  ]);
});

Deno.test("a wrong password deletes nothing and names the field", async () => {
  const { steps, calls } = fakeSteps(clinicPlan, "wrong");
  const error = await assertRejects(() => deleteAccount("nope", steps), HttpError);
  assertEquals([error.status, error.code, error.message, error.field], [400, "validation", "Wrong password.", "password"]);
  assertEquals(calls, ["password"]);
});

Deno.test("too many tries say to wait, under the field", async () => {
  const { steps } = fakeSteps({ scope: "member", clinic_name: "Smile Dental" }, "too_many");
  const error = await assertRejects(() => deleteAccount("secret123", steps), HttpError);
  assertEquals([error.status, error.field], [400, "password"]);
  assertEquals(error.message, "Too many requests. Wait a minute, then try again.");
});

Deno.test("no password is refused before anything else", async () => {
  const { steps, calls } = fakeSteps(clinicPlan);
  const error = await assertRejects(() => deleteAccount("", steps), HttpError);
  assertEquals([error.status, error.field, error.message], [400, "password", "Enter your password."]);
  assertEquals(calls, []);
});

Deno.test("the only admin is refused before the password is checked", async () => {
  const { steps, calls } = fakeSteps({ scope: "only_admin", clinic_name: "Lone Dental" });
  const error = await assertRejects(() => deleteAccount("secret123", steps), HttpError);
  assertEquals([error.status, error.code], [409, "only_admin"]);
  assertEquals(
    error.message,
    "You're the only admin of Lone Dental. Make another teammate an admin in Team first, then delete your account.",
  );
  assertEquals(calls, []);
});

Deno.test("a Stripe failure stops the deletion with the data and the login untouched", async () => {
  const { steps, calls } = fakeSteps(clinicPlan, "ok", "cancel");
  await assertRejects(() => deleteAccount("secret123", steps), HttpError);
  assertEquals(calls, ["password", "begin", "cancel sub_1"]);
});

Deno.test("a Storage failure stops it before the data", async () => {
  const { steps, calls } = fakeSteps(clinicPlan, "ok", "remove logos");
  await assertRejects(() => deleteAccount("secret123", steps), HttpError);
  assertEquals(calls.at(-1), "remove logos 1");
  assertEquals(calls.includes("data clinic"), false);
});

Deno.test("account_delete's refusals keep their sentence: the only admin and a case that changed", () => {
  const fallback = () => new HttpError(500, "unknown", "Couldn't save. Try again.");
  const admin = deleteDataError({ code: "22023", hint: "only_admin", message: "You're the only admin of X." }, fallback);
  assertEquals([admin.status, admin.code, admin.message], [409, "only_admin", "You're the only admin of X."]);
  const changed = deleteDataError({ code: "22023", hint: "changed", message: "Your clinic changed." }, fallback);
  assertEquals([changed.status, changed.code], [409, "changed"]);
  assertEquals(deleteDataError({ code: "XX000", message: "boom" }, fallback).status, 500);
});

/** A Stripe that answers the subscription's status, then the cancellation, recording what it was asked. */
function fakeStripe(getStatus: number, status: string, deleteStatus = 200) {
  const asked: string[] = [];
  const fetcher = (_url: string, init: RequestInit) => {
    asked.push(init.method ?? "GET");
    const code = init.method === "DELETE" ? deleteStatus : getStatus;
    return Promise.resolve(new Response(JSON.stringify({ status }), { status: code }));
  };
  return { fetcher, asked };
}

Deno.test("a live subscription is cancelled at once", async () => {
  const stripe = fakeStripe(200, "active");
  assertEquals(await cancelSubscription("sk_test", "sub_1", stripe.fetcher), "cancelled");
  assertEquals(stripe.asked, ["GET", "DELETE"]);
});

Deno.test("an ended or unknown subscription needs nothing, so a retry goes through", async () => {
  const ended = fakeStripe(200, "canceled");
  assertEquals(await cancelSubscription("sk_test", "sub_1", ended.fetcher), "already_ended");
  assertEquals(ended.asked, ["GET"]);
  const missing = fakeStripe(404, "");
  assertEquals(await cancelSubscription("sk_test", "sub_1", missing.fetcher), "missing");
});

Deno.test("Stripe refusing the cancellation is a 502", async () => {
  const stripe = fakeStripe(200, "active", 500);
  const error = await assertRejects(() => cancelSubscription("sk_test", "sub_1", stripe.fetcher), HttpError);
  assertEquals(error.status, 502);
});
