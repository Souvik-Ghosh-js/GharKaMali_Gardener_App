import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../data/services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// My Tips — read-only view of the gardener's verified online tips and payout
/// history. All figures come from the backend ledger (amounts in paise);
/// nothing here can create, edit or approve a tip or payout. Online tips only —
/// there is no cash tip entry anywhere by design.
class MyTipsScreen extends StatefulWidget {
  const MyTipsScreen({super.key});
  @override State<MyTipsScreen> createState() => _MyTipsScreenState();
}

class _MyTipsScreenState extends State<MyTipsScreen> {
  final _api = ApiService();
  Map<String, dynamic>? _summary;
  List<dynamic> _tips = [];
  List<dynamic> _payouts = [];
  bool _loading = true;
  int _tab = 0; // 0 = tips, 1 = payouts

  @override
  void initState() { super.initState(); _load(); }

  num _paise(dynamic v) => v is num ? v : (num.tryParse('$v') ?? 0);
  String _inr(dynamic paise) => '₹${NumberFormat.decimalPattern('en_IN').format(_paise(paise) / 100)}';

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final r = await Future.wait([
        _api.getTipSummary().catchError((_) => <String, dynamic>{}),
        _api.getMyTips().catchError((_) => <String, dynamic>{}),
        _api.getMyTipPayouts().catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      setState(() {
        _summary = (r[0]['data'] ?? r[0]) as Map<String, dynamic>?;
        final tipsData = r[1]['data'] ?? r[1];
        _tips = tipsData is Map ? (tipsData['items'] as List? ?? []) : (tipsData as List? ?? []);
        final payoutData = r[2]['data'] ?? r[2];
        _payouts = payoutData is List ? payoutData : [];
        _loading = false;
      });
    } catch (_) { if (mounted) setState(() => _loading = false); }
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary ?? {};
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.forest,
        foregroundColor: Colors.white,
        title: Text('My Tips', style: GoogleFonts.poppins(fontWeight: FontWeight.w700, fontSize: 17)),
      ),
      body: RefreshIndicator(
        color: AppColors.forest,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          children: [
            // Totals — Today / This Month / All-Time (IST, from the server)
            Row(children: [
              _totalCard('Today', _inr(s['today_paise'])),
              const SizedBox(width: 10),
              _totalCard('This Month', _inr(s['this_month_paise'])),
              const SizedBox(width: 10),
              _totalCard('All-Time', _inr(s['all_time_paise'])),
            ]),
            const SizedBox(height: 12),
            // Ledger split — received vs pending payout vs paid out
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border),
                boxShadow: cardShadow(),
              ),
              child: Row(children: [
                _ledgerStat('Tips received', _inr(s['received_paise']), AppColors.forest),
                _divider(),
                _ledgerStat('Pending payout', _inr(s['pending_payout_paise']), const Color(0xFFD97706)),
                _divider(),
                _ledgerStat('Paid out', _inr(s['paid_out_paise']), const Color(0xFF16A34A)),
              ]),
            ),
            const SizedBox(height: 16),
            // Tab toggle
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: List.generate(2, (i) {
                final sel = _tab == i;
                return Expanded(child: GestureDetector(
                  onTap: () => setState(() => _tab = i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: sel ? AppColors.forest : Colors.transparent,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Text(i == 0 ? 'Tips' : 'Payouts',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600,
                        color: sel ? Colors.white : AppColors.textMuted)),
                  ),
                ));
              })),
            ),
            const SizedBox(height: 12),
            if (_loading) ...List.generate(3, (_) => const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: SkeletonBox(width: double.infinity, height: 72, radius: 16),
            ))
            else if (_tab == 0) ...[
              if (_tips.isEmpty)
                _empty('No tips yet', 'Verified tips from happy customers will appear here.')
              else ..._tips.map(_tipTile),
            ] else ...[
              if (_payouts.isEmpty)
                _empty('No payouts yet', 'When GharKaMali pays out your tips, each payout shows here with its reference.')
              else ..._payouts.map(_payoutTile),
            ],
          ],
        ),
      ),
    );
  }

  Widget _totalCard(String label, String value) => Expanded(child: Container(
    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
    decoration: BoxDecoration(
      color: AppColors.forest,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(children: [
      Text(value, style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.gold)),
      const SizedBox(height: 2),
      Text(label, style: GoogleFonts.poppins(fontSize: 10.5, color: Colors.white60, fontWeight: FontWeight.w500)),
    ]),
  ));

  Widget _ledgerStat(String label, String value, Color color) => Expanded(child: Column(children: [
    Text(value, style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w800, color: color)),
    const SizedBox(height: 2),
    Text(label, textAlign: TextAlign.center, style: GoogleFonts.poppins(fontSize: 10, color: AppColors.textMuted)),
  ]));

  Widget _divider() => Container(width: 1, height: 34, color: AppColors.border);

  String _fmtDate(dynamic v) {
    if (v == null) return '—';
    final d = DateTime.tryParse('$v'.replaceFirst(' ', 'T'));
    return d == null ? '—' : DateFormat('d MMM yyyy, h:mm a').format(d);
  }

  Widget _tipTile(dynamic t) {
    final payoutStatus = '${t['payout_status'] ?? 'pending'}';
    final paid = payoutStatus == 'paid';
    final refunded = '${t['status']}' == 'refunded';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(children: [
        Container(
          width: 42, height: 42,
          decoration: BoxDecoration(color: AppColors.forest.withOpacity(0.08), borderRadius: BorderRadius.circular(12)),
          child: const Icon(Icons.volunteer_activism_rounded, color: AppColors.forest, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${t['booking_number'] ?? 'Visit'}',
            style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
          Text(_fmtDate(t['verified_at']),
            style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          if (paid && t['payout_reference'] != null)
            Text('Ref: ${t['payout_reference']}', style: GoogleFonts.poppins(fontSize: 10, color: AppColors.textMuted)),
        ])),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(_inr(t['amount_paise']),
            style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w800,
              color: refunded ? Colors.red : AppColors.forest,
              decoration: refunded ? TextDecoration.lineThrough : null)),
          const SizedBox(height: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: refunded ? Colors.red.withOpacity(0.1) : paid ? const Color(0xFF16A34A).withOpacity(0.1) : const Color(0xFFD97706).withOpacity(0.1),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(refunded ? 'reversed' : paid ? 'paid out' : 'payout pending',
              style: GoogleFonts.poppins(fontSize: 9.5, fontWeight: FontWeight.w700,
                color: refunded ? Colors.red : paid ? const Color(0xFF16A34A) : const Color(0xFFD97706))),
          ),
        ]),
      ]),
    );
  }

  Widget _payoutTile(dynamic p) {
    final status = '${p['status']}';
    final paid = status == 'paid';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(children: [
        Container(
          width: 42, height: 42,
          decoration: BoxDecoration(color: const Color(0xFF16A34A).withOpacity(0.08), borderRadius: BorderRadius.circular(12)),
          child: Icon(paid ? Icons.account_balance_rounded : Icons.schedule_rounded,
            color: paid ? const Color(0xFF16A34A) : const Color(0xFFD97706), size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Payout #${p['id']} · ${p['tips_count'] ?? 0} tip${(p['tips_count'] ?? 0) == 1 ? '' : 's'}',
            style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
          Text(paid ? 'Paid ${_fmtDate(p['paid_at'])}' : 'Created ${_fmtDate(p['created_at'])}',
            style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          if (p['payout_reference'] != null)
            Text('Ref: ${p['payout_reference']}', style: GoogleFonts.poppins(fontSize: 10, color: AppColors.textMuted)),
        ])),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(_inr(p['amount_paise']),
            style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.forest)),
          const SizedBox(height: 3),
          Text(status, style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700,
            color: paid ? const Color(0xFF16A34A) : const Color(0xFFD97706))),
        ]),
      ]),
    );
  }

  Widget _empty(String title, String sub) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 40),
    child: Column(children: [
      const Icon(Icons.volunteer_activism_outlined, size: 44, color: AppColors.textMuted),
      const SizedBox(height: 10),
      Text(title, style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
      const SizedBox(height: 4),
      Text(sub, textAlign: TextAlign.center, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
    ]),
  );
}
