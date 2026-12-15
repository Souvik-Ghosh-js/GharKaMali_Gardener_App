import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Ratings, warnings & appeals (Gardener Policy v1.1 §8): the 90-day average
/// the month-end check uses, any active written warning, rating deductions on
/// monthly statements, and the recent customer ratings. Individual ratings and
/// deductions can be appealed within the appeal window; an uninvolved reviewer
/// decides with a reason.
class MyRatingsScreen extends StatefulWidget {
  const MyRatingsScreen({super.key});
  @override
  State<MyRatingsScreen> createState() => _MyRatingsScreenState();
}

class _MyRatingsScreenState extends State<MyRatingsScreen> {
  final _api = ApiService();
  Map<String, dynamic> _data = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await _api.getMyRatings();
      if (mounted) setState(() { _data = res; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppToast(context, e is ApiException ? e.message : 'Could not load your ratings', isError: true);
    }
  }

  // ── Parsing & formatting ────────────────────────────────────────────────────

  static num? _num(dynamic v) => v == null ? null : (v is num ? v : num.tryParse(v.toString()));
  static int _int(dynamic v, [int fallback = 0]) => int.tryParse(v?.toString() ?? '') ?? fallback;
  static Map<String, dynamic>? _map(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : null;
  static List<Map<String, dynamic>> _maps(dynamic v) => v is List
      ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : <Map<String, dynamic>>[];

  /// rating_tags may arrive as a list, a JSON string or a comma-separated string.
  static List<String> _tags(dynamic v) {
    dynamic raw = v;
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {
        raw = v.toString().split(',');
      }
    }
    return raw is List
        ? raw.map((e) => e.toString().replaceAll('_', ' ').trim()).where((s) => s.isNotEmpty).toList()
        : <String>[];
  }

  static String _inr(num paise) {
    final rupees = paise.abs() / 100;
    final whole = rupees.truncateToDouble() == rupees;
    final s = whole
        ? NumberFormat.decimalPattern('en_IN').format(rupees)
        : NumberFormat('#,##,##0.00', 'en_IN').format(rupees);
    return '₹$s';
  }

  static String _fmtDate(dynamic raw, [String pattern = 'd MMM yyyy']) {
    final d = DateTime.tryParse(raw?.toString() ?? '');
    return d != null ? DateFormat(pattern).format(d.toLocal()) : '—';
  }

  static String _periodLabel(dynamic period) {
    try {
      final parts = period.toString().split('-');
      return DateFormat('MMMM yyyy').format(DateTime(int.parse(parts[0]), int.parse(parts[1]), 1));
    } catch (_) {
      return period?.toString() ?? '—';
    }
  }

  int get _appealDays => _int(_data['appeal_days'], 7);

  /// Used only if the API omits `categories` (keys match the backend enum).
  static const _fallbackCategories = <Map<String, dynamic>>[
    {'key': 'abusive', 'label': 'Abusive or offensive'},
    {'key': 'unrelated', 'label': 'Not about my work'},
    {'key': 'incorrect', 'label': 'Factually wrong'},
    {'key': 'other', 'label': 'Other'},
  ];

  // ── Appeals ─────────────────────────────────────────────────────────────────

  Future<void> _openAppealSheet({Map<String, dynamic>? rating, Map<String, dynamic>? deduction}) async {
    final isRating = rating != null;
    final String contextLine;
    if (isRating) {
      final bookingNo = (rating['booking_number'] ?? '').toString();
      contextLine = [
        '${_int(rating['rating'])}★ rating',
        if (bookingNo.isNotEmpty) 'Visit $bookingNo',
        _fmtDate(rating['rated_at'], 'd MMM'),
      ].join(' · ');
    } else {
      contextLine = '${_periodLabel(deduction!['period'])} · −${_inr(_num(deduction['amount_paise']) ?? 0)}';
    }

    final submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AppealSheet(
        kind: isRating ? 'rating' : 'deduction',
        targetId: isRating ? _int(rating['booking_id']) : _int(deduction!['statement_id']),
        contextLine: contextLine,
        categories: _maps(_data['categories']).isNotEmpty ? _maps(_data['categories']) : _fallbackCategories,
        appealDays: _appealDays,
      ),
    );
    if (submitted == true && mounted) {
      showAppToast(
        context,
        isRating
            ? 'Appeal sent. A reviewer will decide within $_appealDays days.'
            : 'Appeal sent. The amount is held until a reviewer decides.',
        isSuccess: true,
      );
      _load();
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final warning = _map(_data['warning']);
    final deductions = _maps(_data['deductions']);
    final ratings = _maps(_data['ratings']);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: RefreshIndicator(
        color: AppColors.forest,
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _header()),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (_loading) ...[
                    const SkeletonCard(), const SkeletonCard(), const SkeletonCard(),
                  ] else ...[
                    if (warning != null) _warningBanner(warning).animate().fadeIn(duration: 300.ms),
                    if (deductions.isNotEmpty) ...[
                      const SectionHeader(title: 'Rating Deductions'),
                      const SizedBox(height: 12),
                      ...deductions.map(_deductionCard),
                      const SizedBox(height: 8),
                    ],
                    const SectionHeader(title: 'Recent Ratings'),
                    const SizedBox(height: 12),
                    if (ratings.isEmpty)
                      PremiumCard(
                        child: EmptyState(
                          icon: Icons.star_outline_rounded,
                          title: 'No ratings yet',
                          subtitle: 'Ratings customers give you in the last ${_int(_data['window_days'], 90)} days appear here',
                        ),
                      )
                    else
                      ...ratings.asMap().entries.map((e) => _ratingCard(e.value)
                          .animate()
                          .fadeIn(delay: Duration(milliseconds: (e.key * 40).clamp(0, 400)), duration: 300.ms)
                          .slideY(begin: 0.06, end: 0,
                              delay: Duration(milliseconds: (e.key * 40).clamp(0, 400)), curve: Curves.easeOut)),
                    const SizedBox(height: 8),
                    _policyNote(),
                  ],
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final avg = _num(_data['average']);
    final count = _int(_data['count']);
    final minRatings = _int(_data['min_ratings'], 10);
    final windowDays = _int(_data['window_days'], 90);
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
                  color: Colors.white.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                ),
                child: const Icon(Icons.arrow_back_rounded, size: 20, color: Colors.white70),
              ),
            ),
            const SizedBox(width: 14),
            Text('My Ratings',
                style: GoogleFonts.poppins(
                    fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.3)),
          ]),
          const SizedBox(height: 22),
          Center(
            child: _loading
                ? const SkeletonBox(width: 130, height: 44, radius: 8)
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(avg != null ? avg.toStringAsFixed(2) : '—',
                        style: GoogleFonts.poppins(
                          fontSize: 40, fontWeight: FontWeight.w900, color: AppColors.gold,
                          letterSpacing: -1.2, height: 1,
                        )),
                    const SizedBox(width: 6),
                    const Icon(Icons.star_rounded, size: 32, color: AppColors.gold),
                  ]).animate().fadeIn(duration: 350.ms),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
                _loading ? 'Loading…' : '$count review${count == 1 ? '' : 's'} · last $windowDays days',
                style: GoogleFonts.poppins(fontSize: 12, color: Colors.white54, fontWeight: FontWeight.w500)),
          ),
          if (!_loading && count < minRatings) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: Row(children: [
                const Icon(Icons.info_outline_rounded, size: 16, color: AppColors.gold),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Fewer than $minRatings reviews in this window, so no warning or deduction applies yet.',
                    style: GoogleFonts.poppins(fontSize: 11, color: Colors.white70, height: 1.4),
                  ),
                ),
              ]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _warningBanner(Map<String, dynamic> w) {
    final color = w['band'] == 'low' ? AppColors.error : AppColors.warning;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.warning_amber_rounded, size: 20, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Written warning',
                  style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w800, color: color)),
            ),
          ]),
          const SizedBox(height: 8),
          Text((w['message'] ?? '').toString(),
              style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text2, height: 1.5)),
          const SizedBox(height: 10),
          Row(children: [
            Icon(Icons.event_rounded, size: 14, color: color),
            const SizedBox(width: 5),
            Text('Valid until ${_fmtDate(w['valid_until'])}',
                style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
          ]),
        ]),
      ),
    );
  }

  Widget _deductionCard(Map<String, dynamic> d) {
    final amount = _num(d['amount_paise']) ?? 0;
    final avg = _num(d['rating_avg']);
    final count = _int(d['rating_count']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 40, height: 40,
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.star_half_rounded, size: 20, color: AppColors.error),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_periodLabel(d['period']),
                    style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
                if (avg != null)
                  Text('${avg.toStringAsFixed(2)} average · $count reviews',
                      style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
              ]),
            ),
            const SizedBox(width: 8),
            Text('−${_inr(amount)}',
                style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.error)),
          ]),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 12),
          _appealFooter(
            canAppeal: d['can_appeal'] == true,
            appealUntil: d['appeal_until'],
            appeal: _map(d['appeal']),
            isDeduction: true,
            onAppeal: () => _openAppealSheet(deduction: d),
          ),
        ]),
      ),
    ).animate().fadeIn(duration: 300.ms);
  }

  Widget _ratingCard(Map<String, dynamic> r) {
    final stars = _int(r['rating']).clamp(0, 5);
    final review = (r['review'] ?? '').toString().trim();
    final tags = _tags(r['rating_tags']);
    final excluded = r['excluded'] == true;
    final appeal = _map(r['appeal']);
    final canAppeal = r['can_appeal'] == true;
    final bookingNo = (r['booking_number'] ?? '').toString();
    final visitDate = r['scheduled_date'] != null ? _fmtDate(r['scheduled_date'], 'd MMM') : '';
    // 5-star and already-excluded ratings can't be appealed — no footer for them.
    final showFooter = appeal != null || canAppeal || (stars < 5 && !excluded);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            ...List.generate(5, (i) => Icon(
                  i < stars ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 18,
                  color: i < stars ? AppColors.goldDark : AppColors.textFaint,
                )),
            if (excluded) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.sage.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text('Excluded',
                    style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted)),
              ),
            ],
            const Spacer(),
            Text(_fmtDate(r['rated_at']),
                style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textFaint)),
          ]),
          if (bookingNo.isNotEmpty || visitDate.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              [if (bookingNo.isNotEmpty) 'Visit $bookingNo', if (visitDate.isNotEmpty) visitDate].join(' · '),
              style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted),
            ),
          ],
          if (review.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(review, style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2, height: 1.5)),
          ],
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6, runSpacing: 6,
              children: tags.map((t) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.bgSubtle,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(t, style: GoogleFonts.poppins(fontSize: 11, color: AppColors.text2)),
                  )).toList(),
            ),
          ],
          if (showFooter) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 12),
            _appealFooter(
              canAppeal: canAppeal,
              appealUntil: r['appeal_until'],
              appeal: appeal,
              isDeduction: false,
              onAppeal: () => _openAppealSheet(rating: r),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _appealFooter({
    required bool canAppeal,
    required dynamic appealUntil,
    required Map<String, dynamic>? appeal,
    required bool isDeduction,
    required VoidCallback onAppeal,
  }) {
    if (appeal != null) return _appealStatus(appeal, isDeduction: isDeduction);
    if (canAppeal) {
      return Row(children: [
        const Icon(Icons.schedule_rounded, size: 14, color: AppColors.textMuted),
        const SizedBox(width: 5),
        Expanded(
          child: Text('Appeal by ${_fmtDate(appealUntil, 'd MMM, h:mm a')}',
              style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textMuted)),
        ),
        GkmButton(
          label: 'Appeal',
          icon: Icons.gavel_rounded,
          outline: true,
          width: 110,
          height: 36,
          onTap: onAppeal,
        ),
      ]);
    }
    return Text('Appeal window closed',
        style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textFaint));
  }

  Widget _appealStatus(Map<String, dynamic> a, {required bool isDeduction}) {
    final status = (a['status'] ?? 'pending').toString();
    final String label;
    final Color color;
    final IconData icon;
    final String detail;
    switch (status) {
      case 'upheld':
        label = 'Upheld';
        color = AppColors.success;
        icon = Icons.check_circle_rounded;
        detail = isDeduction ? 'Amount refunded · decided ${_fmtDate(a['decided_at'], 'd MMM')}'
                             : 'Left out of your average · decided ${_fmtDate(a['decided_at'], 'd MMM')}';
        break;
      case 'rejected':
        label = 'Not upheld';
        color = AppColors.error;
        icon = Icons.cancel_rounded;
        detail = 'Decided ${_fmtDate(a['decided_at'], 'd MMM')}';
        break;
      default:
        label = 'Pending review';
        color = AppColors.warning;
        icon = Icons.hourglass_top_rounded;
        detail = '${isDeduction ? 'Amount held · ' : ''}decision due by ${_fmtDate(a['due_at'], 'd MMM')}';
    }
    final reason = (a['decision_reason'] ?? '').toString().trim();

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(99)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
            Text(label, style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: color)),
          ]),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(detail, style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
        ),
      ]),
      if (status != 'pending' && reason.isNotEmpty) ...[
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.bgSubtle, borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text("REVIEWER'S REASON",
                style: GoogleFonts.poppins(
                    fontSize: 9, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
            const SizedBox(height: 4),
            Text(reason, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2, height: 1.45)),
          ]),
        ),
      ],
    ]);
  }

  String _fmtPct(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  Widget _policyNote() {
    final windowDays = _int(_data['window_days'], 90);
    final minRatings = _int(_data['min_ratings'], 10);
    final warn = (_num(_data['warn_threshold']) ?? 4.0).toStringAsFixed(1);
    final low = (_num(_data['low_threshold']) ?? 3.5).toStringAsFixed(2);
    final days = _appealDays;
    final midPct = _fmtPct(_num(_data['deduct_mid_pct']) ?? 2);
    final lowPct = _fmtPct(_num(_data['deduct_low_pct']) ?? 3);
    final validDays = _int(_data['warning_valid_days'], 90);
    final lines = [
      'Your average covers the last $windowDays days and counts once you have $minRatings reviews.',
      'First month below $warn: a written warning valid $validDays days, no deduction.',
      'Still below $warn the next month: $midPct% of that month\'s earnings is deducted ($lowPct% if below $low).',
      'You can appeal a rating within $days days of receiving it, or a deduction within $days days of the statement. An uninvolved reviewer decides within $days days and gives a reason.',
    ];
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.info_outline_rounded, size: 16, color: AppColors.forest),
          const SizedBox(width: 6),
          Text('How ratings work',
              style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
        ]),
        const SizedBox(height: 8),
        ...lines.map((l) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('•  ', style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
                Expanded(
                  child: Text(l, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted, height: 1.45)),
                ),
              ]),
            )),
      ]),
    );
  }
}

// ── APPEAL SHEET ─────────────────────────────────────────────────────────────
class _AppealSheet extends StatefulWidget {
  final String kind; // 'rating' | 'deduction'
  final int targetId; // booking_id or statement_id
  final String contextLine;
  final List<Map<String, dynamic>> categories;
  final int appealDays;
  const _AppealSheet({
    required this.kind,
    required this.targetId,
    required this.contextLine,
    required this.categories,
    required this.appealDays,
  });
  @override
  State<_AppealSheet> createState() => _AppealSheetState();
}

class _AppealSheetState extends State<_AppealSheet> {
  static const _minReason = 10;
  final _api = ApiService();
  final _reasonCtrl = TextEditingController();
  String? _category;
  bool _submitting = false, _tried = false;

  bool get _isRating => widget.kind == 'rating';

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  String? get _reasonError {
    final n = _reasonCtrl.text.trim().length;
    if (n >= _minReason) return null;
    return n == 0
        ? 'Please explain what happened'
        : 'Please write at least $_minReason characters (${_minReason - n} more)';
  }

  Future<void> _submit() async {
    setState(() => _tried = true);
    if (_isRating && _category == null) return;
    if (_reasonError != null) return;
    final reason = _reasonCtrl.text.trim();
    setState(() => _submitting = true);
    try {
      if (_isRating) {
        await _api.appealRating(bookingId: widget.targetId, category: _category!, reason: reason);
      } else {
        await _api.appealDeduction(statementId: widget.targetId, reason: reason);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, e.message, isError: true); }
    } catch (_) {
      if (mounted) {
        setState(() => _submitting = false);
        showAppToast(context, 'Could not send the appeal. Please try again.', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sectionLabel = GoogleFonts.poppins(
        fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8);
    return _RatingSheetScaffold(
      title: _isRating ? 'Appeal this rating' : 'Appeal this deduction',
      subtitle: widget.contextLine,
      children: [
        if (_isRating) ...[
          Text('WHAT WAS WRONG WITH IT?', style: sectionLabel),
          const SizedBox(height: 8),
          ...widget.categories.map((c) {
            final key = (c['key'] ?? '').toString();
            final selected = _category == key;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _submitting ? null : () => setState(() => _category = key),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.forest.withValues(alpha: 0.06) : AppColors.bgSubtle,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: selected ? AppColors.forest : AppColors.border, width: selected ? 1.5 : 1),
                    ),
                    child: Row(children: [
                      Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                          size: 18, color: selected ? AppColors.forest : AppColors.textFaint),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text((c['label'] ?? key).toString(),
                            style: GoogleFonts.poppins(
                                fontSize: 13,
                                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                color: AppColors.text2)),
                      ),
                    ]),
                  ),
                ),
              ),
            );
          }),
          if (_tried && _category == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('Choose one option',
                  style: GoogleFonts.poppins(fontSize: 11, color: AppColors.error)),
            ),
          const SizedBox(height: 10),
        ],
        Text('EXPLAIN WHAT HAPPENED', style: sectionLabel),
        const SizedBox(height: 8),
        TextField(
          controller: _reasonCtrl,
          enabled: !_submitting,
          maxLines: 4,
          maxLength: 2000,
          onChanged: (_) { if (_tried) setState(() {}); },
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: InputDecoration(
            hintText: _isRating
                ? 'e.g. The customer was upset about the visit time, which GharKaMali set...'
                : 'e.g. Two of the low ratings were about pricing, not my work...',
            errorText: _tried ? _reasonError : null,
          ),
        ),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline_rounded, size: 14, color: AppColors.textMuted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${_isRating
                  ? 'If upheld, this rating is left out of your average.'
                  : 'The deducted amount is held while your appeal is reviewed and refunded if it is upheld.'} '
              'An uninvolved reviewer decides within ${widget.appealDays} days and gives a reason.',
              style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted, height: 1.45),
            ),
          ),
        ]),
        const SizedBox(height: 18),
        GkmButton(label: 'Send Appeal', icon: Icons.gavel_rounded, loading: _submitting, onTap: _submit),
      ],
    );
  }
}

// ── SHEET SCAFFOLD (same chrome as the other app bottom sheets) ──────────────
class _RatingSheetScaffold extends StatelessWidget {
  final String title, subtitle;
  final List<Widget> children;
  const _RatingSheetScaffold({required this.title, required this.subtitle, required this.children});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(topLeft: Radius.circular(28), topRight: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 40, height: 4,
                  decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(99)))),
              const SizedBox(height: 18),
              Text(title, style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.text)),
              const SizedBox(height: 4),
              Text(subtitle, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
              const SizedBox(height: 18),
              ...children,
            ]),
          ),
        ),
      ),
    );
  }
}
