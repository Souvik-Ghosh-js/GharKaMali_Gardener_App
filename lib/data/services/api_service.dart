import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show kIsWeb, kDebugMode;

const String kApiBase = 'https://gkm.gobt.in/api';
const String kTokenKey = 'gkm_gardener_token';
const String kUserKey  = 'gkm_gardener_user';

class ApiException implements Exception {
  final String message;
  final int statusCode;
  final Map<String, dynamic>? data;
  ApiException(this.message, this.statusCode, [this.data]);
  @override String toString() => message;
}

class ApiService {
  static final ApiService _i = ApiService._();
  factory ApiService() => _i;
  ApiService._();

  Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(kTokenKey);
  }

  Future<Map<String, String>> _headers({bool auth = true, bool multipart = false}) async {
    final h = <String, String>{};
    if (!multipart) h['Content-Type'] = 'application/json';
    if (auth) {
      final t = await getToken();
      if (t != null) h['Authorization'] = 'Bearer $t';
    }
    return h;
  }

  /// Like [_req] but returns the whole envelope ({ success, message, data })
  /// so callers can show the server's own wording.
  Future<Map<String, dynamic>> _reqFull(
    String method, String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    final res = await _req(method, path, body: body, query: query, full: true);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  Future<dynamic> _req(
    String method, String path, {
    bool auth = true,
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool full = false,
  }) async {
    var uri = Uri.parse('$kApiBase$path');
    if (query != null && query.isNotEmpty) {
      uri = uri.replace(queryParameters: {...uri.queryParameters, ...query});
    }
    final headers = await _headers(auth: auth);

    if (kDebugMode && path.contains('/gardener/profile')) print('🚀 [API] $method $path | Body: $body | Query: $query');
    http.Response res;
    try {
      switch (method) {
        case 'GET':    res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20)); break;
        case 'POST':   res = await http.post(uri, headers: headers, body: body != null ? jsonEncode(body) : null).timeout(const Duration(seconds: 20)); break;
        case 'PUT':    res = await http.put(uri, headers: headers, body: body != null ? jsonEncode(body) : null).timeout(const Duration(seconds: 20)); break;
        case 'PATCH':  res = await http.patch(uri, headers: headers, body: body != null ? jsonEncode(body) : null).timeout(const Duration(seconds: 20)); break;
        case 'DELETE': res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 20)); break;
        default: throw ApiException('Unknown method', 0);
      }
    } on SocketException {
      throw ApiException('No internet connection. Please check your network.', 0);
    } on HttpException {
      throw ApiException('Connection failed. Please try again.', 0);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('Request timed out. Please try again.', 0);
    }

    if (kDebugMode && path.contains('/gardener/profile')) print('✅ [RES] $path | Status: ${res.statusCode}\n${_prettyJson(res.body)}');

    Map<String, dynamic> json = {};
    try { json = jsonDecode(res.body); } catch (_) {}

    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (full) return json;
      return json['data'] ?? json;
    }
    final msg = json['message'] as String? ?? 'Error ${res.statusCode}';
    throw ApiException(msg, res.statusCode, json);
  }

  Future<dynamic> _multipart(
    String method, String path, {
    required Map<String, String> fields,
    Map<String, XFile>? files,
  }) async {
    final headers = await _headers(auth: true, multipart: true);
    final request = http.MultipartRequest(method, Uri.parse('$kApiBase$path'))
      ..headers.addAll(headers)
      ..fields.addAll(fields);

    if (files != null) {
      for (final e in files.entries) {
        if (kIsWeb) {
          final bytes = await e.value.readAsBytes();
          request.files.add(http.MultipartFile.fromBytes(e.key, bytes, filename: e.value.name));
        } else {
          request.files.add(await http.MultipartFile.fromPath(e.key, e.value.path));
        }
      }
    }
    if (kDebugMode && path.contains('/gardener/profile')) print('🚀 [API MULTIPART] $method $path | Fields: $fields | Files: ${files?.keys}');
    final streamed = await request.send().timeout(const Duration(seconds: 30));
    final res = await http.Response.fromStream(streamed);
    if (kDebugMode && path.contains('/gardener/profile')) print('✅ [RES MULTIPART] $path | Status: ${res.statusCode}\n${_prettyJson(res.body)}');
    Map<String, dynamic> json = {};
    try { json = jsonDecode(res.body); } catch (_) {}
    if (res.statusCode >= 200 && res.statusCode < 300) return json['data'] ?? json;
    throw ApiException(json['message'] as String? ?? 'Error ${res.statusCode}', res.statusCode, json);
  }

  // ── AUTH ──────────────────────────────────────────────────────────────────
  Future<Map<String,dynamic>> sendOtp(String phone) async =>
      await _req('POST', '/auth/send-otp', auth: false, body: {'phone': phone});

  Future<Map<String,dynamic>> gardenerLogin(String phone, String otp, {String? fcmToken}) async =>
      await _req('POST', '/auth/gardener-login', auth: false, body: {
        'phone': phone, 
        'otp': otp,
        if (fcmToken != null) 'fcm_token': fcmToken,
      });

  Future<void> updateFcmToken(String token) async =>
      await _req('POST', '/auth/update-fcm-token', body: {'fcm_token': token});

  /// Registration step 1: OTP to the new gardener's phone. Returns
  /// { otp_reference, expires_at }. 409 when the phone is already registered,
  /// 429 when asked again within 30s (or more than 5 times an hour).
  Future<Map<String,dynamic>> sendRegistrationOtp(String phone) async {
    final res = await _req('POST', '/auth/gardener-register/send-otp', auth: false, body: {'phone': phone});
    return res is Map<String,dynamic> ? res : {};
  }

  /// Registration step 2. Needs the OTP and the home pin (the base location
  /// dispatch measures distance from). Returns { token, user,
  /// onboarding_only: true, identity_review, referral_applied,
  /// referral_message } so the app can sign in straight into onboarding.
  Future<Map<String,dynamic>> registerGardener({
    required String name, required String phone,
    required String otp, String? otpReference,
    required double homeLatitude, required double homeLongitude,
    required String homeAddress, String? homePincode, String? city,
    String? email, String? bio, int? experienceYears,
    String? upiId, String? bankAccount, String? bankIfsc, String? bankName,
    String? preferredLanguage, String? referralCode,
    List<int>? serviceZoneIds, XFile? profileImage, XFile? idProof,
  }) async {
    final fields = <String, String>{
      'name': name, 'phone': phone, 'otp': otp,
      'home_latitude': '$homeLatitude', 'home_longitude': '$homeLongitude',
      'home_address': homeAddress,
    };
    void put(String k, String? v) { if (v != null && v.trim().isNotEmpty) fields[k] = v.trim(); }
    put('otp_reference', otpReference);
    put('home_pincode', homePincode);
    put('city', city);
    put('email', email);
    put('bio', bio);
    put('upi_id', upiId);
    put('bank_account', bankAccount);
    put('bank_ifsc', bankIfsc);
    put('bank_name', bankName);
    put('preferred_language', preferredLanguage);
    put('referral_code', referralCode);
    if (experienceYears != null) fields['experience_years'] = '$experienceYears';
    if (serviceZoneIds != null && serviceZoneIds.isNotEmpty) {
      fields['service_zone_ids'] = jsonEncode(serviceZoneIds);
    }
    final files = <String, XFile>{};
    if (profileImage != null) files['profile_image'] = profileImage;
    if (idProof != null) files['id_proof'] = idProof;
    final res = await _multipart('POST', '/auth/gardener-register', fields: fields, files: files.isEmpty ? null : files);
    return res is Map<String,dynamic> ? res : {};
  }

  // ── PROFILE ───────────────────────────────────────────────────────────────
  Future<Map<String,dynamic>> getGardenerProfile() async =>
      await _req('GET', '/gardener/profile');

  // ── My Tips (read-only; backend ledger is the source of truth) ─────────────
  Future<Map<String,dynamic>> getTipSummary() async =>
      await _req('GET', '/gardeners/me/tips/summary');
  Future<Map<String,dynamic>> getMyTips({int page = 1}) async =>
      await _req('GET', '/gardeners/me/tips', query: {'page': '$page', 'limit': '20'});
  Future<Map<String,dynamic>> getMyTipPayouts() async =>
      await _req('GET', '/gardeners/me/payouts');

  Future<Map<String,dynamic>> updateGardenerProfile(Map<String,dynamic> data) async =>
      await _req('PUT', '/gardener/profile', body: data);

  Future<Map<String,dynamic>> setAvailability(bool isAvailable) async =>
      await _req('PATCH', '/gardener/availability', body: {'is_available': isAvailable});

  // ── ZONES / GEOFENCES ────────────────────────────────────────────────────
  Future<List<dynamic>> getZones() async =>
      await _req('GET', '/geofences', auth: false);

  // ── JOBS ──────────────────────────────────────────────────────────────────
  Future<dynamic> getJobs({String? status, String? date, int page = 1, int limit = 20}) async =>
      await _req('GET', '/bookings/gardener/jobs', query: {
        if (status != null) 'status': status,
        if (date != null) 'date': date,
        'page': '$page', 'limit': '$limit',
      });

  Future<Map<String,dynamic>> getJobDetail(int id) async =>
      await _req('GET', '/bookings/$id');

  Future<Map<String,dynamic>> verifyVisitOtp(int bookingId, String otp, {
    double? latitude, double? longitude, double? accuracyM,
  }) async =>
      await _req('POST', '/bookings/verify-otp', body: {
        'booking_id': bookingId, 'otp': otp,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (accuracyM != null) 'accuracy_m': accuracyM,
      });

  Future<Map<String,dynamic>> updateBookingStatus({
    required int bookingId, required String status,
    String? notes,
    XFile? beforeImage, XFile? afterImage,
    List<String>? checklistDone,
    double? latitude, double? longitude, double? accuracyM,
    String? plantHealthCategory,
  }) async {
    final fields = <String,String>{'booking_id': '$bookingId', 'status': status};
    if (notes != null && notes.isNotEmpty) fields['gardener_notes'] = notes;
    if (checklistDone != null && checklistDone.isNotEmpty) fields['checklist_done'] = jsonEncode(checklistDone);
    if (latitude != null) fields['latitude'] = '$latitude';
    if (longitude != null) fields['longitude'] = '$longitude';
    if (accuracyM != null) fields['accuracy_m'] = '$accuracyM';
    if (plantHealthCategory != null) fields['plant_health_category'] = plantHealthCategory;
    final files = <String,XFile>{};
    if (beforeImage != null) files['before_image'] = beforeImage;
    if (afterImage != null) files['after_image'] = afterImage;
    final res = await _multipart('PUT', '/bookings/status', fields: fields, files: files.isEmpty ? null : files);
    return res is Map<String,dynamic> ? res : {};
  }

  /// Live location during an active job (en_route / arrived / in_progress);
  /// the server drops pings for any other status.
  Future<void> updateLocation(double lat, double lng, {
    int? bookingId, double? accuracyM, double? speedMps, bool? isMocked, DateTime? recordedAt,
  }) async =>
      await _req('POST', '/bookings/location', body: {
        'latitude': lat, 'longitude': lng,
        if (bookingId != null) 'booking_id': bookingId,
        if (accuracyM != null) 'accuracy_m': accuracyM,
        if (speedMps != null) 'speed_mps': speedMps,
        if (isMocked != null) 'is_mocked': isMocked,
        if (recordedAt != null) 'recorded_at': recordedAt.toUtc().toIso8601String(),
      });

  // ── VISIT EXTRAS (paid extra plants / time on ONE-TIME visits only) ───────
  /// Live options for the booking (gardener may read them): { allowed, reason,
  /// plant_count_booked, plants_paid_extra, time_block_minutes,
  /// time_block_price, max_time_blocks, time_reason, gst_rate, slabs,
  /// visit_minutes_total, planned_end_at }.
  Future<Map<String, dynamic>> getVisitExtraOptions(int bookingId) async {
    final res = await _req('GET', '/bookings/$bookingId/extras/options');
    return res is Map<String, dynamic> ? res : {};
  }

  /// Server price for a selection: { lines, plants_amount, time_amount,
  /// gst_amount, total_amount, minutes, new_planned_end_at, beyond_max }.
  Future<Map<String, dynamic>> quoteVisitExtra(int bookingId, {int extraPlants = 0, int timeBlocks = 0}) async {
    final res = await _req('POST', '/bookings/$bookingId/extras/quote',
        body: {'extra_plants': extraPlants, 'time_blocks': timeBlocks});
    return res is Map<String, dynamic> ? res : {};
  }

  /// Gardener asks the customer to add plants and/or time. Nothing changes
  /// on the booking until the customer pays. Returns the full envelope:
  /// { message, data: { extra: {...status 'requested', total_amount}, amount } }.
  Future<Map<String, dynamic>> requestVisitExtra(int bookingId, {int extraPlants = 0, int timeBlocks = 0, String? note}) async =>
      await _reqFull('POST', '/gardener/jobs/$bookingId/extras/request', body: {
        if (extraPlants > 0) 'extra_plants': extraPlants,
        if (timeBlocks > 0) 'time_blocks': timeBlocks,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      });

  /// All extras on the booking with status (requested | pending_payment |
  /// paid | declined | expired | cancelled), oldest first.
  Future<List<Map<String, dynamic>>> getVisitExtras(int bookingId) async =>
      _list(await _req('GET', '/gardener/jobs/$bookingId/extras'));

  // ── DISPATCH OFFERS (wave dispatch: accept within the window or it moves on) ─
  /// Open job offers for this gardener. Each item:
  /// { id, booking_id, booking_number, service_type (ondemand|subscription),
  ///   service_label, addons: [{name, quantity}], vermicompost_kg,
  ///   customer_notes, scheduled_date, scheduled_time, duration_minutes,
  ///   plant_count, area, distance_km?, wave, offered_at, expires_at,
  ///   earning_estimate? }. Offers never carry the customer's phone.
  Future<List<Map<String, dynamic>>> getOffers() async {
    final res = await _req('GET', '/gardener/offers');
    final list = res is List ? res : (res is Map ? (res['items'] ?? []) : []);
    return list is List
        ? list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
  }

  /// First accept wins. Throws ApiException(410) when the job was taken or
  /// the offer expired, and ApiException(409) with the reason when this
  /// gardener can't take it (overlapping job, on leave, offers paused,
  /// suspended…). Show the message as-is.
  Future<Map<String, dynamic>> acceptOffer(int offerId) async {
    final res = await _req('POST', '/gardener/offers/$offerId/accept');
    return res is Map<String, dynamic> ? res : {};
  }

  Future<void> declineOffer(int offerId, {String? reason}) async =>
      await _req('POST', '/gardener/offers/$offerId/decline', body: {
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      });

  /// Cancels an ACCEPTED job (before starting it). Reason is mandatory.
  /// [emergency] asks ops to verify an emergency (a verified one doesn't
  /// count). No fee is ever deducted. Returns the full envelope:
  /// { message, data: { cancellations_this_month, counted, offers_paused,
  ///   emergency_claimed } }.
  Future<Map<String, dynamic>> cancelJob(int bookingId, String reason, {bool emergency = false}) async =>
      await _reqFull('POST', '/gardener/jobs/$bookingId/cancel', body: {
        'reason': reason,
        if (emergency) 'emergency': true,
      });

  // ── CUSTOMER CONTACT ATTEMPTS + CUSTOMER NO-SHOW (policy 4.4) ─────────────
  /// [channel] is call | whatsapp | sms | doorbell | in_app. Only while the
  /// job is 'arrived' (409 otherwise).
  Future<void> logContactAttempt(int bookingId, {required String channel, String? note}) async =>
      await _req('POST', '/gardener/jobs/$bookingId/contact-attempt', body: {
        'channel': channel,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      });

  /// { attempts: [{id, channel, note, at}], attempts_logged,
  ///   attempts_required, wait_minutes, wait_until, can_mark_no_show }.
  Future<Map<String, dynamic>> getContactAttempts(int bookingId) async {
    final res = await _req('GET', '/gardener/jobs/$bookingId/contact-attempts');
    return res is Map<String, dynamic> ? res : {};
  }

  /// Closes the visit as `customer_no_show`. 409 with a message until the
  /// wait and the contact attempts are met.
  Future<Map<String, dynamic>> markCustomerNoShow(int bookingId, {String? note}) async =>
      await _reqFull('POST', '/gardener/jobs/$bookingId/customer-no-show', body: {
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      });

  // ── POLICY EARNINGS & MONTHLY STATEMENTS (policy v1.1 pay models) ──────────
  /// Earnings ledger for one month. Amounts are SIGNED PAISE (negative =
  /// deduction). Returns { period, total_paise, entries: [...],
  /// groups: [{group, label, total_paise, count}], day_based: {...}|null,
  /// pending_overtime: [...], pending_petrol: [...] }.
  Future<Map<String, dynamic>> getPolicyEarnings({String? period}) async {
    final res = await _req('GET', '/gardener/earnings',
        query: period != null ? {'period': period} : null);
    return res is Map<String, dynamic> ? res : {};
  }

  /// Monthly statements, newest first. net_paise is what gets paid out.
  Future<List<Map<String, dynamic>>> getStatements() async {
    final res = await _req('GET', '/gardener/statements');
    final list = res is List ? res : <dynamic>[];
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// One statement: { lines: [{group, group_label, type, label, count,
  /// amount_paise}], tds_paise, carried_in_paise, carry_forward_paise,
  /// gross_paise, deduction_paise, net_paise, entries: [...] }.
  Future<Map<String, dynamic>> getStatementDetail(int id) async {
    final res = await _req('GET', '/gardener/statements/$id');
    return res is Map<String, dynamic> ? res : {};
  }

  List<Map<String, dynamic>> _list(dynamic res) {
    final list = res is List ? res : (res is Map ? (res['items'] ?? res['rows'] ?? []) : []);
    return list is List
        ? list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
  }

  /// Overtime claims raised from the last job's end time; paid only after
  /// ops approval (30-minute blocks).
  Future<List<Map<String, dynamic>>> getOvertimeClaims() async =>
      _list(await _req('GET', '/gardener/overtime-claims'));

  Future<List<Map<String, dynamic>>> getPetrolClaims() async =>
      _list(await _req('GET', '/gardener/petrol-claims'));

  /// Petrol claim (models A and C; 403 on the commission model). The server
  /// computes the amount from [km] when a per-km rate is set; otherwise send
  /// [amountRupees]. Claims for a month close on the 2nd of the next month.
  Future<Map<String, dynamic>> submitPetrolClaim({
    required String claimDate, num? km, num? amountRupees, String? notes, XFile? receipt,
  }) async {
    final fields = <String, String>{'claim_date': claimDate};
    if (km != null) fields['km'] = '$km';
    if (amountRupees != null) fields['amount_rupees'] = '$amountRupees';
    if (notes != null && notes.trim().isNotEmpty) fields['notes'] = notes.trim();
    final res = await _multipart('POST', '/gardener/petrol-claims',
        fields: fields, files: receipt != null ? {'receipt': receipt} : null);
    return res is Map<String, dynamic> ? res : {};
  }

  /// Gardeners I referred: [{ id, referred: {id, name}, status, joined,
  /// first_job_date, successful_months, m1_paid, m6_paid }].
  Future<List<Map<String, dynamic>>> getReferrals() async =>
      _list(await _req('GET', '/gardener/referrals'));

  /// Same list plus the live bonus amounts: { program: { month1_paise,
  /// month6_paise, total_paise, m1_days, m6_months, window_months }, rows }.
  Future<Map<String, dynamic>> getReferralProgram() async {
    final res = await _reqFull('GET', '/gardener/referrals');
    final rows = res['data'] is List
        ? (res['data'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    final program = res['program'] is Map ? Map<String, dynamic>.from(res['program'] as Map) : <String, dynamic>{};
    return {'program': program, 'rows': rows};
  }

  // ── RATINGS, WARNINGS & APPEALS (policy v1.1 §8) ──────────────────────────
  /// 90-day average, active warning, recent ratings, rating deductions and
  /// appeals: { average, count, window_days, min_ratings, warn_threshold,
  /// low_threshold, appeal_days, warning, categories, ratings, deductions,
  /// appeals }.
  Future<Map<String, dynamic>> getMyRatings() async {
    final res = await _req('GET', '/gardener/ratings');
    return res is Map<String, dynamic> ? res : {};
  }

  /// Appeals one customer rating within appeal_days of it. [category] is
  /// 'abusive' | 'unrelated' | 'incorrect' | 'other'; [reason] >= 10 chars.
  /// 400 (window passed / validation), 404, 409 (already appealed).
  Future<Map<String, dynamic>> appealRating({
    required int bookingId, required String category, required String reason,
  }) async {
    final res = await _req('POST', '/gardener/rating-appeals', body: {
      'kind': 'rating', 'booking_id': bookingId, 'category': category, 'reason': reason,
    });
    return res is Map<String, dynamic> ? res : {};
  }

  /// Appeals a month's rating deduction within appeal_days of the statement.
  /// The amount is held while it's reviewed and refunded if upheld.
  Future<Map<String, dynamic>> appealDeduction({
    required int statementId, required String reason,
  }) async {
    final res = await _req('POST', '/gardener/rating-appeals', body: {
      'kind': 'deduction', 'statement_id': statementId, 'reason': reason,
    });
    return res is Map<String, dynamic> ? res : {};
  }

  // ── ENGAGEMENT MODEL / ONBOARDING ─────────────────────────────────────────
  /// Current engagement state. engagement_model == null means not onboarded.
  Future<Map<String,dynamic>> getEngagement() async {
    final res = await _req('GET', '/gardener/engagement');
    return res is Map<String,dynamic> ? res : {};
  }

  /// Model cards (SALARIED / COMMISSION / DAY_BASED) with EN + HI copy,
  /// plus policy_version, tnc_version and registration_fee_paise.
  Future<Map<String,dynamic>> getEngagementModels() async {
    final res = await _req('GET', '/gardener/engagement/models');
    return res is Map<String,dynamic> ? res : {};
  }

  /// [availableDays] required (>=1, lowercase 'mon'..'sun') for DAY_BASED.
  Future<Map<String,dynamic>> selectEngagementModel({
    required String model,
    List<String>? availableDays,
    required String language,
    required String device,
  }) async {
    final res = await _req('POST', '/gardener/engagement/select', body: {
      'model': model,
      if (availableDays != null && availableDays.isNotEmpty) 'available_days': availableDays,
      'language': language,
      'device': device,
    });
    return res is Map<String,dynamic> ? res : {};
  }

  /// Only valid after a model is selected. With e-signature on
  /// (terms.esign_required) the server also needs [scrolledToEnd], the OTP
  /// from [sendTermsOtp] and its reference; with it off the ticks alone are
  /// enough. [tncVersion] makes the server 409 if the terms changed while the
  /// gardener was reading. Returns { tnc_version, consent_id, otp_reference,
  /// copy_channel, copy_url }.
  Future<Map<String,dynamic>> acceptEngagementTnc({
    required String language,
    required String device,
    required List<String> scopes,
    bool scrolledToEnd = false,
    String? otp,
    String? otpReference,
    String? tncVersion,
  }) async {
    final res = await _req('POST', '/gardener/engagement/accept-tnc', body: {
      'language': language,
      'device': device,
      'scopes': scopes,
      'scrolled_to_end': scrolledToEnd,
      if (otp != null && otp.isNotEmpty) 'otp': otp,
      if (otpReference != null && otpReference.isNotEmpty) 'otp_reference': otpReference,
      if (tncVersion != null && tncVersion.isNotEmpty) 'tnc_version': tncVersion,
    });
    return res is Map<String,dynamic> ? res : {};
  }

  // ── ONBOARDING CHECKLIST / TERMS / KIT (policy 12a.1, Onboarding Pack) ────
  /// { engagement_status, engagement_model, preferred_language, tnc_current,
  ///   tnc_version_required, tnc_grace_until, can_activate, dispatch_eligible,
  ///   missing: [keys], items: [{key, label_en, label_hi, required, done, data}],
  ///   exit, fee: {registration_fee_paise, kit_items, kit_issue_days},
  ///   kit: {issued_at, items, acknowledged_at}|null, fee_refunds: [...] }.
  Future<Map<String,dynamic>> getOnboarding() async {
    final res = await _req('GET', '/gardener/onboarding');
    return res is Map<String,dynamic> ? res : {};
  }

  Future<Map<String,dynamic>> setHomeLocation({
    required double latitude, required double longitude,
    required String address, String? city, String? pincode,
  }) async {
    final res = await _req('PUT', '/gardener/onboarding/home', body: {
      'latitude': latitude, 'longitude': longitude, 'address': address,
      if (city != null && city.isNotEmpty) 'city': city,
      if (pincode != null && pincode.isNotEmpty) 'pincode': pincode,
    });
    return res is Map<String,dynamic> ? res : {};
  }

  Future<void> setLanguage(String language) async =>
      await _req('PUT', '/gardener/onboarding/language', body: {'language': language});

  /// Current terms in [lang]: { version, language, is_current, title,
  /// sections: [{heading, body}], scopes: [{key, label_en, label_hi}],
  /// esign_required, accepted_version, accepted_at, tnc_current }.
  Future<Map<String,dynamic>> getTerms({String? lang}) async {
    final res = await _req('GET', '/gardener/onboarding/terms',
        query: lang != null ? {'lang': lang} : null);
    return res is Map<String,dynamic> ? res : {};
  }

  /// OTP e-signature for the terms. Returns { otp_reference, expires_at }.
  Future<Map<String,dynamic>> sendTermsOtp() async {
    final res = await _req('POST', '/gardener/onboarding/terms/otp');
    return res is Map<String,dynamic> ? res : {};
  }

  /// Public read-only page of the terms (the copy the gardener keeps).
  String publicTermsUrl({String? version, String? lang}) {
    final q = <String, String>{
      if (version != null && version.isNotEmpty) 'version': version,
      if (lang != null && lang.isNotEmpty) 'lang': lang,
    };
    return Uri.parse('$kApiBase/public/gardener-terms/view').replace(queryParameters: q.isEmpty ? null : q).toString();
  }

  Future<void> acknowledgeKit({required String device}) async =>
      await _req('POST', '/gardener/onboarding/kit/acknowledge', body: {'device': device});

  /// [reasonCode] is withdrew_before_kit | kit_not_issued_in_time.
  Future<Map<String,dynamic>> requestFeeRefund({required String reasonCode, String? note}) async =>
      await _reqFull('POST', '/gardener/onboarding/fee-refund', body: {
        'reason_code': reasonCode,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      });

  // ── EXIT / RESIGNATION (policy §3, 6.4) ───────────────────────────────────
  /// { notice_days, earliest_exit_date, notice_by_model, outstanding_tools,
  ///   exits: [{id, exit_type, status, reason, exit_date, notice_days,
  ///   requested_at, exited_at, settlement_status, settlement_total_paise,
  ///   settlement}] }.
  Future<Map<String,dynamic>> getExit() async {
    final res = await _req('GET', '/gardener/exit');
    return res is Map<String,dynamic> ? res : {};
  }

  /// Resignation. The server moves an [exitDate] earlier than the notice
  /// allows to the earliest valid date. Returns the full envelope.
  Future<Map<String,dynamic>> resign({required String reason, String? exitDate}) async =>
      await _reqFull('POST', '/gardener/exit', body: {
        'reason': reason,
        if (exitDate != null && exitDate.isNotEmpty) 'exit_date': exitDate,
      });

  Future<void> withdrawResignation(int exitId, {String? note}) async =>
      await _req('POST', '/gardener/exit/$exitId/cancel', body: {
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      });

  // ── SOS / SUPPORT / GRIEVANCES (Terms §14, §19) ───────────────────────────
  /// One-tap SOS. Returns the full envelope; data: { sos_id, status,
  /// duplicate, ops_phone }.
  Future<Map<String,dynamic>> raiseSos({
    double? latitude, double? longitude, double? accuracyM, String? note, int? bookingId,
  }) async =>
      await _reqFull('POST', '/gardener/sos', body: {
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (accuracyM != null) 'accuracy_m': accuracyM,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        if (bookingId != null) 'booking_id': bookingId,
      });

  /// { grievance_officer: {name, email, phone}, ops_phone,
  ///   grievance_ack_hours, grievance_resolve_days, escalation_path,
  ///   grievance_categories, sos_enabled }.
  Future<Map<String,dynamic>> getSupport() async {
    final res = await _req('GET', '/gardener/support');
    return res is Map<String,dynamic> ? res : {};
  }

  Future<List<Map<String,dynamic>>> getGrievances() async =>
      _list(await _req('GET', '/gardener/grievances'));

  Future<Map<String,dynamic>> getGrievance(int id) async {
    final res = await _req('GET', '/gardener/grievances/$id');
    return res is Map<String,dynamic> ? res : {};
  }

  Future<Map<String,dynamic>> createGrievance({
    required String category, required String subject, required String description, int? bookingId,
  }) async {
    final res = await _req('POST', '/gardener/grievances', body: {
      'category': category, 'subject': subject, 'description': description,
      if (bookingId != null) 'booking_id': bookingId,
    });
    return res is Map<String,dynamic> ? res : {};
  }

  Future<void> replyGrievance(int id, String message) async =>
      await _req('POST', '/gardener/grievances/$id/reply', body: {'message': message});

  Future<void> escalateGrievance(int id, {String? message}) async =>
      await _req('POST', '/gardener/grievances/$id/escalate', body: {
        if (message != null && message.trim().isNotEmpty) 'message': message.trim(),
      });

  // ── PAY MODEL SWITCH (policy v1.1 §10) ────────────────────────────────────
  /// Switching rules + this gardener's requests: { current_model,
  /// last_change_date, gap_months, notice_days, next_eligible_date,
  /// earliest_effective_date, earliest_mid_month_date, can_request,
  /// blocked_reason, salary_band_paise: {min, max}, requests: [...] }.
  Future<Map<String,dynamic>> getModelSwitch() async {
    final res = await _req('GET', '/gardener/engagement/switch');
    return res is Map<String,dynamic> ? res : {};
  }

  /// Asks ops to move to [toModel]. [availableDays] is required for
  /// DAY_BASED; [effectiveDate] (YYYY-MM-DD) must be a 1st unless
  /// [midMonth], which also needs a [reason] of at least 10 characters.
  /// 400 / 409 carry a { message } to show as-is.
  Future<Map<String,dynamic>> requestModelSwitch({
    required String toModel,
    List<String>? availableDays,
    String? effectiveDate,
    bool midMonth = false,
    String? reason,
  }) async {
    final res = await _req('POST', '/gardener/engagement/switch', body: {
      'to_model': toModel,
      if (availableDays != null && availableDays.isNotEmpty) 'available_days': availableDays,
      if (effectiveDate != null) 'effective_date': effectiveDate,
      if (midMonth) 'mid_month': true,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
    return res is Map<String,dynamic> ? res : {};
  }

  /// Withdraws a pending or approved (not yet applied) switch request.
  Future<void> cancelModelSwitch(int id) async =>
      await _req('POST', '/gardener/engagement/switch/$id/cancel');

  // ── DOCUMENTS ─────────────────────────────────────────────────────────────
  Future<List<dynamic>> getGardenerDocuments() async =>
      await _req('GET', '/gardener/documents');

  Future<dynamic> uploadGardenerDocument(String docType, XFile file) async =>
      await _multipart('POST', '/gardener/documents',
          fields: {'doc_type': docType}, files: {'document': file});

  Future<void> deleteGardenerDocument(int id) async =>
      await _req('DELETE', '/gardener/documents/$id');

  // ── VISIT REPORT (checklist / photos / health / materials) ────────────────
  /// The visit checklist for one booking: { service_type, items: [{key,
  /// label, required, options?, details?, material_type?, paid?, enabled?}],
  /// pest_control: { inspection_required, treatment_paid, treatment_source,
  /// addon, terms } }. Always includes `pest_inspection`; the paid
  /// `pest_control_treatment` item carries paid/enabled.
  Future<Map<String,dynamic>> getChecklist({required int bookingId, required String serviceType}) async {
    final res = await _req('GET', '/gardener/checklist',
        query: {'service_type': serviceType, 'booking_id': '$bookingId'});
    if (res is List) return {'items': res};
    return res is Map<String,dynamic> ? res : {};
  }

  /// Uploads one visit photo. [type] is 'before' | 'after' | 'problem' | 'health'.
  /// [captureSource] is camera | gallery (the app only uses the camera).
  Future<Map<String,dynamic>> uploadVisitPhoto({
    required int bookingId, required XFile photo, required String type,
    double? latitude, double? longitude, double? accuracyM,
    String? caption, String captureSource = 'camera', DateTime? takenAt,
  }) async {
    final fields = <String,String>{'type': type, 'capture_source': captureSource};
    if (latitude != null) fields['latitude'] = '$latitude';
    if (longitude != null) fields['longitude'] = '$longitude';
    if (accuracyM != null) fields['accuracy_m'] = '$accuracyM';
    if (caption != null && caption.trim().isNotEmpty) fields['caption'] = caption.trim();
    fields['taken_at'] = (takenAt ?? DateTime.now()).toUtc().toIso8601String();
    final res = await _multipart('POST', '/gardener/visits/$bookingId/photos',
        fields: fields, files: {'photo': photo});
    return res is Map<String,dynamic> ? res : {};
  }

  /// Caption edit / removal — only before the visit report locks (403 after).
  Future<void> updateVisitPhoto(int bookingId, int photoId, {required String caption}) async =>
      await _req('PATCH', '/gardener/visits/$bookingId/photos/$photoId', body: {'caption': caption});

  Future<void> deleteVisitPhoto(int bookingId, int photoId) async =>
      await _req('DELETE', '/gardener/visits/$bookingId/photos/$photoId');

  Future<void> deleteHealthReport(int bookingId, int id) async =>
      await _req('DELETE', '/gardener/visits/$bookingId/health/$id');

  Future<void> deleteMaterial(int bookingId, int id) async =>
      await _req('DELETE', '/gardener/visits/$bookingId/materials/$id');

  /// Visit-level fields, saved progressively: overall plant health, visit
  /// notes and follow-up.
  Future<Map<String,dynamic>> saveVisitSummary(int bookingId, {
    String? plantHealthCategory, String? plantHealthNote, String? notes,
    bool? followUpRequired, String? followUpReason, String? followUpDate,
  }) async {
    final res = await _req('PUT', '/gardener/visits/$bookingId/summary', body: {
      if (plantHealthCategory != null) 'plant_health_category': plantHealthCategory,
      if (plantHealthNote != null) 'plant_health_note': plantHealthNote,
      if (notes != null) 'notes': notes,
      if (followUpRequired != null) 'follow_up_required': followUpRequired,
      if (followUpReason != null) 'follow_up_reason': followUpReason,
      if (followUpDate != null) 'follow_up_date': followUpDate,
    });
    return res is Map<String,dynamic> ? res : {};
  }

  /// Tells ops GPS is off / denied / weak (the visit goes to manual review)
  /// or back on.
  Future<void> reportGpsStatus(int bookingId, String status, {String? note}) async =>
      await _req('POST', '/gardener/visits/$bookingId/gps-status', body: {
        'status': status,
        if (note != null && note.isNotEmpty) 'note': note,
      });

  Future<Map<String,dynamic>> getVisitReport(int bookingId) async {
    final res = await _req('GET', '/gardener/visits/$bookingId/report');
    return res is Map<String,dynamic> ? res : {};
  }

  /// [overallCategory] is the one visit-level category (excellent | good |
  /// needs_attention | pest_disease_suspected | critical | not_assessable);
  /// [conditions] are optional symptom details. Send at least one of them.
  Future<dynamic> submitHealthReport(int bookingId, {
    String? overallCategory, String? overallNote,
    List<String> conditions = const [], String? remarks, String? photoUrl,
  }) async =>
      await _req('POST', '/gardener/visits/$bookingId/health', body: {
        if (overallCategory != null) 'overall_category': overallCategory,
        if (overallNote != null && overallNote.isNotEmpty) 'overall_note': overallNote,
        if (conditions.isNotEmpty) 'conditions': conditions,
        if (remarks != null && remarks.isNotEmpty) 'remarks': remarks,
        if (photoUrl != null && photoUrl.isNotEmpty) 'photo_url': photoUrl,
      });

  /// Each item: { item, quantity?, unit?, material_type?, next_due_date?,
  /// area_treated?, note? }. material_type is a backend enum (compost,
  /// vermicompost, manure, fertilizer, pest_control, other); next_due_date is
  /// YYYY-MM-DD.
  Future<dynamic> submitMaterials(int bookingId, List<Map<String,dynamic>> items) async =>
      await _req('POST', '/gardener/visits/$bookingId/materials', body: {'items': items});

  /// Full visit report (visit-report module). Unlike [getVisitReport] it also
  /// carries the saved checklist response:
  /// { checklist: { items, next_action, next_action_date, locked, submitted_at },
  ///   plant_health, materials, photos: {before, after, other}, customer_requests }.
  Future<Map<String,dynamic>> getFullVisitReport(int bookingId) async {
    final res = await _req('GET', '/visits/$bookingId/report');
    return res is Map<String,dynamic> ? res : {};
  }

  /// Saves (upserts) the per-visit checklist — safe to call repeatedly.
  /// Each item: { key, label?, status: 'done'|'not_required'|'no'|'recommended',
  /// note?, details?: {material, quantity, unit, material_type, area_treated,
  /// next_due_date} } — details on a 'done' item become a linked material.
  /// [nextActionDate] is YYYY-MM-DD. The server 403s with "This report is
  /// locked…" once the visit report has been locked by an admin.
  Future<Map<String,dynamic>> saveVisitChecklist(int bookingId, {
    required List<Map<String,dynamic>> items,
    String? nextAction, String? nextActionDate,
  }) async {
    final res = await _req('PUT', '/gardener/visits/$bookingId/checklist', body: {
      'items': items,
      if (nextAction != null && nextAction.isNotEmpty) 'next_action': nextAction,
      if (nextActionDate != null && nextActionDate.isNotEmpty) 'next_action_date': nextActionDate,
    });
    return res is Map<String,dynamic> ? res : {};
  }

  /// Records an add-on request on the customer's behalf during a visit.
  /// [category] is a backend enum (flowers, pots_planters, …, other).
  Future<Map<String,dynamic>> createCustomerRequest(int bookingId, {
    required String category, String? details,
  }) async {
    final res = await _req('POST', '/gardener/visits/$bookingId/requests', body: {
      'category': category,
      if (details != null && details.isNotEmpty) 'details': details,
    });
    return res is Map<String,dynamic> ? res : {};
  }

  // ── MY TOOLS (company assets issued to this gardener) ─────────────────────
  /// Open allocations, newest first. Each: { id, quantity, issued_at,
  /// expected_return_date, acknowledged_at, asset: { asset_code, name,
  /// category, condition, photo_url } }.
  Future<List<Map<String,dynamic>>> getMyAssets() async {
    final res = await _req('GET', '/gardener/assets');
    final list = res is List ? res : (res is Map ? (res['items'] ?? []) : []);
    return list is List
        ? list.whereType<Map>().map((e) => Map<String,dynamic>.from(e)).toList()
        : <Map<String,dynamic>>[];
  }

  /// Confirms receipt of an issued tool. 400 "Already acknowledged" on repeat.
  Future<void> acknowledgeAsset(int allocationId) async =>
      await _req('POST', '/gardener/assets/$allocationId/acknowledge');

  /// [type] is 'lost' | 'damaged' | 'malfunction'. A short note is mandatory.
  Future<void> reportAssetIssue(int allocationId, {required String type, required String note}) async =>
      await _req('POST', '/gardener/assets/$allocationId/report', body: {'type': type, 'note': note});

  /// Asks the supervisor for a new tool, or a replacement for the issued
  /// allocation [replacesAllocationId]. Note is mandatory.
  Future<void> requestTool({String? category, required String note, int? replacesAllocationId}) async =>
      await _req('POST', '/gardener/assets/request', body: {
        if (category != null && category.isNotEmpty) 'category': category,
        'note': note,
        if (replacesAllocationId != null) 'replaces_allocation_id': replacesAllocationId,
      });

  /// My tool requests: [{ id, category, note, replaces_allocation_id, status
  /// (pending|approved|rejected|fulfilled), review_note, reviewed_at,
  /// fulfilled_at, created_at }].
  Future<List<Map<String,dynamic>>> getToolRequests() async =>
      _list(await _req('GET', '/gardener/assets/requests'));

  // ── LEADS / ESCALATIONS ───────────────────────────────────────────────────
  Future<dynamic> createLead({int? bookingId, required String type, required String note}) async =>
      await _req('POST', '/gardener/leads', body: {
        if (bookingId != null) 'booking_id': bookingId,
        'type': type, 'note': note,
      });

  Future<List<dynamic>> getLeads() async {
    final res = await _req('GET', '/gardener/leads');
    final list = res is List ? res : (res is Map ? (res['items'] ?? res['leads'] ?? []) : []);
    return list is List ? list : [];
  }

  Future<dynamic> createEscalation({
    int? bookingId, required String type, required String note, XFile? photo,
  }) async {
    final fields = <String,String>{'type': type, 'note': note};
    if (bookingId != null) fields['booking_id'] = '$bookingId';
    return await _multipart('POST', '/gardener/escalations',
        fields: fields, files: photo != null ? {'photo': photo} : null);
  }

  // ── ATTENDANCE / LEAVES ───────────────────────────────────────────────────
  /// 400 GEO_REQUIRED when the server needs a location and none was sent.
  Future<dynamic> attendanceCheckIn({double? latitude, double? longitude, double? accuracyM, bool? isMocked}) async =>
      await _req('POST', '/gardener/attendance/checkin', body: {
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (accuracyM != null) 'accuracy_m': accuracyM,
        if (isMocked != null) 'is_mocked': isMocked,
      });

  Future<dynamic> attendanceCheckOut({double? latitude, double? longitude, double? accuracyM, bool? isMocked}) async =>
      await _req('POST', '/gardener/attendance/checkout', body: {
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (accuracyM != null) 'accuracy_m': accuracyM,
        if (isMocked != null) 'is_mocked': isMocked,
      });

  Future<dynamic> getAttendanceToday() async =>
      await _req('GET', '/gardener/attendance/today');

  /// Model C only: change chosen working days (lowercase 'mon'..'sun').
  /// 400 NOTICE_REQUIRED inside the notice window, 409 JOBS_ON_DAY when a
  /// dropped day already has jobs. Show the message as-is.
  Future<Map<String,dynamic>> changeAvailableDays(List<String> days) async =>
      await _reqFull('PUT', '/gardener/available-days', body: {'available_days': days});

  /// [month] is 'YYYY-MM'. Returns { rows, summary: {days_present, total_hours} }.
  Future<Map<String,dynamic>> getAttendanceMonth(String month) async {
    final res = await _req('GET', '/gardener/attendance', query: {'month': month});
    return res is Map<String,dynamic> ? res : {};
  }

  Future<dynamic> requestLeave({required String fromDate, required String toDate, required String reason}) async =>
      await _req('POST', '/gardener/leaves', body: {
        'from_date': fromDate, 'to_date': toDate, 'reason': reason,
      });

  Future<List<dynamic>> getLeaves() async {
    final res = await _req('GET', '/gardener/leaves');
    final list = res is List ? res : (res is Map ? (res['items'] ?? res['leaves'] ?? []) : []);
    return list is List ? list : [];
  }

  // ── SUPERVISOR / NOTIFICATIONS ────────────────────────────────────────────
  /// Returns { name, phone } or null when no supervisor is assigned.
  Future<Map<String,dynamic>?> getSupervisor() async {
    final res = await _req('GET', '/gardener/supervisor');
    if (res is Map<String,dynamic> && (res['phone'] != null || res['name'] != null)) return res;
    return null;
  }

  Future<List<dynamic>> getNotifications() async {
    final res = await _req('GET', '/notifications');
    final list = res is List ? res : (res is Map ? (res['items'] ?? res['notifications'] ?? []) : []);
    return list is List ? list : [];
  }

  String _prettyJson(String body) {
    try {
      final object = jsonDecode(body);
      return const JsonEncoder.withIndent('  ').convert(object);
    } catch (_) {
      return body;
    }
  }
}
