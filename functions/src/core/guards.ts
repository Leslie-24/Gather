import { HttpsError, CallableRequest } from "firebase-functions/v2/https";
import { COL, db, membershipId } from "./admin";

export type Role = "owner" | "admin" | "member";

export interface Membership {
  groupId: string;
  userId: string;
  role: Role;
  displayName: string;
  photoUrl?: string | null;
  email?: string | null;
  groupName: string;
  groupType: string;
}

export function requireAuth(req: CallableRequest<unknown>): string {
  const uid = req.auth?.uid;
  if (!uid) {
    throw new HttpsError("unauthenticated", "You must be signed in.");
  }
  return uid;
}

export async function getMembership(groupId: string, userId: string): Promise<Membership | null> {
  const snap = await db().collection(COL.memberships).doc(membershipId(groupId, userId)).get();
  return snap.exists ? (snap.data() as Membership) : null;
}

export async function requireMember(groupId: string, userId: string): Promise<Membership> {
  const m = await getMembership(groupId, userId);
  if (!m) {
    throw new HttpsError("permission-denied", "You are not a member of this group.");
  }
  return m;
}

export function isAdminRole(role: Role | undefined | null): boolean {
  return role === "owner" || role === "admin";
}

export async function requireAdmin(groupId: string, userId: string): Promise<Membership> {
  const m = await requireMember(groupId, userId);
  if (!isAdminRole(m.role)) {
    throw new HttpsError("permission-denied", "Only group administrators can do this.");
  }
  return m;
}

/* ---------- input validation helpers ---------- */

export function str(v: unknown, field: string, opts: { min?: number; max?: number; optional?: boolean } = {}): string {
  const { min = 1, max = 500, optional = false } = opts;
  if (v === undefined || v === null || v === "") {
    if (optional) return "";
    throw new HttpsError("invalid-argument", `${field} is required.`);
  }
  if (typeof v !== "string") throw new HttpsError("invalid-argument", `${field} must be text.`);
  const t = v.trim();
  if (t.length < min && !(optional && t.length === 0)) {
    throw new HttpsError("invalid-argument", `${field} is too short.`);
  }
  if (t.length > max) throw new HttpsError("invalid-argument", `${field} is too long (max ${max}).`);
  return t;
}

export function optId(v: unknown, field: string): string | null {
  if (v === undefined || v === null || v === "") return null;
  if (typeof v !== "string" || v.length > 128 || !/^[A-Za-z0-9_-]+$/.test(v)) {
    throw new HttpsError("invalid-argument", `${field} is invalid.`);
  }
  return v;
}

export function id(v: unknown, field: string): string {
  const r = optId(v, field);
  if (!r) throw new HttpsError("invalid-argument", `${field} is required.`);
  return r;
}

/** Accepts epoch millis or ISO string. */
export function date(v: unknown, field: string, optional = false): Date | null {
  if (v === undefined || v === null || v === "") {
    if (optional) return null;
    throw new HttpsError("invalid-argument", `${field} is required.`);
  }
  const d = typeof v === "number" ? new Date(v) : typeof v === "string" ? new Date(v) : null;
  if (!d || isNaN(d.getTime())) throw new HttpsError("invalid-argument", `${field} is not a valid date.`);
  return d;
}

export function oneOf<T extends string>(v: unknown, field: string, allowed: readonly T[], fallback?: T): T {
  if ((v === undefined || v === null) && fallback !== undefined) return fallback;
  if (typeof v !== "string" || !(allowed as readonly string[]).includes(v)) {
    throw new HttpsError("invalid-argument", `${field} must be one of ${allowed.join(", ")}.`);
  }
  return v as T;
}
