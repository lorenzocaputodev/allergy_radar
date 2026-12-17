import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

import '../data/pollen_repository.dart';
import '../models/alert_log.dart';
import '../models/diary_entry.dart';
import '../models/place_index.dart';
import '../models/pollen_snapshot.dart';
import '../models/station.dart';
import '../state/app_state.dart';
import '../state/diary_state.dart';
import '../theme/palette.dart';
import 'alert_planner.dart';
import 'location_service.dart';
import 'open_meteo_client.dart';
import 'pollnet_client.dart';
import 'widget_bridge.dart';
import 'widget_fix.dart';

@pragma('vm:entry-point')
void alertsCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await AlertsService.runInBackground(force: task == AlertsService.refreshTask);
    } on Object catch (e) {
      debugPrint('Controllo in background non riuscito: $e');
    }
    return true;
  });
}

@pragma('vm:entry-point')
void alertsNotificationAction(NotificationResponse response) {
  if (response.actionId != AlertsService.noSymptomsAction) return;
  DartPluginRegistrant.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(AlertsService.recordNoSymptoms(response.payload));
}

class AlertsService {
  static const _task = 'pollen_check';

  static const refreshTask = 'widget_refresh';
  static const _work = 'pollen_check_hourly';
  static const backgroundEarly = Duration(hours: 1);

  static const _pollenChannel = AndroidNotificationChannel(
    'pollen',
    'Pollini',
    description: 'I pollini del mattino e l’allerta per domani.',
    importance: Importance.high,
  );
  static const _diaryChannel = AndroidNotificationChannel(
    'diary',
    'Promemoria diario',
    description: 'Se oggi non hai ancora registrato i sintomi.',
  );

  static const _statusIcon = '@drawable/ic_stat_logo';
  static final _accent = AppPalette.light.pine;

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static const noSymptomsAction = 'no_symptoms';
  static const _diaryPort = 'allergy_radar_diary';

  static final opened = ValueNotifier<({AlertKind kind, DateTime? at})?>(null);

  static final diaryChanged = ValueNotifier<int>(0);

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  // --- Avvio e permessi ---
  static Future<bool> init({bool background = false}) async {
    if (!isSupported) return false;
    if (_ready) return true;
    try {
      await _plugin.initialize(
        const InitializationSettings(android: AndroidInitializationSettings(_statusIcon)),
        onDidReceiveNotificationResponse: _respond,
        onDidReceiveBackgroundNotificationResponse: alertsNotificationAction,
      );
      if (!background) {
        _listenDiary();
        await Workmanager().initialize(alertsCallbackDispatcher);
        final launch = await _plugin.getNotificationAppLaunchDetails();
        if (launch?.didNotificationLaunchApp ?? false) _open(launch!.notificationResponse?.payload);
      }
      await _android?.createNotificationChannel(_pollenChannel);
      await _android?.createNotificationChannel(_diaryChannel);
      _ready = true;
    } on Object catch (e) {
      debugPrint('Avvisi non disponibili: $e');
    }
    return _ready;
  }

  static Future<bool> requestPermission() async {
    if (!await init()) return false;
    try {
      return await _android?.requestNotificationsPermission() ?? true;
    } on Object {
      return false;
    }
  }

  static Future<bool> enabled() async {
    if (!await init()) return false;
    try {
      return await _android?.areNotificationsEnabled() ?? false;
    } on Object {
      return false;
    }
  }

  static Future<bool> exact() async {
    if (!await init()) return false;
    try {
      return await _android?.canScheduleExactNotifications() ?? false;
    } on Object {
      return false;
    }
  }

  static Future<bool> requestExact() async {
    if (!await init()) return false;
    try {
      await _android?.requestExactAlarmsPermission();
    } on Object {
      return false;
    }
    return exact();
  }

  // --- Lavoro in background ---
  static Future<void> startBackground() async {
    if (!await init()) return;
    try {
      await Workmanager().registerPeriodicTask(
        _work,
        _task,
        frequency: const Duration(hours: 3),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      );
    } on Object catch (e) {
      debugPrint('Controllo in background non registrato: $e');
    }
  }

  // --- Programmazione ---
  static Future<void> reschedule(SharedPreferences prefs, AppState app, DiaryState diary) async {
    if (!_ready || !app.onboarded) return;
    final now = DateTime.now();
    final diaryDone = diary.entryFor(DiaryEntry.day(now)) != null;
    final planned = const AlertPlanner().schedule(
      now: now,
      settings: app.alerts,
      placeName: app.place.name,
      followed: app.followedStatuses,
      thresholdOf: app.thresholdOf,
      diaryDoneToday: diaryDone,
      hasData: app.hasData,
      followingPlace: app.followLocation,
      placeFixedAt: app.followFixAt,
      weather: app.snapshot?.weather,
    );
    try {
      final on = await enabled();
      final keep = {
        if (on && !app.hasData)
          for (final k in [AlertKind.briefing, AlertKind.tomorrow])
            if (app.alerts.isOn(k)) k,
      };
      final unfired = await _unfired();
      final stored = await AlertLog.pending(prefs);
      final kept = [
        for (final m in stored)
          if (keep.contains(m.kind) && unfired.contains(m.kind) && m.at.isAfter(now)) m,
      ];
      final split = AlertLog.split(
        stored,
        unfired: unfired,
        now: now,
        wanted: (k) => on && app.alerts.isOn(k) && !(k == AlertKind.diary && diaryDone),
      );
      final waiting = {...keep, for (final m in split.late) m.kind};
      final messages = on ? planned.where((m) => !waiting.contains(m.kind)).toList() : <AlertMessage>[];
      final mode = await exact() ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle;
      for (final k in AlertKind.values) {
        if (!waiting.contains(k) && unfired.contains(k) && !messages.any((m) => m.kind == k)) {
          await _plugin.cancel(_id(k));
        }
      }
      final scheduled = <AlertMessage>[];
      for (final m in messages) {
        try {
          final soon = DateTime.now().add(const Duration(seconds: 5));
          await _plugin.zonedSchedule(
            _id(m.kind),
            m.title,
            m.body,
            tz.TZDateTime.from(m.at.isAfter(soon) ? m.at : soon, tz.UTC),
            _details(m.kind, m.body),
            androidScheduleMode: mode,
            payload: _payload(m),
          );
          scheduled.add(m);
        } on Object catch (e) {
          debugPrint('Avviso ${m.kind.name} non programmato: $e');
          try {
            await _plugin.cancel(_id(m.kind));
          } on Object {
            debugPrint('Avviso ${m.kind.name} vecchio non cancellato');
          }
        }
      }
      await AlertLog.update(prefs, pending: [...kept, ...split.late, ...scheduled], arrived: split.arrived);
    } on Object catch (e) {
      debugPrint('Avvisi non programmati: $e');
    }
  }

  static Future<SharedPreferences> syncLog() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (!await init()) return prefs;
    try {
      final stored = await AlertLog.pending(prefs);
      final split = AlertLog.split(stored, unfired: await _unfired(), now: DateTime.now(), wanted: (_) => true);
      if (split.arrived.isNotEmpty) {
        await AlertLog.update(
          prefs,
          pending: stored.where((m) => !split.arrived.contains(m)).toList(),
          arrived: split.arrived,
        );
      }
    } on Object catch (e) {
      debugPrint('Registro degli avvisi non aggiornato: $e');
    }
    return prefs;
  }

  static Future<Set<AlertKind>> _unfired() async {
    final ids = {for (final r in await _plugin.pendingNotificationRequests()) r.id};
    return {
      for (final k in AlertKind.values)
        if (ids.contains(_id(k))) k,
    };
  }

  // --- Controllo in background ---
  static Future<AppState> _backgroundState(SharedPreferences prefs, http.Client client, {WidgetFix? fix}) async {
    final repo = PollenRepository(
      openMeteo: OpenMeteoClient(client),
      pollnet: PollnetClient(client),
      stations: StationDirectory.parse(await rootBundle.loadString('assets/data/stations.json')),
    );
    final places = fix == null ? null : PlaceIndex.parse(await rootBundle.loadString('assets/data/places.json'));
    final app = AppState(
      repo,
      prefs,
      locate: fix?.locate,
      describe: places == null
          ? null
          : (lat, lon, renamed) => LocationService.placeAt(
              lat,
              lon,
              reverse: LocationService.androidGeocoder,
              index: places,
              wait: LocationService.lateNameTimeout,
            ),
    );
    await app.load();
    return app;
  }

  static Future<void> runInBackground({bool force = false, http.Client? httpClient}) async {
    await init(background: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final client = httpClient ?? http.Client();
    try {
      final fix = force ? await WidgetFix.take(prefs, DateTime.now()) : null;
      final app = await _backgroundState(prefs, client, fix: fix);
      if (!app.onboarded) return;
      if (force || app.isStaleWithin(backgroundEarly)) {
        await refreshWidget(prefs, app, manual: force, early: backgroundEarly);
        await prefs.reload();
        if (app.storedPlaceKey != app.place.cacheKey) return;
        await app.load();
        if (!app.onboarded) return;
      }
      await WidgetBridge.save(prefs, app);
      await reschedule(prefs, app, DiaryState(prefs));
    } finally {
      client.close();
    }
  }

  static Future<void> refreshWidget(
    SharedPreferences prefs,
    AppState app, {
    bool manual = false,
    Duration early = Duration.zero,
  }) async {
    PollenSnapshot? shown = app.snapshot;
    void showEarly() {
      if (app.snapshot case final snap? when !identical(snap, shown) && snap.place.cacheKey == app.place.cacheKey) {
        shown = snap;
        unawaited(WidgetBridge.save(prefs, app));
      }
    }

    app.addListener(showEarly);
    try {
      await app.update(manual: manual, early: early);
    } finally {
      app.removeListener(showEarly);
    }
  }

  // --- Nessun sintomo dalla notifica ---
  static void _listenDiary() {
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_diaryPort);
    IsolateNameServer.registerPortWithName(port.sendPort, _diaryPort);
    port.listen((_) => diaryChanged.value++);
  }

  static Future<void> recordNoSymptoms(String? payload) async {
    final at = _parse(payload)?.at ?? DateTime.now();
    await init(background: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final client = http.Client();
    try {
      final app = await _backgroundState(prefs, client);
      final diary = DiaryState(prefs);
      if (!app.onboarded) return;
      if (await diary.saveNoSymptoms(DiaryEntry.day(at), snapshot: app.snapshot)) {
        IsolateNameServer.lookupPortByName(_diaryPort)?.send(null);
      }
      await reschedule(prefs, app, diary);
    } on Object catch (e) {
      debugPrint('Voce del diario non salvata: $e');
    } finally {
      client.close();
    }
  }

  // --- Notifiche ---
  static int _id(AlertKind k) => k.index + 1;

  static String _payload(AlertMessage m) => '${m.kind.name}|${m.at.toIso8601String()}';

  static ({AlertKind kind, DateTime? at})? _parse(String? payload) {
    final [name, ...rest] = (payload ?? '').split('|');
    final kind = AlertKind.values.asNameMap()[name];
    if (kind == null) return null;
    return (kind: kind, at: rest.isEmpty ? null : DateTime.tryParse(rest.first));
  }

  static void _open(String? payload) {
    if (_parse(payload) case final p?) opened.value = p;
  }

  static void _respond(NotificationResponse r) {
    if (r.actionId != noSymptomsAction) return _open(r.payload);
    unawaited(recordNoSymptoms(r.payload));
  }

  static NotificationDetails _details(AlertKind kind, String body) {
    final channel = kind == AlertKind.diary ? _diaryChannel : _pollenChannel;
    return NotificationDetails(
      android: AndroidNotificationDetails(
        channel.id,
        channel.name,
        channelDescription: channel.description,
        importance: channel.importance,
        priority: kind == AlertKind.diary ? Priority.defaultPriority : Priority.high,
        icon: _statusIcon,
        color: _accent,
        styleInformation: BigTextStyleInformation(body),
        actions: [if (kind == AlertKind.diary) const AndroidNotificationAction(noSymptomsAction, 'Nessun sintomo')],
      ),
    );
  }
}
