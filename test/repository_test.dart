import 'package:allergy_radar/data/pollen_repository.dart';
import 'package:allergy_radar/models/allergen.dart';
import 'package:allergy_radar/models/level.dart';
import 'package:allergy_radar/models/place.dart';
import 'package:allergy_radar/services/open_meteo_client.dart';
import 'package:allergy_radar/services/pollnet_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

void main() {
  const bologna = Place(name: 'Bologna', lat: 44.49, lon: 11.34);

  test('Lecce: previsione per le graminacee, stima per la Parietaria', () async {
    final log = <Uri>[];
    final repo = repository(DateTime(2026, 9, 30, 10), log: log);
    final snap = repo.build(await repo.fetch(Place.lecce));

    final grass = snap[Allergens.grass.id]!;
    expect(grass.kind, DataKind.forecast);
    expect(grass.level, Level.none);
    expect(grass.series, hasLength(3));
    expect(grass.hourly, hasLength(25), reason: 'dalle 0 alle 24');
    expect(grass.hourly.last.date, DateTime(2026, 10, 1));

    final mugwort = snap[Allergens.mugwort.id]!;
    expect(mugwort.value, closeTo(7.0, 0.01));
    expect(mugwort.level, Level.moderate);

    final par = snap[Allergens.parietaria.id]!;
    expect(par.kind, DataKind.estimate);
    expect(par.level, Level.low);
    expect(par.value, isNull);

    expect(snap.area, Area.south);
    expect(snap.nearestStation!.station.name, 'Brindisi');
    expect(snap.measuringStation, isNull);
    expect(log.where((u) => u.host == 'sdi.isprambiente.it'), hasLength(1));

    expect(snap.air.ozoneMax, 91);
    expect(snap.air.dustMax, 3);
    expect(snap.air.pm25Mean, closeTo(8.57, 0.01));
  });

  test('vicino a una stazione attiva: Parietaria misurata', () async {
    final repo = repository(DateTime(2026, 9, 25, 10));
    final snap = repo.build(await repo.fetch(bologna));
    final par = snap[Allergens.parietaria.id]!;
    expect(par.kind, DataKind.measured);
    expect(par.value, 73);
    expect(par.level, Level.high);
    expect(par.date, DateTime(2026, 9, 20));
    expect(par.station!.station.name, 'Bologna');
    expect(par.series.map((d) => d.value), [8, 14, 10, 13, 48, 73]);
  });

  test('CSV ISPRA salvato con le sole colonne usate, stesse misure', () async {
    final m = await repository(DateTime(2026, 9, 25, 10)).fetchMeasures(bologna, DateTime(2026, 9, 25, 10));
    final csv = m.measures.single.csv;
    expect(csv.split('\n').first, 'PART_ID,REMA_CONCENTRATION,REMA_DATE');
    expect(csv.split('\n')[1], '1352,5,2026-09-15');
    String rows(String s) => [for (final x in PollnetClient.parseCsv(s)) '${x.partId} ${x.date} ${x.value}'].join(';');
    expect(rows(csv), rows(fixture('pollnet_bologna.csv')));
    expect(csv.length, lessThan(fixture('pollnet_bologna.csv').length ~/ 3));
  });

  test('nuovi allergeni ISPRA: misura se presente, altrimenti stima', () async {
    final repo = repository(DateTime(2026, 9, 25, 10));
    final snap = repo.build(await repo.fetch(bologna));
    final chen = snap[Allergens.chenopod.id]!;
    expect(chen.kind, DataKind.measured);
    expect(chen.value, 6);
    expect(chen.level, Level.moderate);
    expect(snap[Allergens.hazel.id]!.kind, DataKind.estimate);
  });

  test('previsione senza abbastanza ore per oggi: stima, non il valore di domani', () async {
    final repo = repository(DateTime(2026, 10, 4, 10));
    final snap = repo.build(await repo.fetch(Place.lecce));
    expect(snap[Allergens.grass.id]!.kind, DataKind.estimate);
  });

  test('misura troppo vecchia: si torna alla stima', () async {
    final repo = repository(DateTime(2026, 10, 5, 10));
    final snap = repo.build(await repo.fetch(bologna));
    expect(snap[Allergens.parietaria.id]!.kind, DataKind.estimate);
    expect(snap[Allergens.parietaria.id]!.level, Level.low);
  });

  test('ISPRA giù: la previsione arriva lo stesso', () async {
    final repo = repository(DateTime(2026, 9, 30, 10), ispraDown: true);
    final snap = repo.build(await repo.fetch(bologna));
    expect(snap[Allergens.grass.id]!.kind, DataKind.forecast);
    expect(snap[Allergens.parietaria.id]!.kind, DataKind.estimate);
  });

  test('la previsione non aspetta ISPRA', () async {
    final log = <Uri>[];
    final repo = repository(DateTime(2026, 9, 25, 10), log: log);
    final raw = await repo.fetchForecast(bologna);
    expect(raw.measures, isEmpty);
    expect(log.where((u) => u.host == 'sdi.isprambiente.it'), isEmpty);
  });

  test('stazione in errore: si tiene la sua misura precedente', () async {
    final before = await repository(DateTime(2026, 9, 25, 10)).fetch(bologna);
    final repo = repository(DateTime(2026, 9, 26, 10), ispraDown: true);
    final stale = before.withMeasures(before.measures, at: DateTime(2026, 9, 25, 10));
    final m = await repo.fetchMeasures(bologna, DateTime(2026, 9, 26, 10), cached: stale);
    expect(m.at, DateTime(2026, 9, 25, 10), reason: 'la data resta quella della misura vera');
    expect(m.measures.map((m) => m.stationId), before.measures.map((m) => m.stationId));
  });

  test('stime di ripiego: solo calendario, segnate come tali', () {
    final none = repository(DateTime(2026, 9, 26, 10)).estimates(Place.lecce);
    expect(none.statuses.values.map((s) => s.kind).toSet(), {DataKind.estimate});
    expect(none.air.ozoneMax, isNull);
    expect(none.estimated, isTrue);
    expect(none.levelsOn(DateTime(2026, 9, 26)), isEmpty, reason: 'il diario non salva stime');
  });

  test('ISPRA giù: pausa di 30 minuti senza nuovi tentativi', () async {
    var now = DateTime(2026, 9, 26, 10);
    final log = <Uri>[];
    final client = fakeHttp(ispraDown: true, log: log);
    final repo = PollenRepository(
      openMeteo: OpenMeteoClient(client),
      pollnet: PollnetClient(client),
      stations: stationDirectory(),
      clock: () => now,
    );
    int ispra() => log.where((u) => u.host == 'sdi.isprambiente.it').length;
    expect((await repo.fetchMeasures(bologna, now)).at, isNull);
    final first = ispra();
    expect(first, greaterThan(0));
    now = now.add(const Duration(minutes: 10));
    await repo.fetchMeasures(bologna, now);
    expect(ispra(), first);
    now = now.add(const Duration(minutes: 25));
    await repo.fetchMeasures(bologna, now);
    expect(ispra(), greaterThan(first));
  });

  test('misure recenti riusate per 6 ore; la cache senza data delle misure si legge', () async {
    final raw = RawPollenData.decode((await repository(DateTime(2026, 9, 25, 10)).fetch(bologna)).encode());
    expect(raw.measuresAt, DateTime(2026, 9, 25, 10));
    Future<int> ispraCalls(DateTime now, RawPollenData cached) async {
      final log = <Uri>[];
      await repository(now, log: log).fetchMeasures(bologna, now, cached: cached);
      return log.where((u) => u.host == 'sdi.isprambiente.it').length;
    }

    expect(await ispraCalls(DateTime(2026, 9, 25, 15), raw), 0);
    expect(await ispraCalls(DateTime(2026, 9, 25, 17), raw), greaterThan(0));
    expect(await ispraCalls(DateTime(2026, 9, 25, 11), raw.withMeasures(raw.measures)), greaterThan(0));
  });

  test('stazioni in parte giù: la data delle misure non avanza, così si riprova', () async {
    final client = MockClient((req) async {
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
    final m = await repo.fetchMeasures(bologna, DateTime(2026, 9, 25, 10));
    expect(m.measures, isNotEmpty);
    expect(m.at, isNull);
  });

  test('CSV non valido con risposta 200: la stazione non conta come risposta', () async {
    final client = MockClient((req) async {
      if (req.url.host != 'sdi.isprambiente.it') return utf8Response(fixture('open_meteo_lecce.json'));
      return utf8Response('<ows:ExceptionReport/>');
    });
    final now = DateTime(2026, 9, 25, 10);
    final repo = PollenRepository(
      openMeteo: OpenMeteoClient(client),
      pollnet: PollnetClient(client),
      stations: stationDirectory(),
      clock: () => now,
    );
    final m = await repo.fetchMeasures(bologna, now);
    expect(m.at, isNull, reason: 'le misure non diventano «fresche»');
    expect(repo.ispraPausedUntil, now.add(PollenRepository.ispraPause));
  });

  test('aggiornamento a mano: ISPRA anche in pausa e con misure recenti', () async {
    var now = DateTime(2026, 9, 26, 10);
    final log = <Uri>[];
    final repo = PollenRepository(
      openMeteo: OpenMeteoClient(fakeHttp(log: log)),
      pollnet: PollnetClient(fakeHttp(ispraDown: true, log: log)),
      stations: stationDirectory(),
      clock: () => now,
    );
    await repo.fetchMeasures(bologna, now);
    final before = log.length;
    now = now.add(const Duration(minutes: 5));
    await repo.fetchMeasures(bologna, now, force: true);
    expect(log.length, greaterThan(before));
  });

  test('una stazione in errore non ferma le altre', () async {
    var calls = 0;
    final client = MockClient((req) async {
      if (req.url.host != 'sdi.isprambiente.it') return utf8Response(fixture('open_meteo_lecce.json'));
      calls++;
      return req.url.queryParameters['cql_filter']!.startsWith('STAT_ID=118 ')
          ? http.Response('errore', 500)
          : utf8Response(fixture('pollnet_bologna.csv'));
    });
    final repo = PollenRepository(
      openMeteo: OpenMeteoClient(client),
      pollnet: PollnetClient(client),
      stations: stationDirectory(),
      clock: () => DateTime(2026, 9, 25, 10),
    );
    final snap = repo.build(await repo.fetch(bologna));
    expect(calls, 3);
    expect(snap[Allergens.parietaria.id]!.kind, DataKind.measured);
    expect(snap.measuringStation!.station.id, isNot(118));
  });

  test('ogni allergene misurato prende la stazione più vicina con una sua misura recente', () async {
    const header =
        'FID,PART_SEQ,PART_LEVEL,PART_ID,PART_NAME_L,PART_PARENT_NAME_L,REMA_CONCENTRATION,REMA_DATE,STAT_ID,STAT_CODE,STAT_NAME_I';
    final client = MockClient((req) async {
      if (req.url.host != 'sdi.isprambiente.it') return utf8Response(fixture('open_meteo_lecce.json'));
      if (!req.url.queryParameters['cql_filter']!.startsWith('STAT_ID=118 ')) {
        return utf8Response(fixture('pollnet_bologna.csv'));
      }
      return utf8Response(
        '$header\n'
        'a,1,2,1362,Urticaceae,Urticaceae,40,2026-09-01,118,BO1,Bologna\n'
        'b,2,2,1330,Cupressaceae,Cupressaceae,12,2026-09-24,118,BO1,Bologna',
      );
    });
    final repo = PollenRepository(
      openMeteo: OpenMeteoClient(client),
      pollnet: PollnetClient(client),
      stations: stationDirectory(),
      clock: () => DateTime(2026, 9, 25, 10),
    );
    final snap = repo.build(RawPollenData.decode((await repo.fetch(bologna)).encode()));
    expect(snap[Allergens.cypress.id]!.station!.station.id, 118);
    final par = snap[Allergens.parietaria.id]!;
    expect(par.kind, DataKind.measured);
    expect(par.station!.station.id, isNot(118));
    expect(par.value, 73);
    expect(snap.measuringStation!.station.id, 118);
  });

  test('la cache del formato precedente si legge ancora', () {
    final raw = RawPollenData.decode(
      '{"place":{"name":"Bologna","region":null,"lat":44.49,"lon":11.34},"fetchedAt":"2026-09-25T10:00:00.000",'
      '"openMeteo":"{}","pollnetCsv":"x","stationId":118,"stationKm":1.5}',
    );
    expect(raw.measures.single.stationId, 118);
    expect(raw.measures.single.km, 1.5);
  });

  test('diario: solo previsioni e misure di quel giorno, mai stime', () async {
    final lecce = repository(DateTime(2026, 9, 30, 10));
    final snap = lecce.build(await lecce.fetch(Place.lecce));
    final levels = snap.levelsOn(DateTime(2026, 9, 30));
    expect(levels.keys, contains(Allergens.grass.id));
    expect(levels.keys, isNot(contains(Allergens.parietaria.id)));

    final bo = repository(DateTime(2026, 9, 21, 10));
    final measured = bo.build(await bo.fetch(bologna));
    expect(measured.levelsOn(DateTime(2026, 9, 20))[Allergens.parietaria.id], Level.high.index);
    expect(measured.levelsOn(DateTime(2026, 9, 21)).keys, isNot(contains(Allergens.parietaria.id)));
  });

  test('la cache si ricostruisce identica', () async {
    final repo = repository(DateTime(2026, 9, 25, 10));
    final raw = await repo.fetch(bologna);
    final again = repo.build(RawPollenData.decode(raw.encode()));
    expect(again[Allergens.parietaria.id]!.value, 73);
    expect(again.place.name, 'Bologna');
  });
}
