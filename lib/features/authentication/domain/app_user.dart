import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/firestore_x.dart';

class NotificationPrefs {
  const NotificationPrefs({
    this.push = true,
    this.events = true,
    this.responsibilities = true,
    this.tasks = true,
    this.announcements = true,
    this.availability = true,
    this.reports = true,
    this.groups = true,
  });

  final bool push, events, responsibilities, tasks, announcements, availability, reports, groups;

  static NotificationPrefs fromMap(Json m) => NotificationPrefs(
    push: b(m['push'], true),
    events: b(m['events'], true),
    responsibilities: b(m['responsibilities'], true),
    tasks: b(m['tasks'], true),
    announcements: b(m['announcements'], true),
    availability: b(m['availability'], true),
    reports: b(m['reports'], true),
    groups: b(m['groups'], true),
  );

  Json toMap() => {
    'push': push,
    'events': events,
    'responsibilities': responsibilities,
    'tasks': tasks,
    'announcements': announcements,
    'availability': availability,
    'reports': reports,
    'groups': groups,
  };

  NotificationPrefs copyWithKey(String key, bool value) {
    final m = toMap()..[key] = value;
    return fromMap(m);
  }
}

class AppUser {
  const AppUser({
    required this.id,
    required this.displayName,
    required this.email,
    this.photoUrl,
    this.bio,
    this.phone,
    this.timezone,
    this.prefs = const NotificationPrefs(),
  });

  final String id;
  final String displayName;
  final String email;
  final String? photoUrl;
  final String? bio;
  final String? phone;
  final String? timezone;
  final NotificationPrefs prefs;

  String get firstName => displayName.split(' ').first;

  static AppUser fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return AppUser(
      id: d.id,
      displayName: s(m['displayName'], 'Member'),
      email: s(m['email']),
      photoUrl: sn(m['photoUrl']),
      bio: sn(m['bio']),
      phone: sn(m['phone']),
      timezone: sn(m['timezone']),
      prefs: NotificationPrefs.fromMap(mapOf(m['notificationPrefs'])),
    );
  }
}
