import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/api_service.dart';
import '../../data/services/device_location.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

List<Map<String, dynamic>> _maps(dynamic v) {
  if (v is String && v.isNotEmpty) {
    try { v = jsonDecode(v); } catch (_) { return []; }
  }
  return v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];
}

Future<void> _call(BuildContext context, String? phone) async {
  if (phone == null || phone.isEmpty) return;
  if (!await launchUrl(Uri.parse('tel:$phone'), mode: LaunchMode.externalApplication) && context.mounted) {
    showAppToast(context, 'Could not start the call', isError: true);
  }
}

const Map<String, String> kGrievanceCategoryLabels = {
  'payment': 'Payment',
  'jobs_dispatch': 'Jobs / offers',
  'rating_deduction': 'Rating deduction',
  'customer_misbehaviour': 'Customer misbehaviour',
  'harassment': 'Harassment',
  'unsafe_situation': 'Unsafe situation',
  'supervisor_ops': 'Supervisor / ops',
  'kit_tools': 'Kit / tools',
  'app_technical': 'App problem',
  'other': 'Other',
};

const Map<String, (String, Color)> _grievanceStatus = {
  'open': ('Open', AppColors.warning),
  'acknowledged': ('Acknowledged', AppColors.info),
  'in_progress': ('In progress', AppColors.info),
  'resolved': ('Resolved', AppColors.success),
  'closed': ('Closed', AppColors.textMuted),
};

// ─────────────────────────────────────────────────────────────────────────────
// HELP — one-tap SOS, ops phone, grievances (Terms §14, §19; policy 11.6).
// ─────────────────────────────────────────────────────────────────────────────
class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key});
  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  final _api = ApiService();
  Map<String, dynamic> _support = {};
  List<Map<String, dynamic>> _grievances = [];
  bool _loading = true, _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await Future.wait([_api.getSupport(), _api.getGrievances()]);
      if (!mounted) return;
      setState(() {
        _support = r[0] as Map<String, dynamic>;
        _grievances = r[1] as List<Map<String, dynamic>>;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppToast(context, e.message, isError: true);
    }
  }

  Future<void> _sos() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Send SOS?', style: GoogleFonts.poppins(fontWeight: FontWeight.w800, color: AppColors.error)),
        content: Text('Ops gets your location right away. Use this when you feel unsafe or need urgent help.\nतुरंत मदद के लिए।',
            style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2, height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('SEND SOS', style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    HapticFeedback.heavyImpact();
    setState(() => _sending = true);
    final fix = await currentFix(timeout: const Duration(seconds: 6));
    try {
      final r = await _api.raiseSos(latitude: fix.latitude, longitude: fix.longitude, accuracyM: fix.accuracy);
      if (!mounted) return;
      setState(() => _sending = false);
      final d = r['data'] is Map ? Map<String, dynamic>.from(r['data']) : <String, dynamic>{};
      final phone = (d['ops_phone'] ?? _support['ops_phone'])?.toString();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Help is on the way', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
          content: Text('${r['message'] ?? 'Ops has been alerted. Stay in a safe place.'}',
              style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2, height: 1.5)),
          actions: [
            if (phone != null && phone.isNotEmpty)
              TextButton(onPressed: () => _call(ctx, phone), child: const Text('Call ops')),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      showAppToast(context, e.message, isError: true);
    }
  }

  Future<void> _newGrievance() async {
    final created = await Navigator.push<bool>(context, MaterialPageRoute(
      builder: (_) => NewGrievanceScreen(categories: (_support['grievance_categories'] as List?)?.map((e) => '$e').toList()),
    ));
    if (created == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final officer = _support['grievance_officer'] is Map ? Map<String, dynamic>.from(_support['grievance_officer']) : null;
    final opsPhone = _support['ops_phone']?.toString();
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        const BackHeader(title: 'Help & SOS', subtitle: 'मदद और शिकायत'),
        Expanded(child: RefreshIndicator(
          color: AppColors.forest,
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              GkmButton(
                label: 'SOS — I need help now',
                icon: Icons.sos_rounded,
                color: AppColors.error,
                loading: _sending,
                onTap: _sos,
              ),
              const SizedBox(height: 10),
              if (opsPhone != null && opsPhone.isNotEmpty)
                GkmButton(label: 'Call ops', icon: Icons.call_rounded, outline: true, onTap: () => _call(context, opsPhone)),
              const SizedBox(height: 18),
              Row(children: [
                const Expanded(child: SectionHeader(title: 'My grievances')),
                TextButton.icon(
                  onPressed: _newGrievance,
                  icon: const Icon(Icons.add_rounded, size: 18, color: AppColors.forest),
                  label: Text('Raise', style: GoogleFonts.poppins(fontWeight: FontWeight.w700, color: AppColors.forest)),
                ),
              ]),
              if (_support['grievance_ack_hours'] != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Acknowledged within ${_support['grievance_ack_hours']} hours, resolved within ${_support['grievance_resolve_days']} days. '
                    'Not satisfied? Escalate to the Grievance Officer${officer?['name'] != null && '${officer!['name']}'.isNotEmpty ? ' (${officer['name']})' : ''}.',
                    style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.textMuted, height: 1.5),
                  ),
                ),
              if (_loading)
                const SkeletonCard()
              else if (_grievances.isEmpty)
                const PremiumCard(child: EmptyState(icon: Icons.support_agent_rounded, title: 'No grievances',
                    subtitle: 'Problem with pay, a customer, your supervisor or the app? Raise it here.'))
              else
                for (final g in _grievances)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: MenuTile(
                      icon: Icons.confirmation_number_outlined,
                      color: _grievanceStatus[g['status']]?.$2 ?? AppColors.textMuted,
                      title: '${g['subject'] ?? ''}',
                      subtitle: '${g['ticket_no'] ?? '#${g['id']}'} · ${kGrievanceCategoryLabels[g['category']] ?? g['category']} · '
                          '${_grievanceStatus[g['status']]?.$1 ?? g['status']}',
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute(
                            builder: (_) => GrievanceDetailScreen(id: toNumber(g['id']).toInt())));
                        _load();
                      },
                    ),
                  ),
            ],
          ),
        )),
      ]),
    );
  }
}

class NewGrievanceScreen extends StatefulWidget {
  final List<String>? categories;
  const NewGrievanceScreen({super.key, this.categories});
  @override
  State<NewGrievanceScreen> createState() => _NewGrievanceScreenState();
}

class _NewGrievanceScreenState extends State<NewGrievanceScreen> {
  final _subject = TextEditingController();
  final _desc = TextEditingController();
  String? _category;
  bool _saving = false;

  @override
  void dispose() {
    _subject.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_category == null) { showAppToast(context, 'Choose a category', isError: true); return; }
    if (_subject.text.trim().length < 3) { showAppToast(context, 'Add a short subject', isError: true); return; }
    if (_desc.text.trim().length < 10) { showAppToast(context, 'Describe the problem (at least 10 characters)', isError: true); return; }
    setState(() => _saving = true);
    try {
      final g = await ApiService().createGrievance(category: _category!, subject: _subject.text.trim(), description: _desc.text.trim());
      if (!mounted) return;
      showAppToast(context, 'Grievance ${g['ticket_no'] ?? ''} raised', isSuccess: true);
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _saving = false); showAppToast(context, e.message, isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = widget.categories?.isNotEmpty == true ? widget.categories! : kGrievanceCategoryLabels.keys.toList();
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        const BackHeader(title: 'Raise a grievance'),
        Expanded(child: ListView(padding: const EdgeInsets.all(16), children: [
          const FieldLabel('Category'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in cats)
              ChoiceChip(
                label: Text(kGrievanceCategoryLabels[c] ?? c, style: GoogleFonts.poppins(fontSize: 12,
                    color: _category == c ? Colors.white : AppColors.text2, fontWeight: FontWeight.w600)),
                selected: _category == c,
                showCheckmark: false,
                selectedColor: AppColors.forest,
                backgroundColor: AppColors.bgSubtle,
                onSelected: (_) => setState(() => _category = c),
              ),
          ]),
          if (_category == 'unsafe_situation' || _category == 'harassment') ...[
            const SizedBox(height: 10),
            const NoticeBox(icon: Icons.sos_rounded, color: AppColors.error,
                text: 'In danger right now? Use SOS on the Help screen — ops is alerted immediately.'),
          ],
          const SizedBox(height: 16),
          TextField(controller: _subject, maxLength: 200, decoration: const InputDecoration(labelText: 'Subject')),
          const SizedBox(height: 8),
          TextField(controller: _desc, maxLines: 6, maxLength: 4000, decoration: const InputDecoration(labelText: 'What happened?')),
          const SizedBox(height: 12),
          GkmButton(label: 'Submit', icon: Icons.send_rounded, loading: _saving, onTap: _submit),
        ])),
      ]),
    );
  }
}

class GrievanceDetailScreen extends StatefulWidget {
  final int id;
  const GrievanceDetailScreen({super.key, required this.id});
  @override
  State<GrievanceDetailScreen> createState() => _GrievanceDetailScreenState();
}

class _GrievanceDetailScreenState extends State<GrievanceDetailScreen> {
  final _api = ApiService();
  final _reply = TextEditingController();
  Map<String, dynamic>? _g;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() { _reply.dispose(); super.dispose(); }

  Future<void> _load() async {
    try {
      final g = await _api.getGrievance(widget.id);
      if (mounted) setState(() => _g = g);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    }
  }

  Future<void> _send() async {
    final m = _reply.text.trim();
    if (m.length < 2) return;
    setState(() => _busy = true);
    try {
      await _api.replyGrievance(widget.id, m);
      _reply.clear();
      await _load();
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _escalate() async {
    setState(() => _busy = true);
    try {
      await _api.escalateGrievance(widget.id, message: _reply.text.trim());
      _reply.clear();
      if (mounted) showAppToast(context, 'Escalated to the Grievance Officer', isSuccess: true);
      await _load();
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = _g;
    final status = '${g?['status'] ?? ''}';
    final messages = _maps(g?['messages']);
    final closed = status == 'closed';
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        BackHeader(title: '${g?['ticket_no'] ?? 'Grievance'}', subtitle: _grievanceStatus[status]?.$1),
        Expanded(child: g == null
            ? const Center(child: CircularProgressIndicator(color: AppColors.forest))
            : ListView(padding: const EdgeInsets.all(16), children: [
                PremiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${g['subject'] ?? ''}', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
                  Text('${kGrievanceCategoryLabels[g['category']] ?? g['category']} · raised ${formatDate(g['created_at'])}'
                      '${g['level'] == 'grievance_officer' ? ' · with Grievance Officer' : ''}',
                      style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.textMuted)),
                  const SizedBox(height: 8),
                  Text('${g['description'] ?? ''}', style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2, height: 1.5)),
                  if ((g['resolution'] ?? '').toString().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    NoticeBox(icon: Icons.check_circle_rounded, color: AppColors.success, text: '${g['resolution']}'),
                  ],
                ])),
                const SizedBox(height: 12),
                for (final m in messages)
                  Align(
                    alignment: m['role'] == 'gardener' ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      constraints: const BoxConstraints(maxWidth: 300),
                      decoration: BoxDecoration(
                        color: m['role'] == 'gardener' ? AppColors.forest.withValues(alpha: 0.08) : AppColors.bgCard,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${m['message'] ?? ''}', style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text)),
                        const SizedBox(height: 3),
                        Text('${m['role'] == 'gardener' ? 'You' : (m['name'] ?? 'Ops')} · ${formatDate(m['at'], pattern: 'd MMM, h:mm a')}',
                            style: GoogleFonts.poppins(fontSize: 10, color: AppColors.textFaint)),
                      ]),
                    ),
                  ),
                if (!closed) ...[
                  const SizedBox(height: 8),
                  TextField(controller: _reply, maxLines: 3, decoration: const InputDecoration(hintText: 'Write a reply…')),
                  const SizedBox(height: 10),
                  GkmButton(label: status == 'resolved' ? 'Reply and reopen' : 'Send reply', loading: _busy, onTap: _send),
                  if (g['level'] != 'grievance_officer') ...[
                    const SizedBox(height: 8),
                    GkmButton(label: 'Escalate to Grievance Officer', outline: true, icon: Icons.arrow_upward_rounded,
                        onTap: _busy ? null : _escalate),
                  ],
                ] else
                  const NoticeBox(icon: Icons.lock_rounded, text: 'This grievance is closed. Raise a new one if needed.'),
              ])),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// RESIGNATION / EXIT (policy §3, 6.4): notice by model, withdraw while
// scheduled, final settlement status.
// ─────────────────────────────────────────────────────────────────────────────
class ExitScreen extends StatefulWidget {
  const ExitScreen({super.key});
  @override
  State<ExitScreen> createState() => _ExitScreenState();
}

class _ExitScreenState extends State<ExitScreen> {
  final _api = ApiService();
  Map<String, dynamic> _x = {};
  bool _loading = true, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final x = await _api.getExit();
      if (mounted) setState(() { _x = x; _loading = false; });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppToast(context, e.message, isError: true);
    }
  }

  Future<void> _resign() async {
    final reason = TextEditingController();
    DateTime? date = DateTime.tryParse('${_x['earliest_exit_date'] ?? ''}');
    final earliest = date ?? DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Resign', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Your notice period is ${_x['notice_days'] ?? '—'} days. The earliest last day is ${formatDate(_x['earliest_exit_date'])}.',
              style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text2, height: 1.5)),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            icon: const Icon(Icons.event_rounded),
            label: Text(date != null ? DateFormat('d MMM yyyy').format(date!) : 'Last working day'),
            onPressed: () async {
              final d = await showDatePicker(context: ctx, initialDate: date ?? earliest,
                  firstDate: earliest, lastDate: earliest.add(const Duration(days: 180)));
              if (d != null) setD(() => date = d);
            },
          ),
          const SizedBox(height: 10),
          TextField(controller: reason, maxLines: 3, decoration: const InputDecoration(hintText: 'Reason')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Submit', style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w700))),
        ],
      )),
    );
    final r = reason.text.trim();
    reason.dispose();
    if (ok != true || !mounted) return;
    if (r.isEmpty) { showAppToast(context, 'Please give a reason', isError: true); return; }
    setState(() => _busy = true);
    try {
      final res = await _api.resign(reason: r, exitDate: date != null ? DateFormat('yyyy-MM-dd').format(date!) : null);
      if (mounted) showAppToast(context, '${res['message'] ?? 'Resignation recorded'}', isSuccess: true);
      await _load();
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _withdraw(int id) async {
    setState(() => _busy = true);
    try {
      await _api.withdrawResignation(id);
      if (mounted) showAppToast(context, 'Resignation withdrawn', isSuccess: true);
      await _load();
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final exits = _maps(_x['exits']);
    final open = exits.where((e) => e['status'] == 'scheduled').toList();
    final tools = _maps(_x['outstanding_tools']);
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        const BackHeader(title: 'Resignation', subtitle: 'इस्तीफ़ा'),
        Expanded(child: RefreshIndicator(
          color: AppColors.forest,
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (_loading) const SkeletonCard() else ...[
                PremiumCard(child: Column(children: [
                  InfoRow(icon: Icons.timelapse_rounded, label: 'NOTICE PERIOD', value: '${_x['notice_days'] ?? '—'} days'),
                  InfoRow(icon: Icons.event_rounded, label: 'EARLIEST LAST DAY', value: formatDate(_x['earliest_exit_date'])),
                ])),
                if (tools.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  NoticeBox(icon: Icons.handyman_rounded, color: AppColors.warning,
                      text: 'Return your company tools before your last day (${tools.length} outstanding). Final settlement waits for the return.'),
                ],
                const SizedBox(height: 12),
                for (final e in exits)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: PremiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${'${e['exit_type'] ?? ''}'.replaceAll('_', ' ')} · ${e['status']}',
                          style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
                      Text('Last day ${formatDate(e['exit_date'])}${e['reason'] != null ? ' · ${e['reason']}' : ''}',
                          style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
                      if (e['settlement_status'] != null)
                        Text('Final settlement: ${e['settlement_status']}'
                            '${e['settlement_total_paise'] != null ? ' · ${formatPaise(toNumber(e['settlement_total_paise']))}' : ''}',
                            style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2)),
                      if (e['status'] == 'scheduled' && e['exit_type'] == 'resignation') ...[
                        const SizedBox(height: 10),
                        GkmButton(label: 'Withdraw resignation', outline: true, height: 42, loading: _busy,
                            onTap: () => _withdraw(toNumber(e['id']).toInt())),
                      ],
                    ])),
                  ),
                if (open.isEmpty) ...[
                  const SizedBox(height: 6),
                  GkmButton(label: 'Resign', icon: Icons.logout_rounded, danger: true, outline: true, loading: _busy, onTap: _resign),
                ],
              ],
            ],
          ),
        )),
      ]),
    );
  }
}
