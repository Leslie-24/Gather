import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/inline_image.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../../announcements/data/announcement_repository.dart';
import '../../availability/data/availability_repository.dart';
import '../../events/data/event_repository.dart';
import '../../events/presentation/widgets/occurrence_card.dart';
import '../data/group_repository.dart';
import '../domain/group_models.dart';

class GroupDetailScreen extends ConsumerStatefulWidget {
  const GroupDetailScreen({super.key, required this.groupId, this.initialTab});
  final String groupId;
  final String? initialTab;

  @override
  ConsumerState<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

const _tabs = ['events', 'members', 'announcements', 'availability', 'activity'];

class _GroupDetailScreenState extends ConsumerState<GroupDetailScreen> with SingleTickerProviderStateMixin {
  late final TabController _tc = TabController(
    length: _tabs.length,
    vsync: this,
    initialIndex: _tabs.indexOf(widget.initialTab ?? 'events').clamp(0, _tabs.length - 1),
  );

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final group = ref.watch(groupProvider(widget.groupId));
    final me = ref.watch(myMembershipProvider(widget.groupId));
    final isAdmin = me?.role.isAdmin ?? false;
    return group.when(
      loading: () => const Scaffold(body: LoadingView()),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: ErrorView(error: e),
      ),
      data: (g) {
        if (g == null || me == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const EmptyState(
              icon: Icons.group_off_outlined,
              title: 'Group unavailable',
              message: 'This group was deleted or you are no longer a member.',
            ),
          );
        }
        return Scaffold(
          floatingActionButton: _fab(context, g, me),
          body: NestedScrollView(
            headerSliverBuilder: (_, _) => [
              SliverAppBar(
                pinned: true,
                expandedHeight: 196,
                backgroundColor: AppColors.ivory,
                actions: [
                  IconButton(tooltip: 'Reliability', onPressed: () => context.push('/groups/${g.id}/reliability'), icon: const Icon(Icons.insights_outlined)),
                  PopupMenuButton<String>(
                    onSelected: (v) => _menu(context, v, g, me),
                    itemBuilder: (_) => [
                      if (isAdmin) const PopupMenuItem(value: 'edit', child: Text('Edit group & settings')),
                      if (isAdmin) const PopupMenuItem(value: 'invite', child: Text('Invite members')),
                      const PopupMenuItem(value: 'history', child: Text('Event history')),
                      const PopupMenuItem(value: 'leave', child: Text('Leave group')),
                    ],
                  ),
                ],
                flexibleSpace: FlexibleSpaceBar(
                  background: Container(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 96, AppSpacing.margin, 56),
                    decoration: BoxDecoration(
                      image: photoProvider(g.photoUrl) == null ? null : DecorationImage(image: photoProvider(g.photoUrl)!, fit: BoxFit.cover, opacity: 0.18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Eyebrow('${g.type.label} · ${g.memberCount} members · You: ${me.role.label}'),
                        Text(g.name, style: AppText.headlineLg, maxLines: 1, overflow: TextOverflow.ellipsis),
                        if (g.description.isNotEmpty) Text(g.description, style: AppText.bodySm, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                ),
                bottom: TabBar(
                  controller: _tc,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: const [
                    Tab(text: 'Events'),
                    Tab(text: 'Members'),
                    Tab(text: 'Announcements'),
                    Tab(text: 'Availability'),
                    Tab(text: 'Activity'),
                  ],
                ),
              ),
            ],
            body: TabBarView(
              controller: _tc,
              children: [
                _EventsTab(group: g),
                _MembersTab(group: g, me: me),
                _AnnouncementsTab(group: g, me: me),
                _AvailabilityTab(group: g),
                _ActivityTab(group: g),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget? _fab(BuildContext context, Group g, Membership me) {
    return AnimatedBuilder(
      animation: _tc,
      builder: (_, _) {
        final (label, icon, onTap) = switch (_tc.index) {
          0 => ('New Event', Icons.add, () => context.push('/events/new?groupId=${g.id}')),
          1 when me.role.isAdmin => ('Invite', Icons.person_add_alt, () => showInviteSheet(context, g)),
          2 when me.role.isAdmin => ('Announce', Icons.campaign_outlined, () => context.push('/groups/${g.id}/announcements/new')),
          3 => ('Find a Time', Icons.event_available_outlined, () => context.push('/groups/${g.id}/availability/new')),
          _ => ('', Icons.add, null),
        };
        if (onTap == null) return const SizedBox.shrink();
        return FloatingActionButton.extended(
          heroTag: 'group-fab',
          backgroundColor: AppColors.forestDeep,
          foregroundColor: AppColors.white,
          onPressed: onTap,
          icon: Icon(icon),
          label: Text(label),
        );
      },
    );
  }

  Future<void> _menu(BuildContext context, String v, Group g, Membership me) async {
    switch (v) {
      case 'edit':
        context.push('/groups/${g.id}/edit');
      case 'invite':
        showInviteSheet(context, g);
      case 'history':
        context.push('/groups/${g.id}/history');
      case 'leave':
        final ok = await confirmDialog(
          context,
          title: 'Leave ${g.name}?',
          message: me.role == MemberRole.owner
              ? 'You are the owner. If other members remain you must transfer ownership first; if you are the last member the group is deleted.'
              : 'Your upcoming responsibilities in this group will be released and administrators notified.',
          confirm: 'Leave',
          destructive: true,
        );
        if (!ok || !context.mounted) return;
        final done = await runAction(context, () => ref.read(groupRepositoryProvider).leaveGroup(g.id).then((_) => true), success: 'You left ${g.name}.');
        if (done == true && context.mounted) context.go('/groups');
    }
  }
}

/* ------------------------------- Events ------------------------------- */

class _EventsTab extends ConsumerWidget {
  const _EventsTab({required this.group});
  final Group group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = dateOnly(DateTime.now());
    final occ = ref.watch(groupOccurrencesProvider((groupId: group.id, from: now, to: now.add(const Duration(days: 90)))));
    return AsyncView(
      value: occ,
      data: (list) {
        final upcoming = list.where((o) => o.isUpcoming || o.end.isAfter(DateTime.now())).toList();
        return ListView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 120),
          children: [
            if (upcoming.isEmpty)
              EmptyState(
                icon: Icons.event_note_outlined,
                title: 'No upcoming events',
                message: 'Schedule the first gathering for ${group.name}.',
                actionLabel: 'New event',
                onAction: () => context.push('/events/new?groupId=${group.id}'),
              )
            else
              for (final o in upcoming)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: OccurrenceCard(occ: o, showDate: true),
                ),
            GhostButton(
              label: 'View event history',
              icon: Icons.history,
              color: AppColors.forest,
              onPressed: () => context.push('/groups/${group.id}/history'),
            ),
          ],
        );
      },
    );
  }
}

/* ------------------------------- Members ------------------------------- */

class _MembersTab extends ConsumerWidget {
  const _MembersTab({required this.group, required this.me});
  final Group group;
  final Membership me;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ref.watch(groupMembersProvider(group.id));
    final invites = me.role.isAdmin ? (ref.watch(groupInvitesProvider(group.id)).asData?.value ?? const <Invitation>[]) : const <Invitation>[];
    return AsyncView(
      value: members,
      data: (list) => ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 120),
        children: [
          for (final m in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                onTap: me.role.isAdmin && m.userId != me.userId && m.role != MemberRole.owner ? () => _memberActions(context, ref, m) : null,
                child: Row(
                  children: [
                    MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(m.displayName + (m.userId == me.userId ? ' (You)' : ''), style: AppText.labelLg),
                          if (m.joinedAt != null) Text('Joined ${Fmt.day(m.joinedAt!)}', style: AppText.bodySm),
                        ],
                      ),
                    ),
                    StatusPill(
                      m.role.label,
                      tone: m.role == MemberRole.owner ? PillTone.responsible : (m.role == MemberRole.admin ? PillTone.confirmed : PillTone.neutral),
                    ),
                    if (me.role == MemberRole.owner && m.userId != me.userId)
                      IconButton(tooltip: 'Member actions', icon: const Icon(Icons.more_vert), onPressed: () => _memberActions(context, ref, m)),
                  ],
                ),
              ),
            ),
          if (invites.isNotEmpty) ...[
            const SectionHeader(title: 'Active invitations'),
            for (final i in invites)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(i.kind == 'email' ? Icons.mail_outline : Icons.vpn_key_outlined),
                title: Text(i.kind == 'email' ? i.email ?? '' : 'Code ${i.code}'),
                subtitle: Text('${i.kind == 'code' ? '${i.useCount}/${i.maxUses} used · ' : ''}expires ${Fmt.day(i.expiresAt)}'),
                trailing: TextButton(
                  onPressed: () => runAction(context, () => ref.read(groupRepositoryProvider).revokeInvite(i.id), success: 'Invitation revoked.'),
                  child: const Text('Revoke'),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _memberActions(BuildContext context, WidgetRef ref, Membership m) async {
    final repo = ref.read(groupRepositoryProvider);
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: MemberAvatar(name: m.displayName, photoUrl: m.photoUrl),
              title: Text(m.displayName, style: AppText.headlineSm),
              subtitle: Text(m.role.label),
            ),
            const Divider(),
            if (m.role == MemberRole.member)
              ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: const Text('Make administrator'),
                onTap: () => Navigator.pop(ctx, 'promote'),
              ),
            if (m.role == MemberRole.admin && me.role == MemberRole.owner)
              ListTile(leading: const Icon(Icons.person_outline), title: const Text('Remove administrator role'), onTap: () => Navigator.pop(ctx, 'demote')),
            if (me.role == MemberRole.owner)
              ListTile(
                leading: const Icon(Icons.workspace_premium_outlined),
                title: const Text('Transfer ownership'),
                onTap: () => Navigator.pop(ctx, 'owner'),
              ),
            if (m.role == MemberRole.member || me.role == MemberRole.owner)
              ListTile(
                leading: const Icon(Icons.person_remove_outlined, color: AppColors.coral),
                title: const Text('Remove from group', style: TextStyle(color: AppColors.coral)),
                onTap: () => Navigator.pop(ctx, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case 'promote':
        await runAction(context, () => repo.setRole(group.id, m.userId, MemberRole.admin), success: '${m.displayName} is now an administrator.');
      case 'demote':
        await runAction(context, () => repo.setRole(group.id, m.userId, MemberRole.member), success: 'Role updated.');
      case 'owner':
        if (await confirmDialog(
              context,
              title: 'Transfer ownership?',
              message: '${m.displayName} will become the owner and you will become an administrator.',
              confirm: 'Transfer',
            ) &&
            context.mounted) {
          await runAction(context, () => repo.transferOwnership(group.id, m.userId), success: 'Ownership transferred.');
        }
      case 'remove':
        if (await confirmDialog(
              context,
              title: 'Remove ${m.displayName}?',
              message: 'Their upcoming responsibilities in this group will be released for reassignment.',
              confirm: 'Remove',
              destructive: true,
            ) &&
            context.mounted) {
          await runAction(context, () => repo.removeMember(group.id, m.userId), success: 'Member removed.');
        }
    }
  }
}

Future<void> showInviteSheet(BuildContext context, Group g) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => _InviteSheet(group: g),
  );
}

class _InviteSheet extends ConsumerStatefulWidget {
  const _InviteSheet({required this.group});
  final Group group;

  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  ({String code, String link})? _invite;
  bool _creating = false;
  final _email = TextEditingController();
  final _emailForm = GlobalKey<FormState>();

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => _creating = true);
    final r = await runAction(context, () => ref.read(groupRepositoryProvider).createInviteCode(widget.group.id));
    if (mounted) {
      setState(() {
        _invite = r ?? _invite;
        _creating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Invite to ${widget.group.name}', style: AppText.headlineMd),
          const SizedBox(height: 16),
          Text('Share a code', style: AppText.labelLg),
          const SizedBox(height: 8),
          if (_invite == null)
            SecondaryButton(label: 'Generate invitation code', icon: Icons.vpn_key_outlined, loading: _creating, onPressed: _create)
          else
            InsetPanel(
              color: AppColors.lightGreen,
              child: Column(
                children: [
                  SelectableText(_invite!.code, style: AppText.headlineLg.copyWith(letterSpacing: 6, color: AppColors.forest)),
                  Text('Valid for 7 days · up to 50 people', style: AppText.bodySm),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      GhostButton(
                        label: 'Copy',
                        icon: Icons.copy,
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _invite!.code));
                          showSnack(context, 'Code copied.');
                        },
                      ),
                      GhostButton(
                        label: 'Share',
                        icon: Icons.ios_share,
                        onPressed: () => SharePlus.instance.share(
                          ShareParams(
                            text: 'Join "${widget.group.name}" on Gather.\nCode: ${_invite!.code}\nOr tap: ${_invite!.link}',
                            subject: 'Gather invitation',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          const SizedBox(height: 20),
          Text('Invite by email', style: AppText.labelLg),
          const SizedBox(height: 8),
          Form(
            key: _emailForm,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    validator: Validators.email,
                    decoration: const InputDecoration(hintText: 'name@example.com'),
                  ),
                ),
                const SizedBox(width: 8),
                PrimaryButton(
                  label: 'Send',
                  expand: false,
                  onPressed: () async {
                    if (!_emailForm.currentState!.validate()) return;
                    final already = await runAction(context, () => ref.read(groupRepositoryProvider).inviteByEmail(widget.group.id, _email.text));
                    if (already == null || !context.mounted) return;
                    showSnack(context, already ? 'Already invited.' : 'Invitation sent. They will see it under Groups → Invites.');
                    _email.clear();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/* ---------------------------- Announcements ---------------------------- */

class _AnnouncementsTab extends ConsumerWidget {
  const _AnnouncementsTab({required this.group, required this.me});
  final Group group;
  final Membership me;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(groupAnnouncementsProvider(group.id));
    return AsyncView(
      value: list,
      data: (items) => items.isEmpty
          ? EmptyState(
              icon: Icons.campaign_outlined,
              title: 'No announcements',
              message: me.role.isAdmin ? 'Post an update and optionally require members to acknowledge it.' : 'Administrators will post updates here.',
              actionLabel: me.role.isAdmin ? 'New announcement' : null,
              onAction: () => context.push('/groups/${group.id}/announcements/new'),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 120),
              children: [
                for (final a in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: GCard(
                      rail: a.pinned ? AppColors.peachDeep : null,
                      onTap: () => context.push('/announcement/${a.id}'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (a.pinned)
                                const Padding(
                                  padding: EdgeInsets.only(right: 6),
                                  child: Icon(Icons.push_pin_outlined, size: 16, color: AppColors.peachDeep),
                                ),
                              Expanded(child: Text(a.title, style: AppText.headlineSm)),
                              if (a.createdAt != null) Text(Fmt.ago(a.createdAt!), style: AppText.bodySm),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            a.body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Text('By ${a.authorName}', style: AppText.bodySm),
                              const Spacer(),
                              if (a.requireAck)
                                StatusPill(
                                  '${a.ackCount}/${a.targetCount} acknowledged',
                                  tone: a.ackCount >= a.targetCount && a.targetCount > 0 ? PillTone.confirmed : PillTone.pending,
                                  icon: Icons.fact_check_outlined,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

/* ----------------------------- Availability ----------------------------- */

class _AvailabilityTab extends ConsumerWidget {
  const _AvailabilityTab({required this.group});
  final Group group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final proposals = ref.watch(groupProposalsProvider(group.id));
    return AsyncView(
      value: proposals,
      data: (list) => ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 120),
        children: [
          GCard(
            color: AppColors.lightGreen,
            child: Row(
              children: [
                const Icon(Icons.tips_and_updates_outlined, color: AppColors.forest),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Propose a few times; members answer Yes / Maybe / No and Gather ranks the options using everyone\'s existing commitments and weekly availability.',
                    style: AppText.bodyMd,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          GhostButton(
            label: 'Set my weekly availability',
            icon: Icons.schedule,
            color: AppColors.forest,
            onPressed: () => context.push('/profile/availability'),
          ),
          const SizedBox(height: 8),
          if (list.isEmpty)
            EmptyState(
              icon: Icons.event_available_outlined,
              title: 'No availability polls',
              message: 'Start one to find the best time for everyone.',
              actionLabel: 'Find a time',
              onAction: () => context.push('/groups/${group.id}/availability/new'),
            )
          else
            for (final p in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: GCard(
                  onTap: () => context.push('/availability/${p.id}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(p.title, style: AppText.headlineSm)),
                          StatusPill(
                            p.isOpen ? 'Polling Active' : (p.status == 'finalized' ? 'Time Confirmed' : 'Closed'),
                            tone: p.isOpen ? PillTone.pending : PillTone.confirmed,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${p.responseCount} of ${p.results?.totalMembers ?? group.memberCount} responded · ${Fmt.duration(Duration(minutes: p.durationMinutes))}',
                        style: AppText.bodySm,
                      ),
                      if (p.finalStart != null) Text('Final: ${Fmt.dateTime(p.finalStart!)}', style: AppText.labelMd.copyWith(color: AppColors.forest)),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/* ------------------------------- Activity ------------------------------- */

class _ActivityTab extends ConsumerWidget {
  const _ActivityTab({required this.group});
  final Group group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logs = ref.watch(groupActivityProvider(group.id));
    return AsyncView(
      value: logs,
      data: (list) => ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 120),
        children: [
          SecondaryButton(label: 'Open Reliability Dashboard', icon: Icons.insights_outlined, onPressed: () => context.push('/groups/${group.id}/reliability')),
          const SizedBox(height: 16),
          if (list.isEmpty)
            const EmptyState(icon: Icons.timeline, title: 'No activity yet', message: 'Changes to events, responsibilities and membership appear here.')
          else
            for (final l in list)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: MemberAvatar(name: l.actorName, size: 34),
                title: Text(l.message, style: AppText.bodyMd),
                subtitle: Text(l.createdAt == null ? '' : Fmt.ago(l.createdAt!), style: AppText.bodySm),
                onTap: l.occurrenceId == null ? null : () => context.push('/occurrence/${l.occurrenceId}'),
              ),
        ],
      ),
    );
  }
}
