import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Policy v1.1 earnings: the month's running ledger (job shares, day pay,
/// overtime, milestones, referrals, salary, deductions) plus the monthly
/// payout statements issued on the 4th and paid by the 7th.
///
/// Distinct from the legacy EarningsScreen tab (stats + charts): this screen
/// shows the exact paise the payout engine will settle.
class PolicyEarningsScreen extends StatefulWidget {
  const PolicyEarningsScreen({super.key});
  @override
  State<PolicyEarningsScreen> createState() => _PolicyEarningsScreenState();
}

class _PolicyEarningsScreenState extends State<PolicyEarningsScreen> {
  final _api = ApiService();
  int _monthsBack = 0; // 0 = current month, up to 12 back
  Map<String, dynamic>? _earnings;
  List<Map<String, dynamic>> _statements = [];
  bool _loading = true;

  DateTime get _month {
    final now = DateTime.now();
    return DateTime(now.year, now.month - _monthsBack, 1);
  }

  String get _period =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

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

  // ── Formatting ──────────────────────────────────────────────────────────────

  static String inr(num paise) {
    final rupees = paise.abs() / 100;
    final whole = rupees.truncateToDouble() == rupees;
    final s = whole
        ? NumberFormat.decimalPattern('en_IN').format(rupees)
        : NumberFormat('#,##,##0.00', 'en_IN').format(rupees);
    return '${paise < 0 ? '−' : ''}₹$s';
  }

  static String _periodLabel(String period) {
    final parts = period.split('-');
    final d = DateTime(int.parse(parts[0]), int.parse(parts[1]), 1);
    return DateFormat('MMMM yyyy').format(d);
  }

  static const _typeLabels = <String, String>{
    'job_share': 'Job share',
    'compost_commission': 'Compost commission',
    'day_pay': 'Day pay',
    'partial_day': 'Partial day',
    'overtime': 'Overtime',
    'milestone_bonus': '4-day milestone bonus',
    'referral_m1': 'Referral bonus (month 1)',
    'referral_m6': 'Referral bonus (month 6)',
    'salary': 'Monthly salary',
    'rating_deduction': 'Rating deduction',
    'adjustment': 'Adjustment',
  };

  static const _typeIcons = <String, IconData>{
    'job_share': Icons.handshake_rounded,
    'compost_commission': Icons.compost_rounded,
    'day_pay': Icons.today_rounded,
    'partial_day': Icons.hourglass_bottom_rounded,
    'overtime': Icons.more_time_rounded,
    'milestone_bonus': Icons.emoji_events_rounded,
    'referral_m1': Icons.group_add_rounded,
    'referral_m6': Icons.group_add_rounded,
    'salary': Icons.account_balance_wallet_rounded,
    'rating_deduction': Icons.star_half_rounded,
    'adjustment': Icons.tune_rounded,
  };

  // ── Build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final entries = ((_earnings?['entries'] ?? []) as List)
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final total = (_earnings?['total_paise'] as num?) ?? 0;

    // Group entries by calendar day, newest day first (API is newest-first).
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final e in entries) {
      final day = (e['created_at'] ?? '').toString().split('T').first;
      groups.putIfAbsent(day, () => []).add(e);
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
                  if (_loading)
                    const SkeletonBox(width: double.infinity, height: 180, radius: 20)
                  else if (entries.isEmpty)
                    const PremiumCard(
                      child: EmptyState(
                        icon: Icons.savings_outlined,
                        title: 'No earnings yet this month',
                        subtitle: 'Completed jobs, attended days and bonuses appear here',
                      ),
                    )
                  else
                    ...groups.entries.map((g) => _dayGroup(g.key, g.value)),
                  const SizedBox(height: 10),
                  const SectionHeader(title: 'Monthly Statements'),
                  const SizedBox(height: 12),
                  if (_statements.isEmpty && !_loading)
                    const PremiumCard(
                      child: EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'No statements yet',
                        subtitle: 'Your first statement is issued on the 4th of next month',
                      ),
                    )
                  else
                    PremiumCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: _statements.asMap().entries.map((e) {
                          return _statementRow(e.value, isLast: e.key == _statements.length - 1);
                        }).toList(),
                      ),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            GestureDetector(
              onTap: () => Navigator.pop(context),
              child: Container(
                width: 38, height: 38,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.08),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withOpacity(0.15)),
                ),
                child: const Icon(Icons.arrow_back_rounded, size: 20, color: Colors.white70),
              ),
            ),
            const SizedBox(width: 14),
            Text('My Earnings',
                style: GoogleFonts.poppins(
                    fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.3)),
          ]),
          const SizedBox(height: 18),
          Row(
            children: [
              _monthChevron(Icons.chevron_left_rounded, enabled: _monthsBack < 12, onTap: () => _shiftMonth(-1)),
              Expanded(
                child: Text(_periodLabel(_period),
                    textAlign: TextAlign.center,
                    style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
              ),
              _monthChevron(Icons.chevron_right_rounded, enabled: !isCurrent, onTap: () => _shiftMonth(1)),
            ],
          ),
          const SizedBox(height: 10),
          Center(
            child: _loading
                ? const SkeletonBox(width: 150, height: 44, radius: 8)
                : Text(inr(total),
                    style: GoogleFonts.poppins(
                      fontSize: 38, fontWeight: FontWeight.w900, color: AppColors.gold,
                      letterSpacing: -1.2, height: 1,
                    )).animate().fadeIn(duration: 350.ms),
          ),
          const SizedBox(height: 4),
          Center(
            child: Text(isCurrent ? 'This month so far' : 'Total for ${_periodLabel(_period)}',
                style: GoogleFonts.poppins(fontSize: 12, color: Colors.white54, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  Widget _monthChevron(IconData icon, {required bool enabled, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 34, height: 34,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(enabled ? 0.10 : 0.03),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 22, color: enabled ? Colors.white : Colors.white24),
      ),
    );
  }

  Widget _dayGroup(String day, List<Map<String, dynamic>> items) {
    String label = day;
    try {
      label = DateFormat('EEE, d MMM').format(DateTime.parse(day));
    } catch (_) {}
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Text(label,
              style: GoogleFonts.poppins(
                  fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.6)),
        ),
        PremiumCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: items.asMap().entries.map((e) {
              return _entryRow(e.value, isLast: e.key == items.length - 1);
            }).toList(),
          ),
        ),
        const SizedBox(height: 14),
      ],
    ).animate().fadeIn(duration: 250.ms);
  }

  Widget _entryRow(Map<String, dynamic> e, {required bool isLast}) {
    final type = (e['entry_type'] ?? '').toString();
    final amount = (e['amount_paise'] as num?) ?? 0;
    final negative = amount < 0;
    final notes = (e['notes'] ?? '').toString();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.borderLight, width: isLast ? 0 : 1)),
      ),
      child: Row(children: [
        Container(
          width: 38, height: 38,
          decoration: BoxDecoration(
            color: negative ? AppColors.error.withOpacity(0.08) : AppColors.forest.withOpacity(0.08),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Icon(_typeIcons[type] ?? Icons.paid_rounded, size: 19,
              color: negative ? AppColors.error : AppColors.forest),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_typeLabels[type] ?? type,
                style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
            if (notes.isNotEmpty)
              Text(notes,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          ]),
        ),
        const SizedBox(width: 8),
        Text(inr(amount),
            style: GoogleFonts.poppins(
                fontSize: 14, fontWeight: FontWeight.w800,
                color: negative ? AppColors.error : AppColors.forest)),
      ]),
    );
  }

  // ── Statements ──────────────────────────────────────────────────────────────

  Widget _statementRow(Map<String, dynamic> s, {required bool isLast}) {
    final paid = s['status'] == 'paid';
    final net = (s['net_paise'] as num?) ?? 0;
    String paidDate = '';
    if (paid && s['paid_at'] != null) {
      try {
        paidDate = DateFormat('d MMM').format(DateTime.parse(s['paid_at'].toString()));
      } catch (_) {}
    }
    return InkWell(
      onTap: () => _openStatement(s),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.borderLight, width: isLast ? 0 : 1)),
        ),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_periodLabel((s['period'] ?? '').toString()),
                  style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: paid ? AppColors.success.withOpacity(0.10) : AppColors.gold.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(paid ? 'Paid${paidDate.isNotEmpty ? ' · $paidDate' : ''}' : 'Processing',
                    style: GoogleFonts.poppins(
                        fontSize: 10, fontWeight: FontWeight.w700,
                        color: paid ? AppColors.success : AppColors.earth)),
              ),
            ]),
          ),
          Text(inr(net),
              style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.forest)),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textFaint),
        ]),
      ),
    );
  }

  Future<void> _openStatement(Map<String, dynamic> summary) async {
    Map<String, dynamic> detail = summary;
    try {
      detail = await _api.getStatementDetail((summary['id'] as num).toInt());
    } catch (_) {/* fall back to the summary row */}
    if (!mounted) return;

    final entries = ((detail['entries'] ?? []) as List)
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final paid = detail['status'] == 'paid';
    final ratingCount = (detail['rating_count'] as num?) ?? 0;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            Center(
              child: Container(
                width: 40, height: 4,
                decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Text('${_periodLabel((detail['period'] ?? '').toString())} Statement',
                style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.text)),
            const SizedBox(height: 14),
            _sheetAmountRow('Gross earnings', (detail['gross_paise'] as num?) ?? 0),
            _sheetAmountRow('Deductions', -((detail['deduction_paise'] as num?) ?? 0),
                muted: ((detail['deduction_paise'] as num?) ?? 0) == 0),
            const Divider(height: 20),
            _sheetAmountRow('Net payout', (detail['net_paise'] as num?) ?? 0, bold: true),
            const SizedBox(height: 12),
            if (ratingCount > 0)
              InfoRow(
                  icon: Icons.star_rounded,
                  label: 'RATING (90-DAY WINDOW)',
                  value: '${detail['rating_avg'] ?? '—'} · $ratingCount reviews'),
            if (paid)
              InfoRow(
                  icon: Icons.check_circle_rounded,
                  label: 'PAID',
                  value:
                      '${detail['paid_at'] != null ? DateFormat('d MMM yyyy').format(DateTime.parse(detail['paid_at'].toString())) : '—'}'
                      '${(detail['payment_reference'] ?? '').toString().isNotEmpty ? ' · Ref ${detail['payment_reference']}' : ''}'),
            if (entries.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('LINE ITEMS',
                  style: GoogleFonts.poppins(
                      fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.6)),
              const SizedBox(height: 6),
              ...entries.asMap().entries.map((e) => _entryRow(e.value, isLast: e.key == entries.length - 1)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sheetAmountRow(String label, num paise, {bool bold = false, bool muted = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Text(label,
              style: GoogleFonts.poppins(
                  fontSize: 13,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                  color: muted ? AppColors.textMuted : AppColors.text2)),
        ),
        Text(muted ? '₹0' : inr(paise),
            style: GoogleFonts.poppins(
                fontSize: bold ? 17 : 14,
                fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
                color: paise < 0
                    ? AppColors.error
                    : bold
                        ? AppColors.forest
                        : AppColors.text)),
      ]),
    );
  }
}
