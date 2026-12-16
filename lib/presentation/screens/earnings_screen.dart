import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/services/api_service.dart';
import '../../data/services/auth_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'my_tips_screen.dart';

/// Ledger entry types (GET /gardener/earnings entries[].entry_type).
const Map<String, String> kEarningTypeLabels = {
  'salary': 'Monthly salary',
  'day_pay': 'Day pay',
  'partial_day': 'Partial day',
  'milestone_bonus': 'Milestone bonus',
  'job_share': 'Job share',
  'no_show_share': 'Customer no-show share',
  'partner_commission': 'Partner commission',
  'compost_commission': 'Compost commission',
  'overtime': 'Overtime',
  'petrol': 'Petrol',
  'referral_m1': 'Referral bonus (month 1)',
  'referral_m6': 'Referral bonus (month 6)',
  'tip': 'Customer tip',
  'adjustment': 'Adjustment',
  'rating_deduction': 'Rating deduction',
  'refund_reversal': 'Refund reversal',
  'compost_reversal': 'Compost reversal',
  'tip_reversal': 'Tip refunded',
  'carry_forward': 'Balance carried forward',
  'tds': 'TDS',
};

const Map<String, IconData> _typeIcons = {
  'salary': Icons.account_balance_wallet_rounded,
  'day_pay': Icons.today_rounded,
  'partial_day': Icons.hourglass_bottom_rounded,
  'milestone_bonus': Icons.emoji_events_rounded,
  'job_share': Icons.handshake_rounded,
  'no_show_share': Icons.person_off_rounded,
  'partner_commission': Icons.storefront_rounded,
  'compost_commission': Icons.compost_rounded,
  'overtime': Icons.more_time_rounded,
  'petrol': Icons.local_gas_station_rounded,
  'referral_m1': Icons.group_add_rounded,
  'referral_m6': Icons.group_add_rounded,
  'tip': Icons.volunteer_activism_rounded,
  'adjustment': Icons.tune_rounded,
  'rating_deduction': Icons.star_half_rounded,
  'tds': Icons.receipt_rounded,
  'carry_forward': Icons.redo_rounded,
};

List<Map<String, dynamic>> _maps(dynamic v) {
  if (v is String && v.isNotEmpty) {
    try { v = jsonDecode(v); } catch (_) { return []; }
  }
  return v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];
}

String _periodLabel(String period) {
  final parts = period.split('-');
  if (parts.length != 2) return period;
  final y = int.tryParse(parts[0]), m = int.tryParse(parts[1]);
  if (y == null || m == null) return period;
  return DateFormat('MMMM yyyy').format(DateTime(y, m, 1));
}

String _claimStatus(String s) => switch (s) {
      'pending' => 'Waiting for approval',
      'approved' => 'Approved',
      'partially_approved' => 'Part approved',
      'rejected' => 'Rejected',
      _ => s,
    };

Color _claimColor(String s) => switch (s) {
      'approved' => AppColors.success,
      'partially_approved' => AppColors.success,
      'rejected' => AppColors.error,
      _ => AppColors.warning,
    };

// ─────────────────────────────────────────────────────────────────────────────
// EARNINGS TAB — the month's ledger (what the payout engine will settle),
// group totals, model C day summary, statements, claims and referrals.
// Pay is monthly; there is no withdrawal.
// ─────────────────────────────────────────────────────────────────────────────
class EarningsScreen extends StatefulWidget {
  const EarningsScreen({super.key});
  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen> {
  final _api = ApiService();
  int _monthsBack = 0;
  Map<String, dynamic> _earnings = {};
  List<Map<String, dynamic>> _statements = [];
  bool _loading = true;

  DateTime get _month {
    final now = DateTime.now();
    return DateTime(now.year, now.month - _monthsBack, 1);
  }

  String get _period => '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        _api.getPolicyEarnings(period: _period),
        _api.getStatements(),
      ]);
      if (!mounted) return;
      setState(() {
        _earnings = results[0] as Map<String, dynamic>;
        _statements = results[1] as List<Map<String, dynamic>>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppToast(context, e is ApiException ? e.message : 'Could not load earnings', isError: true);
    }
  }

  void _shiftMonth(int delta) {
    final next = _monthsBack - delta;
    if (next < 0 || next > 12) return;
    setState(() => _monthsBack = next);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _maps(_earnings['entries']);
    final groups = _maps(_earnings['groups']);
    final total = toNumber(_earnings['total_paise']);
    final dayBased = _earnings['day_based'] is Map ? Map<String, dynamic>.from(_earnings['day_based']) : null;
    final pendingOt = _maps(_earnings['pending_overtime']).length;
    final pendingPetrol = _maps(_earnings['pending_petrol']).length;

    final byDay = <String, List<Map<String, dynamic>>>{};
    for (final e in entries) {
      final day = (e['created_at'] ?? '').toString().split('T').first;
      byDay.putIfAbsent(day, () => []).add(e);
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: RefreshIndicator(
        color: AppColors.forest,
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _header(total)),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  _shortcuts(),
                  const SizedBox(height: 16),
                  if (pendingOt + pendingPetrol > 0) ...[
                    NoticeBox(
                      icon: Icons.pending_actions_rounded,
                      color: AppColors.warning,
                      text: [
                        if (pendingOt > 0) '$pendingOt overtime claim${pendingOt == 1 ? '' : 's'}',
                        if (pendingPetrol > 0) '$pendingPetrol petrol claim${pendingPetrol == 1 ? '' : 's'}',
                      ].join(' and ') + ' waiting for ops approval. Approved claims are added here.',
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (_loading)
                    const SkeletonBox(width: double.infinity, height: 180, radius: 20)
                  else ...[
                    if (dayBased != null) ...[_dayBasedCard(dayBased), const SizedBox(height: 14)],
                    if (groups.isNotEmpty) ...[_groupsCard(groups), const SizedBox(height: 14)],
                    if (entries.isEmpty)
                      const PremiumCard(
                        child: EmptyState(
                          icon: Icons.savings_outlined,
                          title: 'No earnings yet this month',
                          subtitle: 'Completed jobs, attended days, tips and bonuses appear here',
                        ),
                      )
                    else
                      ...byDay.entries.map((g) => _dayGroup(g.key, g.value)),
                  ],
                  const SizedBox(height: 10),
                  const SectionHeader(title: 'Monthly Statements'),
                  const SizedBox(height: 12),
                  if (_statements.isEmpty && !_loading)
                    const PremiumCard(
                      child: EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'No statements yet',
                        subtitle: 'A statement is issued each month for the previous month',
                      ),
                    )
                  else
                    PremiumCard(
                      padding: EdgeInsets.zero,
                      child: Column(children: [
                        for (var i = 0; i < _statements.length; i++)
                          _statementRow(_statements[i], isLast: i == _statements.length - 1),
                      ]),
                    ).animate().fadeIn(delay: 100.ms),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(num total) {
    final isCurrent = _monthsBack == 0;
    return GradientHeader(
      bottomPadding: 28,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('My Earnings',
            style: GoogleFonts.poppins(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.3)),
        Text('Paid monthly to your bank or UPI',
            style: GoogleFonts.poppins(fontSize: 12, color: Colors.white54)),
        const SizedBox(height: 16),
        Row(children: [
          _monthChevron(Icons.chevron_left_rounded, enabled: _monthsBack < 12, onTap: () => _shiftMonth(-1)),
          Expanded(
            child: Text(_periodLabel(_period),
                textAlign: TextAlign.center,
                style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
          ),
          _monthChevron(Icons.chevron_right_rounded, enabled: !isCurrent, onTap: () => _shiftMonth(1)),
        ]),
        const SizedBox(height: 10),
        Center(
          child: _loading
              ? const SkeletonBox(width: 150, height: 44, radius: 8)
              : Text(formatPaise(total),
                  style: GoogleFonts.poppins(fontSize: 38, fontWeight: FontWeight.w900, color: AppColors.gold, letterSpacing: -1.2, height: 1),
                ).animate().fadeIn(duration: 350.ms),
        ),
        const SizedBox(height: 4),
        Center(
          child: Text(isCurrent ? 'This month so far' : 'Total for ${_periodLabel(_period)}',
              style: GoogleFonts.poppins(fontSize: 12, color: Colors.white54, fontWeight: FontWeight.w500)),
        ),
      ]),
    );
  }

  Widget _monthChevron(IconData icon, {required bool enabled, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 34, height: 34,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: enabled ? 0.10 : 0.03), shape: BoxShape.circle),
        child: Icon(icon, size: 22, color: enabled ? Colors.white : Colors.white24),
      ),
    );
  }

  Widget _shortcuts() {
    Widget tile(IconData icon, String label, Color c, VoidCallback onTap) => Expanded(
          child: PremiumCard(
            onTap: onTap,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
            child: Column(children: [
              Icon(icon, size: 22, color: c),
              const SizedBox(height: 6),
              Text(label, textAlign: TextAlign.center,
                  style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.text2)),
            ]),
          ),
        );
    return Row(children: [
      tile(Icons.more_time_rounded, 'Overtime &\npetrol', AppColors.forest,
          () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PayClaimsScreen()))),
      const SizedBox(width: 10),
      tile(Icons.group_add_rounded, 'Referrals', AppColors.info,
          () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ReferralsScreen()))),
      const SizedBox(width: 10),
      tile(Icons.volunteer_activism_rounded, 'My tips', AppColors.earth,
          () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyTipsScreen()))),
    ]);
  }

  Widget _dayBasedCard(Map<String, dynamic> d) {
    final reached = d['milestone_reached'] == true;
    return PremiumCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const FieldLabel('Day-based summary'),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _stat('${d['successful_days'] ?? 0}', 'Successful days')),
          Expanded(child: _stat('${d['milestone_days'] ?? '—'}', 'Days for bonus')),
          Expanded(child: _stat(formatPaise(toNumber(d['successful_day_pay_paise'])), 'Per day')),
        ]),
        const SizedBox(height: 10),
        Text(reached ? 'Milestone bonus reached this month.' : 'Milestone bonus not reached yet.',
            style: GoogleFonts.poppins(fontSize: 12, color: reached ? AppColors.success : AppColors.textMuted)),
      ]),
    );
  }

  Widget _stat(String v, String l) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(v, style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.forest)),
        Text(l, style: GoogleFonts.poppins(fontSize: 10.5, color: AppColors.textMuted)),
      ]);

  Widget _groupsCard(List<Map<String, dynamic>> groups) {
    return PremiumCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const FieldLabel('By type'),
        const SizedBox(height: 8),
        for (final g in groups)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Expanded(child: Text('${g['label'] ?? g['group']}  ·  ${g['count'] ?? 0}',
                  style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text2))),
              Text(formatPaise(toNumber(g['total_paise'])),
                  style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700,
                      color: toNumber(g['total_paise']) < 0 ? AppColors.error : AppColors.text)),
            ]),
          ),
      ]),
    );
  }

  Widget _dayGroup(String day, List<Map<String, dynamic>> items) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Text(formatDate(day, pattern: 'EEE, d MMM'),
            style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.6)),
      ),
      PremiumCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (var i = 0; i < items.length; i++) _entryRow(items[i], isLast: i == items.length - 1),
        ]),
      ),
      const SizedBox(height: 14),
    ]).animate().fadeIn(duration: 250.ms);
  }

  Widget _entryRow(Map<String, dynamic> e, {required bool isLast}) {
    final type = (e['entry_type'] ?? '').toString();
    final amount = toNumber(e['amount_paise']);
    final negative = amount < 0;
    final notes = (e['notes'] ?? '').toString();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderLight, width: isLast ? 0 : 1))),
      child: Row(children: [
        Container(
          width: 38, height: 38,
          decoration: BoxDecoration(
            color: (negative ? AppColors.error : AppColors.forest).withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Icon(_typeIcons[type] ?? Icons.paid_rounded, size: 19, color: negative ? AppColors.error : AppColors.forest),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(kEarningTypeLabels[type] ?? type,
                style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
            if (notes.isNotEmpty)
              Text(notes, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          ]),
        ),
        const SizedBox(width: 8),
        Text(formatPaise(amount),
            style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w800, color: negative ? AppColors.error : AppColors.forest)),
      ]),
    );
  }

  // ── Statements ─────────────────────────────────────────────────────────────
  Widget _statementRow(Map<String, dynamic> s, {required bool isLast}) {
    final paid = s['status'] == 'paid';
    return InkWell(
      onTap: () => _openStatement(s),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderLight, width: isLast ? 0 : 1))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_periodLabel('${s['period'] ?? ''}'),
                  style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: paid ? AppColors.success.withValues(alpha: 0.10) : AppColors.gold.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(paid ? 'Paid${s['paid_at'] != null ? ' · ${formatDate(s['paid_at'], pattern: 'd MMM')}' : ''}' : 'Issued · payment due',
                    style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: paid ? AppColors.success : AppColors.earth)),
              ),
            ]),
          ),
          Text(formatPaise(toNumber(s['net_paise'])),
              style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.forest)),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textFaint),
        ]),
      ),
    );
  }

  Future<void> _openStatement(Map<String, dynamic> summary) async {
    Map<String, dynamic> d = summary;
    try {
      d = await _api.getStatementDetail(toNumber(summary['id']).toInt());
    } catch (_) {/* fall back to the summary row */}
    if (!mounted) return;
    final lines = _maps(d['lines']);
    final paid = d['status'] == 'paid';
    final ratingCount = toNumber(d['rating_count']);
    final tds = toNumber(d['tds_paise']);
    final carriedIn = toNumber(d['carried_in_paise']);
    final carryOut = toNumber(d['carry_forward_paise']);

    // Lines are already in policy 9.2 order; show them under their group.
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final l in lines) {
      grouped.putIfAbsent('${l['group_label'] ?? l['group'] ?? ''}', () => []).add(l);
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.92,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 16),
            Text('${_periodLabel('${d['period'] ?? ''}')} statement',
                style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.text)),
            const SizedBox(height: 14),
            if (grouped.isNotEmpty)
              for (final g in grouped.entries) ...[
                if (g.key.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 2),
                    child: FieldLabel(g.key),
                  ),
                for (final l in g.value)
                  _amountRow('${l['label'] ?? kEarningTypeLabels[l['type']] ?? l['type']}'
                      '${toNumber(l['count']) > 1 ? ' × ${l['count']}' : ''}', toNumber(l['amount_paise'])),
              ]
            else ...[
              _amountRow('Gross earnings', toNumber(d['gross_paise'])),
              _amountRow('Deductions', -toNumber(d['deduction_paise'])),
            ],
            if (carriedIn > 0) _amountRow('Negative balance brought in', -carriedIn),
            if (tds > 0 && !lines.any((l) => l['type'] == 'tds')) _amountRow('TDS', -tds),
            const Divider(height: 22),
            _amountRow('Net payout', toNumber(d['net_paise']), bold: true),
            if (carryOut > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: NoticeBox(
                  icon: Icons.redo_rounded,
                  color: AppColors.warning,
                  text: 'Deductions were more than earnings this month. ${formatPaise(carryOut)} is carried forward and recovered from next month.',
                ),
              ),
            const SizedBox(height: 12),
            if (tds > 0)
              InfoRow(icon: Icons.receipt_rounded, label: 'TDS DEDUCTED', value: formatPaise(tds)),
            if (ratingCount > 0)
              InfoRow(icon: Icons.star_rounded, label: 'RATING (90-DAY WINDOW)', value: '${d['rating_avg'] ?? '—'} · $ratingCount reviews'),
            if (paid)
              InfoRow(
                icon: Icons.check_circle_rounded,
                label: 'PAID',
                value: '${formatDate(d['paid_at'])}'
                    '${(d['payment_reference'] ?? '').toString().isNotEmpty ? ' · Ref ${d['payment_reference']}' : ''}',
              ),
          ],
        ),
      ),
    );
  }

  Widget _amountRow(String label, num paise, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(label, style: GoogleFonts.poppins(fontSize: 13, fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: AppColors.text2))),
        Text(formatPaise(paise),
            style: GoogleFonts.poppins(
              fontSize: bold ? 17 : 14,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
              color: paise < 0 ? AppColors.error : bold ? AppColors.forest : AppColors.text,
            )),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// OVERTIME & PETROL CLAIMS — overtime claims are raised automatically from the
// last job's end time; petrol claims are sent here with a receipt photo.
// Both are paid on the monthly statement after ops approval.
// ─────────────────────────────────────────────────────────────────────────────
class PayClaimsScreen extends StatefulWidget {
  const PayClaimsScreen({super.key});
  @override
  State<PayClaimsScreen> createState() => _PayClaimsScreenState();
}

class _PayClaimsScreenState extends State<PayClaimsScreen> {
  final _api = ApiService();
  List<Map<String, dynamic>> _overtime = [], _petrol = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await Future.wait([_api.getOvertimeClaims(), _api.getPetrolClaims()]);
      if (!mounted) return;
      setState(() { _overtime = r[0]; _petrol = r[1]; _loading = false; });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppToast(context, e.message, isError: true);
    }
  }

  Future<void> _newPetrol() async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _PetrolClaimSheet(),
    );
    if (ok == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.forest,
        onPressed: _newPetrol,
        icon: const Icon(Icons.local_gas_station_rounded, color: Colors.white),
        label: Text('Petrol claim', style: GoogleFonts.poppins(color: Colors.white, fontWeight: FontWeight.w600)),
      ),
      body: Column(children: [
        const BackHeader(title: 'Overtime & petrol', subtitle: 'Paid on your monthly statement after approval'),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.forest,
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              children: [
                const SectionHeader(title: 'Overtime'),
                const SizedBox(height: 10),
                if (_loading)
                  const SkeletonCard()
                else if (_overtime.isEmpty)
                  const PremiumCard(child: EmptyState(icon: Icons.more_time_rounded, title: 'No overtime claims',
                      subtitle: 'Work past your hours on a job and a claim is raised for ops to approve'))
                else
                  for (final c in _overtime) _claimCard(
                    title: formatDate(c['date']),
                    subtitle: '${c['claimed_minutes'] ?? 0} min claimed',
                    amount: toNumber(c['approved_paise'] ?? c['claimed_paise']),
                    status: '${c['status'] ?? 'pending'}',
                    reason: c['decision_reason']?.toString(),
                  ),
                const SizedBox(height: 18),
                const SectionHeader(title: 'Petrol'),
                const SizedBox(height: 10),
                if (_loading)
                  const SkeletonCard()
                else if (_petrol.isEmpty)
                  const PremiumCard(child: EmptyState(icon: Icons.local_gas_station_rounded, title: 'No petrol claims',
                      subtitle: 'Tap "Petrol claim" to send one with the receipt'))
                else
                  for (final c in _petrol) _claimCard(
                    title: formatDate(c['claim_date']),
                    subtitle: c['km'] != null ? '${c['km']} km' : 'Petrol',
                    amount: toNumber(c['approved_paise'] ?? c['amount_paise']),
                    status: '${c['status'] ?? 'pending'}',
                    reason: c['decision_reason']?.toString(),
                  ),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  Widget _claimCard({required String title, required String subtitle, required num amount, required String status, String? reason}) {
    final c = _claimColor(status);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PremiumCard(
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: GoogleFonts.poppins(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.text)),
            Text(subtitle, style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.textMuted)),
            const SizedBox(height: 4),
            Text(_claimStatus(status), style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700, color: c)),
            if (reason != null && reason.isNotEmpty)
              Text(reason, style: GoogleFonts.poppins(fontSize: 11, color: AppColors.text2)),
          ])),
          Text(formatPaise(amount), style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.forest)),
        ]),
      ),
    );
  }
}

class _PetrolClaimSheet extends StatefulWidget {
  const _PetrolClaimSheet();
  @override
  State<_PetrolClaimSheet> createState() => _PetrolClaimSheetState();
}

class _PetrolClaimSheetState extends State<_PetrolClaimSheet> {
  DateTime _date = DateTime.now();
  final _km = TextEditingController();
  final _amount = TextEditingController();
  final _notes = TextEditingController();
  XFile? _receipt;
  bool _saving = false;

  @override
  void dispose() {
    _km.dispose();
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year, now.month - 1, 1),
      lastDate: now,
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _pickReceipt(ImageSource src) async {
    final f = await ImagePicker().pickImage(source: src, imageQuality: 80, maxWidth: 1600);
    if (f != null) setState(() => _receipt = f);
  }

  Future<void> _submit() async {
    final km = num.tryParse(_km.text.trim());
    final amt = num.tryParse(_amount.text.trim());
    if (km == null && amt == null) {
      showAppToast(context, 'Enter the kilometres or the amount.', isError: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await ApiService().submitPetrolClaim(
        claimDate: DateFormat('yyyy-MM-dd').format(_date),
        km: km, amountRupees: amt, notes: _notes.text, receipt: _receipt,
      );
      if (!mounted) return;
      showAppToast(context, 'Petrol claim sent for approval', isSuccess: true);
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _saving = false); showAppToast(context, e.message, isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(color: AppColors.bgCard, borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        child: SafeArea(top: false, child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text('Petrol claim', style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text)),
            const SizedBox(height: 4),
            Text('Claims for a month close early next month. Ops approves before payment.',
                style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.textMuted)),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event_rounded),
              label: Text(DateFormat('d MMM yyyy').format(_date)),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: _km, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Kilometres'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Amount (₹)'))),
            ]),
            const SizedBox(height: 10),
            TextField(controller: _notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes (optional)')),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: () => _pickReceipt(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined), label: const Text('Receipt photo'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(onPressed: () => _pickReceipt(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined), label: const Text('Gallery'))),
            ]),
            if (_receipt != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Receipt attached: ${_receipt!.name}', style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.success)),
              ),
            const SizedBox(height: 16),
            GkmButton(label: 'Send claim', loading: _saving, onTap: _submit),
          ]),
        )),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// REFERRALS — gardeners I referred and their milestone status.
// ─────────────────────────────────────────────────────────────────────────────
class ReferralsScreen extends StatefulWidget {
  const ReferralsScreen({super.key});
  @override
  State<ReferralsScreen> createState() => _ReferralsScreenState();
}

class _ReferralsScreenState extends State<ReferralsScreen> {
  List<Map<String, dynamic>> _rows = [];
  Map<String, dynamic> _program = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await ApiService().getReferralProgram();
      if (mounted) {
        setState(() {
          _rows = (r['rows'] as List).cast<Map<String, dynamic>>();
          _program = (r['program'] as Map<String, dynamic>?) ?? {};
          _loading = false;
        });
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppToast(context, e.message, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = context.watch<AuthProvider>().user?['referral_code']?.toString();
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        const BackHeader(title: 'Referrals', subtitle: 'Bonuses are paid on your monthly statement'),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.forest,
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                if (code != null && code.isNotEmpty) ...[
                  PremiumCard(child: Row(children: [
                    const Icon(Icons.qr_code_rounded, color: AppColors.forest),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const FieldLabel('Your referral code'),
                      SelectableText(code, style: GoogleFonts.poppins(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.forest)),
                      Text('A new gardener enters this code when registering.',
                          style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
                    ])),
                  ])),
                  const SizedBox(height: 14),
                ],
                if (_program['month1_paise'] is num && _program['month6_paise'] is num) ...[
                  PremiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Icon(Icons.card_giftcard_rounded, color: AppColors.forest),
                      const SizedBox(width: 10),
                      Expanded(child: Text('Earn up to ${formatPaise(_program['total_paise'] ?? ((_program['month1_paise'] as num) + (_program['month6_paise'] as num)))} per referral',
                          style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text))),
                    ]),
                    const SizedBox(height: 8),
                    Text('${formatPaise(_program['month1_paise'] as num)} after your referral completes ${_program['m1_days'] ?? 30} days from their first job.',
                        style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2)),
                    const SizedBox(height: 4),
                    Text('${formatPaise(_program['month6_paise'] as num)} more after ${_program['m6_months'] ?? 6} successful months'
                        '${_program['window_months'] != null ? ' within ${_program['window_months']} months of joining' : ''}.',
                        style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2)),
                  ])),
                  const SizedBox(height: 14),
                ],
                if (_loading)
                  const SkeletonCard()
                else if (_rows.isEmpty)
                  const PremiumCard(child: EmptyState(icon: Icons.group_add_rounded, title: 'No referrals yet',
                      subtitle: 'Gardeners who join with your code appear here'))
                else
                  for (final r in _rows) Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: PremiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${(r['referred'] is Map ? r['referred']['name'] : null) ?? 'Gardener'}',
                          style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
                      Text('Status: ${r['status'] ?? '—'}${r['joined'] != null ? ' · joined ${formatDate(r['joined'])}' : ''}',
                          style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.textMuted)),
                      const SizedBox(height: 6),
                      Text('Successful months: ${r['successful_months'] ?? 0}',
                          style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2)),
                      Wrap(spacing: 8, children: [
                        _paidChip(_bonusLabel('Month 1 bonus', r['month1_paise']), r['m1_paid'] == true),
                        _paidChip(_bonusLabel('Month 6 bonus', r['month6_paise']), r['m6_paid'] == true),
                      ]),
                      if (r['earned_paise'] is num && (r['earned_paise'] as num) > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('Earned so far: ${formatPaise(r['earned_paise'] as num)}',
                              style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.success)),
                        ),
                    ])),
                  ),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  String _bonusLabel(String label, dynamic paise) =>
      paise is num ? '$label ${formatPaise(paise)}' : label;

  Widget _paidChip(String label, bool paid) => Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: (paid ? AppColors.success : AppColors.textFaint).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text('$label: ${paid ? 'paid' : 'not yet'}',
            style: GoogleFonts.poppins(fontSize: 10.5, fontWeight: FontWeight.w600, color: paid ? AppColors.success : AppColors.textMuted)),
      );
}
