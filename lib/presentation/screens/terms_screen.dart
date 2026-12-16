import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/api_service.dart';
import '../../data/services/device_location.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Gardener Terms (Onboarding Pack part B, Terms §21).
///
/// Reads the published terms in the gardener's language. When the gardener
/// has not accepted the current version it asks for acceptance:
///  * `esign_required` off → tick the scope boxes and accept;
///  * `esign_required` on  → scroll to the end, tick every scope box and sign
///    with an OTP sent to the registered mobile number.
/// With [viewOnly] (or once the current version is accepted) it only shows
/// the text and a link to the gardener's copy.
class TermsScreen extends StatefulWidget {
  final bool viewOnly;

  /// Shows a "Later" button (re-acceptance while the app stays usable).
  final VoidCallback? onLater;

  /// Called after a successful acceptance. When null the screen pops `true`.
  final VoidCallback? onAccepted;

  /// Shown at the top when the gardener is inside the rollout grace window.
  final String? graceUntil;
  final String? initialLang;

  const TermsScreen({
    super.key,
    this.viewOnly = false,
    this.onLater,
    this.onAccepted,
    this.graceUntil,
    this.initialLang,
  });

  @override
  State<TermsScreen> createState() => _TermsScreenState();
}

class _TermsScreenState extends State<TermsScreen> {
  final _api = ApiService();
  final _scroll = ScrollController();
  final _otpCtrl = TextEditingController();

  String _lang = 'en';
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _terms = {};
  final Set<String> _ticked = {};
  bool _scrolledToEnd = false;
  bool _sendingOtp = false;
  String? _otpReference;
  bool _submitting = false;

  String _t(String en, String hi) => _lang == 'hi' ? hi : en;

  bool get _esign => _terms['esign_required'] == true;
  String get _version => '${_terms['version'] ?? ''}';
  bool get _current => _terms['tnc_current'] == true;
  bool get _readOnly => widget.viewOnly || _current;

  List<Map<String, dynamic>> _maps(dynamic v) =>
      v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];

  @override
  void initState() {
    super.initState();
    _lang = widget.initialLang == 'hi' ? 'hi' : 'en';
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _otpCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrolledToEnd || !_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.pixels >= p.maxScrollExtent - 32) setState(() => _scrolledToEnd = true);
  }

  /// Short documents never scroll — treat them as read to the end.
  void _checkFits() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_scroll.position.maxScrollExtent <= 0) setState(() => _scrolledToEnd = true);
    });
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final t = await _api.getTerms(lang: _lang);
      if (!mounted) return;
      setState(() {
        // A new version resets the reading state.
        if ('${t['version'] ?? ''}' != _version) {
          _ticked.clear();
          _scrolledToEnd = false;
          _otpReference = null;
          _otpCtrl.clear();
        }
        _terms = t;
        _loading = false;
      });
      _checkFits();
    } on ApiException catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.message; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = _t('Could not load the terms.', 'शर्तें लोड नहीं हो सकीं।'); });
    }
  }

  void _switchLang(String l) {
    if (l == _lang) return;
    setState(() => _lang = l);
    _load();
  }

  Future<void> _openCopy([String? url]) async {
    final target = url ?? _api.publicTermsUrl(
      version: '${_terms['accepted_version'] ?? _version}',
      lang: _lang,
    );
    final uri = Uri.tryParse(target);
    if (uri == null) return;
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      showAppToast(context, _t('Could not open the link.', 'लिंक नहीं खुल सका।'), isError: true);
    }
  }

  Future<void> _sendOtp() async {
    if (_sendingOtp) return;
    setState(() => _sendingOtp = true);
    try {
      final r = await _api.sendTermsOtp();
      if (!mounted) return;
      setState(() { _otpReference = r['otp_reference']?.toString(); _sendingOtp = false; });
      showAppToast(context, _t('OTP sent to your registered mobile number.', 'आपके रजिस्टर्ड मोबाइल नंबर पर OTP भेजा गया।'), isSuccess: true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _sendingOtp = false); showAppToast(context, e.message, isError: true); }
    }
  }

  bool get _canAccept {
    final scopes = _maps(_terms['scopes']);
    if (scopes.any((s) => !_ticked.contains(s['key']))) return false;
    if (_esign) {
      if (!_scrolledToEnd) return false;
      if (_otpReference == null || _otpCtrl.text.trim().length < 4) return false;
    }
    return true;
  }

  Future<void> _accept() async {
    if (!_canAccept || _submitting) return;
    setState(() => _submitting = true);
    try {
      final r = await _api.acceptEngagementTnc(
        language: _lang,
        device: deviceDescriptor(),
        scopes: _ticked.toList(),
        scrolledToEnd: _scrolledToEnd,
        otp: _esign ? _otpCtrl.text.trim() : null,
        otpReference: _esign ? _otpReference : null,
        tncVersion: _version,
      );
      if (!mounted) return;
      setState(() => _submitting = false);
      await _showAccepted(r['copy_url']?.toString());
      if (!mounted) return;
      if (widget.onAccepted != null) {
        widget.onAccepted!();
      } else {
        Navigator.pop(context, true);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showAppToast(context, e.message, isError: true);
      // 409: the terms changed while reading — load the new version.
      if (e.statusCode == 409) _load();
    }
  }

  Future<void> _showAccepted(String? copyUrl) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(_t('Terms accepted', 'शर्तें स्वीकार की गईं'), style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: Text(
          _t('Version $_version is saved. A copy has been sent to you; you can also open it any time from Profile → My terms.',
             'वर्ज़न $_version सेव हो गया। इसकी कॉपी आपको भेजी गई है; आप इसे कभी भी प्रोफ़ाइल → मेरी शर्तें से खोल सकते हैं।'),
          style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => _openCopy(copyUrl),
            child: Text(_t('Open my copy', 'मेरी कॉपी खोलें'), style: GoogleFonts.poppins(color: AppColors.forest)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_t('Continue', 'आगे बढ़ें'), style: GoogleFonts.poppins(fontWeight: FontWeight.w700, color: AppColors.forest)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        _header(),
        Expanded(child: _body()),
        if (!_loading && _error == null && !_readOnly) _acceptBar(),
      ]),
    );
  }

  Widget _header() {
    final canPop = Navigator.canPop(context);
    return GradientHeader(
      bottomPadding: 18,
      child: Row(children: [
        if (canPop)
          GestureDetector(
            onTap: () => Navigator.maybePop(context),
            child: Container(
              width: 36, height: 36,
              margin: const EdgeInsets.only(right: 12),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
            ),
          ),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_t('Gardener terms', 'माली की शर्तें'),
              style: GoogleFonts.poppins(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white)),
          if (_version.isNotEmpty)
            Text(_t('Version $_version', 'वर्ज़न $_version'),
                style: GoogleFonts.poppins(fontSize: 12, color: Colors.white60)),
        ])),
        _langToggle(),
      ]),
    );
  }

  Widget _langToggle() {
    Widget seg(String code, String label) {
      final on = _lang == code;
      return GestureDetector(
        onTap: () => _switchLang(code),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: on ? AppColors.gold : Colors.transparent, borderRadius: BorderRadius.circular(99)),
          child: Text(label, style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: on ? AppColors.forest : Colors.white70)),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [seg('en', 'EN'), seg('hi', 'हिंदी')]),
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
    final sections = _maps(_terms['sections']);
    final scopes = _maps(_terms['scopes']);
    final accepted = _terms['accepted_version'];
    return ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(20, 18, 20, 24), children: [
      if (widget.graceUntil != null && !_readOnly) ...[
        NoticeBox(
          icon: Icons.schedule_rounded,
          color: AppColors.warning,
          text: _t('Please accept the new terms by ${formatDate(widget.graceUntil)}. After that you will not get new job offers until you accept.',
                   'कृपया ${formatDate(widget.graceUntil)} तक नई शर्तें स्वीकार करें। उसके बाद स्वीकार करने तक नए काम के ऑफ़र नहीं मिलेंगे।'),
        ),
        const SizedBox(height: 14),
      ] else if (!_readOnly && accepted != null) ...[
        NoticeBox(
          icon: Icons.update_rounded,
          color: AppColors.warning,
          text: _t('The terms have changed since you accepted version $accepted. Please read and accept version $_version to keep getting job offers.',
                   'आपने वर्ज़न $accepted स्वीकार किया था, उसके बाद शर्तें बदली हैं। काम के ऑफ़र मिलते रहें, इसके लिए वर्ज़न $_version पढ़कर स्वीकार करें।'),
        ),
        const SizedBox(height: 14),
      ],
      if (_readOnly) ...[
        NoticeBox(
          icon: Icons.verified_rounded,
          color: AppColors.success,
          text: _current
              ? _t('You accepted this version${_terms['accepted_at'] != null ? ' on ${formatDate(_terms['accepted_at'])}' : ''}.',
                   'आपने यह वर्ज़न स्वीकार किया है${_terms['accepted_at'] != null ? ' (${formatDate(_terms['accepted_at'])})' : ''}।')
              : _t('You have not accepted this version yet.', 'आपने यह वर्ज़न अभी स्वीकार नहीं किया है।'),
          action: GestureDetector(
            onTap: _openCopy,
            child: Text(_t('Open my copy ›', 'मेरी कॉपी खोलें ›'),
                style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.forest)),
          ),
        ),
        const SizedBox(height: 14),
      ],
      if ((_terms['title'] ?? '').toString().isNotEmpty) ...[
        Text('${_terms['title']}', style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.text)),
        const SizedBox(height: 12),
      ],
      for (final s in sections) ...[
        if ((s['heading'] ?? '').toString().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('${s['heading']}', style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.forest)),
          ),
        Text('${s['body'] ?? ''}', style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text2, height: 1.6)),
        const SizedBox(height: 16),
      ],
      if (!_readOnly) ...[
        const Divider(height: 28),
        Text(_t('Tick every box to accept', 'स्वीकार करने के लिए हर बॉक्स पर टिक करें'),
            style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 10),
        for (final s in scopes) ...[
          _scopeTile(s),
          const SizedBox(height: 8),
        ],
        if (_esign) ...[
          const SizedBox(height: 10),
          _otpBlock(),
        ],
      ],
    ]);
  }

  Widget _scopeTile(Map<String, dynamic> s) {
    final key = '${s['key']}';
    final on = _ticked.contains(key);
    final label = '${_lang == 'hi' ? (s['label_hi'] ?? s['label_en']) : (s['label_en'] ?? key)}';
    return PremiumCard(
      onTap: () => setState(() => on ? _ticked.remove(key) : _ticked.add(key)),
      padding: const EdgeInsets.all(14),
      color: on ? AppColors.forest.withValues(alpha: 0.04) : AppColors.bgCard,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 22, height: 22,
          margin: const EdgeInsets.only(top: 1),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: on ? AppColors.forest : AppColors.border, width: 2),
            color: on ? AppColors.forest : Colors.transparent,
          ),
          child: on ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(label, style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text, height: 1.5))),
      ]),
    );
  }

  Widget _otpBlock() {
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_t('Sign with OTP', 'OTP से हस्ताक्षर करें'),
            style: GoogleFonts.poppins(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 4),
        Text(_t('We send a one-time code to your registered mobile number. Entering it signs these terms.',
                'आपके रजिस्टर्ड मोबाइल नंबर पर एक कोड भेजा जाएगा। उसे डालने से इन शर्तों पर आपका हस्ताक्षर होगा।'),
            style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.textMuted, height: 1.5)),
        const SizedBox(height: 12),
        if (_otpReference == null)
          GkmButton(
            label: _t('Send OTP', 'OTP भेजें'),
            icon: Icons.sms_outlined,
            outline: true,
            loading: _sendingOtp,
            onTap: _scrolledToEnd ? _sendOtp : null,
          )
        else ...[
          TextField(
            controller: _otpCtrl,
            keyboardType: TextInputType.number,
            maxLength: 6,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              counterText: '',
              labelText: _t('Enter OTP', 'OTP डालें'),
              prefixIcon: const Icon(Icons.lock_outline_rounded),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _sendingOtp ? null : _sendOtp,
              child: Text(_t('Resend OTP', 'OTP फिर भेजें'), style: GoogleFonts.poppins(fontSize: 12, color: AppColors.forest)),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _acceptBar() {
    String? hint;
    if (_esign && !_scrolledToEnd) {
      hint = _t('Scroll to the end of the terms to continue.', 'आगे बढ़ने के लिए शर्तों के अंत तक स्क्रॉल करें।');
    }
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
        decoration: const BoxDecoration(color: AppColors.bgCard, border: Border(top: BorderSide(color: AppColors.border))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(hint, style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.warning)),
            ),
          GkmButton(
            label: _t('Accept terms', 'शर्तें स्वीकार करें'),
            loading: _submitting,
            onTap: _canAccept ? _accept : null,
          ),
          if (widget.onLater != null)
            TextButton(
              onPressed: widget.onLater,
              child: Text(_t('Later', 'बाद में'), style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted)),
            ),
        ]),
      ),
    );
  }
}
