import 'dart:convert';

import 'package:allergy_radar/models/place.dart';
import 'package:allergy_radar/services/alerts_service.dart';
import 'package:allergy_radar/services/widget_fix.dart';
import 'package:allergy_radar/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    '↻ del widget con la posizione letta: luogo nuovo, ora della lettura e widget senza «posizione vecchia»',
    () async {
      final now = DateTime.now();
      final old = now.subtract(const Duration(days: 1));
      SharedPreferences.setMockInitialValues({
        AppState.kOnboarded: true,
        AppState.kFollowLocation: true,
        AppState.kPlace: jsonEncode(Place.lecce.toJson()),
        AppState.kFollowFixAt: old.millisecondsSinceEpoch,
        WidgetFix.key: jsonEncode({'at': now.millisecondsSinceEpoch, 'lat': 39.93, 'lon': 18.17}),
      });
      await AlertsService.runInBackground(force: true, httpClient: fakeHttp());

      final prefs = await SharedPreferences.getInstance();
      final place = Place.fromJson(jsonDecode(prefs.getString(AppState.kPlace)!) as Map<String, dynamic>);
      expect(place.lat, 39.93);
      expect(place.name, isNot(Place.lecce.name));
      expect(prefs.getInt(AppState.kFollowFixAt), greaterThan(old.millisecondsSinceEpoch));
      expect(prefs.containsKey(WidgetFix.key), isFalse);
      final widget = jsonDecode(prefs.getString('widget_data')!) as Map<String, dynamic>;
      expect(widget['place'], place.name);
      expect(widget['problem'], '');
    },
  );

  test('controllo ogni 3 ore: la posizione non si legge e il luogo resta', () async {
    SharedPreferences.setMockInitialValues({
      AppState.kOnboarded: true,
      AppState.kFollowLocation: true,
      AppState.kPlace: jsonEncode(Place.lecce.toJson()),
      WidgetFix.key: jsonEncode({'at': DateTime.now().millisecondsSinceEpoch, 'lat': 39.93, 'lon': 18.17}),
    });
    await AlertsService.runInBackground(httpClient: fakeHttp());

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppState.kPlace), jsonEncode(Place.lecce.toJson()));
    expect(prefs.getString('widget_data'), contains(Place.lecce.name));
  });
}
