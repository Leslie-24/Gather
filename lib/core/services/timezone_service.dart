import 'package:flutter_timezone/flutter_timezone.dart';

abstract final class TimezoneService {
  static String? _cached;

  /// IANA timezone of the device (e.g. "Africa/Kigali"). Falls back to UTC.
  static Future<String> localTimezone() async {
    if (_cached != null) return _cached!;
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      _cached = info.identifier;
    } catch (_) {
      _cached = 'UTC';
    }
    return _cached!;
  }

  static String get cachedOrUtc => _cached ?? 'UTC';
}
