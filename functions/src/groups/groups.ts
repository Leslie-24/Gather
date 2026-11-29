import { randomInt } from "crypto";
import { HttpsError } from "firebase-functions/v2/https";
import { COL, db, FieldValue, Timestamp, membershipId } from "../core/admin";
import { getMembership, id, isAdminRole, oneOf, requireAdmin, requireMember, str } from "../core/guards";
import { groupAdminIds, logActivity, notify } from "../notifications/notify";

export const GROUP_TYPES = ["family", "choir", "cooperative", "class_committee", "other"] as const;
export type GroupType = (typeof GROUP_TYPES)[number];

const CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"; // no 0/O/1/I/L

export function generateInviteCode(len = 8): string {
  let s = "";
  for (let i = 0; i < len; i++) s += CODE_ALPHABET[randomInt(CODE_ALPHABET.length)];
  return s;
}

async function userProfile(uid: string): Promise<{ displayName: string; photoUrl: string | null; email: string | null }> {
  const u = await db().collection(COL.users).doc(uid).get();
  return {
    displayName: (u.get("displayName") as string) || "Member",
    photoUrl: (u.get("photoUrl") as string) ?? null,
    email: (u.get("email") as string) ?? null,
  };
}

export async function createGroup(uid: string, data: Record<string, unknown>) {
  const name = str(data.name, "Group name", { min: 2, max: 80 });
  const type = oneOf(data.type, "Group type", GROUP_TYPES, "other");
  const description = str(data.description, "Description", { optional: true, max: 500 });
  const profile = await userProfile(uid);
  const groupRef = db().collection(COL.groups).doc();
  const batch = db().batch();
  batch.set(groupRef, {
    name,
    type,
    description,
    photoUrl: null,
    ownerId: uid,
    memberCount: 1,
    reliabilityScore: null,
    settings: { confirmationLeadHours: 24, membersCanCreateEvents: true },
    createdAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  });
  batch.set(db().collection(COL.memberships).doc(membershipId(groupRef.id, uid)), {
    groupId: groupRef.id,
    userId: uid,
    role: "owner",
    displayName: profile.displayName,
    photoUrl: profile.photoUrl,
    email: profile.email,
    groupName: name,
    groupType: type,
    joinedAt: FieldValue.serverTimestamp(),
  });
  await batch.commit();
  await logActivity({ groupId: groupRef.id, actorId: uid, actorName: profile.displayName, type: "group_created", message: `${profile.displayName} created ${name}` });
  return { groupId: groupRef.id };
}

export async function createInviteCode(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  const m = await requireAdmin(groupId, uid);
  const days = Math.min(30, Math.max(1, Number(data.expiresInDays ?? 7)));
  const maxUses = Math.min(500, Math.max(1, Number(data.maxUses ?? 50)));
  let code = generateInviteCode();
  for (let i = 0; i < 5; i++) {
    const clash = await db().collection(COL.invitations).where("code", "==", code).limit(1).get();
    if (clash.empty) break;
    code = generateInviteCode();
  }
  const ref = db().collection(COL.invitations).doc();
  await ref.set({
    kind: "code",
    code,
    groupId,
    groupName: m.groupName,
    groupType: m.groupType,
    createdBy: uid,
    invitedByName: m.displayName,
    email: null,
    status: "active",
    maxUses,
    useCount: 0,
    expiresAt: Timestamp.fromMillis(Date.now() + days * 86400000),
    createdAt: FieldValue.serverTimestamp(),
  });
  return { invitationId: ref.id, code, link: `gather://open/join?code=${code}`, expiresAt: Date.now() + days * 86400000 };
}

export async function inviteByEmail(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  const email = str(data.email, "Email", { max: 254 }).toLowerCase();
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) throw new HttpsError("invalid-argument", "Enter a valid email address.");
  const note = str(data.note, "Note", { optional: true, max: 200 });
  const m = await requireAdmin(groupId, uid);
  const existingMember = await db().collection(COL.memberships).where("groupId", "==", groupId).where("email", "==", email).limit(1).get();
  if (!existingMember.empty) throw new HttpsError("already-exists", "That person is already a member.");
  const pending = await db().collection(COL.invitations).where("groupId", "==", groupId).where("email", "==", email).where("status", "==", "active").limit(1).get();
  if (!pending.empty) return { invitationId: pending.docs[0].id, alreadyInvited: true };
  const ref = db().collection(COL.invitations).doc();
  await ref.set({
    kind: "email",
    code: null,
    groupId,
    groupName: m.groupName,
    groupType: m.groupType,
    createdBy: uid,
    invitedByName: m.displayName,
    email,
    note,
    status: "active",
    maxUses: 1,
    useCount: 0,
    expiresAt: Timestamp.fromMillis(Date.now() + 30 * 86400000),
    createdAt: FieldValue.serverTimestamp(),
  });
  const users = await db().collection(COL.users).where("email", "==", email).limit(1).get();
  if (!users.empty) {
    await notify({
      userIds: [users.docs[0].id],
      type: "group_invite",
      title: `Invitation to ${m.groupName}`,
      body: `${m.displayName} invited you to join ${m.groupName}.`,
      route: "/groups?tab=invites",
      groupId,
      dedupeKey: `invite_${ref.id}`,
    });
  }
  return { invitationId: ref.id, alreadyInvited: false };
}

async function addMember(tx: FirebaseFirestore.Transaction, groupId: string, uid: string, groupName: string, groupType: string) {
  const profile = await userProfile(uid);
  tx.set(db().collection(COL.memberships).doc(membershipId(groupId, uid)), {
    groupId,
    userId: uid,
    role: "member",
    displayName: profile.displayName,
    photoUrl: profile.photoUrl,
    email: profile.email,
    groupName,
    groupType,
    joinedAt: FieldValue.serverTimestamp(),
  });
  tx.update(db().collection(COL.groups).doc(groupId), { memberCount: FieldValue.increment(1), updatedAt: FieldValue.serverTimestamp() });
  return profile;
}

export async function joinGroupWithCode(uid: string, data: Record<string, unknown>) {
  const code = str(data.code, "Invitation code", { min: 4, max: 16 }).toUpperCase().replace(/[^A-Z0-9]/g, "");
  const found = await db().collection(COL.invitations).where("code", "==", code).limit(1).get();
  if (found.empty) throw new HttpsError("not-found", "That invitation code is not valid.");
  const invRef = found.docs[0].ref;
  const result = await db().runTransaction(async (tx) => {
    const inv = await tx.get(invRef);
    const d = inv.data()!;
    if (d.status !== "active") throw new HttpsError("failed-precondition", "This invitation is no longer active.");
    if ((d.expiresAt as FirebaseFirestore.Timestamp).toMillis() < Date.now()) throw new HttpsError("deadline-exceeded", "This invitation has expired.");
    if (d.useCount >= d.maxUses) throw new HttpsError("resource-exhausted", "This invitation has reached its limit.");
    const memRef = db().collection(COL.memberships).doc(membershipId(d.groupId, uid));
    const groupRef = db().collection(COL.groups).doc(d.groupId);
    const [mem, group] = await Promise.all([tx.get(memRef), tx.get(groupRef)]);
    if (!group.exists) throw new HttpsError("not-found", "This group no longer exists.");
    if (mem.exists) return { groupId: d.groupId, alreadyMember: true, name: "" };
    const p = await addMember(tx, d.groupId, uid, group.get("name"), group.get("type"));
    tx.update(invRef, { useCount: FieldValue.increment(1) });
    return { groupId: d.groupId, alreadyMember: false, name: p.displayName, groupName: group.get("name") as string };
  });
  if (!result.alreadyMember) {
    await logActivity({ groupId: result.groupId, actorId: uid, actorName: result.name, type: "member_joined", message: `${result.name} joined the group` });
    await notify({
      userIds: await groupAdminIds(result.groupId),
      exclude: [uid],
      type: "group_joined",
      title: "New member",
      body: `${result.name} joined ${(result as { groupName?: string }).groupName ?? "your group"}.`,
      route: `/groups/${result.groupId}?tab=members`,
      groupId: result.groupId,
    });
  }
  return { groupId: result.groupId, alreadyMember: result.alreadyMember };
}

export async function respondToInvite(uid: string, email: string | undefined, emailVerified: boolean, data: Record<string, unknown>) {
  const invitationId = id(data.invitationId, "invitationId");
  const accept = data.accept === true;
  const invRef = db().collection(COL.invitations).doc(invitationId);
  const res = await db().runTransaction(async (tx) => {
    const inv = await tx.get(invRef);
    if (!inv.exists) throw new HttpsError("not-found", "Invitation not found.");
    const d = inv.data()!;
    if (d.kind !== "email" || !email || d.email !== email.toLowerCase()) throw new HttpsError("permission-denied", "This invitation was sent to a different email.");
    if (accept && !emailVerified) throw new HttpsError("failed-precondition", "Verify your email address before accepting invitations.");
    if (d.status !== "active") throw new HttpsError("failed-precondition", "This invitation is no longer active.");
    if (!accept) {
      tx.update(invRef, { status: "declined", respondedAt: FieldValue.serverTimestamp() });
      return { groupId: d.groupId, joined: false, name: "" };
    }
    const memRef = db().collection(COL.memberships).doc(membershipId(d.groupId, uid));
    const groupRef = db().collection(COL.groups).doc(d.groupId);
    const [mem, group] = await Promise.all([tx.get(memRef), tx.get(groupRef)]);
    if (!group.exists) throw new HttpsError("not-found", "This group no longer exists.");
    tx.update(invRef, { status: "accepted", useCount: 1, respondedAt: FieldValue.serverTimestamp() });
    if (mem.exists) return { groupId: d.groupId, joined: false, name: "" };
    const p = await addMember(tx, d.groupId, uid, group.get("name"), group.get("type"));
    return { groupId: d.groupId, joined: true, name: p.displayName };
  });
  if (res.joined) {
    await logActivity({ groupId: res.groupId, actorId: uid, actorName: res.name, type: "member_joined", message: `${res.name} accepted an invitation` });
  }
  return { groupId: res.groupId, joined: res.joined };
}

export async function revokeInvite(uid: string, data: Record<string, unknown>) {
  const invitationId = id(data.invitationId, "invitationId");
  const ref = db().collection(COL.invitations).doc(invitationId);
  const inv = await ref.get();
  if (!inv.exists) throw new HttpsError("not-found", "Invitation not found.");
  await requireAdmin(inv.get("groupId"), uid);
  await ref.update({ status: "revoked" });
  return { ok: true };
}

/**
 * When someone leaves/is removed, their future responsibilities in that group are released
 * and flagged so the rescue workflow can find a replacement.
 */
async function releaseFutureResponsibilities(groupId: string, userId: string, actorName: string) {
  const now = Timestamp.now();
  const resp = await db()
    .collection(COL.responsibilities)
    .where("userId", "==", userId)
    .where("active", "==", true)
    .where("endAt", ">", now)
    .get();
  const affected = resp.docs.filter((d) => d.get("groupId") === groupId);
  for (const r of affected) {
    const occRef = db().collection(COL.occurrences).doc(r.get("occurrenceId"));
    const role = r.get("role") as "primary" | "backup";
    await db().runTransaction(async (tx) => {
      const occ = await tx.get(occRef);
      if (!occ.exists) return;
      const upd: Record<string, unknown> = { updatedAt: FieldValue.serverTimestamp() };
      if (role === "primary" && occ.get("primaryId") === userId) {
        upd.primaryId = null;
        upd.primaryName = null;
        upd.responsibilityStatus = "replacement_needed";
        upd["rescue.replacementNeededNotified"] = false;
      } else if (role === "backup" && occ.get("backupId") === userId) {
        upd.backupId = null;
        upd.backupName = null;
      }
      tx.update(occRef, upd);
      tx.update(r.ref, { active: false });
    });
  }
  if (affected.length > 0) {
    await notify({
      userIds: await groupAdminIds(groupId),
      type: "replacement_needed",
      title: "Responsibilities need new owners",
      body: `${actorName} left the group and held ${affected.length} upcoming responsibilit${affected.length === 1 ? "y" : "ies"}.`,
      route: `/groups/${groupId}`,
      groupId,
    });
  }
}

async function removeMembership(groupId: string, userId: string) {
  await db().runTransaction(async (tx) => {
    const ref = db().collection(COL.memberships).doc(membershipId(groupId, userId));
    const m = await tx.get(ref);
    if (!m.exists) return;
    tx.delete(ref);
    tx.update(db().collection(COL.groups).doc(groupId), { memberCount: FieldValue.increment(-1), updatedAt: FieldValue.serverTimestamp() });
  });
}

export async function leaveGroup(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  const m = await requireMember(groupId, uid);
  if (m.role === "owner") {
    const others = await db().collection(COL.memberships).where("groupId", "==", groupId).limit(2).get();
    if (others.size > 1) throw new HttpsError("failed-precondition", "Transfer ownership to another member before leaving.");
    await deleteGroupCascade(groupId);
    return { deleted: true };
  }
  await removeMembership(groupId, uid);
  await releaseFutureResponsibilities(groupId, uid, m.displayName);
  await logActivity({ groupId, actorId: uid, actorName: m.displayName, type: "member_left", message: `${m.displayName} left the group` });
  return { deleted: false };
}

export async function removeMember(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  const userId = id(data.userId, "userId");
  if (userId === uid) throw new HttpsError("invalid-argument", "Use 'Leave group' to remove yourself.");
  const actor = await requireAdmin(groupId, uid);
  const target = await getMembership(groupId, userId);
  if (!target) throw new HttpsError("not-found", "That person is not a member.");
  if (target.role === "owner") throw new HttpsError("permission-denied", "The group owner cannot be removed.");
  if (target.role === "admin" && actor.role !== "owner") throw new HttpsError("permission-denied", "Only the owner can remove administrators.");
  await removeMembership(groupId, userId);
  await releaseFutureResponsibilities(groupId, userId, target.displayName);
  await logActivity({ groupId, actorId: uid, actorName: actor.displayName, type: "member_removed", message: `${actor.displayName} removed ${target.displayName}` });
  return { ok: true };
}

export async function setMemberRole(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  const userId = id(data.userId, "userId");
  const role = oneOf(data.role, "role", ["admin", "member"] as const);
  const actor = await requireAdmin(groupId, uid);
  const target = await getMembership(groupId, userId);
  if (!target) throw new HttpsError("not-found", "That person is not a member.");
  if (target.role === "owner") throw new HttpsError("permission-denied", "Use ownership transfer to change the owner's role.");
  if (target.role === "admin" && role === "member" && actor.role !== "owner") throw new HttpsError("permission-denied", "Only the owner can demote administrators.");
  await db().collection(COL.memberships).doc(membershipId(groupId, userId)).update({ role });
  await logActivity({ groupId, actorId: uid, actorName: actor.displayName, type: "role_changed", message: `${actor.displayName} made ${target.displayName} ${role === "admin" ? "an administrator" : "a member"}` });
  return { ok: true };
}

export async function transferOwnership(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  const userId = id(data.userId, "userId");
  const actor = await requireMember(groupId, uid);
  if (actor.role !== "owner") throw new HttpsError("permission-denied", "Only the owner can transfer ownership.");
  const target = await getMembership(groupId, userId);
  if (!target || userId === uid) throw new HttpsError("not-found", "Choose another member.");
  const batch = db().batch();
  batch.update(db().collection(COL.memberships).doc(membershipId(groupId, userId)), { role: "owner" });
  batch.update(db().collection(COL.memberships).doc(membershipId(groupId, uid)), { role: "admin" });
  batch.update(db().collection(COL.groups).doc(groupId), { ownerId: userId, updatedAt: FieldValue.serverTimestamp() });
  await batch.commit();
  await logActivity({ groupId, actorId: uid, actorName: actor.displayName, type: "owner_changed", message: `${target.displayName} is now the group owner` });
  return { ok: true };
}

const GROUP_SCOPED = [
  COL.memberships,
  COL.invitations,
  COL.events,
  COL.occurrences,
  COL.responsibilities,
  COL.handovers,
  COL.attendance,
  COL.tasks,
  COL.reports,
  COL.feedback,
  COL.proposals,
  COL.proposalResponses,
  COL.announcements,
  COL.receipts,
  COL.activity,
];

export async function deleteGroupCascade(groupId: string) {
  const writer = db().bulkWriter();
  for (const col of GROUP_SCOPED) {
    let snap = await db().collection(col).where("groupId", "==", groupId).limit(400).get();
    while (!snap.empty) {
      snap.docs.forEach((d) => writer.delete(d.ref));
      await writer.flush();
      snap = await db().collection(col).where("groupId", "==", groupId).limit(400).get();
    }
  }
  writer.delete(db().collection(COL.groups).doc(groupId));
  await writer.close();
}

export async function deleteGroup(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  const m = await requireMember(groupId, uid);
  if (m.role !== "owner") throw new HttpsError("permission-denied", "Only the owner can delete the group.");
  await deleteGroupCascade(groupId);
  return { ok: true };
}

export { isAdminRole };
