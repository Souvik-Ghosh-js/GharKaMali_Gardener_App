import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Pay model & switching (Gardener Policy v1.1 §10): the gardener's current
/// engagement model, the switching rules, any open switch request (pending /
/// approved / on hold) and a form to ask ops for a switch. Every request needs
/// ops approval; the server enforces the 3-month gap, the notice period and
/// the 1st-of-month rule — this screen only explains them and pre-fills
/// dates the server will accept.
class PayModelScreen extends StatefulWidget {
  const PayModelScreen({super.key});
  @override
  State<PayModelScreen> createState() => _PayModelScreenState();
}

class _PayModelScreenState extends State<PayModelScreen> {
  static const _minReason = 10;
  static const _models = ['SALARIED', 'COMMISSION', 'DAY_BASED'];
  static const _weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
  static const _weekdayLabel = {
    'mon': 'Mon', 'tue': 'Tue', 'wed': 'Wed', 'thu': 'Thu', 'fri': 'Fri', 'sat': 'Sat', 'sun': 'Sun',
  };

  final _api = ApiService();
  final _reasonCtrl = TextEditingController();

  Map<String, dynamic> _data = {};
  List<Map<String, dynamic>> _cards = [];
  bool _loading = true;
  String? _loadError;

  // Request form
  String? _toModel;
  final Set<String> _days = {};
  DateTime? _effective1st; // chosen 1st-of-month start
  bool _midMonth = false;
  DateTime? _midDate;
  bool _submitting = false, _tried = false;
  int? _cancellingId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      if (_data.isEmpty) _loading = true;
    });
    try {
      final res = await _api.getModelSwitch();
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
        // Keep the chosen 1st if it is still allowed, else default to the earliest.
        final options = _firstOptions;
        if (_effective1st == null || !options.contains(_effective1st)) {
          _effective1st = options.isNotEmpty ? options.first : null;
        }
        if (_toModel == _currentModel) _toModel = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_data.isEmpty) _loadError = e is ApiException ? e.message : 'Could not load your pay model';
      });
      if (_data.isNotEmpty) {
        showAppToast(context, e is ApiException ? e.message : 'Could not refresh', isError: true);
      }
    }
    // Model descriptions are nice-to-have: the screen works without them.
    if (_cards.isEmpty) {
      try {
        final res = await _api.getEngagementModels();
        final raw = res['cards'];
        if (mounted && raw is List) {
          setState(() => _cards = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
        }
      } catch (_) {}
    }
  }

  // ── Parsing & formatting ────────────────────────────────────────────────────

  static int _int(dynamic v, [int fallback = 0]) => int.tryParse(v?.toString() ?? '') ?? fallback;
  static num? _num(dynamic v) => v == null ? null : (v is num ? v : num.tryParse(v.toString()));
  static List<Map<String, dynamic>> _maps(dynamic v) => v is List
      ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : <Map<String, dynamic>>[];

  /// Date-only values ('YYYY-MM-DD') parse as local midnight; timestamps
  /// with a zone are converted to local time.
  static DateTime? _date(dynamic raw) {
    final d = DateTime.tryParse(raw?.toString() ?? '');
    return d?.toLocal();
  }

  static String _fmtDate(dynamic raw, [String pattern = 'd MMM yyyy']) {
    final d = raw is DateTime ? raw : _date(raw);
    return d != null ? DateFormat(pattern).format(d) : '—';
  }

  static String _ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  static String _inr(num paise) => '₹${NumberFormat.decimalPattern('en_IN').format((paise / 100).round())}';

  /// available_days may arrive as a list or a JSON string.
  static List<String> _dayList(dynamic v) {
    dynamic raw = v;
    if (raw is String) {
      try { raw = jsonDecode(raw); } catch (_) { raw = raw.split(','); }
    }
    if (raw is! List) return const [];
    final set = raw.map((e) => e.toString().trim().toLowerCase()).toSet();
    return _weekdays.where(set.contains).toList();
  }

  static String _modelLabel(String? m) => switch (m) {
        'SALARIED' => 'Salaried (A)',
        'COMMISSION' => 'Commission (B)',
        'DAY_BASED' => 'Day-based (C)',
        _ => m ?? '—',
      };

  Map<String, dynamic>? _card(String? model) {
    for (final c in _cards) {
      if (c['model'] == model) return c;
    }
    return null;
  }

  String? get _currentModel => _data['current_model']?.toString();
  bool get _canRequest => _data['can_request'] == true;
  int get _gapMonths => _int(_data['gap_months'], 3);
  int get _noticeDays => _int(_data['notice_days'], 15);
  DateTime? get _earliest => _date(_data['earliest_effective_date']);
  DateTime? get _earliestMid => _date(_data['earliest_mid_month_date']);

  /// The earliest allowed 1st plus the next three 1sts.
  List<DateTime> get _firstOptions {
    final e = _earliest;
    if (e == null) return const [];
    return List.generate(4, (i) => DateTime(e.year, e.month + i, 1));
  }

  List<Map<String, dynamic>> get _requests => _maps(_data['requests']);

  Map<String, dynamic>? get _openRequest {
    for (final r in _requests) {
      final s = r['status']?.toString();
      if (s == 'pending' || s == 'approved') return r;
    }
    return null;
  }

  String get _salaryBand {
    final band = _data['salary_band_paise'];
    if (band is! Map) return '';
    final min = _num(band['min']), max = _num(band['max']);
    if (min == null || max == null) return '';
    return '${_inr(min)}–${_inr(max)}';
  }

  // ── Actions ─────────────────────────────────────────────────────────────────

  String? get _reasonError {
    final n = _reasonCtrl.text.trim().length;
    if (n >= _minReason) return null;
    return n == 0
        ? 'Please explain why you need it mid-month'
        : 'Please write at least $_minReason characters (${_minReason - n} more)';
  }

  DateTime? get _startDate => _midMonth ? _midDate : _effective1st;

  Future<void> _pickMidDate() async {
    final now = DateTime.now();
    final first = _earliestMid ?? DateTime(now.year, now.month, now.day + 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: _midDate ?? first,
      firstDate: first,
      lastDate: first.add(const Duration(days: 180)),
      helpText: 'Mid-month start date',
    );
    if (picked == null || !mounted) return;
    setState(() => _midDate = picked);
  }

  Future<void> _submit() async {
    setState(() => _tried = true);
    final to = _toModel;
    if (to == null) {
      showAppToast(context, 'Choose the model you want to move to', isError: true);
      return;
    }
    if (to == 'DAY_BASED' && _days.isEmpty) {
      showAppToast(context, 'Pick at least one day you can work', isError: true);
      return;
    }
    final start = _startDate;
    if (start == null) {
      showAppToast(context, _midMonth ? 'Choose the mid-month start date' : 'Choose a start date', isError: true);
      return;
    }
    if (_midMonth && _reasonError != null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Send switch request?', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: Text(
          'You are asking to move from ${_modelLabel(_currentModel)} to ${_modelLabel(to)} '
          'from ${_fmtDate(start)}${_midMonth ? ' (mid-month exception)' : ''}. '
          'Ops will review it. Nothing changes unless they approve.',
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.textMuted, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Not now', style: GoogleFonts.poppins(color: AppColors.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Send', style: GoogleFonts.poppins(fontWeight: FontWeight.w700, color: AppColors.forest)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _submitting = true);
    try {
      await _api.requestModelSwitch(
        toModel: to,
        availableDays: to == 'DAY_BASED' ? _weekdays.where(_days.contains).toList() : null,
        effectiveDate: _ymd(start),
        midMonth: _midMonth,
        reason: _midMonth ? _reasonCtrl.text.trim() : null,
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _tried = false;
        _toModel = null;
        _days.clear();
        _midMonth = false;
        _midDate = null;
        _reasonCtrl.clear();
      });
      showAppToast(context, 'Request sent. Ops will review it.', isSuccess: true);
      _load();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        showAppToast(context, e.message, isError: true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _submitting = false);
        showAppToast(context, 'Could not send the request. Please try again.', isError: true);
      }
    }
  }

  Future<void> _cancel(Map<String, dynamic> r) async {
    final id = _int(r['id']);
    final approved = r['status'] == 'approved';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Cancel this request?', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: Text(
          approved
              ? 'Your approved switch to ${_modelLabel(r['to_model']?.toString())} will not happen and you will stay on ${_modelLabel(r['from_model']?.toString())}.'
              : 'Your request to move to ${_modelLabel(r['to_model']?.toString())} will be withdrawn.',
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.textMuted, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Keep it', style: GoogleFonts.poppins(color: AppColors.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Cancel request', style: GoogleFonts.poppins(fontWeight: FontWeight.w700, color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _cancellingId = id);
    try {
      await _api.cancelModelSwitch(id);
      if (!mounted) return;
      setState(() => _cancellingId = null);
      showAppToast(context, 'Request cancelled', isSuccess: true);
      _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _cancellingId = null);
      showAppToast(context, e is ApiException ? e.message : 'Could not cancel. Please try again.', isError: true);
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final open = _openRequest;
    final history = _requests.where((r) => open == null || r['id'] != open['id']).toList();
    final blocked = (_data['blocked_reason'] ?? '').toString().trim();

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
                  ] else if (_loadError != null) ...[
                    const SizedBox(height: 40),
                    EmptyState(icon: Icons.cloud_off_rounded, title: 'Something went wrong', subtitle: _loadError!),
                    const SizedBox(height: 12),
                    Center(child: GkmButton(label: 'Retry', icon: Icons.refresh_rounded, width: 160, onTap: _load)),
                  ] else ...[
                    _currentCard().animate().fadeIn(duration: 300.ms),
                    const SizedBox(height: 12),
                    if (open != null) ...[
                      _openRequestCard(open).animate().fadeIn(duration: 300.ms),
                      const SizedBox(height: 12),
                    ],
                    if (_canRequest)
                      _requestForm().animate().fadeIn(delay: 60.ms, duration: 300.ms)
                    else if (blocked.isNotEmpty && open == null)
                      _blockedCard(blocked),
                    const SizedBox(height: 12),
                    _rulesCard(),
                    if (history.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      const SectionHeader(title: 'Past Requests'),
                      const SizedBox(height: 12),
                      ...history.map(_historyCard),
                    ],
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
    return GradientHeader(
      bottomPadding: 24,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
          Text('Pay Model',
              style: GoogleFonts.poppins(
                  fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.3)),
        ]),
        const SizedBox(height: 18),
        Text('YOU ARE ON',
            style: GoogleFonts.poppins(
                fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white54, letterSpacing: 1)),
        const SizedBox(height: 4),
        _loading
            ? const SkeletonBox(width: 180, height: 28, radius: 8)
            : Text(_modelLabel(_currentModel),
                style: GoogleFonts.poppins(
                    fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.gold, letterSpacing: -0.5))
                .animate().fadeIn(duration: 300.ms),
        if (!_loading && _data['last_change_date'] != null) ...[
          const SizedBox(height: 2),
          Text('Since ${_fmtDate(_data['last_change_date'])}',
              style: GoogleFonts.poppins(fontSize: 12, color: Colors.white60)),
        ],
      ]),
    );
  }

  Widget _currentCard() {
    final card = _card(_currentModel);
    final earliest = _earliest;
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (card != null) ...[
          Text((card['title_en'] ?? _modelLabel(_currentModel)).toString(),
              style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
          const SizedBox(height: 6),
          Text((card['text_en'] ?? '').toString(),
              style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text2, height: 1.55)),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 12),
        ],
        Row(children: [
          Container(
            width: 40, height: 40,
            decoration: BoxDecoration(
              color: AppColors.forest.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.event_available_rounded, size: 20, color: AppColors.forest),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('NEXT DATE YOU CAN SWITCH',
                  style: GoogleFonts.poppins(
                      fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
              const SizedBox(height: 2),
              Text(earliest != null ? _fmtDate(earliest, 'EEEE, d MMMM yyyy') : '—',
                  style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
            ]),
          ),
        ]),
      ]),
    );
  }

  Widget _statusPill(String label, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 4),
        Text(label, style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: color)),
      ]),
    );
  }

  /// (label, color, icon) for a request status.
  (String, Color, IconData) _statusStyle(Map<String, dynamic> r) {
    final hold = (r['hold_reason'] ?? '').toString().trim();
    switch (r['status']?.toString()) {
      case 'approved':
        return hold.isNotEmpty
            ? ('On hold', AppColors.error, Icons.pause_circle_rounded)
            : ('Approved', AppColors.success, Icons.check_circle_rounded);
      case 'applied':
        return ('Switched', AppColors.forest, Icons.swap_horiz_rounded);
      case 'rejected':
        return ('Not approved', AppColors.error, Icons.cancel_rounded);
      case 'cancelled':
        return ('Cancelled', AppColors.textMuted, Icons.block_rounded);
      default:
        return ('Pending approval', AppColors.warning, Icons.hourglass_top_rounded);
    }
  }

  Widget _reasonBox(String heading, String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.bgSubtle, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(heading,
            style: GoogleFonts.poppins(
                fontSize: 9, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 4),
        Text(text, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2, height: 1.45)),
      ]),
    );
  }

  Widget _daysWrap(List<String> days) => Wrap(spacing: 6, runSpacing: 6, children: [
        for (final d in days)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.forest.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(_weekdayLabel[d] ?? d,
                style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.forest)),
          ),
      ]);

  Widget _openRequestCard(Map<String, dynamic> r) {
    final (label, color, icon) = _statusStyle(r);
    final status = r['status']?.toString();
    final hold = (r['hold_reason'] ?? '').toString().trim();
    final to = r['to_model']?.toString();
    final eff = _fmtDate(r['effective_date']);
    final salary = _num(r['monthly_salary_paise']);
    final days = _dayList(r['available_days']);
    final decision = (r['decision_reason'] ?? '').toString().trim();
    final reason = (r['reason'] ?? '').toString().trim();
    final id = _int(r['id']);

    final String headline;
    final String detail;
    if (status == 'approved' && hold.isNotEmpty) {
      headline = 'On hold: $hold';
      detail = 'Finish your accepted jobs. The switch to ${_modelLabel(to)} then happens automatically.';
    } else if (status == 'approved') {
      headline = 'Approved — switches on $eff';
      detail = 'Please finish any accepted jobs before then. If jobs are still open on that date, the switch waits until they are done.';
    } else {
      headline = 'Pending approval';
      detail = 'Ops will review your request to start on $eff.';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _statusPill(label, color, icon),
          if (r['mid_month'] == true) ...[
            const SizedBox(width: 6),
            _statusPill('Mid-month', AppColors.earth, Icons.event_note_rounded),
          ],
          const Spacer(),
          Text(_fmtDate(r['created_at'], 'd MMM'),
              style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textFaint)),
        ]),
        const SizedBox(height: 12),
        Text('${_modelLabel(r['from_model']?.toString())}  →  ${_modelLabel(to)}',
            style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 4),
        Text(headline, style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
        const SizedBox(height: 4),
        Text(detail, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2, height: 1.45)),
        if (to == 'SALARIED' && salary != null && salary > 0) ...[
          const SizedBox(height: 8),
          Text('Monthly salary: ${_inr(salary)}',
              style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.text)),
        ],
        if (days.isNotEmpty) ...[
          const SizedBox(height: 10),
          _daysWrap(days),
        ],
        if (reason.isNotEmpty) ...[
          const SizedBox(height: 10),
          _reasonBox('YOUR REASON', reason),
        ],
        if (decision.isNotEmpty) ...[
          const SizedBox(height: 10),
          _reasonBox('NOTE FROM OPS', decision),
        ],
        if (r['can_cancel'] == true) ...[
          const SizedBox(height: 14),
          GkmButton(
            label: 'Cancel request',
            icon: Icons.close_rounded,
            outline: true,
            danger: true,
            height: 42,
            loading: _cancellingId == id,
            onTap: () => _cancel(r),
          ),
        ],
      ]),
    );
  }

  Widget _blockedCard(String reason) {
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.lock_clock_rounded, size: 20, color: AppColors.warning),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text("You can't request a switch right now",
                style: GoogleFonts.poppins(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.text)),
            const SizedBox(height: 4),
            Text(reason, style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text2, height: 1.5)),
          ]),
        ),
      ]),
    );
  }

  // ── Request form ────────────────────────────────────────────────────────────

  TextStyle get _sectionLabel => GoogleFonts.poppins(
      fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8);

  Widget _requestForm() {
    final targets = _models.where((m) => m != _currentModel).toList();
    final band = _salaryBand;
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Request a switch',
            style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 4),
        Text('Ops approves every request. Nothing changes until they do.',
            style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted, height: 1.45)),
        const SizedBox(height: 16),
        Text('MOVE TO', style: _sectionLabel),
        const SizedBox(height: 8),
        for (final m in targets) ...[
          _modelOption(m),
          const SizedBox(height: 10),
        ],
        if (_tried && _toModel == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('Choose one model', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.error)),
          ),
        if (_toModel == 'SALARIED') ...[
          _noteBox(
            icon: Icons.work_outline_rounded,
            text: 'Salaried needs a vacancy, which ops decides. Ops also sets your monthly salary'
                '${band.isNotEmpty ? ' ($band)' : ''}.',
          ),
          const SizedBox(height: 12),
        ],
        if (_toModel == 'DAY_BASED') ...[
          const SizedBox(height: 4),
          Text('DAYS YOU CAN WORK', style: _sectionLabel),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final d in _weekdays) _dayChip(d)]),
          if (_tried && _days.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Pick at least one day', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.error)),
            ),
          const SizedBox(height: 16),
        ],
        Text('START DATE', style: _sectionLabel),
        const SizedBox(height: 8),
        Opacity(
          opacity: _midMonth ? 0.45 : 1,
          child: IgnorePointer(
            ignoring: _midMonth,
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final d in _firstOptions) _dateChip(d),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Text('Switches start on the 1st of a month.',
            style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
        const SizedBox(height: 12),
        _midMonthToggle(),
        if (_midMonth) ...[
          const SizedBox(height: 12),
          _midDateField(),
          const SizedBox(height: 12),
          Text('WHY DO YOU NEED IT MID-MONTH?', style: _sectionLabel),
          const SizedBox(height: 8),
          TextField(
            controller: _reasonCtrl,
            enabled: !_submitting,
            maxLines: 3,
            maxLength: 2000,
            onChanged: (_) { if (_tried) setState(() {}); },
            style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
            decoration: InputDecoration(
              hintText: 'e.g. My family is moving and I can only work weekends from the 15th...',
              errorText: _tried ? _reasonError : null,
            ),
          ),
          Text('A mid-month switch is an exception. Your pay for that month is split by date.',
              style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted, height: 1.45)),
        ],
        const SizedBox(height: 18),
        GkmButton(label: 'Send request', icon: Icons.send_rounded, loading: _submitting, onTap: _submit),
      ]),
    );
  }

  Widget _modelOption(String model) {
    final on = _toModel == model;
    final card = _card(model);
    final title = card != null ? '${card['title_en'] ?? _modelLabel(model)} (${_letter(model)})' : _modelLabel(model);
    final text = (card?['text_en'] ?? '').toString();
    return PremiumCard(
      onTap: _submitting ? null : () => setState(() => _toModel = model),
      padding: const EdgeInsets.all(14),
      color: on ? AppColors.forest.withValues(alpha: 0.04) : AppColors.bgCard,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 22, height: 22,
          margin: const EdgeInsets.only(top: 2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: on ? AppColors.forest : AppColors.border, width: 2),
            color: on ? AppColors.forest : Colors.transparent,
          ),
          child: on ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
            if (text.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(text, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2, height: 1.5)),
            ],
          ]),
        ),
      ]),
    );
  }

  static String _letter(String model) => switch (model) {
        'SALARIED' => 'A',
        'COMMISSION' => 'B',
        'DAY_BASED' => 'C',
        _ => model,
      };

  Widget _dayChip(String d) {
    final on = _days.contains(d);
    return GestureDetector(
      onTap: _submitting ? null : () => setState(() => on ? _days.remove(d) : _days.add(d)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          color: on ? AppColors.forest : AppColors.bgCard,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: on ? AppColors.forest : AppColors.border, width: 1.5),
        ),
        child: Text(_weekdayLabel[d]!,
            style: GoogleFonts.poppins(
                fontSize: 13, fontWeight: FontWeight.w600, color: on ? Colors.white : AppColors.text2)),
      ),
    );
  }

  Widget _dateChip(DateTime d) {
    final on = !_midMonth && _effective1st == d;
    final isEarliest = _firstOptions.isNotEmpty && _firstOptions.first == d;
    return GestureDetector(
      onTap: _submitting ? null : () => setState(() => _effective1st = d),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: on ? AppColors.forest : AppColors.bgCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: on ? AppColors.forest : AppColors.border, width: 1.5),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(DateFormat('d MMM yyyy').format(d),
              style: GoogleFonts.poppins(
                  fontSize: 13, fontWeight: FontWeight.w700, color: on ? Colors.white : AppColors.text2)),
          if (isEarliest)
            Text('Earliest',
                style: GoogleFonts.poppins(
                    fontSize: 10, fontWeight: FontWeight.w600, color: on ? AppColors.gold : AppColors.textMuted)),
        ]),
      ),
    );
  }

  Widget _midMonthToggle() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _submitting ? null : () => setState(() => _midMonth = !_midMonth),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _midMonth ? AppColors.forest.withValues(alpha: 0.06) : AppColors.bgSubtle,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _midMonth ? AppColors.forest : AppColors.border, width: _midMonth ? 1.5 : 1),
          ),
          child: Row(children: [
            Icon(_midMonth ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                size: 20, color: _midMonth ? AppColors.forest : AppColors.textFaint),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Need it mid-month?',
                    style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text2)),
                Text('Only as an exception, with a reason',
                    style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _midDateField() {
    final missing = _tried && _midDate == null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _submitting ? null : _pickMidDate,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.bgCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: missing ? AppColors.error : AppColors.border, width: 1.5),
          ),
          child: Row(children: [
            const Icon(Icons.calendar_month_rounded, size: 18, color: AppColors.forest),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _midDate != null ? _fmtDate(_midDate, 'EEEE, d MMMM yyyy') : 'Choose start date',
                style: GoogleFonts.poppins(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _midDate != null ? AppColors.text : (missing ? AppColors.error : AppColors.textMuted)),
              ),
            ),
            if (_earliestMid != null)
              Text('from ${_fmtDate(_earliestMid, 'd MMM')}',
                  style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textFaint)),
          ]),
        ),
      ),
    );
  }

  Widget _noteBox({required IconData icon, required String text}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.goldDark.withValues(alpha: 0.35)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: AppColors.earth),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2, height: 1.55)),
        ),
      ]),
    );
  }

  // ── Rules & history ─────────────────────────────────────────────────────────

  Widget _rulesCard() {
    final earliest = _earliest;
    final nextEligible = _date(_data['next_eligible_date']);
    final today = DateUtils.dateOnly(DateTime.now());
    final lines = [
      'You can switch once every $_gapMonths months'
          '${nextEligible != null && nextEligible.isAfter(today) ? ' — your next switch can start from ${_fmtDate(nextEligible)} at the earliest' : ''}.',
      'Give $_noticeDays days\' notice. A switch starts on the 1st of a month'
          '${earliest != null ? ' — the earliest you can pick now is ${_fmtDate(earliest)}' : ''}.',
      'Mid-month is only an exception and needs a reason.',
      'Every request needs ops approval. Moving to Salaried needs a vacancy, and ops sets the salary.',
      'Finish your accepted jobs first. An approved switch waits until they are done.',
      'No second registration fee is charged.',
    ];
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.info_outline_rounded, size: 16, color: AppColors.forest),
          const SizedBox(width: 6),
          Text('How switching works',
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

  Widget _historyCard(Map<String, dynamic> r) {
    final (label, color, icon) = _statusStyle(r);
    final status = r['status']?.toString();
    final decision = (r['decision_reason'] ?? '').toString().trim();
    final salary = _num(r['monthly_salary_paise']);
    final byOps = r['source'] == 'admin';
    final String when = switch (status) {
      'applied' => 'Switched on ${_fmtDate(r['effective_date'])}',
      'rejected' => 'Decided ${_fmtDate(r['decided_at'])} · asked for ${_fmtDate(r['effective_date'])}',
      'cancelled' => 'Was due ${_fmtDate(r['effective_date'])}',
      _ => 'From ${_fmtDate(r['effective_date'])}',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            _statusPill(label, color, icon),
            if (r['mid_month'] == true) ...[
              const SizedBox(width: 6),
              _statusPill('Mid-month', AppColors.earth, Icons.event_note_rounded),
            ],
            const Spacer(),
            Text(_fmtDate(r['created_at'], 'd MMM yyyy'),
                style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textFaint)),
          ]),
          const SizedBox(height: 10),
          Text('${_modelLabel(r['from_model']?.toString())}  →  ${_modelLabel(r['to_model']?.toString())}',
              style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
          const SizedBox(height: 2),
          Text([when, if (byOps) 'Changed by ops'].join(' · '),
              style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.textMuted)),
          if (status == 'applied' && r['to_model'] == 'SALARIED' && salary != null && salary > 0) ...[
            const SizedBox(height: 4),
            Text('Monthly salary: ${_inr(salary)}',
                style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text2)),
          ],
          if (decision.isNotEmpty) ...[
            const SizedBox(height: 10),
            _reasonBox('NOTE FROM OPS', decision),
          ],
        ]),
      ),
    );
  }
}
