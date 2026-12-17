import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'location_service.dart';

// --- Posizione letta dal servizio del widget ---
class WidgetFix {
  const WidgetFix._({this.lat, this.lon, this.error});

  static const key = 'widget_fix';
  static const maxAge = Duration(minutes: 10);

  final double? lat;
  final double? lon;
  final String? error;

  static WidgetFix? parse(String? raw, DateTime now) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final at = DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt());
      if (now.difference(at).abs() > maxAge) return const WidgetFix._(error: 'late');
      final (lat, lon) = (j['lat'] as num?, j['lon'] as num?);
      if (lat != null && lon != null) return WidgetFix._(lat: lat.toDouble(), lon: lon.toDouble());
      return WidgetFix._(error: j['error'] as String? ?? 'none');
    } on Object {
      return null;
    }
  }

  static Future<WidgetFix?> take(SharedPreferences prefs, DateTime now) async {
    final raw = prefs.getString(key);
    if (raw != null) await prefs.remove(key);
    return parse(raw, now);
  }

  Future<({double lat, double lon})> locate({bool ask = false}) async {
    if (lat case final la? when lon != null) return (lat: la, lon: lon!);
    throw switch (error) {
      'off' => const LocationException('La localizzazione del telefono è spenta.'),
      'denied' => const LocationException('Permesso negato. Puoi sempre cercare una città.'),
      'late' => const LocationException('Android ha rimandato l’aggiornamento: riprova.'),
      _ => const LocationException('Posizione non disponibile. Cerca una città.'),
    };
  }
}
