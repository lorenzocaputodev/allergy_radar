import 'dart:async';
import 'dart:convert';

import 'package:allergy_radar/data/pollen_repository.dart';
import 'package:allergy_radar/models/allergen.dart';
import 'package:allergy_radar/models/level.dart';
import 'package:allergy_radar/models/place.dart';
import 'package:allergy_radar/models/pollen_snapshot.dart';
import 'package:allergy_radar/services/alerts_service.dart';
import 'package:allergy_radar/services/location_service.dart';
import 'package:allergy_radar/services/open_meteo_client.dart';
import 'package:allergy_radar/services/pollnet_client.dart';
import 'package:allergy_radar/services/widget_bridge.dart';
import 'package:allergy_radar/state/app_state.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

class _SlowRepository extends PollenRepository {
  _SlowRepository(DateTime now)
    : super(
        openMeteo: OpenMeteoClient(fakeHttp()),
        pollnet: PollnetClient(fakeHttp()),
        stations: stationDirectory(),
        clock: () => now,
      );

  final gate = Completer<void>();
  final asked = <String>[];

  @override
  Future<RawPollenData> fetchForecast(Place place) async {
    asked.add(place.name);
    if (asked.length == 1) await gate.future;
    return super.fetchForecast(place);
  }
}

class _StuckIspraRepository extends PollenRepository {
  _StuckIspraRepository(DateTime now)
    : super(
        openMeteo: OpenMeteoClient(fakeHttp()),
        pollnet: PollnetClient(fakeHttp()),
        stations: stationDirectory(),
        clock: () => now,
      );

  final gate = Completer<void>();

  @override
  Future<({List<StationCsv> measures, DateTime? at})> fetchMeasures(
    Place place,
    DateTime now, {
    RawPollenData? cached,
    bool force = false,
    Duration early = Duration.zero,
  }) async {
    await gate.future;
    return super.fetchMeasures(place, now, cached: cached, force: force, early: early);
  }
}

class _ParallelRepository extends _SlowRepository {
  _ParallelRepository(super.now);

  bool measuring = false;

  @override
  Future<({List<StationCsv> measures, DateTime? at})> fetchMeasures(
    Place place,
    DateTime now, {
    RawPollenData? cached,
    bool force = false,
    Duration early = Duration.zero,
  }) {
    measuring = true;
    return super.fetchMeasures(place, now, cached: cached, force: force, early: early);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bologna = Place(name: 'Bologna', lat: 44.49, lon: 11.34);

  test('stazioni in parte giù: le misure arrivate si mostrano e si salvano', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true, 'place': jsonEncode(bologna.toJson())});
    final client = MockClient((req) async {
      if (req.url.host == 'api.open-meteo.com') return utf8Response(fixture('weather_lecce.json'));
      if (req.url.host != 'sdi.isprambiente.it') return utf8Response(fixture('open_meteo_lecce.json'));
      return req.url.queryParameters['cql_filter']!.startsWith('STAT_ID=118 ')
          ? utf8Response(fixture('pollnet_bologna.csv'))
          : http.Response('errore', 500);
    });
    final repo = PollenRepository(
      openMeteo: OpenMeteoClient(client),
      pollnet: PollnetClient(client),
      stations: stationDirectory(),
      clock: () => DateTime(2026, 9, 25, 10),
    );
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(repo, prefs);
    await state.load();
    await state.refresh();
    expect(state.snapshot!.statuses.values.any((s) => s.kind == DataKind.measured), isTrue);
    expect(RawPollenData.decode(prefs.getString(AppState.cacheKeyOf(bologna))!).measures, isNotEmpty);
  });

  test('le misure ISPRA partono insieme alla previsione, senza aspettarla', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true, 'place': jsonEncode(bologna.toJson())});
    final repo = _ParallelRepository(DateTime(2026, 9, 25, 10));
    final state = AppState(repo, await SharedPreferences.getInstance());
    await state.load();

    final done = state.refresh();
    await pumpEventQueue();
    expect(repo.measuring, isTrue, reason: 'la previsione è ancora ferma');
    repo.gate.complete();
    await done;
    expect(state.snapshot![Allergens.parietaria.id]!.kind, DataKind.measured);
  });

  test('dati vecchi con margine: il background li riscarica un\'ora prima, misure comprese', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true, 'place': jsonEncode(bologna.toJson())});
    final prefs = await SharedPreferences.getInstance();
    final first = AppState(repository(DateTime(2026, 9, 25, 10)), prefs);
    await first.load();
    await first.refresh();

    await withClock(Clock.fixed(DateTime(2026, 9, 25, 15, 30)), () async {
      final log = <Uri>[];
      final later = AppState(repository(DateTime(2026, 9, 25, 15, 30), log: log), prefs);
      await later.load();
      expect(later.isStale, isFalse);
      expect(later.isStaleWithin(const Duration(hours: 1)), isTrue);
      await later.refresh(early: const Duration(hours: 1));
      expect(log.where((u) => u.host == 'sdi.isprambiente.it'), isNotEmpty);
    });
    await withClock(Clock.fixed(DateTime(2026, 9, 25, 14, 30)), () async {
      expect(first.isStaleWithin(const Duration(hours: 1)), isFalse);
    });
  });

  test('legacy: la cache unica di prima diventa la cache del suo luogo', () async {
    final raw = await repository(DateTime(2026, 9, 25, 10)).fetch(bologna);
    SharedPreferences.setMockInitialValues({
      'onboarded': true,
      'place': jsonEncode(bologna.toJson()),
      'cache': raw.encode(),
    });
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(repository(DateTime(2026, 9, 25, 10)), prefs);
    await state.load();
    expect(state.snapshot!.fetchedAt, DateTime(2026, 9, 25, 10));
    expect(prefs.containsKey('cache'), isFalse);
    expect(prefs.getString(AppState.cacheKeyOf(bologna)), isNotNull);
  });

  test('la pausa di ISPRA resta salvata per il lavoro in background', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true, 'place': jsonEncode(bologna.toJson())});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(repository(DateTime(2026, 9, 25, 10), ispraDown: true), prefs);
    await state.load();
    await state.refresh();
    expect(prefs.getInt('ispra_paused_until'), isNotNull);

    final log = <Uri>[];
    final later = AppState(repository(DateTime(2026, 9, 25, 10, 10), log: log), prefs);
    await later.load();
    await later.refresh();
    expect(log.where((u) => u.host == 'sdi.isprambiente.it'), isEmpty);
  });

  test('il tema del widget è scuro di base, e si salva', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(_SlowRepository(DateTime(2026, 9, 25, 10)), prefs);
    await state.load();
    expect(state.widgetDark, isTrue);

    await state.setWidgetDark(false);
    expect(prefs.getString(AppState.kWidgetTheme), 'light');
    final again = AppState(_SlowRepository(DateTime(2026, 9, 25, 10)), prefs);
    await again.load();
    expect(again.widgetDark, isFalse);
    expect(AppState.backupKeys, contains(AppState.kWidgetTheme));
  });

  test('al ritorno nell’app si usa la cache più recente scritta dal background', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final prefs = await SharedPreferences.getInstance();
    final app = AppState(repository(DateTime(2026, 9, 30, 8)), prefs);
    await app.load();
    await app.refresh();
    expect(app.snapshot!.fetchedAt, DateTime(2026, 9, 30, 8));

    final background = AppState(repository(DateTime(2026, 9, 30, 11)), prefs);
    await background.load();
    await background.refresh();
    await app.syncCache();
    expect(app.snapshot!.fetchedAt, DateTime(2026, 9, 30, 11));

    final older = AppState(repository(DateTime(2026, 9, 30, 9)), prefs);
    await older.load();
    await older.refresh();
    await app.syncCache();
    expect(app.snapshot!.fetchedAt, DateTime(2026, 9, 30, 11));
  });

  test('cambiare luogo durante un aggiornamento scarica il luogo nuovo', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final repo = _SlowRepository(DateTime(2026, 9, 25, 10));
    final state = AppState(repo, await SharedPreferences.getInstance());
    await state.load();

    final first = state.refresh();
    final change = state.setPlace(bologna);
    repo.gate.complete();
    await first;
    await change;

    expect(repo.asked, ['Lecce', 'Bologna']);
    expect(state.snapshot!.place.name, 'Bologna');
    expect(state.loading, isFalse);
  });

  test('aggiornare di nuovo durante un aggiornamento aspetta quello in corso, senza riscaricare', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final repo = _SlowRepository(DateTime(2026, 9, 25, 10));
    final state = AppState(repo, await SharedPreferences.getInstance());
    await state.load();

    final first = state.refresh();
    var secondDone = false;
    final second = state.refresh().then((_) => secondDone = true);
    await pumpEventQueue();
    expect(secondDone, isFalse, reason: 'il pull-to-refresh resta aperto finché arrivano i dati');
    repo.gate.complete();
    await first;
    await second;

    expect(repo.asked, ['Lecce']);
    expect(state.snapshot, isNotNull);
  });

  test('aggiornare a mano durante un aggiornamento automatico: dopo riscarica forzando ISPRA', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final repo = _SlowRepository(DateTime(2026, 9, 25, 10));
    final state = AppState(repo, await SharedPreferences.getInstance());
    await state.load();

    final auto = state.refresh();
    final manual = state.refresh(manual: true);
    final again = state.refresh(manual: true);
    repo.gate.complete();
    await auto;
    await manual;
    await again;
    expect(repo.asked, ['Lecce', 'Lecce'], reason: 'una volta in automatico, una a mano; il secondo tocco si unisce');
  });

  test('il livello del giorno dice quando viene solo da una stima', () async {
    SharedPreferences.setMockInitialValues({
      'onboarded': true,
      'followed': ['parietaria'],
    });
    final repo = _SlowRepository(DateTime(2026, 4, 15, 10))..gate.complete();
    final state = AppState(repo, await SharedPreferences.getInstance());
    await state.load();
    await state.refresh();
    expect(state.followedStatuses.single.kind, DataKind.estimate);
    expect(state.dayLevel, isNot(Level.none));
    expect(state.dayLevelSource, DataKind.estimate);
  });

  test('le preferenze assenti tornano ai valori iniziali', () async {
    SharedPreferences.setMockInitialValues({
      'onboarded': true,
      'thresholds': '{"grass":3}',
      'followed': ['olive'],
    });
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(_SlowRepository(DateTime(2026, 9, 25, 10)), prefs);
    await state.load();
    expect(state.personal, isNotEmpty);

    await prefs.remove('thresholds');
    await prefs.remove('followed');
    await state.load();
    expect(state.personal, isEmpty);
    expect(state.followed, {'grass', 'parietaria'});
  });

  test('impostazioni rovinate: valori predefiniti, niente eccezioni', () async {
    SharedPreferences.setMockInitialValues({
      'onboarded': true,
      'place': '{rotto',
      'thresholds': '[1]',
      'alerts': 'x',
      'followed': ['grass'],
    });
    final state = AppState(_SlowRepository(DateTime(2026, 9, 25, 10)), await SharedPreferences.getInstance());
    await state.load();
    expect(state.onboarded, isTrue);
    expect(state.place.name, 'Lecce');
    expect(state.personal, isEmpty);
    expect(state.alerts.anyEnabled, isTrue);
    expect(state.followed, {'grass'});
  });

  test('ISPRA lento: la previsione si vede subito, le misure arrivano dopo', () async {
    SharedPreferences.setMockInitialValues({
      'onboarded': true,
      'place': '{"name":"Bologna","region":null,"lat":44.49,"lon":11.34}',
    });
    final repo = _StuckIspraRepository(DateTime(2026, 9, 25, 10));
    final state = AppState(repo, await SharedPreferences.getInstance());
    await state.load();

    final done = state.refresh();
    await pumpEventQueue();
    expect(state.loading, isTrue);
    expect(state.snapshot!.fetchedAt, DateTime(2026, 9, 25, 10));
    expect(state.snapshot![Allergens.parietaria.id]!.kind, DataKind.estimate);

    repo.gate.complete();
    await done;
    expect(state.loading, isFalse);
    expect(state.snapshot![Allergens.parietaria.id]!.kind, DataKind.measured);
  });

  test('ISPRA giù: restano le misure già scaricate, con la loro data', () async {
    SharedPreferences.setMockInitialValues({
      'onboarded': true,
      'place': '{"name":"Bologna","region":null,"lat":44.49,"lon":11.34}',
    });
    final prefs = await SharedPreferences.getInstance();
    final first = AppState(repository(DateTime(2026, 9, 25, 10)), prefs);
    await first.load();
    await first.refresh();

    final later = AppState(repository(DateTime(2026, 9, 26, 10), ispraDown: true), prefs);
    await later.load();
    await later.refresh();
    final par = later.snapshot![Allergens.parietaria.id]!;
    expect(later.snapshot!.fetchedAt, DateTime(2026, 9, 26, 10));
    expect(par.kind, DataKind.measured);
    expect(par.date, DateTime(2026, 9, 20));
    expect(later.error, isNull);
  });

  test('Open-Meteo giù al primo avvio: stime dichiarate, e si riprova al prossimo giro', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final state = AppState(
      repository(DateTime(2026, 9, 30, 10), openMeteoDown: true),
      await SharedPreferences.getInstance(),
    );
    await state.load();
    await state.refresh();
    expect(state.estimatesOnly, isTrue);
    expect(state.snapshot!.statuses.values.every((s) => s.kind == DataKind.estimate), isTrue);
    expect(state.error, contains('stime'));
    expect(state.isStale, isTrue);
  });

  test('«da tenere d’occhio» segue il livello del giorno: niente misure vecchie', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final now = DateTime(2026, 9, 30, 10);
    await withClock(Clock.fixed(now), () async {
      final state = AppState(repository(now), await SharedPreferences.getInstance());
      await state.load();
      await state.refresh();
      await state.setFollowed(Allergens.cypress, true);
      final snap = state.snapshot!;
      state.snapshot = PollenSnapshot(
        place: snap.place,
        fetchedAt: snap.fetchedAt,
        air: snap.air,
        area: snap.area,
        statuses: {
          ...snap.statuses,
          Allergens.cypress.id: AllergenStatus(
            allergen: Allergens.cypress,
            kind: DataKind.measured,
            level: Level.veryHigh,
            date: now.subtract(const Duration(days: 12)),
          ),
        },
      );
      expect(state.followedStatuses.map((s) => s.allergen), contains(Allergens.cypress));
      expect(state.aboveThreshold.map((s) => s.allergen), isNot(contains(Allergens.cypress)));
      expect(state.dayLevel, isNot(Level.veryHigh));
    });
  });

  test('stime di ripiego: il widget non dice «aggiornato»', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final state = AppState(
      repository(DateTime(2026, 9, 30, 10), openMeteoDown: true),
      await SharedPreferences.getInstance(),
    );
    await state.load();
    await state.refresh();
    expect(WidgetBridge.encode(state), contains('"updated":""'));
    expect(WidgetBridge.problem(state), 'non aggiornato');
  });

  test('widget: dice se l’ultimo aggiornamento o la posizione non sono riusciti', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final prefs = await SharedPreferences.getInstance();
    var down = false;
    var where = () async => (lat: 40.35, lon: 18.17);
    final client = MockClient(
      (req) async => down
          ? http.Response('errore', 503)
          : http.Response.fromStream(await fakeHttp().send(http.Request(req.method, req.url))),
    );
    final state = AppState(
      PollenRepository(
        openMeteo: OpenMeteoClient(client),
        pollnet: PollnetClient(client),
        stations: stationDirectory(),
        clock: () => DateTime(2026, 9, 30, 10),
      ),
      prefs,
      locate: ({bool ask = false}) => where(),
      describe: (la, lo, renamed) async => Place(name: 'Qui', lat: la, lon: lo),
    );
    await state.load();
    await state.update(manual: true);
    expect(WidgetBridge.problem(state), '');

    down = true;
    await state.update(manual: true);
    expect(jsonDecode(WidgetBridge.encode(state)!)['problem'], 'non aggiornato');
    expect(
      jsonDecode(WidgetBridge.encode(state)!)['updated'],
      isNotEmpty,
      reason: 'restano i dati di prima, con la loro ora',
    );

    down = false;
    await state.update(manual: true);
    expect(WidgetBridge.problem(state), '');

    await state.startFollowing(Place(name: 'Qui', lat: 40.35, lon: 18.17));
    where = () async => throw const LocationException('La localizzazione del telefono è spenta.');
    await state.update(manual: true);
    expect(WidgetBridge.problem(state), 'posizione non letta');
  });

  test('widget aggiornato dal background appena arriva la previsione, senza aspettare ISPRA', () async {
    SharedPreferences.setMockInitialValues({
      'onboarded': true,
      'place': '{"name":"Bologna","region":null,"lat":44.49,"lon":11.34}',
    });
    final prefs = await SharedPreferences.getInstance();
    final repo = _StuckIspraRepository(DateTime(2026, 9, 25, 10));
    final app = AppState(repo, prefs);
    await app.load();

    final done = AlertsService.refreshWidget(prefs, app, manual: true);
    await pumpEventQueue();
    expect(app.loading, isTrue, reason: 'ISPRA non ha ancora risposto');
    expect(prefs.getString('widget_data'), contains('Bologna'));
    expect(prefs.getString('widget_data'), contains('2026-09-25T10:00'));

    repo.gate.complete();
    await done;
    expect(app.loading, isFalse);
  });

  test('cambiare luogo non aspetta l’aggiornamento del luogo vecchio', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final repo = _SlowRepository(DateTime(2026, 9, 25, 10));
    final state = AppState(repo, await SharedPreferences.getInstance());
    await state.load();

    final old = state.refresh();
    await state.setPlace(bologna);
    expect(state.snapshot!.place.name, 'Bologna');
    expect(state.loading, isTrue, reason: 'Lecce è ancora in corso');
    repo.gate.complete();
    await old;
    expect(state.snapshot!.place.name, 'Bologna');
    expect(state.loading, isFalse);
  });

  test('il nome arrivato dopo rinomina il luogo senza riscaricare', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(repository(DateTime(2026, 9, 30, 10)), prefs);
    await state.load();
    await state.setPlace(const Place(name: 'Lecce', lat: 40.36, lon: 18.17));
    final before = state.snapshot;
    await state.rename(const Place(name: 'San Cesario di Lecce', region: 'Puglia', lat: 40.36, lon: 18.17));
    expect(state.place.name, 'San Cesario di Lecce');
    expect(state.saved.first.name, 'San Cesario di Lecce');
    expect(state.snapshot, same(before));
    expect(prefs.getString(AppState.kPlace), contains('San Cesario'));
    await state.rename(const Place(name: 'Altrove', lat: 45.0, lon: 9.0));
    expect(state.place.name, 'San Cesario di Lecce');
  });

  test('con le sole stime: niente dati veri, e riscegliere lo stesso luogo riprova', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final prefs = await SharedPreferences.getInstance();
    final down = AppState(repository(DateTime(2026, 9, 30, 10), openMeteoDown: true), prefs);
    await down.load();
    await down.refresh();
    expect(down.snapshot, isNotNull);
    expect(down.hasData, isFalse);

    final log = <Uri>[];
    final up = AppState(repository(DateTime(2026, 9, 30, 10), log: log), prefs);
    await up.load();
    await up.refresh();
    expect(up.hasData, isTrue);
  });

  test('misure scaricate da poco: ISPRA non viene richiamato', () async {
    SharedPreferences.setMockInitialValues({
      'onboarded': true,
      'place': '{"name":"Bologna","region":null,"lat":44.49,"lon":11.34}',
    });
    final prefs = await SharedPreferences.getInstance();
    final first = AppState(repository(DateTime(2026, 9, 25, 10)), prefs);
    await first.load();
    await first.refresh();

    final log = <Uri>[];
    final later = AppState(repository(DateTime(2026, 9, 25, 12), log: log), prefs);
    await later.load();
    await later.refresh();
    expect(log.where((u) => u.host == 'sdi.isprambiente.it'), isEmpty);
    expect(later.snapshot![Allergens.parietaria.id]!.kind, DataKind.measured);
    expect(later.snapshot!.fetchedAt, DateTime(2026, 9, 25, 12));
  });

  test('riscegliere il luogo attivo non cancella i dati', () async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final state = AppState(repository(DateTime(2026, 9, 30, 10)), await SharedPreferences.getInstance());
    await state.load();
    await state.refresh();
    final before = state.snapshot;
    await state.setPlace(Place.lecce);
    expect(state.snapshot, same(before));
  });

  group('luoghi', () {
    Place at(String name, double lat) => Place(name: name, lat: lat, lon: 18.17);

    Future<AppState> fresh() async {
      SharedPreferences.setMockInitialValues({'onboarded': true});
      final state = AppState(repository(DateTime(2026, 9, 30, 10)), await SharedPreferences.getInstance());
      await state.load();
      return state;
    }

    test('i luoghi scelti si salvano: il più recente in cima, niente doppioni, al massimo 5', () async {
      final state = await fresh();
      for (final (i, name) in ['A', 'B', 'C', 'D', 'E', 'F'].indexed) {
        await state.setPlace(at(name, 40.0 + i));
      }
      await state.setPlace(at('D di nuovo', 43));
      expect(state.saved.map((p) => p.name), ['D di nuovo', 'F', 'E', 'C', 'B']);

      await state.forget(state.saved[1]);
      final again = AppState(repository(DateTime(2026, 9, 30, 10)), await SharedPreferences.getInstance());
      await again.load();
      expect(again.saved.map((p) => p.name), ['D di nuovo', 'E', 'C', 'B']);
      expect(AppState.backupKeys, containsAll([AppState.kPlaces, AppState.kFollowLocation]));
    });

    test('tornare a un luogo salvato con dati freschi li mostra dalla cache, senza riscaricare', () async {
      await withClock(Clock.fixed(DateTime(2026, 9, 30, 10, 5)), () async {
        SharedPreferences.setMockInitialValues({'onboarded': true});
        final prefs = await SharedPreferences.getInstance();
        final log = <Uri>[];
        final state = AppState(repository(DateTime(2026, 9, 30, 10), log: log), prefs);
        await state.load();
        await state.setPlace(Place.lecce);
        await state.setPlace(bologna);
        expect(state.snapshot!.place.name, 'Bologna');

        log.clear();
        await state.setPlace(Place.lecce);
        expect(log, isEmpty);
        expect(state.snapshot!.place.cacheKey, Place.lecce.cacheKey);
        expect(state.snapshot!.fetchedAt, DateTime(2026, 9, 30, 10));
        expect(prefs.getString(AppState.cacheKeyOf(bologna)), isNotNull);

        await state.forget(bologna);
        expect(prefs.containsKey(AppState.cacheKeyOf(bologna)), isFalse);
        expect(prefs.getString(AppState.cacheKeyOf(Place.lecce)), isNotNull);
      });
    });

    test('dati di un luogo salvato ormai vecchi: si vedono subito e si riscaricano', () async {
      SharedPreferences.setMockInitialValues({'onboarded': true});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState(repository(DateTime(2026, 9, 29, 10)), prefs);
      await state.load();
      await state.setPlace(Place.lecce);
      await state.setPlace(bologna);

      final later = AppState(repository(DateTime(2026, 9, 30, 10)), prefs);
      await later.load();
      final seen = <DateTime>{};
      later.addListener(() {
        if (later.snapshot case final s? when s.place.cacheKey == Place.lecce.cacheKey) seen.add(s.fetchedAt);
      });
      await later.setPlace(Place.lecce);
      expect(seen, orderedEquals([DateTime(2026, 9, 29, 10), DateTime(2026, 9, 30, 10)]));
    });

    test('ritorno nell’app: la posizione letta da meno di 15 minuti non si rilegge', () async {
      var now = DateTime(2026, 11, 23, 14, 30);
      await withClock(Clock(() => now), () async {
        SharedPreferences.setMockInitialValues({'onboarded': true});
        final asked = <bool>[];
        final state = AppState(
          repository(DateTime(2026, 9, 30, 10)),
          await SharedPreferences.getInstance(),
          locate: ({bool ask = false}) async {
            asked.add(ask);
            return (lat: 40.35, lon: 18.17);
          },
          describe: (la, lo, renamed) async => at('Qui', la),
        );
        await state.load();
        await state.startFollowing(at('Qui', 40.35));

        now = DateTime(2026, 11, 23, 14, 40);
        await state.relocate();
        expect(asked, isEmpty);
        await state.relocate(ask: true);
        expect(asked, [true], reason: '«Riprova» legge sempre');

        now = DateTime(2026, 11, 23, 15);
        await state.relocate();
        expect(asked, [true, false]);
      });
    });

    test(
      'aggiornare: in automatico salta posizione recente e dati freschi, a mano rilegge e riscarica tutto',
      () async {
        var now = DateTime(2026, 11, 23, 14, 30);
        await withClock(Clock(() => now), () async {
          SharedPreferences.setMockInitialValues({'onboarded': true});
          final asked = <bool>[];
          final log = <Uri>[];
          final state = AppState(
            repository(DateTime(2026, 11, 23, 14, 30), log: log),
            await SharedPreferences.getInstance(),
            locate: ({bool ask = false}) async {
              asked.add(ask);
              return (lat: 40.35, lon: 18.17);
            },
            describe: (la, lo, renamed) async => at('Qui', la),
          );
          await state.load();
          await state.startFollowing(at('Qui', 40.35));
          expect(state.hasData, isTrue);

          now = DateTime(2026, 11, 23, 14, 40);
          log.clear();
          await state.update();
          expect(asked, isEmpty);
          expect(log, isEmpty);

          await state.update(manual: true);
          expect(asked, [
            false,
          ], reason: 'a mano la posizione si rilegge anche entro 15 minuti, senza chiedere permessi');
          expect(state.followFixAt, now);
          expect(log.where((u) => u.host == 'air-quality-api.open-meteo.com'), hasLength(1));
          expect(log.where((u) => u.host == 'sdi.isprambiente.it'), isNotEmpty, reason: 'a mano anche le misure');
        });
      },
    );

    test('aggiornare a mano dopo uno spostamento: si vedono i dati del luogo nuovo', () async {
      final now = DateTime(2026, 11, 23, 14, 30);
      await withClock(Clock.fixed(now), () async {
        SharedPreferences.setMockInitialValues({'onboarded': true});
        var lat = 40.35;
        final log = <Uri>[];
        final state = AppState(
          repository(now, log: log),
          await SharedPreferences.getInstance(),
          locate: ({bool ask = false}) async => (lat: lat, lon: 18.17),
          describe: (la, lo, renamed) async => at('Altrove', la),
        );
        await state.load();
        await state.startFollowing(at('Qui', 40.35));

        lat = 40.6;
        log.clear();
        await state.update(manual: true);
        expect(state.place.name, 'Altrove');
        expect(state.snapshot!.place.cacheKey, state.place.cacheKey);
        final forecasts = log.where((u) => u.host == 'air-quality-api.open-meteo.com').toList();
        expect(forecasts.last.queryParameters['latitude'], '40.60');
        final again = AppState(repository(now), await SharedPreferences.getInstance());
        await again.load();
        expect(again.place.name, 'Altrove');
        expect(again.snapshot!.place.cacheKey, again.place.cacheKey, reason: 'in cache i dati del luogo nuovo');
      });
    });

    test('aggiornare a mano: i dati arrivano senza aspettare la posizione', () async {
      final now = DateTime(2026, 11, 23, 14, 30);
      await withClock(Clock.fixed(now), () async {
        SharedPreferences.setMockInitialValues({'onboarded': true});
        final gate = Completer<void>();
        var slow = false;
        final state = AppState(
          repository(now),
          await SharedPreferences.getInstance(),
          locate: ({bool ask = false}) async {
            if (slow) await gate.future;
            return (lat: 40.35, lon: 18.17);
          },
          describe: (la, lo, renamed) async => at('Qui', la),
        );
        await state.load();
        await state.startFollowing(at('Qui', 40.35));
        final before = state.snapshot;
        slow = true;
        final pull = state.update(manual: true);
        await pumpEventQueue();
        expect(identical(state.snapshot, before), isFalse, reason: 'previsione nuova mentre la posizione è in corso');
        gate.complete();
        await pull;
      });
    });

    test('aggiornare senza dati: prima i dati del luogo salvato, poi la posizione', () async {
      SharedPreferences.setMockInitialValues({'onboarded': true, 'follow_location': true});
      final order = <String>[];
      final state = AppState(
        repository(DateTime(2026, 9, 30, 10)),
        await SharedPreferences.getInstance(),
        locate: ({bool ask = false}) async {
          order.add('posizione');
          return (lat: 40.35, lon: 18.17);
        },
        describe: (la, lo, renamed) async => at('Qui', la),
      );
      await state.load();
      state.addListener(() {
        if (state.hasData && !order.contains('dati')) order.add('dati');
      });
      await state.update();
      expect(order, ['dati', 'posizione']);
    });

    test('posizione letta dal widget: l’app al ritorno mostra il luogo nuovo senza rileggerla', () async {
      final now = DateTime(2026, 11, 24, 8);
      await withClock(Clock.fixed(now), () async {
        SharedPreferences.setMockInitialValues({'onboarded': true});
        final prefs = await SharedPreferences.getInstance();
        final asked = <bool>[];
        final open = AppState(
          repository(now),
          prefs,
          locate: ({bool ask = false}) async {
            asked.add(ask);
            return (lat: 39.93, lon: 18.17);
          },
          describe: (la, lo, renamed) async => at('Ugento', la),
        );
        await open.load();
        await withClock(Clock.fixed(DateTime(2026, 11, 23, 14, 30)), () => open.startFollowing(at('Lecce', 40.35)));
        expect(open.followOld, isTrue);

        final background = AppState(
          repository(now),
          prefs,
          locate: ({bool ask = false}) async => (lat: 39.93, lon: 18.17),
          describe: (la, lo, renamed) async => at('Ugento', la),
        );
        await background.load();
        await background.update(manual: true);
        expect(background.place.name, 'Ugento');

        await open.syncCache();
        expect(open.place.name, 'Ugento');
        expect(open.followOld, isFalse);
        expect(open.hasData, isTrue);
        await open.update();
        expect(asked, isEmpty, reason: 'la posizione del widget è di adesso');
      });
    });

    test('aggiornare prima dell’onboarding non fa nulla', () async {
      SharedPreferences.setMockInitialValues({});
      final log = <Uri>[];
      final state = AppState(repository(DateTime(2026, 9, 30, 10), log: log), await SharedPreferences.getInstance());
      await state.load();
      await state.update(manual: true);
      expect(log, isEmpty);
    });

    test('seguire la posizione: cambia luogo solo oltre 5 km e non riempie i luoghi salvati', () async {
      final state = await fresh();
      await state.startFollowing(at('Qui', 40.35));
      expect(state.followLocation, isTrue);
      expect(state.place.name, 'Qui');
      expect(state.saved, isEmpty);

      var described = 0;
      Future<void> moveTo(String name, double lat) => state.follow(() async => (lat: lat, lon: 18.17), (la, lo) async {
        described++;
        return Place(name: name, lat: la, lon: lo);
      });

      await moveTo('Poco più in là', 40.37);
      expect(state.place.name, 'Qui');
      expect(described, 0, reason: 'sotto i 5 km il nome del comune non si cerca');
      await moveTo('Altrove', 40.5);
      expect(state.place.name, 'Altrove');
      await state.follow(() async => throw Exception('GPS spento'), (la, lo) async => at('Mai', la));
      expect(state.place.name, 'Altrove');
    });

    test('due ritorni nell’app ravvicinati chiedono la posizione una volta sola', () async {
      final state = await fresh();
      await state.startFollowing(at('Qui', 40.35));
      var asked = 0;
      final gate = Completer<void>();
      Future<({double lat, double lon})> slow() async {
        asked++;
        await gate.future;
        return (lat: 40.35, lon: 18.17);
      }

      final first = state.follow(slow, (la, lo) async => at('Mai', la));
      final second = state.follow(slow, (la, lo) async => at('Mai', la));
      gate.complete();
      await first;
      await second;
      expect(asked, 1);
    });

    test('scegliere un luogo a mano smette di seguire la posizione', () async {
      final state = await fresh();
      await state.startFollowing(at('Qui', 40.35));
      await state.setPlace(at('Roma', 41.9));
      expect(state.followLocation, isFalse);
      await state.follow(() async => (lat: 40.5, lon: 18.17), (la, lo) async => at('Altrove', la));
      expect(state.place.name, 'Roma');
    });

    test('seguire la posizione: salva l’ora dell’ultima lettura e dice perché non si aggiorna', () async {
      var now = DateTime(2026, 11, 23, 14, 30);
      await withClock(Clock(() => now), () async {
        SharedPreferences.setMockInitialValues({'onboarded': true});
        Future<({double lat, double lon})> Function(bool ask) where = (_) async => (lat: 40.35, lon: 18.17);
        final asked = <bool>[];
        final state = AppState(
          repository(DateTime(2026, 9, 30, 10)),
          await SharedPreferences.getInstance(),
          locate: ({bool ask = false}) {
            asked.add(ask);
            return where(ask);
          },
          describe: (la, lo, renamed) async => at('Ugento', la),
        );
        await state.load();
        await state.startFollowing(at('Lecce', 40.35));
        expect(state.followFixAt, now);
        expect(state.followOld, isFalse);

        now = DateTime(2026, 11, 24, 8);
        expect(state.followOld, isTrue);
        where = (_) async => throw const LocationException('La localizzazione del telefono è spenta.');
        await state.relocate();
        expect(state.followError, 'La localizzazione del telefono è spenta.');
        expect(state.followNeedsSettings, isFalse);
        expect(state.followFixAt, DateTime(2026, 11, 23, 14, 30));
        expect(state.locating, isFalse);

        where = (_) async => throw const LocationException('Posizione non disponibile. Cerca una città.');
        await state.relocate();
        expect(state.followError, 'Posizione non disponibile.');

        final gate = Completer<void>();
        where = (ask) async {
          if (!ask) await gate.future;
          throw LocationException('negato', settings: ask);
        };
        asked.clear();
        final running = state.relocate();
        final retry = state.relocate(ask: true);
        gate.complete();
        await running;
        await retry;
        expect(asked, [false, true], reason: '«Riprova» chiede il permesso anche con una ricerca in corso');
        expect(state.followNeedsSettings, isTrue);

        where = (_) async => (lat: 39.93, lon: 18.17);
        await state.relocate();
        expect(state.followNeedsSettings, isFalse);
        expect(state.place.name, 'Ugento');
        expect(state.followError, isNull);
        expect(state.followFixAt, now);
        expect(state.followOld, isFalse);

        final again = AppState(repository(DateTime(2026, 9, 30, 10)), await SharedPreferences.getInstance());
        await again.load();
        expect(again.followFixAt, now);
      });
    });
  });
}
