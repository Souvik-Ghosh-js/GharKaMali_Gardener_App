import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/services/api_service.dart';
import '../../data/services/device_location.dart';
import '../../data/services/push_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'engagement_onboarding_screen.dart';
import 'terms_screen.dart';

/// Onboarding checklist (policy 12a.1, Onboarding Pack). Everything comes
/// from GET /gardener/onboarding; each open item has its own action. The
/// gardener stays here until ops activates the account.
class OnboardingScreen extends StatefulWidget {
  /// Called when the account is active (the gate re-checks and opens home).
  final VoidCallback onDone;
  final VoidCallback onLoggedOut;
  const OnboardingScreen({super.key, required this.onDone, required this.onLoggedOut});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _api = ApiService();
  final _picker = ImagePicker();

  Map<String, dynamic> _c = {};
  bool _loading = true;
  String? _error;
  String _lang = 'en';
  String? _busyKey;
  StreamSubscription<Map<String, dynamic>>? _pushSub;

  String _t(String en, String hi) => _lang == 'hi' ? hi : en;

  static const _docLabels = {
    'aadhaar': ('Aadhaar card', 'आधार कार्ड'),
    'pan': ('PAN card', 'पैन कार्ड'),
    'passbook': ('Bank passbook', 'बैंक पासबुक'),
    'cancelled_cheque': ('Cancelled cheque', 'कैंसल चेक'),
  };

  @override
  void initState() {
    super.initState();
    _load();
    // Status, kit, refund and document-review pushes refresh the checklist.
    _pushSub = PushService.instance.foregroundMessages.listen((d) {
      final screen = d['screen']?.toString();
      if (screen == 'onboarding' || screen == 'engagement' || screen == 'terms') _load(quiet: true);
    });
  }

  @override
  void dispose() {
    _pushSub?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() { _loading = true; _error = null; });
    try {
      final c = await _api.getOnboarding();
      if (!mounted) return;
      if ('${c['engagement_status'] ?? ''}'.toUpperCase() == 'ACTIVE') {
        widget.onDone();
        return;
      }
      setState(() {
        _c = c;
        _loading = false;
        _error = null;
        final pl = c['preferred_language'];
        if (pl == 'hi' || pl == 'en') _lang = pl as String;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.message; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Something went wrong. Please try again.'; });
    }
  }

  Future<void> _setLang(String l) async {
    if (l == _lang) return;
    setState(() => _lang = l);
    try { await _api.setLanguage(l); } catch (_) {}
  }

  List<Map<String, dynamic>> _maps(dynamic v) =>
      v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];

  Map<String, dynamic> _item(String key) =>
      _maps(_c['items']).firstWhere((i) => i['key'] == key, orElse: () => <String, dynamic>{});

  Map<String, dynamic> _data(Map<String, dynamic> item) =>
      item['data'] is Map ? Map<String, dynamic>.from(item['data']) : <String, dynamic>{};

  // ── ACTIONS ────────────────────────────────────────────────────────────────
  Future<void> _openModel() async {
    final model = _data(_item('model_selected'))['engagement_model'] as String?;
    await Navigator.push(context, MaterialPageRoute(
      builder: (ctx) => EngagementOnboardingScreen(
        initialModel: model,
        initialLang: _lang,
        onDone: () => Navigator.pop(ctx),
      ),
    ));
    if (mounted) _load(quiet: true);
  }

  Future<void> _openTerms() async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => TermsScreen(initialLang: _lang, graceUntil: _c['tnc_grace_until']?.toString()),
    ));
    if (mounted) _load(quiet: true);
  }

  Future<void> _openHome() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _HomePinSheet(lang: _lang, current: _data(_item('home_location'))),
    );
    if (saved == true && mounted) _load(quiet: true);
  }

  Future<void> _openBank() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _BankSheet(lang: _lang),
    );
    if (saved == true && mounted) _load(quiet: true);
  }

  Future<void> _uploadDoc(Map<String, dynamic> group) async {
    final types = (group['accepted_types'] as List?)?.map((e) => '$e').toList() ?? const <String>[];
    if (types.isEmpty) return;
    final choice = await showModalBottomSheet<(String, ImageSource)>(
      context: context,
      backgroundColor: AppColors.bgCard,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_t('Which document?', 'कौन सा दस्तावेज़?'),
              style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
          const SizedBox(height: 10),
          for (final t in types) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.photo_camera_outlined, color: AppColors.forest),
              title: Text('${_docLabel(t)} — ${_t('take photo', 'फ़ोटो लें')}', style: GoogleFonts.poppins(fontSize: 13.5)),
              onTap: () => Navigator.pop(ctx, (t, ImageSource.camera)),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.photo_library_outlined, color: AppColors.forest),
              title: Text('${_docLabel(t)} — ${_t('from gallery', 'गैलरी से')}', style: GoogleFonts.poppins(fontSize: 13.5)),
              onTap: () => Navigator.pop(ctx, (t, ImageSource.gallery)),
            ),
          ],
        ]),
      )),
    );
    if (choice == null || !mounted) return;
    final picked = await _picker.pickImage(source: choice.$2, imageQuality: 85, maxWidth: 1800);
    if (picked == null || !mounted) return;
    setState(() => _busyKey = 'doc_${group['key']}');
    try {
      await _api.uploadGardenerDocument(choice.$1, picked);
      if (!mounted) return;
      showAppToast(context, _t('Uploaded. Ops will verify it.', 'अपलोड हो गया। ऑप्स इसे जाँचेगा।'), isSuccess: true);
      await _load(quiet: true);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  String _docLabel(String t) {
    final l = _docLabels[t];
    return l == null ? t : _t(l.$1, l.$2);
  }

  Future<void> _ackKit() async {
    setState(() => _busyKey = 'kit');
    try {
      await _api.acknowledgeKit(device: deviceDescriptor());
      if (!mounted) return;
      showAppToast(context, _t('Thanks, kit receipt confirmed.', 'धन्यवाद, किट मिलने की पुष्टि हो गई।'), isSuccess: true);
      await _load(quiet: true);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _requestRefund() async {
    final kitDays = _c['fee'] is Map ? (_c['fee'] as Map)['kit_issue_days'] : null;
    final res = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _RefundDialog(lang: _lang, kitDays: kitDays),
    );
    if (res == null || !mounted) return;
    setState(() => _busyKey = 'refund');
    try {
      final r = await _api.requestFeeRefund(reasonCode: res.$1, note: res.$2);
      if (!mounted) return;
      showAppToast(context, '${r['message'] ?? _t('Refund request sent to ops.', 'रिफ़ंड अनुरोध ऑप्स को भेजा गया।')}', isSuccess: true);
      await _load(quiet: true);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(_t('Sign out', 'साइन आउट'), style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: Text(_t('Your progress is saved. Sign out?', 'आपकी प्रगति सेव है। साइन आउट करें?'),
            style: GoogleFonts.poppins(fontSize: 14, color: AppColors.textMuted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'रद्द करें'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('Sign out', 'साइन आउट'), style: const TextStyle(color: AppColors.error, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    if (ok == true && mounted) widget.onLoggedOut();
  }

  // ── UI ─────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        _header(),
        Expanded(child: _body()),
      ]),
    );
  }

  Widget _header() {
    Widget seg(String code, String label) {
      final on = _lang == code;
      return GestureDetector(
        onTap: () => _setLang(code),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: on ? AppColors.gold : Colors.transparent, borderRadius: BorderRadius.circular(99)),
          child: Text(label, style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: on ? AppColors.forest : Colors.white70)),
        ),
      );
    }
    return GradientHeader(
      bottomPadding: 20,
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_t('Finish your onboarding', 'ऑनबोर्डिंग पूरी करें'),
              style: GoogleFonts.poppins(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white, letterSpacing: -0.3)),
          Text(_t('Complete each step below', 'नीचे का हर कदम पूरा करें'),
              style: GoogleFonts.poppins(fontSize: 12, color: Colors.white60)),
        ])),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [seg('en', 'EN'), seg('hi', 'हिंदी')]),
        ),
        IconButton(
          tooltip: _t('Sign out', 'साइन आउट'),
          onPressed: _confirmLogout,
          icon: const Icon(Icons.logout_rounded, color: Colors.white70, size: 20),
        ),
      ]),
    );
  }

  Widget _body() {
    if (_loading) {
      return ListView(padding: const EdgeInsets.all(20), children: const [SkeletonCard(), SkeletonCard(), SkeletonCard()]);
    }
    if (_error != null) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.wifi_off_rounded, size: 40, color: AppColors.textFaint),
          const SizedBox(height: 14),
          Text(_error!, textAlign: TextAlign.center, style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted)),
          const SizedBox(height: 18),
          GkmButton(label: _t('Retry', 'फिर कोशिश करें'), width: 160, onTap: _load),
        ]),
      ));
    }
    final items = _maps(_c['items']);
    final status = '${_c['engagement_status'] ?? ''}'.toUpperCase();
    final canActivate = _c['can_activate'] == true;
    final exit = _c['exit'] is Map ? Map<String, dynamic>.from(_c['exit']) : null;
    final requiredLeft = items.where((i) => i['required'] == true && i['done'] != true).length;

    return RefreshIndicator(
      color: AppColors.forest,
      onRefresh: () => _load(quiet: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
        children: [
          if (exit != null) ...[
            NoticeBox(
              icon: Icons.logout_rounded,
              color: AppColors.error,
              text: _t('Your engagement is ending (${exit['exit_type']}, ${formatDate(exit['exit_date'])}).',
                       'आपका जुड़ाव समाप्त हो रहा है (${exit['exit_type']}, ${formatDate(exit['exit_date'])})।'),
            ),
            const SizedBox(height: 12),
          ] else if (status == 'SUSPENDED' || status == 'EXITED') ...[
            NoticeBox(
              icon: Icons.block_rounded,
              color: AppColors.error,
              text: _t('Your account is $status. Contact ops for help.', 'आपका खाता $status है। मदद के लिए ऑप्स से संपर्क करें।'),
            ),
            const SizedBox(height: 12),
          ] else if (canActivate) ...[
            NoticeBox(
              icon: Icons.hourglass_top_rounded,
              color: AppColors.success,
              text: _t('All required steps are done. Ops will activate your account; pull down to check.',
                       'सभी ज़रूरी कदम पूरे हैं। ऑप्स आपका खाता चालू करेगा; देखने के लिए नीचे खींचें।'),
            ),
            const SizedBox(height: 12),
          ] else ...[
            NoticeBox(
              icon: Icons.checklist_rounded,
              text: _t('$requiredLeft required step${requiredLeft == 1 ? '' : 's'} left before ops can activate you.',
                       'ऑप्स आपको चालू कर सके, इससे पहले $requiredLeft ज़रूरी कदम बाकी हैं।'),
            ),
            const SizedBox(height: 12),
          ],
          for (final i in items) ...[
            _itemCard(i),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 6),
          GkmButton(
            label: _t('Refresh', 'रीफ़्रेश करें'),
            icon: Icons.refresh_rounded,
            outline: true,
            onTap: () => _load(),
          ),
        ],
      ),
    );
  }

  Widget _itemCard(Map<String, dynamic> i) {
    final key = '${i['key']}';
    final done = i['done'] == true;
    final req = i['required'] == true;
    final title = '${_lang == 'hi' ? (i['label_hi'] ?? i['label_en']) : (i['label_en'] ?? key)}';
    final d = _data(i);
    final (String? detail, Widget? action, Widget? extra) = _itemBody(key, done, d);

    final tone = done ? AppColors.success : (req ? AppColors.warning : AppColors.textMuted);
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 22, color: tone),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(title, style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text))),
              if (!req)
                Text(_t('Optional', 'वैकल्पिक'), style: GoogleFonts.poppins(fontSize: 10.5, color: AppColors.textFaint)),
            ]),
            if (detail != null) ...[
              const SizedBox(height: 3),
              Text(detail, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted, height: 1.45)),
            ],
          ])),
        ]),
        if (extra != null) ...[const SizedBox(height: 10), extra],
        if (action != null) ...[const SizedBox(height: 12), action],
      ]),
    );
  }

  Widget _smallButton(String label, VoidCallback? onTap, {bool loading = false, bool outline = false}) =>
      GkmButton(label: label, onTap: onTap, loading: loading, outline: outline, height: 42);

  /// (detail text, action button, extra content) per checklist key.
  (String?, Widget?, Widget?) _itemBody(String key, bool done, Map<String, dynamic> d) {
    switch (key) {
      case 'phone_verified':
        return (done ? _t('Your mobile number is verified.', 'आपका मोबाइल नंबर वेरिफ़ाइड है।') : null, null, null);

      case 'home_location':
        return (
          done ? '${d['address'] ?? ''}${d['pincode'] != null ? ' · ${d['pincode']}' : ''}'.trim()
               : _t('Set your home pin so we send you nearby jobs.', 'घर की लोकेशन सेट करें ताकि पास के काम मिलें।'),
          _smallButton(done ? _t('Update home pin', 'लोकेशन बदलें') : _t('Set home pin', 'लोकेशन सेट करें'), _openHome, outline: done),
          null,
        );

      case 'model_selected':
        final m = d['engagement_model'];
        final days = (d['available_days'] as List?)?.join(', ');
        final status = '${_c['engagement_status'] ?? ''}'.toUpperCase();
        return (
          m != null ? '${_modelLabel('$m')}${days != null && days.isNotEmpty ? ' · $days' : ''}'
                    : _t('Choose how you want to work.', 'चुनें कि आप कैसे काम करना चाहते हैं।'),
          status == 'ACTIVE' ? null
              : _smallButton(m != null ? _t('Change model', 'मॉडल बदलें') : _t('Choose model', 'मॉडल चुनें'), _openModel, outline: m != null),
          null,
        );

      case 'tnc_accepted':
        final hasModel = _data(_item('model_selected'))['engagement_model'] != null;
        final reaccept = d['reaccept_required'] == true;
        String detail;
        if (done) {
          detail = _t('Version ${d['accepted_version']} accepted.', 'वर्ज़न ${d['accepted_version']} स्वीकार।');
        } else if (!hasModel) {
          detail = _t('Choose your model first.', 'पहले अपना मॉडल चुनें।');
        } else if (reaccept) {
          detail = _t('The terms changed. Please accept version ${d['current_version']}.', 'शर्तें बदली हैं। कृपया वर्ज़न ${d['current_version']} स्वीकार करें।');
        } else {
          detail = _t('Read and accept the gardener terms.', 'माली की शर्तें पढ़कर स्वीकार करें।');
        }
        return (
          detail,
          _smallButton(done ? _t('View terms', 'शर्तें देखें') : _t('Read & accept', 'पढ़ें और स्वीकार करें'),
              hasModel || done ? _openTerms : null, outline: done),
          null,
        );

      case 'documents_verified':
        final groups = _maps(d['groups']);
        return (
          null,
          null,
          Column(children: [
            for (final g in groups) _docRow(g),
          ]),
        );

      case 'fee_paid':
        return _feeBody(done, d);

      case 'identity_review':
        if (done) return (_t('No problem found.', 'कोई समस्या नहीं मिली।'), null, null);
        final fields = (d['fields'] as List?)?.join(', ') ?? '';
        return (
          _t('Some details match another account${fields.isNotEmpty ? ' ($fields)' : ''}. Ops is checking; you will be told the result.',
             'कुछ विवरण किसी दूसरे खाते से मिलते हैं${fields.isNotEmpty ? ' ($fields)' : ''}। ऑप्स जाँच कर रहा है; आपको नतीजा बताया जाएगा।'),
          null,
          null,
        );

      case 'bank_details':
        final parts = [
          if (d['has_bank'] == true) _t('Bank account added', 'बैंक खाता जोड़ा गया'),
          if (d['has_upi'] == true) _t('UPI added', 'UPI जोड़ा गया'),
        ];
        return (
          parts.isNotEmpty ? parts.join(' · ') : _t('Monthly pay goes to this account.', 'मासिक भुगतान इसी खाते में आएगा।'),
          _smallButton(done ? _t('Update', 'बदलें') : _t('Add bank or UPI', 'बैंक या UPI जोड़ें'), _openBank, outline: done),
          null,
        );

      case 'kit_issued':
        if (!done) {
          final days = _c['fee'] is Map ? (_c['fee'] as Map)['kit_issue_days'] : null;
          return (
            days != null
                ? _t('Your kit is issued at the office within $days days of paying the fee.', 'फ़ीस जमा करने के $days दिनों में ऑफिस में किट मिलेगी।')
                : _t('Your kit is issued at the office.', 'किट ऑफिस में मिलेगी।'),
            null,
            null,
          );
        }
        final acked = d['acknowledged_at'] != null;
        return (
          '${_t('Issued', 'मिली')} ${formatDate(d['issued_at'])}${acked ? ' · ${_t('receipt confirmed', 'पुष्टि की गई')}' : ''}',
          acked ? null : _smallButton(_t('I received the kit', 'मुझे किट मिल गई'), _ackKit, loading: _busyKey == 'kit'),
          _kitList(d['items']),
        );
    }
    return (null, null, null);
  }

  (String?, Widget?, Widget?) _feeBody(bool done, Map<String, dynamic> d) {
    final fee = _c['fee'] is Map ? Map<String, dynamic>.from(_c['fee']) : <String, dynamic>{};
    final status = '${d['fee_status'] ?? 'unpaid'}';
    final paid = toNumber(d['paid_paise']);
    final required = toNumber(d['required_paise']);
    String detail;
    switch (status) {
      case 'waived': detail = _t('Fee waived.', 'फ़ीस माफ़।'); break;
      case 'paid': detail = _t('${formatPaise(paid)} paid.', '${formatPaise(paid)} जमा।'); break;
      case 'partial': detail = _t('${formatPaise(paid)} of ${formatPaise(required)} paid. Pay the rest at the office.',
                                  '${formatPaise(required)} में से ${formatPaise(paid)} जमा। बाकी ऑफिस में जमा करें।'); break;
      default: detail = _t('One-time fee of ${formatPaise(required)}, paid at the office. It includes your kit:',
                           '${formatPaise(required)} की एक बार की फ़ीस, ऑफिस में जमा। इसमें आपकी किट शामिल है:');
    }
    final refunds = _maps(_c['fee_refunds']);
    final hasPending = refunds.any((r) => r['status'] == 'pending');
    return (
      detail,
      paid > 0 && !hasPending && status != 'waived'
          ? _smallButton(_t('Request fee refund', 'फ़ीस रिफ़ंड माँगें'), _requestRefund, loading: _busyKey == 'refund', outline: true)
          : null,
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!done) _kitList(fee['kit_items']),
        for (final r in refunds)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${_t('Refund request', 'रिफ़ंड अनुरोध')} #${r['id']}: ${r['status']}'
              '${toNumber(r['amount_paise']) > 0 ? ' · ${formatPaise(toNumber(r['amount_paise']))}' : ''}'
              '${(r['decision_note'] ?? r['eligibility_note']) != null ? ' · ${r['decision_note'] ?? r['eligibility_note']}' : ''}',
              style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.text2),
            ),
          ),
      ]),
    );
  }

  Widget _kitList(dynamic raw) {
    final items = _maps(raw);
    if (items.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final k in items)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: AppColors.bgSubtle, borderRadius: BorderRadius.circular(99)),
          child: Text('${k['item']} × ${k['qty'] ?? 1}', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.text2)),
        ),
    ]);
  }

  Widget _docRow(Map<String, dynamic> g) {
    final status = '${g['status'] ?? 'missing'}';
    final label = '${_lang == 'hi' ? (g['label_hi'] ?? g['label_en']) : (g['label_en'] ?? g['key'])}';
    final (Color c, String s) = switch (status) {
      'verified' => (AppColors.success, _t('Verified', 'वेरिफ़ाइड')),
      'pending' => (AppColors.info, _t('Under review', 'जाँच में')),
      'rejected' => (AppColors.error, _t('Rejected', 'अस्वीकार')),
      _ => (AppColors.warning, _t('Not uploaded', 'अपलोड नहीं')),
    };
    final busy = _busyKey == 'doc_${g['key']}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.text)),
          Text(s, style: GoogleFonts.poppins(fontSize: 11.5, fontWeight: FontWeight.w600, color: c)),
          if (g['note'] != null)
            Text('${g['note']}', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.error)),
        ])),
        if (status == 'missing' || status == 'rejected')
          SizedBox(
            width: 110,
            child: GkmButton(label: _t('Upload', 'अपलोड'), height: 38, loading: busy, onTap: () => _uploadDoc(g)),
          ),
      ]),
    );
  }

  String _modelLabel(String m) => switch (m) {
        'SALARIED' => _t('Salaried', 'वेतन'),
        'COMMISSION' => _t('Commission', 'कमीशन'),
        'DAY_BASED' => _t('Day-based', 'दिन आधारित'),
        _ => m,
      };
}

// ─────────────────────────────────────────────────────────────────────────────
// HOME PIN — the current GPS position plus a typed address (no map package).
// ─────────────────────────────────────────────────────────────────────────────
class _HomePinSheet extends StatefulWidget {
  final String lang;
  final Map<String, dynamic> current;
  const _HomePinSheet({required this.lang, required this.current});
  @override
  State<_HomePinSheet> createState() => _HomePinSheetState();
}

class _HomePinSheetState extends State<_HomePinSheet> {
  final _address = TextEditingController();
  final _pincode = TextEditingController();
  final _city = TextEditingController();
  double? _lat, _lng;
  bool _locating = false, _saving = false;

  String _t(String en, String hi) => widget.lang == 'hi' ? hi : en;

  @override
  void initState() {
    super.initState();
    _address.text = '${widget.current['address'] ?? ''}';
    _pincode.text = '${widget.current['pincode'] ?? ''}';
    _lat = double.tryParse('${widget.current['latitude']}');
    _lng = double.tryParse('${widget.current['longitude']}');
  }

  @override
  void dispose() {
    _address.dispose();
    _pincode.dispose();
    _city.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    setState(() => _locating = true);
    final fix = await currentFix(timeout: const Duration(seconds: 15));
    if (!mounted) return;
    setState(() {
      _locating = false;
      if (fix.position != null) { _lat = fix.latitude; _lng = fix.longitude; }
    });
    if (fix.position == null) {
      showAppToast(context, fix.problem == GpsProblem.off
          ? _t('Turn on location (GPS) and try again.', 'लोकेशन (GPS) चालू करके फिर कोशिश करें।')
          : fix.problem == GpsProblem.denied
              ? _t('Allow location access to set your home pin.', 'घर की लोकेशन के लिए लोकेशन की अनुमति दें।')
              : _t('Could not get your location. Try again.', 'लोकेशन नहीं मिली। फिर कोशिश करें।'), isError: true);
    }
  }

  Future<void> _save() async {
    if (_lat == null || _lng == null) {
      showAppToast(context, _t('Stand at home and tap "Use my current location".', 'घर पर रहकर "मेरी मौजूदा लोकेशन" दबाएँ।'), isError: true);
      return;
    }
    if (_address.text.trim().length < 5) {
      showAppToast(context, _t('Enter your full address.', 'अपना पूरा पता लिखें।'), isError: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await ApiService().setHomeLocation(
        latitude: _lat!, longitude: _lng!, address: _address.text.trim(),
        city: _city.text.trim(), pincode: _pincode.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _saving = false); showAppToast(context, e.message, isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _Sheet(
      title: _t('Home location', 'घर की लोकेशन'),
      children: [
        Text(_t('Stand at your home and use your current location. Jobs near this pin are offered to you first.',
                'घर पर रहकर अपनी मौजूदा लोकेशन लें। इस जगह के पास के काम पहले आपको मिलेंगे।'),
            style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted, height: 1.5)),
        const SizedBox(height: 12),
        GkmButton(
          label: _lat != null
              ? '${_t('Pin set', 'लोकेशन सेट')} (${_lat!.toStringAsFixed(5)}, ${_lng!.toStringAsFixed(5)}) — ${_t('refresh', 'फिर लें')}'
              : _t('Use my current location', 'मेरी मौजूदा लोकेशन'),
          icon: Icons.my_location_rounded,
          outline: _lat != null,
          loading: _locating,
          onTap: _locate,
        ),
        const SizedBox(height: 12),
        TextField(controller: _address, maxLines: 2, decoration: InputDecoration(labelText: _t('Full address', 'पूरा पता'))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: TextField(controller: _pincode, keyboardType: TextInputType.number, maxLength: 6,
              decoration: InputDecoration(counterText: '', labelText: _t('Pincode', 'पिनकोड')))),
          const SizedBox(width: 10),
          Expanded(child: TextField(controller: _city, decoration: InputDecoration(labelText: _t('City', 'शहर')))),
        ]),
        const SizedBox(height: 16),
        GkmButton(label: _t('Save', 'सेव करें'), loading: _saving, onTap: _save),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// BANK / UPI — where the monthly pay goes.
// ─────────────────────────────────────────────────────────────────────────────
class _BankSheet extends StatefulWidget {
  final String lang;
  const _BankSheet({required this.lang});
  @override
  State<_BankSheet> createState() => _BankSheetState();
}

class _BankSheetState extends State<_BankSheet> {
  final _upi = TextEditingController();
  final _bank = TextEditingController();
  final _account = TextEditingController();
  final _ifsc = TextEditingController();
  bool _saving = false;

  String _t(String en, String hi) => widget.lang == 'hi' ? hi : en;

  @override
  void dispose() {
    _upi.dispose();
    _bank.dispose();
    _account.dispose();
    _ifsc.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final upi = _upi.text.trim();
    final acc = _account.text.trim();
    final ifsc = _ifsc.text.trim().toUpperCase();
    if (upi.isEmpty && (acc.isEmpty || ifsc.isEmpty)) {
      showAppToast(context, _t('Add a UPI ID, or the account number and IFSC.', 'UPI ID, या खाता नंबर और IFSC डालें।'), isError: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await ApiService().updateGardenerProfile({
        if (upi.isNotEmpty) 'upi_id': upi,
        if (_bank.text.trim().isNotEmpty) 'bank_name': _bank.text.trim(),
        if (acc.isNotEmpty) 'bank_account': acc,
        if (ifsc.isNotEmpty) 'bank_ifsc': ifsc,
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _saving = false); showAppToast(context, e.message, isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _Sheet(
      title: _t('Bank account or UPI', 'बैंक खाता या UPI'),
      children: [
        TextField(controller: _upi, decoration: InputDecoration(labelText: _t('UPI ID (e.g. name@bank)', 'UPI ID (जैसे name@bank)'))),
        const SizedBox(height: 14),
        Text(_t('Or bank account', 'या बैंक खाता'), style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted)),
        const SizedBox(height: 8),
        TextField(controller: _bank, decoration: InputDecoration(labelText: _t('Bank name', 'बैंक का नाम'))),
        const SizedBox(height: 10),
        TextField(controller: _account, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: _t('Account number', 'खाता नंबर'))),
        const SizedBox(height: 10),
        TextField(controller: _ifsc, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'IFSC')),
        const SizedBox(height: 16),
        GkmButton(label: _t('Save', 'सेव करें'), loading: _saving, onTap: _save),
      ],
    );
  }
}

/// Fee refund request (policy 6.2): reason + optional note.
class _RefundDialog extends StatefulWidget {
  final String lang;
  final dynamic kitDays;
  const _RefundDialog({required this.lang, this.kitDays});
  @override
  State<_RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<_RefundDialog> {
  String _reason = 'withdrew_before_kit';
  final _note = TextEditingController();

  String _t(String en, String hi) => widget.lang == 'hi' ? hi : en;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.kitDays != null ? '${widget.kitDays}' : '';
    final options = [
      ('withdrew_before_kit', _t('I am withdrawing before my kit is issued', 'मैं किट मिलने से पहले छोड़ रहा/रही हूँ')),
      ('kit_not_issued_in_time', _t('My kit was not issued${days.isNotEmpty ? ' within $days days' : ' in time'}',
                                    'मेरी किट${days.isNotEmpty ? ' $days दिनों में' : ' समय पर'} नहीं मिली')),
    ];
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(_t('Request fee refund', 'फ़ीस रिफ़ंड माँगें'), style: GoogleFonts.poppins(fontWeight: FontWeight.w700, fontSize: 16)),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        RadioGroup<String>(
          groupValue: _reason,
          onChanged: (v) => setState(() => _reason = v ?? _reason),
          child: Column(children: [
            for (final o in options)
              RadioListTile<String>(
                value: o.$1,
                contentPadding: EdgeInsets.zero,
                title: Text(o.$2, style: GoogleFonts.poppins(fontSize: 12.5)),
              ),
          ]),
        ),
        TextField(controller: _note, maxLines: 2, decoration: InputDecoration(labelText: _t('Note (optional)', 'नोट (वैकल्पिक)'))),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(_t('Cancel', 'रद्द करें'))),
        TextButton(
          onPressed: () => Navigator.pop(context, (_reason, _note.text.trim())),
          child: Text(_t('Send', 'भेजें'), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.forest)),
        ),
      ],
    );
  }
}

/// Rounded bottom sheet that lifts above the keyboard.
class _Sheet extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Sheet({required this.title, required this.children});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(color: AppColors.bgCard, borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        child: SafeArea(top: false, child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 14),
            Text(title, style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text)),
            const SizedBox(height: 12),
            ...children,
          ]),
        )),
      ),
    );
  }
}
