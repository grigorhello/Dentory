// The order of an account's deletion (MS-164), apart from Supabase and Stripe so a test can drive it. When the clinic
// goes, account_delete_begin first closes it to new members (or refuses because someone joined), so its subscription
// is cancelled and its files deleted only for a clinic that will go. Every step before account_delete can run again: a
// subscription already cancelled or a file already gone is no failure, so a deletion that stopped part way goes through
// when the person taps Delete account again. account_delete is the one that changes the clinic's data, in one
// transaction; the login goes last.
import { HttpError } from "../_shared/http.ts";

export type DeletionScope = "member" | "only_admin" | "clinic";

export interface StoredFile {
  bucket: string;
  name: string;
}

/** account_deletion_plan's answer. */
export interface DeletionPlan {
  scope: DeletionScope;
  clinic_name: string | null;
  stripe_subscription_id?: string | null;
  files?: StoredFile[];
}

/** What the caller's password check found. */
export type PasswordCheck = "ok" | "wrong" | "too_many";

/** The pieces the deletion is made of, for the caller already signed in with their token. */
export interface DeletionSteps {
  plan(): Promise<DeletionPlan>;
  checkPassword(password: string): Promise<PasswordCheck>;
  /** account_delete_begin, for the clinic's only member: the clinic takes no new member, and the plan as it is now. */
  beginClinicDeletion(): Promise<DeletionPlan>;
  /** Cancels the clinic's subscription at Stripe; nothing when Stripe is not set up here. */
  cancelSubscription(subscriptionID: string): Promise<void>;
  /** Deletes up to `filesPerCall` objects of one bucket. */
  removeFiles(bucket: string, names: string[]): Promise<void>;
  /** account_delete for the scope acted on; throws its refusal. */
  deleteData(scope: DeletionScope): Promise<void>;
  /** GoTrue's soft delete of the login. */
  deleteLogin(): Promise<void>;
}

/** Storage deletes at most this many objects a call. */
export const filesPerCall = 100;

export const wrongPassword = new HttpError(400, "validation", "Wrong password.", "password");
export const missingPassword = new HttpError(400, "validation", "Enter your password.", "password");
export const tooManyTries = new HttpError(400, "validation", "Too many requests. Wait a minute, then try again.", "password");
export const deletionFailed = () => new HttpError(500, "unknown", "Couldn't delete your account. Try again.");

/** The refusal the app shows for the only admin, in account_delete's words. */
export function onlyAdmin(clinicName: string | null): HttpError {
  return new HttpError(
    409,
    "only_admin",
    `You're the only admin of ${clinicName ?? "your clinic"}. Make another teammate an admin in Team first, then ` +
      "delete your account.",
  );
}

/** Deletes the caller's account as the plan says, or refuses with nothing deleted. Answers the scope it acted on. */
export async function deleteAccount(password: string, steps: DeletionSteps): Promise<DeletionScope> {
  if (!password) throw missingPassword;
  const plan = await steps.plan();
  if (plan.scope === "only_admin") throw onlyAdmin(plan.clinic_name);

  switch (await steps.checkPassword(password)) {
    case "wrong":
      throw wrongPassword;
    case "too_many":
      throw tooManyTries;
    case "ok":
      break;
  }

  if (plan.scope === "clinic") {
    const clinic = await steps.beginClinicDeletion();
    if (clinic.stripe_subscription_id) await steps.cancelSubscription(clinic.stripe_subscription_id);
    for (const [bucket, names] of byBucket(clinic.files ?? [])) {
      for (let start = 0; start < names.length; start += filesPerCall) {
        await steps.removeFiles(bucket, names.slice(start, start + filesPerCall));
      }
    }
  }
  await steps.deleteData(plan.scope);
  await steps.deleteLogin();
  return plan.scope;
}

function byBucket(files: StoredFile[]): Map<string, string[]> {
  const buckets = new Map<string, string[]>();
  for (const file of files) buckets.set(file.bucket, [...(buckets.get(file.bucket) ?? []), file.name]);
  return buckets;
}

/** account_delete's refusals as the app reads them: the only admin, a case that changed, else the usual mapping. */
export function deleteDataError(
  error: { code?: string | null; message?: string | null; hint?: string | null },
  fallback: (error: { code?: string | null; message?: string | null }) => HttpError,
): HttpError {
  if (error.code === "22023" && error.hint === "only_admin") return new HttpError(409, "only_admin", error.message ?? "");
  if (error.code === "22023" && error.hint === "changed") return new HttpError(409, "changed", error.message ?? "");
  return fallback(error);
}
