import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../../authentication/data/auth_repository.dart';
import '../../events/data/event_repository.dart';
import '../../events/domain/event_models.dart';
import '../data/group_repository.dart';
import '../domain/group_models.dart';

class GroupsScreen extends ConsumerStatefulWidget {
  const GroupsScreen({super.key, this.initialTab});
  final String? initialTab;

  @override
  ConsumerState<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends ConsumerState<GroupsScreen> {
  late bool _invites = widget.initialTab == 'invites';
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final memberships = ref.watch(myMembershipsProvider);
    final groups = {for (final g in ref.watch(myGroupsProvider).asData?.value ?? const <Group>[]) g.id: g};
    final invites = ref.watch(myInvitesProvider).asData?.value ?? const <Invitation>[];
    final now = dateOnly(DateTime.now());
    final upcoming = ref.watch(occurrencesInRangeProvider((from: now, to: now.add(const Duration(days: 60))))).asData?.value ?? const <Occurrence>[];
    final uid = ref.watch(currentUidProvider) ?? '';

    final list = (memberships.asData?.value ?? const <Membership>[])
        .where(
          (m) => _query.isEmpty || m.groupName.toLowerCase().contains(_query.toLowerCase()) || m.groupType.label.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();

    return Scaffold(
      appBar: const GatherHeader(section: 'Groups'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, AppSpacing.navClearance),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: const InputDecoration(hintText: 'Filter groups, roles…', prefixIcon: Icon(Icons.search, size: 20)),
                ),
              ),
              const SizedBox(width: 10),
              PrimaryButton(label: 'New Group', icon: Icons.add, expand: false, onPressed: () => context.push('/groups/new')),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: AppColors.lightGreen, borderRadius: BorderRadius.circular(AppRadius.md)),
            child: Row(
              children: [
                Expanded(
                  child: _Tab(
                    label: 'My Groups',
                    badge: '${memberships.asData?.value.length ?? 0}',
                    selected: !_invites,
                    onTap: () => setState(() => _invites = false),
                  ),
                ),
                Expanded(
                  child: _Tab(
                    label: 'Invites',
                    badge: invites.isEmpty ? null : '${invites.length} pending',
                    urgent: true,
                    selected: _invites,
                    onTap: () => setState(() => _invites = true),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_invites) ...[
            SecondaryButton(label: 'Join with an invitation code', icon: Icons.vpn_key_outlined, onPressed: () => context.push('/groups/join')),
            const SizedBox(height: 16),
            if (invites.isEmpty)
              const GCard(
                child: EmptyState(
                  icon: Icons.mail_outline,
                  title: 'No pending invitations',
                  message: 'Invitations sent to your email address appear here.',
                  compact: true,
                ),
              )
            else
              for (final i in invites)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _InviteCard(invite: i),
                ),
          ] else ...[
            for (final i in invites.take(1))
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: _InviteCard(invite: i),
              ),
            if (memberships.isLoading)
              const LoadingView()
            else if (list.isEmpty)
              GCard(
                child: EmptyState(
                  icon: Icons.groups_2_outlined,
                  title: _query.isEmpty ? 'No groups yet' : 'No matching groups',
                  message: _query.isEmpty ? 'Create a group or join one with an invitation code to start coordinating.' : 'Try another search.',
                  actionLabel: _query.isEmpty ? 'Join with a code' : null,
                  onAction: () => context.push('/groups/join'),
                ),
              )
            else
              for (final m in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _GroupCard(
                    membership: m,
                    group: groups[m.groupId],
                    next: upcoming.where((o) => o.groupId == m.groupId && o.isUpcoming).firstOrNull,
                    uid: uid,
                  ),
                ),
            if (list.isNotEmpty) ...[
              const SectionHeader(title: 'Coordination Intelligence', trailing: 'FEATURES'),
              _FeatureCard(
                icon: Icons.event_available_outlined,
                eyebrow: 'Feature 4 · Availability',
                title: 'Group Availability Finder',
                body: 'Propose times, collect responses and let Gather compute the best overlapping slot — existing commitments included.',
                action: 'Open Availability',
                onTap: () => context.push('/groups/${list.first.groupId}?tab=availability'),
              ),
              const SizedBox(height: 12),
              _FeatureCard(
                icon: Icons.insights_outlined,
                eyebrow: 'Feature 6 · Collective health',
                title: 'Reliability Dashboard',
                body: 'Track confirmations, completed events, attendance and last-minute replacements from real records.',
                action: 'View Group Health Analytics',
                onTap: () => context.push('/groups/${list.first.groupId}/reliability'),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.selected, required this.onTap, this.badge, this.urgent = false});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: selected ? AppShadows.card : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label, style: AppText.labelLg),
            if (badge != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: urgent ? AppColors.peachDeep : AppColors.lightGreen, borderRadius: BorderRadius.circular(999)),
                child: Text(badge!, style: AppText.labelSm.copyWith(color: urgent ? AppColors.white : AppColors.forest)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InviteCard extends ConsumerWidget {
  const _InviteCard({required this.invite});
  final Invitation invite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final verified = ref.watch(authStateProvider).asData?.value?.emailVerified ?? false;
    return GCard(
      color: const Color(0xFFFBE3D2),
      borderColor: const Color(0x33D97706),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(color: AppColors.peachDeep, shape: BoxShape.circle),
            child: const Icon(Icons.mail_outline, color: AppColors.white, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(invite.groupName, style: AppText.headlineSm, overflow: TextOverflow.ellipsis),
                    ),
                    if (invite.createdAt != null) StatusPill('Invited ${Fmt.ago(invite.createdAt!)}', tone: PillTone.muted),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${invite.invitedByName} invited you to join this ${invite.groupType.label.toLowerCase()} group.${invite.note != null ? ' “${invite.note}”' : ''}',
                  style: AppText.bodyMd,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    PillAction(
                      label: 'Accept',
                      onPressed: !verified
                          ? () => showSnack(context, 'Verify your email before accepting invitations.', error: true)
                          : () async {
                              final gid = await runAction(
                                context,
                                () => ref.read(groupRepositoryProvider).respondToInvite(invite.id, true),
                                success: 'Welcome to ${invite.groupName}!',
                              );
                              if (gid != null && context.mounted) context.push('/groups/$gid');
                            },
                    ),
                    const SizedBox(width: 8),
                    PillAction(
                      label: 'Decline',
                      background: AppColors.white,
                      foreground: AppColors.charcoal,
                      onPressed: () => runAction(context, () => ref.read(groupRepositoryProvider).respondToInvite(invite.id, false)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupCard extends ConsumerWidget {
  const _GroupCard({required this.membership, required this.group, required this.next, required this.uid});
  final Membership membership;
  final Group? group;
  final Occurrence? next;
  final String uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ref.watch(groupMembersProvider(membership.groupId)).asData?.value ?? const <Membership>[];
    final score = group?.reliabilityScore;
    final roleText = next != null && next!.isResponsible(uid) ? 'You are Lead' : membership.role.label;
    return GCard(
      rail: AppColors.railFor(membership.groupId),
      onTap: () => context.push('/groups/${membership.groupId}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Eyebrow('${membership.groupType.label} · ${group?.memberCount ?? members.length} members')),
              StatusPill(
                score == null ? 'New group' : '${Fmt.percent(score)} Reliable',
                tone: score == null ? PillTone.muted : PillTone.confirmed,
                icon: Icons.verified_outlined,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(membership.groupName, style: AppText.headlineLg),
          const SizedBox(height: 12),
          InsetPanel(
            onTap: next == null ? () => context.push('/events/new?groupId=${membership.groupId}') : () => context.push('/occurrence/${next!.id}'),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(10)),
                  child: Icon(membership.groupType.icon, color: AppColors.onSurfaceVariant),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Eyebrow(next == null ? 'Nothing scheduled' : 'Next gathering'),
                      Text(next?.title ?? 'Plan the first event', style: AppText.headlineSm, overflow: TextOverflow.ellipsis),
                      if (next != null) Text('${Fmt.day(next!.start)} · ${Fmt.time(next!.start)}', style: AppText.bodySm),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward, color: AppColors.onSurfaceVariant),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              StatusPill(
                roleText,
                tone: roleText == 'You are Lead' ? PillTone.responsible : PillTone.neutral,
                icon: membership.role.isAdmin ? Icons.admin_panel_settings_outlined : Icons.person_outline,
              ),
              const Spacer(),
              AvatarStack(people: [for (final m in members) (name: m.displayName, photoUrl: m.photoUrl)], total: group?.memberCount ?? members.length, max: 3),
            ],
          ),
        ],
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({required this.icon, required this.eyebrow, required this.title, required this.body, required this.action, required this.onTap});
  final IconData icon;
  final String eyebrow;
  final String title;
  final String body;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: AppColors.forest, borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: AppColors.lightGreen),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Eyebrow(eyebrow, color: AppColors.charcoal),
                    Text(title, style: AppText.headlineSm),
                    const SizedBox(height: 4),
                    Text(body, style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SecondaryButton(label: action, icon: Icons.open_in_new, onPressed: onTap, dense: true),
        ],
      ),
    );
  }
}
