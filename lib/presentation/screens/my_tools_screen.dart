import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Human-readable labels for asset issue types accepted by the backend.
const Map<String, String> kAssetIssueTypeLabels = {
  'lost': 'Lost',
  'damaged': 'Damaged',
  'malfunction': 'Not Working',
};

/// Tools & Assets (spec §20): the tools the company has issued to this
/// gardener. Unacknowledged allocations ask for a receipt confirmation; every
/// allocation can report an issue; the header offers "Request a Tool".
class MyToolsScreen extends StatefulWidget {
  const MyToolsScreen({super.key});
  @override State<MyToolsScreen> createState() => _MyToolsScreenState();
}

class _MyToolsScreenState extends State<MyToolsScreen> {
  final _api = ApiService();
  List<Map<String, dynamic>> _allocations = [];
  List<Map<String, dynamic>> _requests = [];
  bool _loading = true;
  /// Allocation ids with an acknowledge call in flight.
  final Set<int> _acking = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _api.getMyAssets();
      if (mounted) setState(() { _allocations = rows; _loading = false; });
      final reqs = await _api.getToolRequests();
      if (mounted) setState(() => _requests = reqs);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppToast(context, e is ApiException ? e.message : 'Could not load your tools', isError: true);
    }
  }

  Future<void> _acknowledge(int allocationId) async {
    setState(() => _acking.add(allocationId));
    HapticFeedback.mediumImpact();
    try {
      await _api.acknowledgeAsset(allocationId);
      if (mounted) showAppToast(context, 'Receipt acknowledged', isSuccess: true);
      await _load();
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } catch (_) {
      if (mounted) showAppToast(context, 'Could not acknowledge. Please try again.', isError: true);
    } finally {
      if (mounted) setState(() => _acking.remove(allocationId));
    }
  }

  Future<void> _openReportSheet(Map<String, dynamic> allocation) async {
    final submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ReportToolIssueSheet(allocation: allocation),
    );
    if (submitted == true && mounted) {
      showAppToast(context, 'Reported. Your supervisor will review it.', isSuccess: true);
      _load();
    }
  }

  Future<void> _openRequestSheet({Map<String, dynamic>? replaces}) async {
    final submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _RequestToolSheet(replaces: replaces),
    );
    if (submitted == true && mounted) {
      showAppToast(context, 'Request sent to your supervisor', isSuccess: true);
      _load();
    }
  }

  static const _requestStatus = <String, (String, Color)>{
    'pending': ('Waiting for review', AppColors.warning),
    'approved': ('Approved', AppColors.info),
    'rejected': ('Rejected', AppColors.error),
    'fulfilled': ('Issued', AppColors.success),
  };

  Widget _requestsCard() {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 12),
      child: PremiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const FieldLabel('My tool requests'),
        const SizedBox(height: 8),
        for (final r in _requests)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['note'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.text)),
                Text([
                  if ((r['category'] ?? '').toString().isNotEmpty) '${r['category']}',
                  if (r['replaces_allocation_id'] != null) 'replacement',
                  _fmtDate(r['created_at']),
                ].join(' · '), style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
                if ((r['review_note'] ?? '').toString().isNotEmpty)
                  Text('${r['review_note']}', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.text2)),
              ])),
              const SizedBox(width: 8),
              Text(_requestStatus[r['status']]?.$1 ?? '${r['status'] ?? ''}',
                  style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700,
                      color: _requestStatus[r['status']]?.$2 ?? AppColors.textMuted)),
            ]),
          ),
      ])),
    );
  }

  // ── Formatting ──────────────────────────────────────────────────────────────

  static String _fmtDate(dynamic raw) {
    final d = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    return d != null ? DateFormat('d MMM yyyy').format(d) : '—';
  }

  static Color _conditionColor(String c) {
    switch (c) {
      case 'new':
      case 'good':    return AppColors.success;
      case 'fair':    return AppColors.warning;
      case 'damaged':
      case 'broken':
      case 'missing': return AppColors.error;
      default:        return AppColors.textMuted;
    }
  }

  int get _unackedCount =>
      _allocations.where((a) => a['acknowledged_at'] == null).length;

  // ── Build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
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
                  if (!_loading && _requests.isNotEmpty) _requestsCard(),
                  if (_loading) ...[
                    const SkeletonCard(), const SkeletonCard(), const SkeletonCard(),
                  ] else if (_allocations.isEmpty)
                    const PremiumCard(
                      child: EmptyState(
                        icon: Icons.handyman_outlined,
                        title: 'No tools issued yet',
                        subtitle: 'Tools your supervisor issues to you appear here. Need one? Tap "Request a Tool" above.',
                      ),
                    )
                  else ...[
                    if (_unackedCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.warning.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppColors.warning.withOpacity(0.3)),
                          ),
                          child: Row(children: [
                            const Icon(Icons.pending_actions_rounded, size: 18, color: AppColors.warning),
                            const SizedBox(width: 10),
                            Expanded(child: Text(
                              '$_unackedCount tool${_unackedCount == 1 ? '' : 's'} waiting for your receipt confirmation',
                              style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text2),
                            )),
                          ]),
                        ),
                      ).animate().fadeIn(),
                    ..._allocations.asMap().entries.map((e) =>
                        _allocationCard(e.value)
                            .animate()
                            .fadeIn(delay: Duration(milliseconds: e.key * 60), duration: 350.ms)
                            .slideY(begin: 0.08, end: 0,
                                delay: Duration(milliseconds: e.key * 60), curve: Curves.easeOut)),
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
                color: Colors.white.withOpacity(0.08),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withOpacity(0.15)),
              ),
              child: const Icon(Icons.arrow_back_rounded, size: 20, color: Colors.white70),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: Text('My Tools',
              style: GoogleFonts.poppins(
                  fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.3))),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(
            _loading
                ? 'Loading…'
                : '${_allocations.length} tool${_allocations.length == 1 ? '' : 's'} with you',
            style: GoogleFonts.poppins(fontSize: 13, color: Colors.white60),
          )),
          GestureDetector(
            onTap: _openRequestSheet,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: AppColors.gold.withOpacity(0.15),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: AppColors.gold.withOpacity(0.4)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.add_rounded, size: 15, color: AppColors.gold),
                const SizedBox(width: 5),
                Text('Request a Tool',
                    style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.gold)),
              ]),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _allocationCard(Map<String, dynamic> al) {
    final asset = al['asset'] is Map ? Map<String, dynamic>.from(al['asset'] as Map) : <String, dynamic>{};
    final allocationId = int.tryParse(al['id']?.toString() ?? '') ?? 0;
    final name = asset['name']?.toString() ?? 'Tool';
    final code = asset['asset_code']?.toString() ?? '';
    final category = asset['category']?.toString() ?? '';
    final condition = asset['condition']?.toString() ?? '';
    final quantity = int.tryParse(al['quantity']?.toString() ?? '') ?? 1;
    final acknowledged = al['acknowledged_at'] != null;
    final expectedReturn = al['expected_return_date'];

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [AppColors.forest, AppColors.forestMid]),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.handyman_rounded, color: Colors.white, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
              const SizedBox(height: 2),
              Text(
                [if (code.isNotEmpty) code, if (quantity > 1) 'Qty $quantity'].join(' · '),
                style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted),
              ),
            ])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (condition.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: _conditionColor(condition).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(condition.toUpperCase(),
                      style: GoogleFonts.poppins(fontSize: 9, fontWeight: FontWeight.w700,
                          color: _conditionColor(condition), letterSpacing: 0.5)),
                ),
              if (category.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(category.replaceAll('_', ' '),
                    style: GoogleFonts.poppins(fontSize: 10, color: AppColors.textFaint)),
              ],
            ]),
          ]),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 10),
          Row(children: [
            const Icon(Icons.event_available_rounded, size: 14, color: AppColors.textFaint),
            const SizedBox(width: 5),
            Text('Issued ${_fmtDate(al['issued_at'])}',
                style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
            if (expectedReturn != null) ...[
              const SizedBox(width: 12),
              const Icon(Icons.keyboard_return_rounded, size: 14, color: AppColors.textFaint),
              const SizedBox(width: 5),
              Text('Return by ${_fmtDate(expectedReturn)}',
                  style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
            ],
          ]),
          const SizedBox(height: 12),
          if (!acknowledged) ...[
            GkmButton(
              label: 'Acknowledge Receipt',
              icon: Icons.task_alt_rounded,
              height: 42,
              loading: _acking.contains(allocationId),
              onTap: () => _acknowledge(allocationId),
            ),
            const SizedBox(height: 8),
          ] else
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                const Icon(Icons.check_circle_rounded, size: 14, color: AppColors.success),
                const SizedBox(width: 5),
                Text('Receipt acknowledged ${_fmtDate(al['acknowledged_at'])}',
                    style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.success)),
              ]),
            ),
          Row(children: [
            Expanded(child: GkmButton(
              label: 'Report Issue',
              icon: Icons.report_problem_rounded,
              height: 42,
              outline: true,
              danger: true,
              onTap: () => _openReportSheet(al),
            )),
            const SizedBox(width: 8),
            Expanded(child: GkmButton(
              label: 'Replacement',
              icon: Icons.autorenew_rounded,
              height: 42,
              outline: true,
              onTap: () => _openRequestSheet(replaces: al),
            )),
          ]),
        ]),
      ),
    );
  }
}

// ── REPORT TOOL ISSUE SHEET ──────────────────────────────────────────────────
class _ReportToolIssueSheet extends StatefulWidget {
  final Map<String, dynamic> allocation;
  const _ReportToolIssueSheet({required this.allocation});
  @override State<_ReportToolIssueSheet> createState() => _ReportToolIssueSheetState();
}
class _ReportToolIssueSheetState extends State<_ReportToolIssueSheet> {
  final _api = ApiService();
  final _noteCtrl = TextEditingController();
  String? _type;
  bool _submitting = false;

  @override
  void dispose() { _noteCtrl.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_type == null) {
      showAppToast(context, 'Select what happened', isError: true);
      return;
    }
    if (_noteCtrl.text.trim().isEmpty) {
      showAppToast(context, 'A short note is required', isError: true);
      return;
    }
    final allocationId = int.tryParse(widget.allocation['id']?.toString() ?? '') ?? 0;
    setState(() => _submitting = true);
    try {
      await _api.reportAssetIssue(allocationId, type: _type!, note: _noteCtrl.text.trim());
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, e.message, isError: true); }
    } catch (_) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, 'Could not send the report', isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final asset = widget.allocation['asset'] is Map
        ? Map<String, dynamic>.from(widget.allocation['asset'] as Map) : <String, dynamic>{};
    return _ToolSheetScaffold(
      title: 'Report Issue',
      subtitle: '${asset['name'] ?? 'This tool'} (${asset['asset_code'] ?? '—'}) — your supervisor will review it.',
      children: [
        Wrap(
          spacing: 8, runSpacing: 8,
          children: kAssetIssueTypeLabels.entries.map((e) {
            final selected = _type == e.key;
            return GestureDetector(
              onTap: () => setState(() => _type = e.key),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? AppColors.error : AppColors.bgSubtle,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: selected ? AppColors.error : AppColors.border),
                ),
                child: Text(e.value, style: GoogleFonts.poppins(
                  fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : AppColors.text2,
                )),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Text('WHAT HAPPENED?', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: _noteCtrl,
          maxLines: 3,
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'e.g. The blade snapped during pruning...'),
        ),
        const SizedBox(height: 18),
        GkmButton(label: 'Send Report', icon: Icons.report_problem_rounded, danger: true, loading: _submitting, onTap: _submit),
      ],
    );
  }
}

// ── REQUEST A TOOL SHEET ─────────────────────────────────────────────────────
class _RequestToolSheet extends StatefulWidget {
  /// The allocation being replaced (worn out / broken), if any.
  final Map<String, dynamic>? replaces;
  const _RequestToolSheet({this.replaces});
  @override State<_RequestToolSheet> createState() => _RequestToolSheetState();
}
class _RequestToolSheetState extends State<_RequestToolSheet> {
  final _api = ApiService();
  final _categoryCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() { _categoryCtrl.dispose(); _noteCtrl.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_noteCtrl.text.trim().isEmpty) {
      showAppToast(context, 'Tell us what you need', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await _api.requestTool(
        category: _categoryCtrl.text.trim(),
        note: _noteCtrl.text.trim(),
        replacesAllocationId: int.tryParse('${widget.replaces?['id'] ?? ''}'),
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, e.message, isError: true); }
    } catch (_) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, 'Could not send the request', isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _ToolSheetScaffold(
      title: widget.replaces != null ? 'Request a Replacement' : 'Request a Tool',
      subtitle: widget.replaces != null
          ? 'Replacing ${(widget.replaces!['asset'] is Map ? widget.replaces!['asset']['name'] : null) ?? 'this tool'}. Say what is wrong with it.'
          : 'Ask your supervisor for a new or replacement tool.',
      children: [
        Text('CATEGORY (OPTIONAL)', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: _categoryCtrl,
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'e.g. Pruning, watering, safety...'),
        ),
        const SizedBox(height: 16),
        Text('WHAT DO YOU NEED?', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: _noteCtrl,
          maxLines: 3,
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'e.g. My pruning shears are worn out — need a replacement...'),
        ),
        const SizedBox(height: 18),
        GkmButton(label: 'Send Request', icon: Icons.send_rounded, loading: _submitting, onTap: _submit),
      ],
    );
  }
}

// ── SHEET SCAFFOLD (same chrome as the job-detail bottom sheets) ─────────────
class _ToolSheetScaffold extends StatelessWidget {
  final String title, subtitle;
  final List<Widget> children;
  const _ToolSheetScaffold({required this.title, required this.subtitle, required this.children});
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
