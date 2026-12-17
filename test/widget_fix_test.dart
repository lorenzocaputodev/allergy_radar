import 'package:allergy_radar/services/location_service.dart';
import 'package:allergy_radar/services/widget_fix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime(2026, 12, 16, 9, 30);
  final ms = now.millisecondsSinceEpoch;

  test('posizione appena letta dal widget: si usa così com’è', () async {
    final fix = WidgetFix.parse('{"at":$ms,"lat":39.93,"lon":18.17}', now.add(const Duration(seconds: 40)));
    expect(await fix!.locate(), (lat: 39.93, lon: 18.17));
  });

  test('posizione assente o illeggibile: niente lettura', () {
    expect(WidgetFix.parse(null, now), isNull);
    expect(WidgetFix.parse('{"lat":39.93}', now), isNull);
    expect(WidgetFix.parse('non json', now), isNull);
  });

  test('lettura fallita: il motivo diventa lo stesso errore dell’app', () async {
    Future<String> why(String code) async {
      try {
        await WidgetFix.parse('{"at":$ms,"error":"$code"}', now)!.locate();
        return 'nessun errore';
      } on LocationException catch (e) {
        return e.message;
      }
    }

    expect(await why('off'), 'La localizzazione del telefono è spenta.');
    expect(await why('denied'), 'Permesso negato. Puoi sempre cercare una città.');
    expect(await why('none'), 'Posizione non disponibile. Cerca una città.');
  });

  test('posizione letta più di 10 minuti prima del compito: lo dice invece di ignorarla', () async {
    final late = WidgetFix.parse('{"at":$ms,"lat":39.93,"lon":18.17}', now.add(const Duration(minutes: 11)));
    await expectLater(
      late!.locate(),
      throwsA(isA<LocationException>().having((e) => e.message, 'message', contains('rimandato'))),
    );
    expect(WidgetFix.parse('{"at":$ms,"lat":39.93,"lon":18.17}', now.add(const Duration(minutes: 9))), isNotNull);
  });

  test('la posizione del widget si usa una volta sola', () async {
    SharedPreferences.setMockInitialValues({WidgetFix.key: '{"at":$ms,"lat":39.93,"lon":18.17}'});
    final prefs = await SharedPreferences.getInstance();
    expect(await WidgetFix.take(prefs, now), isNotNull);
    expect(prefs.containsKey(WidgetFix.key), isFalse);
    expect(await WidgetFix.take(prefs, now), isNull);
  });
}
