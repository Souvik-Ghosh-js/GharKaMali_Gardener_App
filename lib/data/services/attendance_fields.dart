/// Field access for gardener attendance rows (/gardener/attendance*).
///
/// The backend Attendance model names its columns `checkin_at`, `checkout_at`
/// and `hours` (plus `date`, `checkin_lat`/`lng`, `checkout_lat`/`lng`). Older
/// names are kept as fallbacks only.
class AttendanceFields {
  AttendanceFields._();

  static dynamic checkIn(Map? r) => r == null ? null
      : r['checkin_at'] ?? r['check_in_at'] ?? r['check_in_time'] ?? r['check_in'] ?? r['checkin_time'];

  static dynamic checkOut(Map? r) => r == null ? null
      : r['checkout_at'] ?? r['check_out_at'] ?? r['check_out_time'] ?? r['check_out'] ?? r['checkout_time'];

  static dynamic hours(Map? r) => r == null ? null : r['hours'] ?? r['total_hours'];

  /// Today's row from a /gardener/attendance/today (or check-in) response, or
  /// null when the gardener has not checked in. The endpoint returns
  /// `data: null` before check-in, which ApiService hands back as the bare
  /// `{success, data}` envelope.
  static Map<String, dynamic>? rowFrom(dynamic res) {
    if (res is! Map) return null;
    var m = Map<String, dynamic>.from(res);
    if (m['attendance'] is Map) m = Map<String, dynamic>.from(m['attendance'] as Map);
    return checkIn(m) != null ? m : null;
  }

  static final _hasZone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$', caseSensitive: false);
  static final _naiveDateTime = RegExp(r'^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}');

  /// Parses a server timestamp into device-local time.
  ///
  /// Check-in/out POST responses carry ISO UTC ("...Z"). Rows read back from
  /// MySQL arrive as IST wall-clock strings with no offset
  /// ("2026-12-16 09:30:00", the DB uses dateStrings + timezone +05:30), so
  /// offset-less values are read as IST rather than as device time.
  static DateTime? parseTime(dynamic raw) {
    if (raw == null) return null;
    var s = raw.toString().trim();
    if (s.isEmpty) return null;
    if (_naiveDateTime.hasMatch(s) && !_hasZone.hasMatch(s)) {
      s = '${s.replaceFirst(' ', 'T')}+05:30';
    }
    return DateTime.tryParse(s)?.toLocal();
  }

  /// "HH:mm" in local time, or '—' when absent.
  static String fmtTime(dynamic raw) {
    if (raw == null) return '—';
    final d = parseTime(raw);
    if (d != null) return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final s = raw.toString();
    if (s.length >= 5 && s.contains(':')) return s.substring(0, 5); // plain "HH:mm:ss"
    return s.isEmpty ? '—' : s;
  }
}
