import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Short device descriptor sent with select / accept-tnc (no extra plugins).
String _deviceDescriptor() {
  if (kIsWeb) return 'web';
  final s = '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
  return s.length > 64 ? s.substring(0, 64) : s;
}

String _rupees(dynamic paise) {
  final p = (paise is num) ? paise : num.tryParse('$paise') ?? 0;
  final r = p / 100;
  return r == r.roundToDouble() ? '₹${r.round()}' : '₹${r.toStringAsFixed(2)}';
}

// ─────────────────────────────────────────────────────────────────────────────
// ENGAGEMENT GATE — decides onboarding vs status vs home after login.
// FAIL OPEN: any API error routes to home so existing gardeners are never
// locked out.
// ─────────────────────────────────────────────────────────────────────────────
class EngagementGate extends StatefulWidget {
  final WidgetBuilder homeBuilder;
  const EngagementGate({super.key, required this.homeBuilder});

  @override
  State<EngagementGate> createState() => _EngagementGateState();
}

enum _GatePhase { loading, onboarding, tncOnly, status, home }

class _EngagementGateState extends State<EngagementGate> {
  _GatePhase _phase = _GatePhase.loading;
  Map<String, dynamic> _engagement = {};

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      final e = await ApiService().getEngagement();
      if (!mounted) return;
      final model = e['engagement_model'];
      final status = '${e['engagement_status'] ?? ''}'.toUpperCase();
      setState(() {
        _engagement = e;
        if (model == null) {
          _phase = _GatePhase.onboarding;
        } else if (e['tnc_accepted_at'] == null) {
          _phase = _GatePhase.tncOnly;
        } else if (status == 'PENDING') {
          _phase = _GatePhase.status;
        } else {
          _phase = _GatePhase.home;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _phase = _GatePhase.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    switch (_phase) {
      case _GatePhase.loading:
        return const Scaffold(
          backgroundColor: AppColors.bg,
          body: Center(
            child: SizedBox(
              width: 26, height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.forest),
            ),
          ),
        );
      case _GatePhase.onboarding:
      case _GatePhase.tncOnly:
        return EngagementOnboardingScreen(
          tncOnly: _phase == _GatePhase.tncOnly,
          initialModel: _engagement['engagement_model'] as String?,
          onDone: () {
            setState(() => _phase = _GatePhase.loading);
            _check();
          },
        );
      case _GatePhase.status:
        return EngagementStatusScreen(
          engagement: _engagement,
          onActive: () => setState(() => _phase = _GatePhase.home),
        );
      case _GatePhase.home:
        return widget.homeBuilder(context);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ONBOARDING FLOW — model selection → model fields → confirmation → T&C.
// ─────────────────────────────────────────────────────────────────────────────
class EngagementOnboardingScreen extends StatefulWidget {
  /// When true, the gardener already has a model but hasn't accepted T&C —
  /// the flow opens directly on the T&C step and only posts accept-tnc.
  final bool tncOnly;
  final String? initialModel;
  final VoidCallback onDone;
  const EngagementOnboardingScreen({
    super.key,
    this.tncOnly = false,
    this.initialModel,
    required this.onDone,
  });

  @override
  State<EngagementOnboardingScreen> createState() => _EngagementOnboardingScreenState();
}

class _EngagementOnboardingScreenState extends State<EngagementOnboardingScreen> {
  String _lang = 'en'; // 'en' | 'hi'
  int _step = 0; // 0 select, 1 fields, 2 confirm, 3 tnc
  bool _loading = true;
  bool _submitting = false;
  String? _loadError;

  Map<String, dynamic> _modelsPayload = {};
  List<Map<String, dynamic>> _cards = [];
  String? _selectedModel;
  final Set<String> _days = {};
  final List<bool> _ticks = [false, false, false, false];

  static const _weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
  static const _weekdayEn = {'mon': 'Mon', 'tue': 'Tue', 'wed': 'Wed', 'thu': 'Thu', 'fri': 'Fri', 'sat': 'Sat', 'sun': 'Sun'};
  static const _weekdayHi = {'mon': 'सोम', 'tue': 'मंगल', 'wed': 'बुध', 'thu': 'गुरु', 'fri': 'शुक्र', 'sat': 'शनि', 'sun': 'रवि'};

  String _t(String en, String hi) => _lang == 'hi' ? hi : en;

  @override
  void initState() {
    super.initState();
    _selectedModel = widget.initialModel;
    if (widget.tncOnly) _step = 3;
    _loadModels();
  }

  Future<void> _loadModels() async {
    setState(() { _loading = true; _loadError = null; });
    try {
      final res = await ApiService().getEngagementModels();
      if (!mounted) return;
      final rawCards = res['cards'];
      setState(() {
        _modelsPayload = res;
        _cards = rawCards is List
            ? rawCards.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : [];
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() { _loading = false; _loadError = e.message; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _loadError = 'Something went wrong. Please try again.'; });
    }
  }

  Map<String, dynamic>? get _selectedCard {
    for (final c in _cards) {
      if (c['model'] == _selectedModel) return c;
    }
    return null;
  }

  String _cardTitle(Map<String, dynamic> c) =>
      '${_lang == 'hi' ? (c['title_hi'] ?? c['title_en']) : (c['title_en'] ?? c['model'])}';
  String _cardText(Map<String, dynamic> c) =>
      '${_lang == 'hi' ? (c['text_hi'] ?? c['text_en']) : (c['text_en'] ?? '')}';

  void _next() {
    if (_step == 0 && _selectedModel == null) return;
    if (_step == 0) {
      // COMMISSION has no extra fields — skip the fields step.
      setState(() => _step = _selectedModel == 'COMMISSION' ? 2 : 1);
      return;
    }
    if (_step == 1 && _selectedModel == 'DAY_BASED' && _days.isEmpty) {
      showAppToast(context, _t('Select at least one day.', 'कम से कम एक दिन चुनें।'), isError: true);
      return;
    }
    setState(() => _step = _step + 1);
  }

  void _back() {
    if (_step == 0 || widget.tncOnly) return;
    setState(() {
      if (_step == 2 && _selectedModel == 'COMMISSION') {
        _step = 0;
      } else {
        _step = _step - 1;
      }
    });
  }

  Future<void> _submit() async {
    if (_ticks.any((t) => !t) || _submitting) return;
    setState(() => _submitting = true);
    final api = ApiService();
    final device = _deviceDescriptor();
    try {
      if (!widget.tncOnly) {
        await api.selectEngagementModel(
          model: _selectedModel!,
          availableDays: _selectedModel == 'DAY_BASED' ? _days.toList() : null,
          language: _lang,
          device: device,
        );
      }
      await api.acceptEngagementTnc(
        language: _lang,
        device: device,
        scopes: const ['terms', 'conduct', 'deductions', 'data_consent'],
      );
      if (!mounted) return;
      widget.onDone();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        showAppToast(context, e.message, isError: true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _submitting = false);
        showAppToast(context, _t('Something went wrong. Please try again.', 'कुछ गड़बड़ हुई। फिर से कोशिश करें।'), isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0 && !widget.tncOnly) _back();
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: Column(children: [
          _header(),
          Expanded(child: _body()),
        ]),
      ),
    );
  }

  Widget _header() {
    return GradientHeader(
      bottomPadding: 20,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (_step > 0 && !widget.tncOnly)
            GestureDetector(
              onTap: _back,
              child: Container(
                width: 36, height: 36,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
              ),
            ),
          Expanded(
            child: Text(
              _t('How do you want to work?', 'आप कैसे काम करना चाहते हैं?'),
              style: GoogleFonts.poppins(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white, letterSpacing: -0.3),
            ),
          ),
          _langToggle(),
        ]),
        const SizedBox(height: 14),
        _stepDots(),
      ]),
    );
  }

  Widget _langToggle() {
    Widget seg(String code, String label) {
      final on = _lang == code;
      return GestureDetector(
        onTap: () => setState(() => _lang = code),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: on ? AppColors.gold : Colors.transparent,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(label, style: GoogleFonts.poppins(
            fontSize: 12, fontWeight: FontWeight.w700,
            color: on ? AppColors.forest : Colors.white70,
          )),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        seg('en', 'EN'),
        seg('hi', 'हिंदी'),
      ]),
    );
  }

  Widget _stepDots() {
    final labels = widget.tncOnly
        ? [_t('Terms', 'शर्तें')]
        : [
            _t('Model', 'मॉडल'),
            _t('Details', 'विवरण'),
            _t('Confirm', 'पुष्टि'),
            _t('Terms', 'शर्तें'),
          ];
    final active = widget.tncOnly ? 0 : _step;
    return Row(children: [
      for (var i = 0; i < labels.length; i++) ...[
        if (i > 0) Container(width: 16, height: 1.5, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: i == active ? AppColors.gold.withOpacity(0.2) : Colors.transparent,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: i <= active ? AppColors.gold : Colors.white24, width: 1),
          ),
          child: Text(labels[i], style: GoogleFonts.poppins(
            fontSize: 10.5, fontWeight: FontWeight.w600,
            color: i <= active ? AppColors.gold : Colors.white38,
          )),
        ),
      ],
    ]);
  }

  Widget _body() {
    if (_loading) {
      return ListView(padding: const EdgeInsets.all(20), children: const [
        SkeletonCard(), SkeletonCard(), SkeletonCard(),
      ]);
    }
    if (_loadError != null) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.wifi_off_rounded, size: 40, color: AppColors.textFaint),
          const SizedBox(height: 14),
          Text(_loadError!, textAlign: TextAlign.center,
              style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted)),
          const SizedBox(height: 18),
          GkmButton(label: _t('Retry', 'फिर कोशिश करें'), width: 160, onTap: _loadModels),
        ]),
      ));
    }
    final content = switch (_step) {
      0 => _stepSelect(),
      1 => _stepFields(),
      2 => _stepConfirm(),
      _ => _stepTnc(),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween<Offset>(begin: const Offset(0.03, 0), end: Offset.zero).animate(a),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(_step), child: content),
    );
  }

  Widget _bottomBar({required String label, required bool enabled, required VoidCallback onTap}) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: GkmButton(label: label, loading: _submitting, onTap: enabled ? onTap : null),
      ),
    );
  }

  // ── STEP 0: MODEL SELECTION ────────────────────────────────────────────────
  Widget _stepSelect() {
    final fee = _modelsPayload['registration_fee_paise'];
    return Column(children: [
      Expanded(child: ListView(padding: const EdgeInsets.all(20), children: [
        Text(
          _t('Pick the engagement model that suits you. You can see details in both languages.',
             'अपने लिए सही मॉडल चुनें। विवरण दोनों भाषाओं में देख सकते हैं।'),
          style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted, height: 1.5),
        ),
        const SizedBox(height: 16),
        for (var i = 0; i < _cards.length; i++) ...[
          _modelCard(_cards[i]).animate().fadeIn(delay: (80 * i).ms, duration: 300.ms),
          const SizedBox(height: 12),
        ],
        if (fee != null) ...[
          const SizedBox(height: 4),
          _noteBox(
            icon: Icons.card_giftcard_rounded,
            text: _t(
              'One-time registration fee of ${_rupees(fee)}, payable at the office. Includes your kit — uniform, tools, bag and cap.',
              '${_rupees(fee)} का एक बार पंजीकरण शुल्क, ऑफिस में देय। इसमें आपकी किट शामिल है — यूनिफॉर्म, औज़ार, बैग और टोपी।',
            ),
          ),
        ],
        const SizedBox(height: 8),
      ])),
      _bottomBar(
        label: _t('Continue', 'आगे बढ़ें'),
        enabled: _selectedModel != null,
        onTap: _next,
      ),
    ]);
  }

  Widget _modelCard(Map<String, dynamic> c) {
    final model = '${c['model'] ?? ''}';
    final on = model == _selectedModel;
    return PremiumCard(
      onTap: () => setState(() => _selectedModel = model),
      padding: const EdgeInsets.all(18),
      color: on ? AppColors.forest.withOpacity(0.04) : AppColors.bgCard,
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
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_cardTitle(c), style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
          const SizedBox(height: 6),
          Text(_cardText(c), style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text2, height: 1.55)),
        ])),
      ]),
    );
  }

  // ── STEP 1: MODEL-SPECIFIC FIELDS ──────────────────────────────────────────
  Widget _stepFields() {
    final isDayBased = _selectedModel == 'DAY_BASED';
    return Column(children: [
      Expanded(child: ListView(padding: const EdgeInsets.all(20), children: [
        if (isDayBased) ...[
          Text(
            _t('Choose the days you are available to work. Select at least one.',
               'काम के लिए अपने उपलब्ध दिन चुनें। कम से कम एक दिन चुनें।'),
            style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted, height: 1.5),
          ),
          const SizedBox(height: 18),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final d in _weekdays) _dayChip(d),
          ]),
        ] else ...[
          _noteBox(
            icon: Icons.description_outlined,
            text: _t(
              'Your monthly salary is set in your offer letter and is subject to company approval.',
              'आपका मासिक वेतन आपके ऑफर लेटर में तय होता है और कंपनी की मंज़ूरी के अधीन है।',
            ),
          ),
        ],
      ])),
      _bottomBar(
        label: _t('Continue', 'आगे बढ़ें'),
        enabled: !isDayBased || _days.isNotEmpty,
        onTap: _next,
      ),
    ]);
  }

  Widget _dayChip(String d) {
    final on = _days.contains(d);
    final label = _lang == 'hi' ? _weekdayHi[d]! : _weekdayEn[d]!;
    return GestureDetector(
      onTap: () => setState(() => on ? _days.remove(d) : _days.add(d)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: on ? AppColors.forest : AppColors.bgCard,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: on ? AppColors.forest : AppColors.border, width: 1.5),
        ),
        child: Text(label, style: GoogleFonts.poppins(
          fontSize: 13, fontWeight: FontWeight.w600,
          color: on ? Colors.white : AppColors.text2,
        )),
      ),
    );
  }

  // ── STEP 2: CONFIRMATION ───────────────────────────────────────────────────
  Widget _stepConfirm() {
    final card = _selectedCard;
    final fee = _modelsPayload['registration_fee_paise'];
    return Column(children: [
      Expanded(child: ListView(padding: const EdgeInsets.all(20), children: [
        if (card != null)
          PremiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_t('Your choice', 'आपका चुनाव'),
                style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.5)),
            const SizedBox(height: 6),
            Text(_cardTitle(card), style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.forest)),
            const SizedBox(height: 8),
            Text(_cardText(card), style: GoogleFonts.poppins(fontSize: 12.5, color: AppColors.text2, height: 1.55)),
            if (_selectedModel == 'DAY_BASED' && _days.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final d in _weekdays)
                  if (_days.contains(d))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.forest.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(_lang == 'hi' ? _weekdayHi[d]! : _weekdayEn[d]!,
                          style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.forest)),
                    ),
              ]),
            ],
          ])),
        const SizedBox(height: 12),
        if (fee != null)
          _noteBox(
            icon: Icons.currency_rupee_rounded,
            text: _t(
              'Registration fee: ${_rupees(fee)} (one-time, at the office). Full refund if the company doesn\'t onboard you or your kit isn\'t issued within 15 days.',
              'पंजीकरण शुल्क: ${_rupees(fee)} (एक बार, ऑफिस में)। अगर कंपनी आपको ऑनबोर्ड नहीं करती या 15 दिनों में किट नहीं मिलती तो पूरा रिफंड।',
            ),
          ),
        const SizedBox(height: 10),
        _noteBox(
          icon: Icons.group_add_outlined,
          text: _t(
            'Referral bonus: ₹1,000 after your referred gardener completes 1 month, plus ₹1,500 after 6 successful months.',
            'रेफरल बोनस: आपके रेफर किए गए माली के 1 महीना पूरा करने पर ₹1,000, और 6 सफल महीनों के बाद ₹1,500 और।',
          ),
        ),
        const SizedBox(height: 10),
        _noteBox(
          icon: Icons.star_outline_rounded,
          text: _t(
            'Quality matters: a rating below 4.0 for two months in a row can reduce pay by 2–3%.',
            'गुणवत्ता ज़रूरी है: लगातार दो महीने 4.0 से कम रेटिंग रहने पर वेतन 2–3% घट सकता है।',
          ),
        ),
      ])),
      _bottomBar(label: _t('Looks good — continue', 'सही है — आगे बढ़ें'), enabled: true, onTap: _next),
    ]);
  }

  // ── STEP 3: TERMS & CONDITIONS ─────────────────────────────────────────────
  Widget _stepTnc() {
    final items = [
      (
        _t('Terms of Service', 'सेवा की शर्तें'),
        _t('I accept the GharKaMali Terms of Service.', 'मैं घरकामाली की सेवा शर्तें स्वीकार करता/करती हूँ।'),
      ),
      (
        _t('Code of Conduct', 'आचार संहिता'),
        _t('I will follow the code of conduct and will not take personal work or payments directly from customers.',
           'मैं आचार संहिता का पालन करूँगा/करूँगी और ग्राहकों से सीधे निजी काम या भुगतान नहीं लूँगा/लूँगी।'),
      ),
      (
        _t('Deductions & Penalties', 'कटौती और जुर्माना'),
        _t('I understand the deductions and penalties policy.', 'मैं कटौती और जुर्माना नीति समझता/समझती हूँ।'),
      ),
      (
        _t('Data & Location Consent', 'डेटा और लोकेशन सहमति'),
        _t('I consent to data and location tracking during work hours.',
           'मैं काम के घंटों के दौरान डेटा और लोकेशन ट्रैकिंग की सहमति देता/देती हूँ।'),
      ),
    ];
    final card = _selectedCard;
    return Column(children: [
      Expanded(child: ListView(padding: const EdgeInsets.all(20), children: [
        if (widget.tncOnly && _selectedModel != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: _noteBox(
              icon: Icons.badge_outlined,
              text: _t('Your model: ${card != null ? _cardTitle(card) : _selectedModel!}. Accept the terms below to continue.',
                       'आपका मॉडल: ${card != null ? _cardTitle(card) : _selectedModel!}। जारी रखने के लिए नीचे की शर्तें स्वीकार करें।'),
            ),
          ),
        Text(
          _t('Please read and accept all four to continue.', 'जारी रखने के लिए कृपया चारों पढ़कर स्वीकार करें।'),
          style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted, height: 1.5),
        ),
        const SizedBox(height: 14),
        for (var i = 0; i < items.length; i++) ...[
          _tncTile(i, items[i].$1, items[i].$2),
          const SizedBox(height: 10),
        ],
      ])),
      _bottomBar(
        label: _t('Accept & submit', 'स्वीकार करें और भेजें'),
        enabled: _ticks.every((t) => t),
        onTap: _submit,
      ),
    ]);
  }

  Widget _tncTile(int i, String title, String body) {
    final on = _ticks[i];
    return PremiumCard(
      onTap: () => setState(() => _ticks[i] = !on),
      padding: const EdgeInsets.all(16),
      color: on ? AppColors.forest.withOpacity(0.04) : AppColors.bgCard,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 22, height: 22,
          margin: const EdgeInsets.only(top: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: on ? AppColors.forest : AppColors.border, width: 2),
            color: on ? AppColors.forest : Colors.transparent,
          ),
          child: on ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: GoogleFonts.poppins(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.text)),
          const SizedBox(height: 3),
          Text(body, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2, height: 1.5)),
        ])),
      ]),
    );
  }

  Widget _noteBox({required IconData icon, required String text}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.gold.withOpacity(0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.goldDark.withOpacity(0.35)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: AppColors.earth),
        const SizedBox(width: 10),
        Expanded(child: Text(text,
            style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2, height: 1.55))),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// STATUS SCREEN — "Application received", shown while PENDING.
// ─────────────────────────────────────────────────────────────────────────────
class EngagementStatusScreen extends StatefulWidget {
  final Map<String, dynamic> engagement;
  final VoidCallback onActive;
  const EngagementStatusScreen({super.key, required this.engagement, required this.onActive});

  @override
  State<EngagementStatusScreen> createState() => _EngagementStatusScreenState();
}

class _EngagementStatusScreenState extends State<EngagementStatusScreen> {
  late Map<String, dynamic> _e;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _e = widget.engagement;
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final e = await ApiService().getEngagement();
      if (!mounted) return;
      if ('${e['engagement_status'] ?? ''}'.toUpperCase() == 'ACTIVE') {
        widget.onActive();
        return;
      }
      setState(() { _e = e; _refreshing = false; });
    } catch (_) {
      if (mounted) {
        setState(() => _refreshing = false);
        showAppToast(context, 'Could not refresh. Please try again.', isError: true);
      }
    }
  }

  String _modelLabel(String? m) => switch (m) {
        'SALARIED' => 'Salaried / वेतन',
        'COMMISSION' => 'Commission / कमीशन',
        'DAY_BASED' => 'Day-based / दिन आधारित',
        _ => m ?? '—',
      };

  @override
  Widget build(BuildContext context) {
    final feeStatus = '${_e['fee_status'] ?? 'unpaid'}';
    final feePaid = _e['fee_paid_paise'];
    final feeTotal = _e['registration_fee_paise'];

    String feeLine;
    switch (feeStatus) {
      case 'waived': feeLine = 'Waived / माफ़'; break;
      case 'paid':   feeLine = 'Paid / जमा ${feeTotal != null ? '(${_rupees(feeTotal)})' : ''}'.trim(); break;
      default:
        feeLine = feeTotal != null
            ? '${_rupees(feePaid ?? 0)} of ${_rupees(feeTotal)} paid / जमा'
            : (feeStatus == 'partial' ? 'Partially paid / आंशिक जमा' : 'Unpaid / बाकी');
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: RefreshIndicator(
        color: AppColors.forest,
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            GradientHeader(
              bottomPadding: 36,
              child: Column(children: [
                const SizedBox(height: 24),
                Container(
                  width: 84, height: 84,
                  decoration: BoxDecoration(
                    color: AppColors.gold.withOpacity(0.15),
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.gold.withOpacity(0.35), width: 1.5),
                  ),
                  child: const Icon(Icons.hourglass_top_rounded, color: AppColors.gold, size: 38),
                ).animate().scale(begin: const Offset(0.7, 0.7), end: const Offset(1, 1), curve: Curves.elasticOut, duration: 600.ms),
                const SizedBox(height: 18),
                Text('Application received',
                    style: GoogleFonts.poppins(fontSize: 21, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.4)),
                Text('आवेदन प्राप्त हुआ',
                    style: GoogleFonts.poppins(fontSize: 14, color: AppColors.gold)),
                const SizedBox(height: 8),
                Text("We'll verify your documents and confirm.\nहम आपके दस्तावेज़ जाँचकर पुष्टि करेंगे।",
                    textAlign: TextAlign.center,
                    style: GoogleFonts.poppins(fontSize: 12.5, color: Colors.white70, height: 1.6)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: PremiumCard(child: Column(children: [
                InfoRow(icon: Icons.badge_outlined, label: 'MODEL / मॉडल', value: _modelLabel(_e['engagement_model'] as String?)),
                InfoRow(icon: Icons.verified_outlined, label: 'STATUS / स्थिति',
                    value: '${_e['engagement_status'] ?? 'PENDING'}'.toUpperCase() == 'PENDING'
                        ? 'Pending verification / जाँच जारी'
                        : '${_e['engagement_status']}'),
                InfoRow(icon: Icons.currency_rupee_rounded, label: 'REGISTRATION FEE / पंजीकरण शुल्क', value: feeLine),
              ])),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: GkmButton(
                label: 'Refresh status / स्थिति देखें',
                icon: Icons.refresh_rounded,
                outline: true,
                loading: _refreshing,
                onTap: _refresh,
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}
