import 'dart:async';
import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../data/services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';

/// Live job offers from the wave dispatch engine. Each offer has a server-set
/// expiry; the first gardener to accept wins the job. Cards count down in
/// real time and remove themselves when the window closes.
class OffersScreen extends StatefulWidget {
  const OffersScreen({super.key});
  @override
  State<OffersScreen> createState() => _OffersScreenState();
}

class _OffersScreenState extends State<OffersScreen> {
  final _api = ApiService();
  List<Map<String, dynamic>> _offers = [];
  bool _loading = true;
  int? _actingId; // offer id with an accept/decline in flight
  Timer? _pollTimer, _tickTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _load();
    // The server expires offers on its own clock — refresh regularly so a
    // revoked/expired offer never lingers more than 30s.
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) => _load(quiet: true));
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _now = DateTime.now();
        // Auto-remove offers whose countdown hit zero.
        _offers.removeWhere((o) => _remaining(o) <= Duration.zero);
      });
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _tickTimer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet && mounted) setState(() => _loading = true);
    try {
      final offers = await _api.getOffers();
      if (mounted) setState(() { _offers = offers; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Duration _remaining(Map<String, dynamic> o) {
    final exp = DateTime.tryParse(o['expires_at']?.toString() ?? '')?.toLocal();
    if (exp == null) return const Duration(minutes: 1); // unknown — keep visible, server decides
    return exp.difference(_now);
  }

  void _removeOffer(int id) {
    if (mounted) setState(() => _offers.removeWhere((o) => o['id'] == id));
  }

  Future<void> _accept(Map<String, dynamic> offer) async {
    final id = int.tryParse(offer['id'].toString()) ?? 0;
    setState(() => _actingId = id);
    HapticFeedback.mediumImpact();
    try {
      final res = await _api.acceptOffer(id);
      if (!mounted) return;
      showAppToast(context, 'Job is yours! Opening the full details…', isSuccess: true);
      final bookingId = int.tryParse(res['booking_id']?.toString() ?? '');
      _removeOffer(id);
      if (bookingId != null && bookingId > 0) {
        Navigator.of(context).pushNamed('/job/$bookingId');
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      // 410 = taken by another gardener or expired; 409 = this gardener
      // can't take it right now (overlap, leave, paused…) — the server's
      // message says why.
      showAppToast(context, e.statusCode == 410 && e.message.startsWith('Error')
          ? 'This job was taken or the offer expired.' : e.message, isError: true);
      if (e.statusCode == 410) _removeOffer(id);
      _load(quiet: true);
    } catch (_) {
      if (mounted) showAppToast(context, 'Could not accept. Please try again.', isError: true);
    } finally {
      if (mounted) setState(() => _actingId = null);
    }
  }

  Future<void> _decline(Map<String, dynamic> offer) async {
    final id = int.tryParse(offer['id'].toString()) ?? 0;
    final reason = await _askDeclineReason();
    if (reason == null) return; // sheet dismissed = keep the offer
    setState(() => _actingId = id);
    try {
      await _api.declineOffer(id, reason: reason.isEmpty ? null : reason);
      if (!mounted) return;
      _removeOffer(id);
      showAppToast(context, 'Offer declined');
    } on ApiException catch (e) {
      if (!mounted) return;
      showAppToast(context, e.message, isError: true);
      if (e.statusCode == 410) _removeOffer(id);
    } catch (_) {
      if (mounted) showAppToast(context, 'Could not decline. Please try again.', isError: true);
    } finally {
      if (mounted) setState(() => _actingId = null);
    }
  }

  /// Returns null when dismissed, '' for "no reason", or the chosen reason.
  Future<String?> _askDeclineReason() {
    const reasons = ['Too far', 'Not available at that time', 'Already busy', 'Other'];
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Decline this offer?',
                style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.text)),
            const SizedBox(height: 4),
            Text('The job goes to another gardener. Why are you declining?',
                style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final r in reasons)
                ActionChip(
                  label: Text(r, style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.forest)),
                  backgroundColor: AppColors.bgSubtle,
                  side: const BorderSide(color: AppColors.border),
                  onPressed: () => Navigator.pop(ctx, r),
                ),
            ]),
            const SizedBox(height: 16),
            GkmButton(label: 'Decline without reason', outline: true, danger: true,
                onTap: () => Navigator.pop(ctx, '')),
            const SizedBox(height: 8),
            GkmButton(label: 'Keep the offer', onTap: () => Navigator.pop(ctx)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        GradientHeader(
          bottomPadding: 20,
          child: Row(children: [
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
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Job Offers',
                  style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.3)),
              Text('First to accept gets the job',
                  style: GoogleFonts.poppins(fontSize: 12, color: Colors.white60)),
            ])),
            if (_offers.isNotEmpty) const LiveIndicator(),
          ]),
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.forest,
            onRefresh: _load,
            child: _loading
                ? ListView(padding: const EdgeInsets.all(16), children: const [SkeletonCard(), SkeletonCard()])
                : _offers.isEmpty
                    ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: const [
                        SizedBox(height: 80),
                        EmptyState(
                          icon: Icons.notifications_paused_outlined,
                          title: 'No job offers right now',
                          subtitle: 'New offers appear here the moment a job near you needs a gardener. Stay online!',
                        ),
                      ])
                    : ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        itemCount: _offers.length,
                        itemBuilder: (_, i) => _offerCard(_offers[i], i),
                      ),
          ),
        ),
      ]),
    );
  }

  Widget _offerCard(Map<String, dynamic> o, int index) {
    final id = int.tryParse(o['id'].toString()) ?? 0;
    final remaining = _remaining(o);
    final urgent = remaining < const Duration(minutes: 2);
    final mm = remaining.inMinutes.clamp(0, 999);
    final ss = (remaining.inSeconds % 60).clamp(0, 59);
    final countdown = '${mm.toString().padLeft(2, '0')}:${ss.toString().padLeft(2, '0')}';
    final acting = _actingId == id;

    final date = o['scheduled_date']?.toString().split('T').first ?? '';
    final d = DateTime.tryParse(date);
    final dateLabel = d != null ? '${_weekday(d.weekday)}, ${d.day} ${_month(d.month)}' : date;
    final time = o['scheduled_time']?.toString();
    final timeLabel = (time != null && time.length >= 5) ? time.substring(0, 5) : null;
    final distance = o['distance_km'];
    final earning = o['earning_estimate'];
    final serviceLabel = o['service_label']?.toString();
    final duration = o['duration_minutes'];
    final addons = (o['addons'] as List? ?? const []).whereType<Map>().toList();
    final vermi = o['vermicompost_kg'];
    final notes = (o['customer_notes'] ?? '').toString();
    final wave = o['wave'];

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: PremiumCard(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [AppColors.forest, AppColors.forestMid]),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.bolt_rounded, color: AppColors.gold, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o['booking_number']?.toString() ?? 'New Job',
                  style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
              const SizedBox(height: 2),
              Text('$dateLabel${timeLabel != null ? ' · $timeLabel' : ''}${duration != null ? ' · ${duration} min' : ''}',
                  style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
              if (serviceLabel != null)
                Text(serviceLabel + (wave != null ? ' · wave $wave' : ''),
                    style: GoogleFonts.poppins(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.forest)),
            ])),
            // Countdown pill — red when under 2 minutes.
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: (urgent ? AppColors.error : AppColors.forest).withOpacity(0.08),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: (urgent ? AppColors.error : AppColors.forest).withOpacity(0.25)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.timer_outlined, size: 13, color: urgent ? AppColors.error : AppColors.forest),
                const SizedBox(width: 4),
                Text(countdown,
                    style: GoogleFonts.poppins(
                        fontSize: 13, fontWeight: FontWeight.w800,
                        color: urgent ? AppColors.error : AppColors.forest,
                        fontFeatures: const [FontFeature.tabularFigures()])),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.location_on_rounded, size: 14, color: AppColors.textFaint),
            const SizedBox(width: 5),
            Expanded(child: Text(o['area']?.toString() ?? 'Your area',
                style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted),
                maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (distance != null) ...[
              const Icon(Icons.near_me_rounded, size: 14, color: AppColors.textFaint),
              const SizedBox(width: 4),
              Text('${_fmtNum(distance)} km', style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted)),
            ],
          ]),
          const SizedBox(height: 6),
          Row(children: [
            const Icon(Icons.local_florist_rounded, size: 14, color: AppColors.textFaint),
            const SizedBox(width: 5),
            Text('${o['plant_count'] ?? '?'} plants', style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
            if (earning != null) ...[
              const SizedBox(width: 14),
              const Icon(Icons.currency_rupee_rounded, size: 14, color: AppColors.goldDark),
              Text('₹${_fmtNum(earning)} est.',
                  style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.goldDark)),
            ],
          ]),
          if (addons.isNotEmpty || vermi != null) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final a in addons)
                _chip('${a['name'] ?? 'Add-on'}${toNumber(a['quantity']) > 1 ? ' × ${a['quantity']}' : ''}'),
              if (vermi != null) _chip('Vermicompost $vermi kg'),
            ]),
          ],
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('“$notes”', maxLines: 3, overflow: TextOverflow.ellipsis,
                style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.text2, fontStyle: FontStyle.italic)),
          ],
          const SizedBox(height: 16),
          Row(children: [
            Expanded(flex: 2, child: GkmButton(
              label: 'Accept', icon: Icons.check_rounded, height: 44,
              loading: acting, onTap: acting ? null : () => _accept(o),
            )),
            const SizedBox(width: 10),
            Expanded(child: GkmButton(
              label: 'Decline', outline: true, danger: true, height: 44,
              onTap: acting ? null : () => _decline(o),
            )),
          ]),
        ]),
      ).animate().fadeIn(delay: Duration(milliseconds: index * 70), duration: 350.ms)
          .slideY(begin: 0.12, end: 0, delay: Duration(milliseconds: index * 70), duration: 350.ms, curve: Curves.easeOut),
    );
  }

  Widget _chip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: AppColors.bgSubtle, borderRadius: BorderRadius.circular(99), border: Border.all(color: AppColors.border)),
        child: Text(label, style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.text2)),
      );

  String _fmtNum(dynamic v) {
    final n = num.tryParse(v.toString()) ?? 0;
    return n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(1);
  }

  String _weekday(int d) => ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d];
  String _month(int m) => ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][m];
}
