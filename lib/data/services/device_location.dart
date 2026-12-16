import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geolocator/geolocator.dart';

/// Short device descriptor sent with consent / kit acknowledgements.
String deviceDescriptor() {
  if (kIsWeb) return 'web';
  final s = '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
  return s.length > 64 ? s.substring(0, 64) : s;
}

/// Why a GPS fix could not be taken — reported to ops for visits.
enum GpsProblem { none, off, denied }

class GpsFix {
  final Position? position;
  final GpsProblem problem;
  const GpsFix(this.position, this.problem);

  double? get latitude => position?.latitude;
  double? get longitude => position?.longitude;
  double? get accuracy => position?.accuracy;
  double? get speed => position == null || position!.speed < 0 ? null : position!.speed;
  bool? get isMocked => position?.isMocked;
}

/// Best-effort current GPS fix. Never throws; tells the caller whether the
/// location service is off or permission was refused.
Future<GpsFix> currentFix({Duration timeout = const Duration(seconds: 8)}) async {
  try {
    if (!kIsWeb && !await Geolocator.isLocationServiceEnabled()) {
      return const GpsFix(null, GpsProblem.off);
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return const GpsFix(null, GpsProblem.denied);
    }
    final pos = await Geolocator
        .getCurrentPosition(desiredAccuracy: LocationAccuracy.high)
        .timeout(timeout);
    return GpsFix(pos, GpsProblem.none);
  } catch (_) {
    return const GpsFix(null, GpsProblem.none);
  }
}
