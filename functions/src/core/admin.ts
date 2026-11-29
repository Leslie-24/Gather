import { getApps, initializeApp } from "firebase-admin/app";
import { FieldValue, Firestore, Timestamp, getFirestore } from "firebase-admin/firestore";

if (getApps().length === 0) {
  initializeApp();
}

let _db: Firestore | null = null;

/** Lazily-created Firestore instance (lets tests point at the emulator first). */
export function db(): Firestore {
  if (!_db) {
    _db = getFirestore();
  }
  return _db;
}

export { FieldValue, Timestamp };

export const COL = {
  users: "users",
  groups: "groups",
  memberships: "memberships",
  invitations: "invitations",
  events: "events",
  occurrences: "eventOccurrences",
  responsibilities: "responsibilities",
  handovers: "responsibilityHandovers",
  attendance: "eventAttendance",
  tasks: "eventTasks",
  reports: "eventReports",
  feedback: "eventFeedback",
  memberAvailability: "memberAvailability",
  proposals: "availabilityProposals",
  proposalResponses: "availabilityResponses",
  announcements: "announcements",
  receipts: "announcementReceipts",
  activity: "activityLogs",
  locks: "userSchedulingLocks",
} as const;

export function membershipId(groupId: string, userId: string): string {
  return `${groupId}_${userId}`;
}
