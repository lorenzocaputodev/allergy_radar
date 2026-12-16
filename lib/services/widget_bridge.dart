import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/allergen.dart';
import '../state/app_state.dart';
import '../utils/format.dart';

class WidgetBridge {
  static const _key = 'widget_data';

  static Future<void> save(SharedPreferences prefs, AppState app) async {
    final data = encode(app);
    if (data != null) await write(prefs, data);
  }

  static Future<void> write(SharedPreferences prefs, String data) => prefs.setString(_key, data);

  static String _source(DataKind? kind) => kind == null || kind == DataKind.forecast ? '' : kind.label.toLowerCase();

  static String problem(AppState app) {
    if (app.error != null) return 'non aggiornato';
    if (app.followLocation && app.followError != null) return 'posizione non letta';
    return '';
  }

  static String? encode(AppState app) {
    final snap = app.snapshot;
    if (snap == null) return null;
    final now = clock.now();
    return jsonEncode({
      'place': app.followOld ? '${app.place.name} · posizione vecchia' : app.place.name,
      'updated': snap.estimated ? '' : snap.fetchedAt.toIso8601String(),
      'problem': problem(app),
      'level': app.dayLevel.index,
      'levelLabel': app.dayLevel.label,
      'source': _source(app.dayLevelSource),
      'allergens': [
        for (final s in [...app.followedStatuses]..sort((a, b) => b.level.index.compareTo(a.level.index)))
          {
            'name': s.allergen.name,
            'level': s.level.index,
            'levelLabel': s.level.label,
            'note': s.kind == DataKind.measured && s.date != null
                ? s.isCurrent(now)
                      ? '${_source(s.kind)} ${Fmt.shortDate(s.date!)}'
                      : '${_source(s.kind)} di ${s.ageOn(now)} gg fa'
                : _source(s.kind),
          },
      ],
    });
  }
}
