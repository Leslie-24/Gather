import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/utils/firestore_x.dart';

class AppNotification {
  const AppNotification({
    required this.id,
    required this.type,
    required this.category,
    required this.title,
    required this.body,
    required this.route,
    required this.read,
    this.groupId,
    this.createdAt,
  });

  final String id;
  final String type;
  final String category;
  final String title;
  final String body;
  final String route;
  final bool read;
  final String? groupId;
  final DateTime? createdAt;

  IconData get icon => switch (type) {
    'event_reminder' => Icons.alarm_outlined,
    'event_invitation' || 'event_updated' => Icons.event_outlined,
    'event_cancelled' => Icons.event_busy_outlined,
    'handover_request' || 'handover_accepted' || 'handover_rejected' => Icons.swap_horiz_rounded,
    'rescue_alert' || 'replacement_needed' => Icons.health_and_safety_outlined,
    'confirmation_request' || 'confirmation_reminder' || 'responsibility_assigned' || 'responsibility_reassigned' => Icons.verified_user_outlined,
    'task_assigned' || 'task_due_soon' || 'task_overdue' => Icons.checklist_rounded,
    'availability_proposal' || 'availability_result' => Icons.event_available_outlined,
    'announcement' || 'ack_reminder' => Icons.campaign_outlined,
    'event_completed' || 'event_missed' => Icons.assignment_turned_in_outlined,
    _ => Icons.notifications_none_rounded,
  };

  bool get isUrgent => const {'rescue_alert', 'replacement_needed', 'task_overdue', 'handover_request', 'confirmation_reminder'}.contains(type);

  static AppNotification fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return AppNotification(
      id: d.id,
      type: s(m['type']),
      category: s(m['category']),
      title: s(m['title']),
      body: s(m['body']),
      route: s(m['route'], '/home'),
      read: b(m['read']),
      groupId: sn(m['groupId']),
      createdAt: tsOrNull(m['createdAt']),
    );
  }
}
