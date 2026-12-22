import 'package:allergy_radar/models/alert_settings.dart';
import 'package:allergy_radar/models/allergen.dart';
import 'package:allergy_radar/models/level.dart';
import 'package:allergy_radar/models/pollen_snapshot.dart';
import 'package:allergy_radar/models/weather.dart';
import 'package:allergy_radar/services/alert_planner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const planner = AlertPlanner();
  final day = DateTime(2026, 9, 30);

  AllergenStatus grass(Level today, Level tomorrow, double tomorrowValue) => AllergenStatus(
    allergen: Allergens.grass,
    kind: DataKind.forecast,
    level: today,
    value: 1,
    series: [DayValue(day, 1, today), DayValue(day.add(const Duration(days: 1)), tomorrowValue, tomorrow)],
  );

  const parietaria = AllergenStatus(allergen: Allergens.parietaria, kind: DataKind.estimate, level: Level.high);

  List<AlertMessage> schedule(
    DateTime now, {
    AlertSettings settings = const AlertSettings(),
    List<AllergenStatus>? followed,
    bool diaryDone = false,
    bool hasData = true,
    bool following = false,
    DateTime? fixedAt,
    HourlyWeather? weather,
  }) => planner.schedule(
    now: now,
    settings: settings,
    placeName: 'Lecce',
    followed: followed ?? [grass(Level.low, Level.moderate, 14), parietaria],
    thresholdOf: (_) => Level.moderate,
    diaryDoneToday: diaryDone,
    hasData: hasData,
    followingPlace: following,
    placeFixedAt: fixedAt,
    weather: weather,
  );

  AlertMessage? of(List<AlertMessage> list, AlertKind k) => list.where((m) => m.kind == k).firstOrNull;

  test('seguendo la posizione, un luogo letto più di 12 ore prima dell’avviso lo dice', () {
    final evening = DateTime(2026, 9, 29, 22);
    String briefing({bool following = true, DateTime? fixedAt}) =>
        of(schedule(evening, following: following, fixedAt: fixedAt), AlertKind.briefing)!.body;

    expect(briefing(fixedAt: DateTime(2026, 9, 29, 21)), isNot(contains('posizione')));
    expect(
      briefing(fixedAt: DateTime(2026, 9, 29, 14, 30)),
      endsWith(' Luogo dell’ultima posizione letta, ieri alle 14:30.'),
    );
    expect(briefing(), endsWith(' Luogo dell’ultima posizione nota.'));
    expect(briefing(following: false, fixedAt: DateTime(2026, 9, 20)), isNot(contains('posizione')));
    expect(
      of(
        schedule(DateTime(2026, 9, 30, 12), following: true, fixedAt: DateTime(2026, 9, 29, 14, 30)),
        AlertKind.tomorrow,
      )!.body,
      contains('Luogo dell’ultima posizione letta, ieri alle 14:30'),
    );
  });

  test('briefing: una misura vecchia non fa scattare la soglia e dice la sua età', () {
    final old = AllergenStatus(
      allergen: Allergens.parietaria,
      kind: DataKind.measured,
      level: Level.high,
      value: 40,
      date: DateTime(2026, 9, 18),
    );
    final recent = AllergenStatus(
      allergen: Allergens.parietaria,
      kind: DataKind.measured,
      level: Level.high,
      value: 40,
      date: DateTime(2026, 9, 26),
    );
    final now = DateTime(2026, 9, 30, 7);
    expect(
      of(schedule(now, followed: [grass(Level.low, Level.low, 1), old]), AlertKind.briefing)!.body,
      'Nessun allergene da tenere d’occhio tra quelli con dati recenti.',
    );
    expect(
      of(schedule(now, followed: [grass(Level.low, Level.low, 1), recent]), AlertKind.briefing)!.body,
      'Parietaria alta (misura del 26 set). Gli altri sono più bassi.',
    );
  });

  test('ogni tipo attivo ha la sua prossima occorrenza', () {
    final list = schedule(DateTime(2026, 9, 30, 7));
    expect(of(list, AlertKind.briefing)!.at, DateTime(2026, 9, 30, 7, 30));
    expect(of(list, AlertKind.tomorrow)!.at, DateTime(2026, 9, 30, 19));
    expect(of(list, AlertKind.diary)!.at, DateTime(2026, 9, 30, 21));
  });

  test('nel giorno del cambio d’ora «domani» è il giorno dopo', () {
    final list = schedule(DateTime(2026, 10, 25, 8));
    expect(of(list, AlertKind.briefing)!.at, DateTime(2026, 10, 26, 7, 30));
    expect(of(list, AlertKind.diary)!.at, DateTime(2026, 10, 25, 21));
  });

  test('briefing: testo del giorno in cui arriva', () {
    final today = of(schedule(DateTime(2026, 9, 30, 7)), AlertKind.briefing)!;
    expect(today.title, 'Pollini di oggi a Lecce');
    expect(today.body, 'Parietaria alta (stima). Gli altri sono più bassi.');

    final next = of(schedule(DateTime(2026, 9, 30, 9)), AlertKind.briefing)!;
    expect(next.at, DateTime(2026, 10, 1, 7, 30));
    expect(next.body, 'Graminacee moderate e Parietaria alta (stima).');
  });

  test('briefing solo sopra soglia', () {
    const s = AlertSettings(briefingOnlyAbove: true);
    expect(
      of(
        schedule(DateTime(2026, 9, 30, 7), settings: s, followed: [grass(Level.low, Level.low, 2)]),
        AlertKind.briefing,
      ),
      isNull,
    );
    expect(of(schedule(DateTime(2026, 9, 30, 7), settings: s), AlertKind.briefing), isNotNull);
  });

  test('allerta per domani: se domani un allergene arriva al livello che dà fastidio', () {
    final m = of(schedule(DateTime(2026, 9, 30, 12)), AlertKind.tomorrow)!;
    expect(m.at, DateTime(2026, 9, 30, 19));
    expect(m.title, 'Domani a Lecce');
    expect(m.body, 'Graminacee moderate (14 granuli/m³).');
    expect(
      of(schedule(DateTime(2026, 9, 30, 12), followed: [grass(Level.none, Level.low, 3)]), AlertKind.tomorrow),
      isNull,
    );
    expect(
      of(
        schedule(DateTime(2026, 9, 30, 12), followed: [grass(Level.moderate, Level.moderate, 12)]),
        AlertKind.tomorrow,
      ),
      isNotNull,
    );
    expect(of(schedule(DateTime(2026, 9, 30, 20)), AlertKind.tomorrow), isNull);
  });

  test('diario: oggi se manca la voce, altrimenti domani', () {
    expect(of(schedule(DateTime(2026, 9, 30, 12)), AlertKind.diary)!.at, DateTime(2026, 9, 30, 21));
    expect(of(schedule(DateTime(2026, 9, 30, 12), diaryDone: true), AlertKind.diary)!.at, DateTime(2026, 10, 1, 21));
    expect(of(schedule(DateTime(2026, 9, 30, 22)), AlertKind.diary)!.at, DateTime(2026, 10, 1, 21));
  });

  test('tutto spento: nessun avviso', () {
    expect(schedule(DateTime(2026, 9, 30, 8), settings: AlertSettings.off), isEmpty);
    expect(AlertSettings.off.anyEnabled, isFalse);
  });

  test('impostazioni: JSON andata e ritorno', () {
    const a = AlertSettings(briefingAt: 6 * 60 + 45, tomorrow: false, diaryAt: 22 * 60);
    final b = AlertSettings.fromJson(a.toJson());
    expect(b.briefingAt, 405);
    expect(b.tomorrow, isFalse);
    expect(b.diaryAt, 1320);
    expect(AlertSettings.fromJson(const {}).briefing, isTrue);
  });

  test('meteo negli avvisi: il mattino dice l’evento del giorno, la sera quello di domani', () {
    final times = [for (var h = 0; h < 48; h++) day.add(Duration(hours: h))];
    List<double?> hours(Map<int, double> m) => [for (var h = 0; h < 48; h++) m[h] ?? 0];
    final weather = HourlyWeather(times, {
      'weather_code': hours({17: 95}),
      'precipitation': hours({}),
      'wind_speed_10m': hours({35: 40}),
    });
    expect(
      of(schedule(DateTime(2026, 9, 30, 7), weather: weather), AlertKind.briefing)!.body,
      'Parietaria alta (stima). Gli altri sono più bassi. Temporale verso le 17: attenzione se hai l’asma.',
    );
    expect(
      of(schedule(DateTime(2026, 9, 30, 12), weather: weather), AlertKind.tomorrow)!.body,
      'Graminacee moderate (14 granuli/m³). Vento forte dalle 11: più pollini in aria.',
    );
    final calm = [grass(Level.none, Level.none, 0)];
    expect(
      of(schedule(DateTime(2026, 9, 30, 7), followed: calm, weather: weather), AlertKind.briefing)!.body,
      'Nessun allergene da tenere d’occhio.',
    );
  });

  test('il livello si accorda con il nome dell’allergene', () {
    expect(Allergens.grass.at(Level.high), 'Graminacee alte');
    expect(Allergens.parietaria.at(Level.moderate), 'Parietaria moderata');
    expect(Allergens.olive.at(Level.veryHigh), 'Olivo molto alto');
    expect(Allergens.birch.at(Level.low), 'Betulla e ontano bassi');
    expect(Allergens.alternaria.at(Level.none), 'Alternaria assente');
  });

  test('altri allergeni allo stesso livello ma sotto il loro «Segnala da»: non si dice «più bassi»', () {
    final olive = AllergenStatus(
      allergen: Allergens.olive,
      kind: DataKind.forecast,
      level: Level.moderate,
      value: 30,
      series: [DayValue(day, 30, Level.moderate)],
    );
    final body = planner
        .schedule(
          now: DateTime(2026, 9, 30, 7),
          settings: const AlertSettings(),
          placeName: 'Lecce',
          followed: [grass(Level.moderate, Level.moderate, 14), olive],
          thresholdOf: (a) => a == Allergens.olive ? Level.high : Level.moderate,
          diaryDoneToday: false,
        )
        .firstWhere((m) => m.kind == AlertKind.briefing)
        .body;
    expect(body, 'Graminacee moderate. Gli altri non sono da tenere d’occhio.');
  });

  test('meteo nell’avviso del mattino: un evento all’ora dell’avviso resta una previsione', () {
    final times = [for (var h = 0; h < 24; h++) day.add(Duration(hours: h))];
    final weather = HourlyWeather(times, {
      'precipitation': [for (var h = 0; h < 24; h++) h == 8 ? 3.0 : 0.0],
    });
    expect(
      of(schedule(DateTime(2026, 9, 30, 6), weather: weather), AlertKind.briefing)!.body,
      contains('Pioggia dalle 7: pollini in calo.'),
    );
  });

  test('senza dati del luogo niente avvisi del mattino e di domani: solo il diario', () {
    final kinds = schedule(DateTime(2026, 5, 10, 6), hasData: false).map((m) => m.kind);
    expect(kinds, [AlertKind.diary]);
    expect(schedule(DateTime(2026, 5, 10, 6)).map((m) => m.kind), contains(AlertKind.briefing));
  });

  group('avvisi già programmati', () {
    AlertMessage at(int hour, [AlertKind kind = AlertKind.briefing]) =>
        AlertMessage(kind, day.add(Duration(hours: hour)), 'Avviso delle $hour', 'Testo');
    DateTime time(int hour, [int minute = 0]) => day.add(Duration(hours: hour, minutes: minute));
    final stored = [at(8), at(21, AlertKind.diary)];
    const both = {AlertKind.briefing, AlertKind.diary};
    const settings = AlertSettings(briefing: true, tomorrow: true, diary: true);

    AlertPlan reconcile({
      required DateTime now,
      List<AlertMessage> planned = const [],
      List<AlertMessage>? log,
      Set<AlertKind> unfired = both,
      AlertSettings settings = settings,
      bool enabled = true,
      bool hasData = true,
      bool diaryDone = false,
    }) => planner.reconcile(
      planned: planned,
      stored: log ?? stored,
      unfired: unfired,
      now: now,
      settings: settings,
      enabled: enabled,
      hasData: hasData,
      diaryDoneToday: diaryDone,
    );
    Iterable<String> titles(List<AlertMessage> list) => list.map((m) => m.title);

    test('arrivato solo se Android l’ha già mostrato', () {
      final s = AlertPlanner.split(stored, unfired: {AlertKind.diary}, now: time(9));
      expect(titles(s.arrived), ['Avviso delle 8']);
      expect(s.late, isEmpty);
    });

    test('i futuri non sono né arrivati né in ritardo', () {
      final s = AlertPlanner.split(stored, unfired: const {}, now: time(7));
      expect(s.arrived, isEmpty);
      expect(s.late, isEmpty);
    });

    test('in ritardo da meno di un’ora: resta in attesa e non si riprogramma', () {
      final p = reconcile(now: time(8, 20), planned: [at(32), at(21, AlertKind.diary)]);
      expect(titles(p.waiting), ['Avviso delle 8']);
      expect(titles(p.schedule), ['Avviso delle 21']);
      expect(p.cancel, isEmpty);
      expect(p.arrived, isEmpty);
    });

    test('in ritardo da più di un’ora: si riprogramma', () {
      final p = reconcile(now: time(9, 30), planned: [at(32), at(21, AlertKind.diary)]);
      expect(p.waiting, isEmpty);
      expect(titles(p.schedule), ['Avviso delle 32', 'Avviso delle 21']);
      expect(p.arrived, isEmpty);
    });

    test('in ritardo ma spento dalle impostazioni: si cancella', () {
      final p = reconcile(now: time(8, 20), settings: const AlertSettings(briefing: false, diary: true));
      expect(p.waiting, isEmpty);
      expect(p.cancel, contains(AlertKind.briefing));
    });

    test('promemoria in ritardo con il diario già compilato: passa a domani', () {
      final p = reconcile(
        now: time(21, 10),
        unfired: {AlertKind.diary},
        diaryDone: true,
        planned: [at(45, AlertKind.diary)],
      );
      expect(p.waiting, isEmpty);
      expect(titles(p.schedule), ['Avviso delle 45']);
      expect(titles(p.arrived), ['Avviso delle 8']);
    });

    test('senza dati: gli avvisi già programmati restano come sono', () {
      final p = reconcile(now: time(7), hasData: false, planned: [at(21, AlertKind.diary)]);
      expect(titles(p.waiting), ['Avviso delle 8']);
      expect(titles(p.schedule), ['Avviso delle 21']);
      expect(p.cancel, isEmpty);
    });

    test('notifiche negate: niente da programmare, si cancella tutto', () {
      final p = reconcile(now: time(7), enabled: false, planned: stored);
      expect(p.schedule, isEmpty);
      expect(p.waiting, isEmpty);
      expect(p.cancel, both);
    });

    test('un avviso che non serve più si cancella', () {
      final p = reconcile(
        now: time(12),
        log: [at(20, AlertKind.tomorrow)],
        unfired: {AlertKind.tomorrow},
        planned: [at(32)],
      );
      expect(p.cancel, {AlertKind.tomorrow});
      expect(titles(p.schedule), ['Avviso delle 32']);
    });
  });
}
