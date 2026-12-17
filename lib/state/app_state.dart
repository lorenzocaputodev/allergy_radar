import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/pollen_repository.dart';
import '../models/alert_settings.dart';
import '../models/allergen.dart';
import '../models/level.dart';
import '../models/place.dart';
import '../models/pollen_snapshot.dart';
import '../services/location_service.dart';
import '../utils/days.dart';

class AppState extends ChangeNotifier {
  AppState(this._repo, this._prefs, {this.locate, this.describe});

  final PollenRepository _repo;
  final SharedPreferences _prefs;

  static const kPlace = 'place';
  static const kFollowed = 'followed';
  static const kThresholds = 'thresholds';
  static const kOnboarded = 'onboarded';
  static const kTheme = 'theme';
  static const kAlerts = 'alerts';
  static const kWidgetTheme = 'widget_theme';
  static const kPlaces = 'places';
  static const kFollowLocation = 'follow_location';
  static const kFollowFixAt = 'follow_fix_at';
  static const _kLegacyCache = 'cache';
  static const _kCachePrefix = 'cache:';
  static const _kIspraPause = 'ispra_paused_until';

  static const backupKeys = [
    kPlace,
    kFollowed,
    kThresholds,
    kOnboarded,
    kTheme,
    kAlerts,
    kWidgetTheme,
    kPlaces,
    kFollowLocation,
  ];

  static const maxSaved = 5;
  static const followKm = 5.0;
  static const followTimeout = Duration(seconds: 20);

  static const freshFor = Duration(hours: 6);
  static const followEvery = Duration(minutes: 15);

  static String cacheKeyOf(Place p) => '$_kCachePrefix${p.cacheKey}';

  Place place = Place.lecce;
  List<Place> saved = const [];
  bool followLocation = false;
  DateTime? followFixAt;
  String? followError;
  bool followNeedsSettings = false;
  bool locating = false;
  final Future<({double lat, double lon})> Function({bool ask})? locate;
  final Future<Place> Function(double lat, double lon, void Function(Place) renamed)? describe;
  static final _defaultFollowed = {Allergens.grass.id, Allergens.parietaria.id};

  Set<String> followed = {..._defaultFollowed};
  Map<String, Level> personal = {};
  ThemeMode themeMode = ThemeMode.system;
  bool widgetDark = true;
  AlertSettings alerts = const AlertSettings();

  bool onboarded = false;

  PollenSnapshot? snapshot;
  String? error;
  final _inflight = <String, Future<void>>{};
  final _inflightManual = <String>{};
  int _running = 0;

  Future<void>? _following;

  bool get loading => _running > 0;
  bool get hasData => snapshot != null && !estimatesOnly;
  bool get estimatesOnly => snapshot?.estimated ?? false;

  Area get area => snapshot?.area ?? _repo.stations.areaOf(place);

  List<Allergen> get followedAllergens => Allergens.all.where((a) => followed.contains(a.id)).toList();

  Level thresholdOf(Allergen a) => personal[a.id] ?? Level.moderate;

  List<AllergenStatus> get followedStatuses => [
    for (final a in followedAllergens)
      if (snapshot?[a.id] != null) snapshot![a.id]!,
  ];

  List<AllergenStatus> get otherStatuses => [
    for (final a in Allergens.all)
      if (!followed.contains(a.id) && snapshot?[a.id] != null) snapshot![a.id]!,
  ];

  List<AllergenStatus> get _dayStatuses {
    final today = clock.now();
    final current = followedStatuses.where((s) => s.isCurrent(today)).toList();
    return current.isEmpty ? followedStatuses : current;
  }

  Level get dayLevel => _dayStatuses.fold(Level.none, (l, s) => l.max(s.level));

  DataKind? get dayLevelSource {
    final level = dayLevel;
    if (level == Level.none) return null;
    final kinds = {for (final s in _dayStatuses.where((s) => s.level == level)) s.kind};
    return DataKind.values.firstWhere(kinds.contains);
  }

  List<AllergenStatus> get aboveThreshold =>
      _dayStatuses.where((s) => s.level != Level.none && s.level >= thresholdOf(s.allergen)).toList();

  bool get followOld =>
      followLocation && (followFixAt == null || clock.now().difference(followFixAt!) > Place.followOldAfter);

  bool get isStale => isStaleWithin(Duration.zero);

  bool isStaleWithin(Duration early) {
    if (snapshot == null || estimatesOnly) return true;
    final now = clock.now();
    final at = snapshot!.fetchedAt;
    return now.difference(at) > freshFor - early || !now.isSameDay(at);
  }

  // --- Caricamento e dati ---
  Future<void> load() async {
    T read<T>(T Function() f, T fallback) {
      try {
        return f();
      } on Object {
        return fallback;
      }
    }

    onboarded = read(() => _prefs.getBool(kOnboarded) ?? false, false);
    final p = read(() => _prefs.getString(kPlace), null);
    place = p == null ? Place.lecce : read(() => Place.fromJson(jsonDecode(p) as Map<String, dynamic>), Place.lecce);
    final s = read(() => _prefs.getString(kPlaces), null);
    saved = s == null
        ? (p == null ? const [] : [place])
        : read(
            () => [for (final j in jsonDecode(s) as List) Place.fromJson(j as Map<String, dynamic>)],
            const <Place>[],
          );
    followLocation = read(() => _prefs.getBool(kFollowLocation) ?? false, false);
    final fix = read(() => _prefs.getInt(kFollowFixAt), null);
    final fixAt = fix == null ? null : DateTime.fromMillisecondsSinceEpoch(fix);
    if (fixAt != followFixAt) {
      followError = null;
      followNeedsSettings = false;
    }
    followFixAt = fixAt;
    final f = read(() => _prefs.getStringList(kFollowed), null);
    followed = f == null ? {..._defaultFollowed} : f.where((id) => Allergens.byId(id) != null).toSet();
    final t = read(() => _prefs.getString(kThresholds), null);
    personal = t == null
        ? {}
        : read(
            () => (jsonDecode(t) as Map<String, dynamic>).map((k, v) => MapEntry(k, Level.fromIndex(v as int))),
            <String, Level>{},
          );
    themeMode = ThemeMode.values.asNameMap()[read(() => _prefs.getString(kTheme), null)] ?? ThemeMode.system;
    widgetDark = read(() => _prefs.getString(kWidgetTheme), null) != 'light';
    final a = read(() => _prefs.getString(kAlerts), null);
    alerts = a == null
        ? const AlertSettings()
        : read(() => AlertSettings.fromJson(jsonDecode(a) as Map<String, dynamic>), const AlertSettings());
    await _migrateCache();
    snapshot = await _fromCache();
    notifyListeners();
  }

  // --- Cache per luogo ---
  Future<void> _migrateCache() async {
    final legacy = _prefs.getString(_kLegacyCache);
    if (legacy == null) return;
    try {
      final key = cacheKeyOf(RawPollenData.decode(legacy).place);
      if (!_prefs.containsKey(key)) await _prefs.setString(key, legacy);
    } on Object {
      debugPrint('Cache del formato precedente illeggibile');
    }
    await _prefs.remove(_kLegacyCache);
  }

  Future<void> _pruneCache() async {
    final keep = {
      for (final p in [place, ...saved]) cacheKeyOf(p),
    };
    for (final k in _prefs.getKeys().where((k) => k.startsWith(_kCachePrefix) && !keep.contains(k)).toList()) {
      await _prefs.remove(k);
    }
  }

  RawPollenData? _cachedRaw() {
    final cached = _prefs.getString(cacheKeyOf(place));
    if (cached == null) return null;
    try {
      final raw = RawPollenData.decode(cached);
      return raw.place.cacheKey == place.cacheKey ? raw : null;
    } on Object {
      return null;
    }
  }

  Future<PollenSnapshot?> _fromCache() async {
    try {
      final raw = _cachedRaw();
      return raw == null ? null : _repo.build(raw);
    } on Object {
      await _prefs.remove(cacheKeyOf(place));
      return null;
    }
  }

  Future<void> syncCache() async {
    final fix = _prefs.getInt(kFollowFixAt);
    if (followLocation && fix != null && (followFixAt == null || fix > followFixAt!.millisecondsSinceEpoch)) {
      followFixAt = DateTime.fromMillisecondsSinceEpoch(fix);
      followError = null;
      followNeedsSettings = false;
      final moved = _storedPlace;
      if (moved != null && moved.cacheKey != place.cacheKey) {
        place = moved;
        snapshot = await _fromCache();
        error = null;
      }
      notifyListeners();
    }
    final cached = await _fromCache();
    if (cached == null || (snapshot != null && !estimatesOnly && !cached.fetchedAt.isAfter(snapshot!.fetchedAt))) {
      return;
    }
    snapshot = cached;
    notifyListeners();
  }

  Future<void> completeOnboarding(Place p, Set<String> allergens, AlertSettings alertSettings) async {
    followed = {...allergens};
    await _prefs.setStringList(kFollowed, followed.toList());
    await setAlerts(alertSettings);
    onboarded = true;
    await _prefs.setBool(kOnboarded, true);
    await setPlace(p);
  }

  Future<void> update({bool manual = false, Duration early = Duration.zero}) async {
    if (!onboarded) return;
    final placeFirst = followLocation && hasData;
    if (manual && placeFirst) {
      await Future.wait([relocate(force: true), refresh(manual: true, early: early)]);
      return;
    }
    final from = place.cacheKey;
    if (placeFirst) await relocate();
    final moved = place.cacheKey != from;
    if ((manual && !moved) || isStaleWithin(early)) await refresh(manual: manual && !moved, early: early);
    if (followLocation && !placeFirst) await relocate(force: manual);
  }

  Future<void> refresh({bool manual = false, Duration early = Duration.zero}) {
    final key = place.cacheKey;
    final running = _inflight[key];
    if (running != null) {
      if (!manual || _inflightManual.contains(key)) return running;
      return running.then((_) => place.cacheKey == key ? refresh(manual: true, early: early) : null);
    }
    if (manual) _inflightManual.add(key);
    return _inflight[key] = _refresh(manual: manual, early: early).whenComplete(() {
      _inflight.remove(key);
      _inflightManual.remove(key);
    });
  }

  Future<void> _refresh({required bool manual, required Duration early}) async {
    _running++;
    error = null;
    notifyListeners();
    final asked = place;
    Future<bool> stillAsked() async {
      await _prefs.reload();
      final stored = storedPlaceKey;
      return place.cacheKey == asked.cacheKey && (stored == null || stored == asked.cacheKey);
    }

    Future<void> show(RawPollenData raw) async {
      snapshot = _repo.build(raw);
      notifyListeners();
      await _prefs.setString(cacheKeyOf(asked), raw.encode());
    }

    final cached = _cachedRaw();
    final paused = _prefs.getInt(_kIspraPause);
    _repo.ispraPausedUntil ??= paused == null ? null : DateTime.fromMillisecondsSinceEpoch(paused);
    ({List<StationCsv> measures, DateTime? at})? arrived;
    final measures = _repo
        .fetchMeasures(asked, _repo.currentTime, cached: cached, force: manual, early: early)
        .then((m) => arrived = m);
    try {
      final forecast = await _repo.fetchForecast(asked);
      if (await stillAsked()) {
        final firstForecast = arrived == null;
        if (firstForecast) await show(forecast.withMeasures(cached?.measures ?? const [], at: cached?.measuresAt));
        final m = await measures;
        final until = _repo.ispraPausedUntil;
        await (until == null ? _prefs.remove(_kIspraPause) : _prefs.setInt(_kIspraPause, until.millisecondsSinceEpoch));
        final changed = m.at != cached?.measuresAt || !identical(m.measures, cached?.measures ?? const <StationCsv>[]);
        if ((changed || !firstForecast) && await stillAsked()) await show(forecast.withMeasures(m.measures, at: m.at));
      } else {
        measures.ignore();
      }
    } on Object {
      measures.ignore();
      if (place.cacheKey == asked.cacheKey) {
        final cached = await _fromCache();
        if (cached == null && (snapshot == null || estimatesOnly)) {
          snapshot = _repo.estimates(asked);
          error = 'Previsioni non raggiungibili: per ora vedi le stime del calendario.';
        } else {
          snapshot = cached ?? snapshot;
          error = 'Sei offline o le fonti non rispondono: mostro gli ultimi dati.';
        }
      }
    } finally {
      _running--;
      notifyListeners();
    }
  }

  String? get storedPlaceKey => _storedPlace?.cacheKey;

  Place? get _storedPlace {
    try {
      final p = _prefs.getString(kPlace);
      return p == null ? null : Place.fromJson(jsonDecode(p) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  // --- Impostazioni ---
  Future<void> setPlace(Place p, {bool following = false}) async {
    final same = p.cacheKey == place.cacheKey && hasData;
    place = p;
    if (!following) {
      followLocation = false;
      followError = null;
      followNeedsSettings = false;
      saved = [p, ...saved.where((s) => s.cacheKey != p.cacheKey)].take(maxSaved).toList();
      await _prefs.setBool(kFollowLocation, false);
      await _savePlaces();
    }
    await _prefs.setString(kPlace, jsonEncode(p.toJson()));
    if (same) return notifyListeners();
    error = null;
    snapshot = await _fromCache();
    await _pruneCache();
    notifyListeners();
    if (isStale) await refresh();
  }

  Future<void> rename(Place p) async {
    if (p.cacheKey != place.cacheKey || p.name == place.name) return;
    place = p;
    saved = [for (final s in saved) s.cacheKey == p.cacheKey ? p : s];
    notifyListeners();
    await _prefs.setString(kPlace, jsonEncode(p.toJson()));
    await _savePlaces();
  }

  Future<void> forget(Place p) async {
    saved = saved.where((s) => s.cacheKey != p.cacheKey).toList();
    notifyListeners();
    await _savePlaces();
    await _pruneCache();
  }

  Future<void> _savePlaces() => _prefs.setString(kPlaces, jsonEncode([for (final s in saved) s.toJson()]));

  Future<void> startFollowing(Place here) async {
    followLocation = true;
    followError = null;
    followNeedsSettings = false;
    await _prefs.setBool(kFollowLocation, true);
    await _fixed();
    await setPlace(here, following: true);
  }

  Future<void> stopFollowing() async {
    followLocation = false;
    followError = null;
    followNeedsSettings = false;
    notifyListeners();
    await _prefs.setBool(kFollowLocation, false);
  }

  Future<void> follow(
    Future<({double lat, double lon})> Function() position,
    Future<Place> Function(double lat, double lon) describe,
  ) => _following ??= _follow(position, describe).whenComplete(() {
    _following = null;
  });

  Future<void> _follow(
    Future<({double lat, double lon})> Function() position,
    Future<Place> Function(double lat, double lon) describe,
  ) async {
    if (!followLocation) return;
    locating = true;
    notifyListeners();
    Place? here;
    try {
      final pos = await position().timeout(followTimeout);
      if (distanceKm(place.lat, place.lon, pos.lat, pos.lon) >= followKm) {
        here = await describe(pos.lat, pos.lon).timeout(followTimeout);
      }
      followError = null;
      followNeedsSettings = false;
      await _fixed();
    } on Object catch (e) {
      followError = switch (e) {
        LocationException(:final message) => message.replaceAll(
          RegExp(r' (Cerca|Puoi sempre cercare) una città\.'),
          '',
        ),
        TimeoutException() => 'Il telefono non l’ha data in tempo.',
        _ => 'Riprova tra poco.',
      };
      followNeedsSettings = e is LocationException && e.settings;
    } finally {
      locating = false;
      notifyListeners();
    }
    if (here != null && followLocation) await setPlace(here, following: true);
  }

  Future<void> relocate({bool ask = false, bool force = false}) async {
    final (l, d) = (locate, describe);
    if (l == null || d == null) return;
    final fix = followFixAt;
    if (!ask && !force && followError == null && fix != null && clock.now().difference(fix) < followEvery) return;
    if (ask) await _following;
    await follow(() => l(ask: ask), (lat, lon) => d(lat, lon, (p) => unawaited(rename(p))));
  }

  Future<void> _fixed() async {
    followFixAt = clock.now();
    await _prefs.setInt(kFollowFixAt, followFixAt!.millisecondsSinceEpoch);
  }

  Future<void> setFollowed(Allergen a, bool on) async {
    on ? followed.add(a.id) : followed.remove(a.id);
    notifyListeners();
    await _prefs.setStringList(kFollowed, followed.toList());
  }

  Future<void> setThreshold(Allergen a, Level l) async {
    personal[a.id] = l;
    notifyListeners();
    await _prefs.setString(kThresholds, jsonEncode(personal.map((k, v) => MapEntry(k, v.index))));
  }

  Future<void> setThemeMode(ThemeMode m) async {
    themeMode = m;
    notifyListeners();
    await _prefs.setString(kTheme, m.name);
  }

  Future<void> setWidgetDark(bool dark) async {
    widgetDark = dark;
    notifyListeners();
    await _prefs.setString(kWidgetTheme, dark ? 'dark' : 'light');
  }

  Future<void> setAlerts(AlertSettings a) async {
    alerts = a;
    notifyListeners();
    await _prefs.setString(kAlerts, jsonEncode(a.toJson()));
  }
}
