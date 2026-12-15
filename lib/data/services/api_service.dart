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

  Future<dynamic> _req(
    String method, String path, {
    bool auth = true,
    Map<String, dynamic>? body,
    Map<String, String>? query,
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

  Future<Map<String,dynamic>> registerGardener({
    required String name, required String phone,
    String? email, String? bio, int? experienceYears,
    List<int>? serviceZoneIds, XFile? profileImage, XFile? idProof,
  }) async {
    final fields = <String, String>{'name': name, 'phone': phone};
    if (email != null) fields['email'] = email;
    if (bio != null) fields['bio'] = bio;
    if (experienceYears != null) fields['experience_years'] = '$experienceYears';
    if (serviceZoneIds != null && serviceZoneIds.isNotEmpty)
      fields['service_zone_ids'] = jsonEncode(serviceZoneIds);
    final files = <String, XFile>{};
    if (profileImage != null) files['profile_image'] = profileImage;
    if (idProof != null) files['id_proof'] = idProof;
    return await _multipart('POST', '/auth/gardener-register', fields: fields, files: files.isEmpty ? null : files);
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

  Future<Map<String,dynamic>> verifyVisitOtp(int bookingId, String otp) async =>
      await _req('POST', '/bookings/verify-otp', body: {'booking_id': bookingId, 'otp': otp});

  Future<Map<String,dynamic>> updateBookingStatus({
    required int bookingId, required String status,
    String? notes, int? extraPlants,
    XFile? beforeImage, XFile? afterImage,
    List<String>? checklistDone,
    double? latitude, double? longitude,
  }) async {
    final fields = <String,String>{'booking_id': '$bookingId', 'status': status};
    if (notes != null && notes.isNotEmpty) fields['gardener_notes'] = notes;
    if (extraPlants != null && extraPlants > 0) fields['extra_plants'] = '$extraPlants';
    if (checklistDone != null && checklistDone.isNotEmpty) fields['checklist_done'] = jsonEncode(checklistDone);
    if (latitude != null) fields['latitude'] = '$latitude';
    if (longitude != null) fields['longitude'] = '$longitude';
    final files = <String,XFile>{};
    if (beforeImage != null) files['before_image'] = beforeImage;
    if (afterImage != null) files['after_image'] = afterImage;
    return await _multipart('PUT', '/bookings/status', fields: fields, files: files.isEmpty ? null : files);
  }

  Future<void> updateLocation(double lat, double lng, {int? bookingId}) async =>
      await _req('POST', '/bookings/location', body: {
        'latitude': lat, 'longitude': lng,
        if (bookingId != null) 'booking_id': bookingId,
      });

  // ── DISPATCH OFFERS (wave dispatch: accept within the window or it moves on) ─
  /// Open job offers for this gardener. Each item:
  /// { id, booking_number, scheduled_date, scheduled_time, plant_count, area,
  ///   distance_km?, wave, offered_at, expires_at, earning_estimate? }
  Future<List<Map<String, dynamic>>> getOffers() async {
    final res = await _req('GET', '/gardener/offers');
    final list = res is List ? res : (res is Map ? (res['items'] ?? []) : []);
    return list is List
        ? list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
  }

  /// First accept wins. Throws ApiException(410, 'Job no longer available' /
  /// 'This offer has expired') when someone else got there first.
  Future<Map<String, dynamic>> acceptOffer(int offerId) async {
    final res = await _req('POST', '/gardener/offers/$offerId/accept');
    return res is Map<String, dynamic> ? res : {};
  }

  Future<void> declineOffer(int offerId, {String? reason}) async =>
      await _req('POST', '/gardener/offers/$offerId/decline', body: {
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      });

  /// Cancels an ACCEPTED job (before starting it). Reason is mandatory.
  /// No fee is deducted, but the backend counts monthly warnings.
  Future<Map<String, dynamic>> cancelJob(int bookingId, String reason) async {
    final res = await _req('POST', '/gardener/jobs/$bookingId/cancel', body: {'reason': reason});
    return res is Map<String, dynamic> ? res : {};
  }

  // ── POLICY EARNINGS & MONTHLY STATEMENTS (policy v1.1 pay models) ──────────
  /// Earnings ledger for one month. Amounts are SIGNED PAISE (negative =
  /// deduction). Returns { period, total_paise, entries: [...] }.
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

  /// One statement with its line entries.
  Future<Map<String, dynamic>> getStatementDetail(int id) async {
    final res = await _req('GET', '/gardener/statements/$id');
    return res is Map<String, dynamic> ? res : {};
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

  /// Only valid after a model is selected.
  Future<Map<String,dynamic>> acceptEngagementTnc({
    required String language,
    required String device,
    required List<String> scopes,
  }) async {
    final res = await _req('POST', '/gardener/engagement/accept-tnc', body: {
      'language': language,
      'device': device,
      'scopes': scopes,
    });
    return res is Map<String,dynamic> ? res : {};
  }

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

  // ── EARNINGS ──────────────────────────────────────────────────────────────
  Future<Map<String,dynamic>> getEarnings(String period) async =>
      await _req('GET', '/bookings/gardener/earnings', query: {'period': period});

  Future<dynamic> getRewards({int limit = 20}) async =>
      await _req('GET', '/gardener/rewards', query: {'limit': '$limit'});

  // ── VISIT REPORT (checklist / photos / health / materials) ────────────────
  /// Zone-agnostic task checklist. [serviceType] is 'ondemand' or 'subscription'.
  /// Handles both { items: [...] } and a bare array response defensively.
  Future<List<Map<String,dynamic>>> getChecklist(String serviceType) async {
    final res = await _req('GET', '/gardener/checklist', query: {'service_type': serviceType});
    final list = res is List ? res : (res is Map ? (res['items'] ?? []) : []);
    return list is List
        ? list.whereType<Map>().map((e) => Map<String,dynamic>.from(e)).toList()
        : <Map<String,dynamic>>[];
  }

  /// Uploads one visit photo. [type] is 'before' | 'after' | 'problem' | 'health'.
  Future<Map<String,dynamic>> uploadVisitPhoto({
    required int bookingId, required XFile photo, required String type,
    double? latitude, double? longitude,
  }) async {
    final fields = <String,String>{'type': type};
    if (latitude != null) fields['latitude'] = '$latitude';
    if (longitude != null) fields['longitude'] = '$longitude';
    final res = await _multipart('POST', '/gardener/visits/$bookingId/photos',
        fields: fields, files: {'photo': photo});
    return res is Map<String,dynamic> ? res : {};
  }

  Future<Map<String,dynamic>> getVisitReport(int bookingId) async {
    final res = await _req('GET', '/gardener/visits/$bookingId/report');
    return res is Map<String,dynamic> ? res : {};
  }

  Future<dynamic> submitHealthReport(int bookingId, {
    required List<String> conditions, String? remarks, String? photoUrl,
  }) async =>
      await _req('POST', '/gardener/visits/$bookingId/health', body: {
        'conditions': conditions,
        if (remarks != null && remarks.isNotEmpty) 'remarks': remarks,
        if (photoUrl != null && photoUrl.isNotEmpty) 'photo_url': photoUrl,
      });

  /// Each item: { item, quantity?, unit?, material_type?, next_due_date? }.
  /// material_type is a backend enum (compost, vermicompost, manure,
  /// fertilizer, pest_control, other); next_due_date is YYYY-MM-DD.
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
  /// Each item: { key, label?, status: 'done'|'not_required'|'no', note? }.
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

  /// Asks the supervisor for a new or replacement tool. Note is mandatory.
  Future<void> requestTool({String? category, required String note}) async =>
      await _req('POST', '/gardener/assets/request', body: {
        if (category != null && category.isNotEmpty) 'category': category,
        'note': note,
      });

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
  Future<dynamic> attendanceCheckIn({double? latitude, double? longitude}) async =>
      await _req('POST', '/gardener/attendance/checkin', body: {
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
      });

  Future<dynamic> attendanceCheckOut() async =>
      await _req('POST', '/gardener/attendance/checkout', body: {});

  Future<dynamic> getAttendanceToday() async =>
      await _req('GET', '/gardener/attendance/today');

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
