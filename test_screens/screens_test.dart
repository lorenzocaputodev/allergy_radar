// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:allergy_radar/data/pollen_repository.dart';
import 'package:allergy_radar/models/allergen.dart';
import 'package:allergy_radar/models/diary_entry.dart';
import 'package:allergy_radar/models/level.dart';
import 'package:allergy_radar/models/outdoor_plan.dart';
import 'package:allergy_radar/models/place.dart';
import 'package:allergy_radar/models/pollen_snapshot.dart';
import 'package:allergy_radar/screens/alerts_screen.dart';
import 'package:allergy_radar/screens/allergen_detail_screen.dart';
import 'package:allergy_radar/screens/home_shell.dart';
import 'package:allergy_radar/screens/info_screen.dart';
import 'package:allergy_radar/screens/log_entry_screen.dart';
import 'package:allergy_radar/screens/notifications_screen.dart';
import 'package:allergy_radar/screens/onboarding_screen.dart';
import 'package:allergy_radar/screens/place_search_screen.dart';
import 'package:allergy_radar/screens/trend_screen.dart';
import 'package:allergy_radar/services/open_meteo_client.dart';
import 'package:allergy_radar/services/pollnet_client.dart';
import 'package:allergy_radar/services/update_checker.dart';
import 'package:allergy_radar/state/app_state.dart';
import 'package:allergy_radar/state/diary_state.dart';
import 'package:allergy_radar/state/update_state.dart';
import 'package:allergy_radar/theme/app_theme.dart';
import 'package:allergy_radar/widgets/outdoor_sheet.dart';
import 'package:allergy_radar/widgets/page_list.dart';
import 'package:allergy_radar/widgets/radar_mark.dart';
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/helpers.dart';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await loader.load();
}

void main() {
  setUpAll(() async {
    await _font('Figtree', [
      for (final w in [400, 500, 600, 700]) 'assets/fonts/Figtree-$w.ttf',
    ]);
    await _font('Fraunces', [
      for (final w in [400, 500, 600]) 'assets/fonts/Fraunces-$w.ttf',
    ]);
    await _font('MaterialIcons', [
      '${Platform.environment['FLUTTER_ROOT'] ?? 'C:/development/flutter'}/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    ]);
  });

  Future<AppState> state(
    Place place,
    DateTime now, {
    bool diary = false,
    bool onboarded = true,
    bool all = false,
    PollenRepository? repo,
    Map<String, Object> extra = const {},
  }) async {
    SharedPreferences.setMockInitialValues({
      'onboarded': onboarded,
      if (all) 'followed': [for (final a in Allergens.all) a.id],
      'place': '{"name":"${place.name}","region":null,"lat":${place.lat},"lon":${place.lon}}',
      if (diary) 'diary': jsonEncode(_sampleDiary()),
      ...extra,
    });
    final s = AppState(repo ?? repository(now), await SharedPreferences.getInstance());
    return s;
  }

  Future<void> shot(
    WidgetTester tester,
    String name,
    Widget home, {
    required AppState s,
    Brightness b = Brightness.light,
    double height = 915,
    double width = 412,
    Future<void> Function()? before,
  }) async {
    tester.view.physicalSize = Size(width, height) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(s.init);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider.value(value: OpenMeteoClient(fakeHttp())),
          Provider.value(value: placeIndex()),
          ChangeNotifierProvider.value(value: s),
          ChangeNotifierProvider(create: (_) => DiaryState(prefs)),
          ChangeNotifierProvider(
            create: (_) => UpdateState(prefs, UpdateChecker(fakeHttp()), current: '1.1.2')..load(),
          ),
        ],
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.of(b), home: home),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await tester.pumpAndSettle();
    if (before != null) await before();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/$name.png'));
  }

  final lecceNow = DateTime(2026, 9, 30, 10);
  const bologna = Place(name: 'Bologna', lat: 44.49, lon: 11.34);
  final bolognaNow = DateTime(2026, 9, 25, 10);

  for (final b in Brightness.values) {
    final t = b == Brightness.light ? 'chiaro' : 'scuro';
    testWidgets('oggi $t', (tester) async {
      await shot(tester, '01_oggi_$t', const HomeShell(), s: await state(Place.lecce, lecceNow), b: b, height: 2300);
    });
  }

  for (final (b, w) in [(Brightness.light, 412.0), (Brightness.dark, 412.0), (Brightness.light, 360.0)]) {
    final t = '${b == Brightness.light ? 'chiaro' : 'scuro'}_${w.round()}';
    testWidgets('oggi tutti $t', (tester) async {
      await shot(
        tester,
        '01_oggi_tutti_$t',
        const HomeShell(),
        s: await state(Place.lecce, lecceNow, all: true),
        b: b,
        width: w,
        height: 3400,
      );
    });
  }

  testWidgets('oggi bologna tutti', (tester) async {
    await shot(
      tester,
      '02_oggi_bologna_tutti',
      const HomeShell(),
      s: await state(bologna, bolognaNow, all: true),
      height: 3400,
    );
  });

  testWidgets('oggi aggiornamento', (tester) async {
    await shot(
      tester,
      '02_oggi_aggiornamento',
      const HomeShell(),
      s: await state(Place.lecce, lecceNow, extra: {'update_latest': '1.2.0'}),
    );
  });

  for (final b in Brightness.values) {
    final t = b == Brightness.light ? 'chiaro' : 'scuro';
    testWidgets('oggi posizione ferma $t', (tester) async {
      final s = await state(
        Place.lecce,
        lecceNow,
        extra: {
          'follow_location': true,
          'follow_fix_at': lecceNow.subtract(const Duration(hours: 20)).millisecondsSinceEpoch,
        },
      );
      s.followError = 'La localizzazione del telefono è spenta.';
      await shot(tester, '02_oggi_posizione_ferma_$t', const HomeShell(), s: s, b: b);
    });
  }

  testWidgets('oggi bologna', (tester) async {
    await shot(tester, '02_oggi_bologna', const HomeShell(), s: await state(bologna, bolognaNow), height: 2300);
  });

  for (final b in Brightness.values) {
    final t = b == Brightness.light ? 'chiaro' : 'scuro';
    testWidgets('aria $t', (tester) async {
      await shot(
        tester,
        '02_aria_$t',
        const HomeShell(),
        s: await state(Place.lecce, lecceNow),
        b: b,
        height: 2300,
        before: () async {
          await tester.tap(find.text('Ozono'));
          await tester.pumpAndSettle();
        },
      );
    });
  }

  for (final b in Brightness.values) {
    final t = b == Brightness.light ? 'chiaro' : 'scuro';
    testWidgets('oggi righe $t', (tester) async {
      final air = jsonDecode(fixture('open_meteo_lecce.json')) as Map<String, dynamic>;
      final hourly = air['hourly'] as Map<String, dynamic>;
      final times = (hourly['time'] as List).cast<String>();
      const grass = {
        7: 2,
        8: 2,
        9: 2,
        10: 15,
        11: 15,
        12: 40,
        13: 40,
        14: 40,
        15: 40,
        16: 40,
        17: 15,
        18: 15,
        19: 2,
        20: 2,
        21: 2,
      };
      hourly['grass_pollen'] = [
        for (final time in times)
          time.startsWith('2026-09-30') ? (grass[int.parse(time.substring(11, 13))] ?? 0.2) : 0.2,
      ];
      final inner = fakeHttp();
      final client = MockClient((req) async {
        if (req.url.host == 'air-quality-api.open-meteo.com') return utf8Response(jsonEncode(air));
        return inner.get(req.url);
      });
      final repo = PollenRepository(
        openMeteo: OpenMeteoClient(client),
        pollnet: PollnetClient(client),
        stations: stationDirectory(),
        clock: () => lecceNow,
      );
      await withClock(Clock.fixed(lecceNow), () async {
        await shot(
          tester,
          '01_oggi_righe_$t',
          const HomeShell(),
          s: await state(Place.lecce, lecceNow, repo: repo),
          b: b,
          height: 900,
        );
      });
    });

    testWidgets('ora per ora $t', (tester) async {
      final day = DateTime(2026, 5, 10);
      const grass = [1, 1, 1, 2, 2, 3, 3, 4, 4, 3, 2, 2, 1, 1, 1];
      final status = AllergenStatus(
        allergen: Allergens.grass,
        kind: DataKind.forecast,
        level: Level.high,
        hourly: [
          for (var i = 0; i < grass.length; i++)
            DayValue(day.add(Duration(hours: 7 + i)), 0, Level.fromIndex(grass[i])),
        ],
      );
      final plan = OutdoorPlan.of([status], day.add(const Duration(hours: 8)), rough: {17, 18})!;
      await shot(
        tester,
        '02_ora_per_ora_$t',
        Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: OutdoorSheet(plan: plan),
          ),
        ),
        s: await state(Place.lecce, lecceNow),
        b: b,
        height: 520,
      );
    });
  }

  testWidgets('fonti', (tester) async {
    await shot(tester, '14_fonti', const InfoScreen(), s: await state(Place.lecce, lecceNow));
  });

  testWidgets('campanella', (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final log = [
      {
        'kind': 'briefing',
        'at': today.add(const Duration(hours: 7, minutes: 30)).toIso8601String(),
        'title': 'Pollini di oggi a Lecce',
        'body': 'Parietaria bassa, Graminacee assenti.',
      },
      {
        'kind': 'diary',
        'at': today.subtract(const Duration(hours: 3)).toIso8601String(),
        'title': 'Com’è andata oggi?',
        'body': 'Bastano 10 secondi: col tempo scopri quali pollini ti danno fastidio.',
      },
    ];
    await shot(
      tester,
      '13_campanella',
      const NotificationsScreen(),
      s: await state(Place.lecce, lecceNow, extra: {'alerts_log': jsonEncode(log)}),
    );
  });

  for (final (id, place, now) in [
    ('parietaria', Place.lecce, lecceNow),
    ('grass', Place.lecce, lecceNow),
    ('mugwort', Place.lecce, lecceNow),
  ]) {
    testWidgets('dettaglio $id', (tester) async {
      await shot(
        tester,
        '03_dettaglio_$id',
        AllergenDetailScreen(allergenId: id),
        s: await state(place, now),
        height: 1700,
      );
    });
  }

  testWidgets('dettaglio parietaria misurata', (tester) async {
    await shot(
      tester,
      '04_dettaglio_parietaria_bologna',
      const AllergenDetailScreen(allergenId: 'parietaria'),
      s: await state(bologna, bolognaNow),
      height: 1700,
    );
  });

  for (final (tab, h) in [('Diario', 915.0), ('Calendario', 1150.0), ('Profilo', 1500.0)]) {
    testWidgets('tab $tab', (tester) async {
      await shot(
        tester,
        '05_${tab.toLowerCase()}',
        const HomeShell(),
        s: await state(Place.lecce, lecceNow),
        height: h,
        before: () async {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
        },
      );
    });
  }

  testWidgets('ricerca luogo', (tester) async {
    final saved = [Place.lecce, bologna, const Place(name: 'Ugento', region: 'Puglia', lat: 39.93, lon: 18.16)];
    await shot(
      tester,
      '06_luogo',
      const PlaceSearchScreen(),
      s: await state(
        Place.lecce,
        lecceNow,
        extra: {
          'places': jsonEncode([for (final p in saved) p.toJson()]),
        },
      ),
    );
  });

  testWidgets('ricerca luogo con risultati', (tester) async {
    await shot(
      tester,
      '06_luogo_ricerca',
      const PlaceSearchScreen(),
      s: await state(Place.lecce, lecceNow),
      before: () async {
        await tester.enterText(find.byType(TextField), 'san');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('oggi stime di ripiego', (tester) async {
    await shot(
      tester,
      '02_oggi_stime',
      const HomeShell(),
      s: await state(Place.lecce, lecceNow, repo: repository(lecceNow, openMeteoDown: true)),
    );
  });

  testWidgets('oggi caricamento', (tester) async {
    final repo = _WaitingRepository(lecceNow);
    final s = await state(Place.lecce, lecceNow, repo: repo);
    await shot(
      tester,
      '02_oggi_caricamento',
      const HomeShell(),
      s: s,
      before: () async {
        repo.hold = true;
        unawaited(s.setPlace(bologna));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      },
    );
  });

  for (final (tab, h) in [('Diario', 1700.0)]) {
    testWidgets('diario pieno', (tester) async {
      await shot(
        tester,
        '07_diario_pieno',
        const HomeShell(),
        s: await state(Place.lecce, lecceNow, diary: true),
        height: h,
        before: () async {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
        },
      );
    });
  }

  testWidgets('registra', (tester) async {
    await shot(
      tester,
      '08_registra',
      LogEntryScreen(date: DateTime.now()),
      s: await state(Place.lecce, lecceNow),
      height: 1450,
    );
  });

  testWidgets('benvenuto', (tester) async {
    await shot(
      tester,
      '10_benvenuto',
      const OnboardingScreen(),
      s: await state(Place.lecce, lecceNow, onboarded: false),
    );
  });

  testWidgets('scelta allergeni', (tester) async {
    await shot(
      tester,
      '11_allergeni',
      const OnboardingScreen(),
      s: await state(Place.lecce, lecceNow, onboarded: false),
      before: () async {
        await tester.tap(find.text('Inizia'));
        await tester.pumpAndSettle();
      },
    );
  });

  testWidgets('avvisi', (tester) async {
    await shot(tester, '12_avvisi', const AlertsScreen(), s: await state(Place.lecce, lecceNow), height: 1000);
  });

  for (final (name, enabled, exact) in [
    ('spenta', true, false),
    ('attiva', true, true),
    ('notifiche_off', false, false),
  ]) {
    testWidgets('puntualità $name', (tester) async {
      await shot(
        tester,
        '12_puntualita_$name',
        Scaffold(
          body: PageList(
            padding: const EdgeInsets.all(16),
            children: [PunctualityCard(enabled: enabled, exact: exact, onExact: () {})],
          ),
        ),
        s: await state(Place.lecce, lecceNow),
        height: 360,
      );
    });
  }

  testWidgets('andamento', (tester) async {
    await shot(
      tester,
      '09_andamento',
      const TrendScreen(),
      s: await state(Place.lecce, lecceNow, diary: true),
      height: 1100,
    );
  });

  for (final (name, period) in [('3_mesi', '3 mesi'), ('1_anno', '1 anno')]) {
    testWidgets('andamento $period', (tester) async {
      await shot(
        tester,
        '09_andamento_$name',
        const TrendScreen(),
        s: await state(Place.lecce, lecceNow, extra: {'diary': jsonEncode(_yearDiary())}),
        height: 1100,
        before: () async {
          await tester.tap(find.text(period));
          await tester.pumpAndSettle();
        },
      );
    });
  }

  for (final (name, tab) in [('oggi', 'Oggi'), ('diario', 'Diario'), ('calendario', 'Calendario')]) {
    testWidgets('readme $name', (tester) async {
      await withClock(Clock.fixed(lecceNow), () async {
        await shot(
          tester,
          'readme_$name',
          const HomeShell(),
          s: await state(Place.lecce, lecceNow, diary: true),
          before: () async {
            await tester.tap(find.text(tab).last);
            await tester.pumpAndSettle();
          },
        );
      });
    });
  }

  testWidgets('readme andamento', (tester) async {
    await withClock(Clock.fixed(lecceNow), () async {
      await shot(tester, 'readme_andamento', const TrendScreen(), s: await state(Place.lecce, lecceNow, diary: true));
    });
  });

  testWidgets('readme banner', (tester) async {
    tester.view.physicalSize = const Size(1280, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.of(Brightness.light),
        home: const Material(
          color: Color(0xFF1F5A4A),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 110),
            child: Row(
              children: [
                RadarMark(size: 250, color: Colors.white),
                SizedBox(width: 70),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Allergy Radar',
                        style: TextStyle(
                          fontFamily: 'Fraunces',
                          fontSize: 84,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(height: 14),
                      Text(
                        'Pollini della tua zona e i tuoi sintomi,\ncon la fonte sempre in vista.',
                        style: TextStyle(fontFamily: 'Figtree', fontSize: 32, height: 1.35, color: Color(0xFFE1ECE6)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/readme_banner.png'));
  });
}

List<Map<String, dynamic>> _sampleDiary() {
  final today = DiaryEntry.day(clock.now());
  final out = <Map<String, dynamic>>[];
  for (var i = 1; i < 30; i++) {
    if (i % 9 == 0) continue;
    final par = i < 10
        ? 3
        : i < 20
        ? 2
        : 1;
    final sym = par == 3
        ? (i.isEven ? 3 : 2)
        : par == 2
        ? 1
        : (i.isEven ? 1 : 0);
    out.add(
      DiaryEntry(
        date: today.subtract(Duration(days: i)),
        nose: sym,
        eyes: sym > 0 ? sym - 1 : 0,
        throat: i % 3 == 0 ? 1 : 0,
        badSleep: sym == 3,
        meds: sym >= 2 ? const ['Cetirizina'] : const [],
        pollen: {'parietaria': par, 'grass': 1},
      ).toJson(),
    );
  }
  return out;
}

List<Map<String, dynamic>> _yearDiary() {
  final today = DiaryEntry.day(clock.now());
  return [
    for (var i = 1; i < 365; i++)
      if (i % 5 != 0)
        () {
          final day = today.subtract(Duration(days: i));
          final par = Allergens.parietaria.calendarFor(Area.south)[day.month - 1];
          final sym = par >= 3 ? (i.isEven ? 3 : 2) : (par == 2 ? (i % 3 == 0 ? 2 : 1) : (i % 4 == 0 ? 1 : 0));
          return DiaryEntry(date: day, nose: sym, pollen: {'parietaria': par}).toJson();
        }(),
  ];
}

class _WaitingRepository extends PollenRepository {
  _WaitingRepository(DateTime now)
    : super(
        openMeteo: OpenMeteoClient(fakeHttp()),
        pollnet: PollnetClient(fakeHttp()),
        stations: stationDirectory(),
        clock: () => now,
      );

  bool hold = false;

  @override
  Future<RawPollenData> fetchForecast(Place place) =>
      hold ? Completer<RawPollenData>().future : super.fetchForecast(place);
}
