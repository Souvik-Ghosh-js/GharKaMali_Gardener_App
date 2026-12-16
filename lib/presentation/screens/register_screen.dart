import 'dart:io' show File;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../data/services/api_service.dart';
import '../../data/services/auth_provider.dart';
import '../../data/services/device_location.dart';
import '../../data/services/push_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Gardener registration (policy 12a.1): phone OTP → profile and home pin →
/// optional pay details. The response signs the gardener in with an
/// onboarding-only token, and the app continues on the onboarding checklist
/// (model, terms, documents, fee, kit).
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});
  @override State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _api = ApiService();
  final _picker = ImagePicker();
  int _step = 0; // 0 phone, 1 details
  bool _loading = false, _locating = false;
  String _lang = 'en';
  String? _otpReference;
  int _countdown = 0;

  final _nameCtrl    = TextEditingController();
  final _phoneCtrl   = TextEditingController();
  final _otpCtrl     = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _pincodeCtrl = TextEditingController();
  final _cityCtrl    = TextEditingController();
  final _emailCtrl   = TextEditingController();
  final _expCtrl     = TextEditingController();
  final _bioCtrl     = TextEditingController();
  final _upiCtrl     = TextEditingController();
  final _bankAccCtrl = TextEditingController();
  final _ifscCtrl    = TextEditingController();
  final _bankNameCtrl= TextEditingController();
  final _referralCtrl= TextEditingController();

  double? _lat, _lng, _accuracy;
  List<dynamic> _zones = [];
  final Set<int> _selectedZones = {};
  XFile? _profileImg, _idProof;
  bool _showPayDetails = false;

  String _t(String en, String hi) => _lang == 'hi' ? hi : en;

  @override
  void initState() { super.initState(); _loadZones(); }

  @override
  void dispose() {
    for (final c in [_nameCtrl, _phoneCtrl, _otpCtrl, _addressCtrl, _pincodeCtrl, _cityCtrl, _emailCtrl,
        _expCtrl, _bioCtrl, _upiCtrl, _bankAccCtrl, _ifscCtrl, _bankNameCtrl, _referralCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadZones() async {
    try {
      final res = await _api.getZones();
      if (mounted) setState(() => _zones = res);
    } catch (_) {}
  }

  String get _phone => _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');

  void _startTimer() {
    setState(() => _countdown = 30);
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 1));
      if (!mounted) return false;
      setState(() => _countdown--);
      return _countdown > 0;
    });
  }

  Future<void> _sendOtp() async {
    if (_nameCtrl.text.trim().length < 2) {
      showAppToast(context, _t('Enter your full name', 'अपना पूरा नाम लिखें'), isError: true);
      return;
    }
    if (_phone.length != 10) {
      showAppToast(context, _t('Enter a valid 10-digit phone number', 'सही 10 अंकों का फ़ोन नंबर लिखें'), isError: true);
      return;
    }
    setState(() => _loading = true);
    try {
      final res = await _api.sendRegistrationOtp(_phone);
      if (!mounted) return;
      setState(() { _otpReference = res['otp_reference']?.toString(); _step = 1; });
      _startTimer();
      showAppToast(context, _t('OTP sent to +91 $_phone', 'OTP +91 $_phone पर भेजा गया'), isSuccess: true);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _useCurrentLocation() async {
    setState(() => _locating = true);
    final fix = await currentFix(timeout: const Duration(seconds: 15));
    if (!mounted) return;
    setState(() => _locating = false);
    if (fix.position == null) {
      showAppToast(context, switch (fix.problem) {
        GpsProblem.off => _t('Turn on location (GPS) and try again', 'लोकेशन (GPS) चालू करें और फिर कोशिश करें'),
        GpsProblem.denied => _t('Allow location access to set your home pin', 'घर की लोकेशन के लिए अनुमति दें'),
        GpsProblem.none => _t('Could not get your location. Try again outdoors.', 'लोकेशन नहीं मिली। बाहर जाकर फिर कोशिश करें।'),
      }, isError: true);
      return;
    }
    setState(() { _lat = fix.latitude; _lng = fix.longitude; _accuracy = fix.accuracy; });
  }

  Future<void> _pickImage(bool isProfile) async {
    final f = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (f != null) setState(() => isProfile ? _profileImg = f : _idProof = f);
  }

  Future<void> _submit() async {
    final otp = _otpCtrl.text.trim();
    if (otp.length < 4) { showAppToast(context, _t('Enter the OTP sent to your phone', 'फ़ोन पर आया OTP लिखें'), isError: true); return; }
    if (_lat == null || _lng == null) { showAppToast(context, _t('Set your home location first', 'पहले घर की लोकेशन सेट करें'), isError: true); return; }
    if (_addressCtrl.text.trim().length < 5) { showAppToast(context, _t('Enter your home address', 'घर का पता लिखें'), isError: true); return; }
    final pin = _pincodeCtrl.text.trim();
    if (pin.isNotEmpty && pin.length != 6) { showAppToast(context, _t('Pincode must be 6 digits', 'पिनकोड 6 अंकों का होना चाहिए'), isError: true); return; }

    setState(() => _loading = true);
    try {
      final res = await _api.registerGardener(
        name: _nameCtrl.text.trim(), phone: _phone,
        otp: otp, otpReference: _otpReference,
        homeLatitude: _lat!, homeLongitude: _lng!,
        homeAddress: _addressCtrl.text.trim(),
        homePincode: pin, city: _cityCtrl.text.trim(),
        email: _emailCtrl.text.trim(), bio: _bioCtrl.text.trim(),
        experienceYears: int.tryParse(_expCtrl.text.trim()),
        upiId: _upiCtrl.text.trim(), bankAccount: _bankAccCtrl.text.trim(),
        bankIfsc: _ifscCtrl.text.trim(), bankName: _bankNameCtrl.text.trim(),
        preferredLanguage: _lang, referralCode: _referralCtrl.text.trim(),
        serviceZoneIds: _selectedZones.toList(),
        profileImage: _profileImg, idProof: _idProof,
      );
      if (!mounted) return;
      final token = res['token']?.toString() ?? '';
      final user = res['user'];
      final refMsg = res['referral_message']?.toString();
      if (refMsg != null && refMsg.isNotEmpty && res['referral_applied'] != true) {
        showAppToast(context, refMsg, isError: true);
      }
      if (token.isEmpty || user is! Map) {
        // Older server: no token yet — the gardener signs in with OTP.
        showAppToast(context, _t('Registered. Please sign in.', 'रजिस्ट्रेशन हो गया। कृपया साइन इन करें।'), isSuccess: true);
        Navigator.pop(context);
        return;
      }
      await context.read<AuthProvider>().login(Map<String, dynamic>.from(user), token);
      PushService.instance.syncTokenIfLoggedIn();
      if (!mounted) return;
      showAppToast(context, _t('Welcome! Finish your onboarding to go live.', 'स्वागत है! काम शुरू करने के लिए ऑनबोर्डिंग पूरी करें।'), isSuccess: true);
      // The root gate now sees a signed-in gardener and opens onboarding.
      Navigator.of(context).popUntil((r) => r.isFirst);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded, size: 18),
          onPressed: () => _step == 1 ? setState(() => _step = 0) : Navigator.pop(context),
        ),
        title: Text(_t('Apply as Gardener', 'माली के रूप में आवेदन')),
        backgroundColor: AppColors.forest,
        actions: [
          TextButton(
            onPressed: () => setState(() => _lang = _lang == 'en' ? 'hi' : 'en'),
            child: Text(_lang == 'en' ? 'हिंदी' : 'EN',
                style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.gold)),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 40),
        child: _step == 0 ? _phoneStep() : _detailsStep(),
      ),
    );
  }

  Widget _phoneStep() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      NoticeBox(
        icon: Icons.info_outline_rounded,
        color: AppColors.forest,
        text: _t(
          'Step 1 of 2: we send an OTP to confirm your phone. Next you set your home location — job offers are sent by distance from it.',
          'चरण 1/2: फ़ोन की पुष्टि के लिए हम OTP भेजेंगे। फिर आप घर की लोकेशन सेट करेंगे — काम के ऑफ़र उसी से दूरी के हिसाब से आते हैं।'),
      ),
      const SizedBox(height: 16),
      PremiumCard(padding: const EdgeInsets.all(20), child: Column(children: [
        _Field(label: _t('Full name *', 'पूरा नाम *'), controller: _nameCtrl, hint: _t('Your full name', 'आपका पूरा नाम')),
        const SizedBox(height: 14),
        _Field(
          label: _t('Phone number *', 'फ़ोन नंबर *'), controller: _phoneCtrl, hint: '10-digit mobile',
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
        ),
      ])).animate().fadeIn(duration: 300.ms),
      const SizedBox(height: 20),
      GkmButton(label: _t('Send OTP', 'OTP भेजें'), loading: _loading, onTap: _sendOtp),
    ]);
  }

  Widget _detailsStep() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // OTP
      PremiumCard(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_t('Sent to +91 $_phone', '+91 $_phone पर भेजा गया'),
            style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
        const SizedBox(height: 10),
        _Field(
          label: _t('OTP *', 'OTP *'), controller: _otpCtrl, hint: '6-digit code',
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: _countdown > 0
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_t('Resend in ${_countdown}s', '${_countdown}s में दोबारा भेजें'),
                      style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)))
              : TextButton(onPressed: _loading ? null : _sendOtp,
                  child: Text(_t('Resend OTP', 'OTP दोबारा भेजें'),
                      style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.forest))),
        ),
      ])),
      const SizedBox(height: 14),

      // Home pin
      PremiumCard(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_t('Home location *', 'घर की लोकेशन *'),
            style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 4),
        Text(_t('Stand at your home and tap the button. Job offers are sent by distance from this pin.',
                'घर पर रहकर बटन दबाएँ। काम के ऑफ़र इसी जगह से दूरी के हिसाब से आते हैं।'),
            style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted, height: 1.4)),
        const SizedBox(height: 12),
        GkmButton(
          label: _lat == null ? _t('Use my current location', 'मेरी मौजूदा लोकेशन लें') : _t('Update location', 'लोकेशन बदलें'),
          icon: Icons.my_location_rounded, outline: _lat != null, loading: _locating, height: 44,
          onTap: _useCurrentLocation,
        ),
        if (_lat != null) ...[
          const SizedBox(height: 10),
          Row(children: [
            const Icon(Icons.check_circle_rounded, size: 16, color: AppColors.success),
            const SizedBox(width: 6),
            Expanded(child: Text(
              '${_lat!.toStringAsFixed(5)}, ${_lng!.toStringAsFixed(5)}'
              '${_accuracy != null ? '  (±${_accuracy!.round()} m)' : ''}',
              style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2))),
          ]),
        ],
        const SizedBox(height: 14),
        _Field(label: _t('Home address *', 'घर का पता *'), controller: _addressCtrl,
            hint: _t('House, street, area', 'मकान, गली, इलाका'), maxLines: 2),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _Field(
            label: _t('Pincode', 'पिनकोड'), controller: _pincodeCtrl, hint: '6 digits',
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          )),
          const SizedBox(width: 12),
          Expanded(child: _Field(label: _t('City', 'शहर'), controller: _cityCtrl, hint: _t('City', 'शहर'))),
        ]),
      ])).animate().fadeIn(duration: 300.ms),
      const SizedBox(height: 14),

      // Language
      PremiumCard(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_t('Preferred language', 'पसंदीदा भाषा'),
            style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 4),
        Text(_t('Terms and messages are shown in this language.', 'शर्तें और संदेश इसी भाषा में दिखेंगे।'),
            style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
        const SizedBox(height: 12),
        Row(children: [
          _chip('English', _lang == 'en', () => setState(() => _lang = 'en')),
          const SizedBox(width: 8),
          _chip('हिंदी', _lang == 'hi', () => setState(() => _lang = 'hi')),
        ]),
      ])),
      const SizedBox(height: 14),

      // About
      PremiumCard(padding: const EdgeInsets.all(20), child: Column(children: [
        _Field(label: _t('Email', 'ईमेल'), controller: _emailCtrl, hint: 'your@email.com', keyboardType: TextInputType.emailAddress),
        const SizedBox(height: 14),
        _Field(label: _t('Experience (years)', 'अनुभव (साल)'), controller: _expCtrl, hint: 'e.g. 3',
            keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
        const SizedBox(height: 14),
        _Field(label: _t('About you', 'आपके बारे में'), controller: _bioCtrl,
            hint: _t('Your gardening experience...', 'बागवानी का आपका अनुभव...'), maxLines: 3),
        const SizedBox(height: 14),
        _Field(label: _t('Referral code (optional)', 'रेफ़रल कोड (वैकल्पिक)'), controller: _referralCtrl,
            hint: 'GKM123456',
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')), LengthLimitingTextInputFormatter(20)]),
      ])),
      const SizedBox(height: 14),

      // Optional pay details
      PremiumCard(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        GestureDetector(
          onTap: () => setState(() => _showPayDetails = !_showPayDetails),
          behavior: HitTestBehavior.opaque,
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_t('Payment details (optional)', 'भुगतान विवरण (वैकल्पिक)'),
                  style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
              Text(_t('UPI or bank account for your monthly pay. You can add these later.',
                      'मासिक भुगतान के लिए UPI या बैंक खाता। बाद में भी जोड़ सकते हैं।'),
                  style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
            ])),
            Icon(_showPayDetails ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.textMuted),
          ]),
        ),
        if (_showPayDetails) ...[
          const SizedBox(height: 14),
          _Field(label: 'UPI ID', controller: _upiCtrl, hint: 'name@okbank'),
          const SizedBox(height: 14),
          _Field(label: _t('Bank account number', 'बैंक खाता नंबर'), controller: _bankAccCtrl, hint: '',
              keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _Field(label: 'IFSC', controller: _ifscCtrl, hint: 'SBIN0000123',
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')), LengthLimitingTextInputFormatter(11)])),
            const SizedBox(width: 12),
            Expanded(child: _Field(label: _t('Bank name', 'बैंक का नाम'), controller: _bankNameCtrl, hint: '')),
          ]),
        ],
      ])),

      // Zones
      if (_zones.isNotEmpty) ...[
        const SizedBox(height: 14),
        PremiumCard(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_t('Service zones', 'सेवा क्षेत्र'), style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
          const SizedBox(height: 4),
          Text(_t('Areas where you can work', 'जहाँ आप काम कर सकते हैं'), style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: _zones.whereType<Map>().map<Widget>((z) {
            final id = int.tryParse('${z['id']}') ?? 0;
            final sel = _selectedZones.contains(id);
            return _chip('${z['name'] ?? '—'}', sel, () => setState(() => sel ? _selectedZones.remove(id) : _selectedZones.add(id)));
          }).toList()),
        ])),
      ],

      // Photo + ID
      const SizedBox(height: 14),
      PremiumCard(padding: const EdgeInsets.all(20), child: Row(children: [
        Expanded(child: _imagePick(_t('Profile photo', 'प्रोफ़ाइल फ़ोटो'), _profileImg, () => _pickImage(true))),
        const SizedBox(width: 12),
        Expanded(child: _imagePick(_t('ID proof', 'पहचान पत्र'), _idProof, () => _pickImage(false))),
      ])),

      const SizedBox(height: 24),
      GkmButton(label: _t('Create my account', 'मेरा खाता बनाएँ'), loading: _loading, onTap: _submit),
      const SizedBox(height: 12),
      Center(child: Text(
        _t('Next: choose your pay model, accept the terms and upload documents.',
           'आगे: पे मॉडल चुनें, शर्तें स्वीकार करें और दस्तावेज़ अपलोड करें।'),
        textAlign: TextAlign.center,
        style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textFaint))),
    ]);
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: 150.ms,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: on ? AppColors.forest : AppColors.bgSubtle,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: on ? AppColors.forest : AppColors.border),
        ),
        child: Text(label, style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600, color: on ? Colors.white : AppColors.text2)),
      ),
    );
  }

  Widget _imagePick(String label, XFile? file, VoidCallback onTap) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      FieldLabel(label),
      const SizedBox(height: 8),
      GestureDetector(
        onTap: onTap,
        child: Container(
          height: 84,
          decoration: BoxDecoration(
            color: AppColors.bgSubtle,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: file != null ? AppColors.forest : AppColors.border),
            image: file != null
                ? DecorationImage(
                    image: kIsWeb ? NetworkImage(file.path) : FileImage(File(file.path)) as ImageProvider,
                    fit: BoxFit.cover)
                : null,
          ),
          child: file == null ? const Center(child: Icon(Icons.add_a_photo_rounded, size: 22, color: AppColors.textFaint)) : null,
        ),
      ),
    ]);
  }
}

class _Field extends StatelessWidget {
  final String label, hint;
  final TextEditingController controller;
  final int maxLines;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  const _Field({required this.label, required this.controller, required this.hint, this.maxLines = 1, this.keyboardType, this.inputFormatters});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textMuted)),
    const SizedBox(height: 6),
    TextField(
      controller: controller, maxLines: maxLines,
      keyboardType: keyboardType, inputFormatters: inputFormatters,
      style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
      decoration: InputDecoration(hintText: hint),
    ),
  ]);
}
