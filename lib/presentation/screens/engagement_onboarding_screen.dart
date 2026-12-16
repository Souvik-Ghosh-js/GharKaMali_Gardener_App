import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/services/api_service.dart';
import '../../data/services/device_location.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'onboarding_screen.dart';
import 'terms_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
// ENGAGEMENT GATE — decides onboarding checklist vs terms vs home after login.
//  * PENDING, or no model yet while not ACTIVE → onboarding checklist.
//  * Terms not current (a new version was published) → terms re-acceptance,
//    with "Later"; home then shows a banner until accepted.
//  * Otherwise → home.
// A failed check shows a retry screen with "Continue" so an outage never
// locks an existing gardener out.
// ─────────────────────────────────────────────────────────────────────────────
class EngagementGate extends StatefulWidget {
  final WidgetBuilder homeBuilder;
  final VoidCallback onLoggedOut;
  const EngagementGate({super.key, required this.homeBuilder, required this.onLoggedOut});

  @override
  State<EngagementGate> createState() => _EngagementGateState();
}

enum _GatePhase { loading, error, onboarding, terms, home }

class _EngagementGateState extends State<EngagementGate> {
  _GatePhase _phase = _GatePhase.loading;
  Map<String, dynamic> _c = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    if (_phase != _GatePhase.loading) setState(() => _phase = _GatePhase.loading);
    try {
      final c = await ApiService().getOnboarding();
      if (!mounted) return;
      final model = c['engagement_model'];
      final status = '${c['engagement_status'] ?? ''}'.toUpperCase();
      setState(() {
        _c = c;
        if (status == 'PENDING' || (model == null && status != 'ACTIVE' && status != 'SUSPENDED' && status != 'EXITED')) {
          _phase = _GatePhase.onboarding;
        } else if (c['tnc_current'] == false && model != null && status != 'EXITED') {
          _phase = _GatePhase.terms;
        } else {
          _phase = _GatePhase.home;
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() { _phase = _GatePhase.error; _error = e.message; });
    } catch (_) {
      if (mounted) setState(() { _phase = _GatePhase.error; _error = null; });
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
      case _GatePhase.error:
        return Scaffold(
          backgroundColor: AppColors.bg,
          body: Center(child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.wifi_off_rounded, size: 40, color: AppColors.textFaint),
              const SizedBox(height: 14),
              Text(_error ?? 'Could not check your account.\nखाते की जानकारी नहीं मिल सकी।',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted, height: 1.5)),
              const SizedBox(height: 18),
              GkmButton(label: 'Retry / फिर कोशिश करें', width: 240, onTap: _check),
              TextButton(
                onPressed: () => setState(() => _phase = _GatePhase.home),
                child: Text('Continue / आगे बढ़ें', style: GoogleFonts.poppins(color: AppColors.textMuted)),
              ),
            ]),
          )),
        );
      case _GatePhase.onboarding:
        return OnboardingScreen(onDone: _check, onLoggedOut: widget.onLoggedOut);
      case _GatePhase.terms:
        return TermsScreen(
          initialLang: _c['preferred_language']?.toString(),
          graceUntil: _c['tnc_grace_until']?.toString(),
          onAccepted: () => setState(() => _phase = _GatePhase.home),
          onLater: () => setState(() => _phase = _GatePhase.home),
        );
      case _GatePhase.home:
        return widget.homeBuilder(context);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// MODEL SELECTION — model → model fields → confirmation. The terms are a
// separate checklist step (TermsScreen).
// ─────────────────────────────────────────────────────────────────────────────
class EngagementOnboardingScreen extends StatefulWidget {
  final String? initialModel;
  final String? initialLang;
  final VoidCallback onDone;
  const EngagementOnboardingScreen({
    super.key,
    this.initialModel,
    this.initialLang,
    required this.onDone,
  });

  @override
  State<EngagementOnboardingScreen> createState() => _EngagementOnboardingScreenState();
}

class _EngagementOnboardingScreenState extends State<EngagementOnboardingScreen> {
  String _lang = 'en'; // 'en' | 'hi'
  int _step = 0; // 0 select, 1 fields, 2 confirm
  bool _loading = true;
  bool _submitting = false;
  String? _loadError;

  Map<String, dynamic> _modelsPayload = {};
  List<Map<String, dynamic>> _cards = [];
  String? _selectedModel;
  final Set<String> _days = {};

  static const _weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
  static const _weekdayEn = {'mon': 'Mon', 'tue': 'Tue', 'wed': 'Wed', 'thu': 'Thu', 'fri': 'Fri', 'sat': 'Sat', 'sun': 'Sun'};
  static const _weekdayHi = {'mon': 'सोम', 'tue': 'मंगल', 'wed': 'बुध', 'thu': 'गुरु', 'fri': 'शुक्र', 'sat': 'शनि', 'sun': 'रवि'};

  String _t(String en, String hi) => _lang == 'hi' ? hi : en;

  @override
  void initState() {
    super.initState();
    _selectedModel = widget.initialModel;
    _lang = widget.initialLang == 'hi' ? 'hi' : 'en';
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
    if (_step == 0) return;
    setState(() {
      if (_step == 2 && _selectedModel == 'COMMISSION') {
        _step = 0;
      } else {
        _step = _step - 1;
      }
    });
  }

  Future<void> _submit() async {
    if (_selectedModel == null || _submitting) return;
    setState(() => _submitting = true);
    try {
      await ApiService().selectEngagementModel(
        model: _selectedModel!,
        availableDays: _selectedModel == 'DAY_BASED' ? _days.toList() : null,
        language: _lang,
        device: deviceDescriptor(),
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
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) _back();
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
          if (_step > 0 || Navigator.canPop(context))
            GestureDetector(
              onTap: () => _step > 0 ? _back() : Navigator.maybePop(context),
              child: Container(
                width: 36, height: 36,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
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
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        seg('en', 'EN'),
        seg('hi', 'हिंदी'),
      ]),
    );
  }

  Widget _stepDots() {
    final labels = [
      _t('Model', 'मॉडल'),
      _t('Details', 'विवरण'),
      _t('Confirm', 'पुष्टि'),
    ];
    final active = _step;
    return Row(children: [
      for (var i = 0; i < labels.length; i++) ...[
        if (i > 0) Container(width: 16, height: 1.5, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 6)),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: i == active ? AppColors.gold.withValues(alpha: 0.2) : Colors.transparent,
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
      _ => _stepConfirm(),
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
              'One-time registration fee of ${formatPaise(toNumber(fee))}, payable at the office. Includes your kit — uniform, tools, bag and cap.',
              '${formatPaise(toNumber(fee))} का एक बार पंजीकरण शुल्क, ऑफिस में देय। इसमें आपकी किट शामिल है — यूनिफॉर्म, औज़ार, बैग और टोपी।',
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
                        color: AppColors.forest.withValues(alpha: 0.08),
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
              'Registration fee: ${formatPaise(toNumber(fee))} (one-time, at the office). Full refund if the company doesn\'t onboard you or your kit isn\'t issued in time.',
              'पंजीकरण शुल्क: ${formatPaise(toNumber(fee))} (एक बार, ऑफिस में)। अगर कंपनी आपको ऑनबोर्ड नहीं करती या समय पर किट नहीं मिलती तो पूरा रिफंड।',
            ),
          ),
      ])),
      _bottomBar(label: _t('Confirm model', 'मॉडल की पुष्टि करें'), enabled: true, onTap: _submit),
    ]);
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
        Expanded(child: Text(text,
            style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2, height: 1.55))),
      ]),
    );
  }
}
