import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/alert_settings.dart';
import '../models/allergen.dart';
import '../models/diary_entry.dart';
import '../models/level.dart';
import '../services/alert_planner.dart';
import '../services/alerts_service.dart';
import '../state/app_state.dart';
import '../state/diary_state.dart';
import '../theme/palette.dart';
import '../utils/days.dart';
import '../utils/format.dart';
import '../widgets/page_list.dart';
import '../widgets/settings_group.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => setState(() {}));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final diary = context.watch<DiaryState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Avvisi')),
      body: PageList(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          AlertSettingsEditor(
            value: state.alerts,
            notes: _notes(state, diary, clock.now()),
            onChanged: (a) async {
              if (a.anyEnabled && !state.alerts.anyEnabled && !await AlertsService.requestPermission()) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Senza il permesso delle notifiche gli avvisi restano spenti.')),
                  );
                }
                return;
              }
              await state.setAlerts(a);
            },
          ),
          if (AlertsService.isSupported && state.alerts.anyEnabled) const PunctualitySection(),
        ],
      ),
    );
  }

  static Map<AlertKind, String> _notes(AppState app, DiaryState diary, DateTime now) {
    final diaryDone = diary.entryFor(DiaryEntry.day(now)) != null;
    final planned = {
      for (final m in const AlertPlanner().schedule(
        now: now,
        settings: app.alerts,
        placeName: app.place.name,
        followed: app.followedStatuses,
        thresholdOf: app.thresholdOf,
        diaryDoneToday: diaryDone,
        hasData: app.hasData,
      ))
        m.kind: m.at,
    };
    final today = DiaryEntry.day(now);
    String day(DateTime at) => switch (at.daysSince(today)) {
      0 => 'oggi',
      1 => 'domani',
      _ => 'dopodomani',
    };
    DateTime nextAt(int minutes) => AlertPlanner.nextAt(now, minutes);

    String next(DateTime at) => '${day(at)} alle ${Fmt.time(at)}';
    final briefing = planned[AlertKind.briefing];
    final tomorrow = planned[AlertKind.tomorrow];
    final reminder = planned[AlertKind.diary];
    final noData = !app.hasData;
    return {
      AlertKind.briefing: briefing != null
          ? 'Prossimo: ${next(briefing)}'
          : noData
          ? 'In attesa dei dati del luogo.'
          : app.followedStatuses.isEmpty
          ? 'Niente in programma: scegli i tuoi allergeni.'
          : 'Niente in programma: ${day(nextAt(app.alerts.briefingAt))} nessun allergene da tenere d’occhio.',
      AlertKind.tomorrow: tomorrow != null
          ? 'Prossimo: ${next(tomorrow)}'
          : noData
          ? 'In attesa dei dati del luogo.'
          : app.followedStatuses.isEmpty
          ? 'Niente in programma: scegli i tuoi allergeni.'
          : app.followedStatuses.any((s) => s.kind == DataKind.forecast)
          ? 'Niente in programma: per ${day(nextAt(app.alerts.tomorrowAt).plusDays(1))} '
                'la previsione non ha allergeni da tenere d’occhio.'
          : 'Non disponibile: i tuoi allergeni non hanno una previsione.',
      if (reminder != null)
        AlertKind.diary: diaryDone && DiaryEntry.day(reminder) != DiaryEntry.day(now)
            ? 'Già registrato oggi · prossimo ${next(reminder)}'
            : 'Prossimo: ${next(reminder)}',
    };
  }
}

class AlertSettingsEditor extends StatelessWidget {
  const AlertSettingsEditor({super.key, required this.value, required this.onChanged, this.notes = const {}});

  final AlertSettings value;
  final void Function(AlertSettings) onChanged;

  final Map<AlertKind, String> notes;

  static String time(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    Future<void> pick(int current, void Function(int) set) async {
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
        helpText: 'Scegli l’ora',
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
      );
      if (t != null) set(t.hour * 60 + t.minute);
    }

    Widget block({
      required IconData icon,
      required String title,
      required String subtitle,
      required bool on,
      required void Function(bool) toggle,
      int? at,
      void Function(int)? setAt,
      String? note,
      Widget? extra,
    }) => Column(
      children: [
        SwitchListTile(
          secondary: Icon(icon),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle),
          value: on,
          onChanged: toggle,
        ),
        if (on && at != null)
          ListTile(
            leading: const SizedBox(width: 24),
            title: Text('Orario', style: TextStyle(fontSize: 15, color: p.ink2)),
            subtitle: note == null ? null : Text(note, style: TextStyle(fontSize: 13, color: p.ink3)),
            trailing: ActionChip(
              avatar: Icon(Icons.schedule, size: 18, color: p.pineText),
              label: Text(time(at)),
              labelStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.pineText),
              backgroundColor: p.pineSoft,
              side: BorderSide.none,
              shape: const StadiumBorder(),
              tooltip: 'Cambia orario',
              onPressed: () => pick(at, setAt!),
            ),
            onTap: () => pick(at, setAt!),
          ),
        if (on && extra != null) extra,
      ],
    );

    return Material(
      color: p.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          block(
            icon: Icons.wb_sunny_outlined,
            title: 'Pollini di oggi',
            subtitle: 'Cosa c’è nell’aria oggi per i tuoi allergeni.',
            on: value.briefing,
            toggle: (v) => onChanged(value.copyWith(briefing: v)),
            at: value.briefingAt,
            setAt: (m) => onChanged(value.copyWith(briefingAt: m)),
            note: notes[AlertKind.briefing],
            extra: SwitchListTile(
              secondary: const SizedBox(width: 24),
              title: Text('Solo nei giorni da tenere d’occhio', style: TextStyle(fontSize: 15, color: p.ink2)),
              value: value.briefingOnlyAbove,
              onChanged: (v) => onChanged(value.copyWith(briefingOnlyAbove: v)),
            ),
          ),
          const Divider(),
          block(
            icon: Icons.trending_up,
            title: 'Allerta per domani',
            subtitle: 'La sera prima, se domani un tuo allergene è da tenere d’occhio.',
            on: value.tomorrow,
            toggle: (v) => onChanged(value.copyWith(tomorrow: v)),
            at: value.tomorrowAt,
            setAt: (m) => onChanged(value.copyWith(tomorrowAt: m)),
            note: notes[AlertKind.tomorrow],
          ),
          const Divider(),
          block(
            icon: Icons.book_outlined,
            title: 'Promemoria diario',
            subtitle: 'Se oggi non hai ancora registrato i sintomi.',
            on: value.diary,
            toggle: (v) => onChanged(value.copyWith(diary: v)),
            at: value.diaryAt,
            setAt: (m) => onChanged(value.copyWith(diaryAt: m)),
            note: notes[AlertKind.diary],
          ),
        ],
      ),
    );
  }
}

class PunctualitySection extends StatefulWidget {
  const PunctualitySection({super.key, this.setup = false});

  final bool setup;

  @override
  State<PunctualitySection> createState() => _PunctualitySectionState();
}

class _PunctualitySectionState extends State<PunctualitySection> {
  late Future<(bool, bool)> _status = _read();
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => setState(() => _status = _read()));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  static Future<(bool, bool)> _read() async => (await AlertsService.enabled(), await AlertsService.exact());

  Future<void> _requestExact() async {
    await AlertsService.requestExact();
    if (mounted) setState(() => _status = _read());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(bool, bool)>(
    future: _status,
    builder: (context, snap) {
      final status = snap.data;
      if (status == null) return const SizedBox.shrink();
      final (enabled, exact) = status;
      return PunctualityCard(enabled: enabled, setup: widget.setup, exact: exact, onExact: _requestExact);
    },
  );
}

class PunctualityCard extends StatelessWidget {
  const PunctualityCard({
    super.key,
    required this.enabled,
    required this.exact,
    required this.onExact,
    this.setup = false,
  });

  final bool enabled;
  final bool setup;
  final bool exact;
  final VoidCallback onExact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rows = <Widget>[
      if (!enabled && setup)
        ListTile(
          leading: Icon(Icons.notifications_outlined, color: p.ink2),
          title: const Text('Permesso per le notifiche', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Alla conferma Android te lo chiede: senza, gli avvisi non arrivano.'),
        ),
      if (!enabled && !setup)
        ListTile(
          leading: Icon(Icons.notifications_off_outlined, color: p.text(Level.high)),
          title: const Text('Notifiche disattivate', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text(
            'Gli avvisi non arrivano. Riattivale in Impostazioni › App › Allergy Radar › Notifiche.',
          ),
        )
      else ...[
        SwitchListTile(
          secondary: Icon(exact ? Icons.alarm_on_outlined : Icons.alarm_outlined),
          title: const Text('Orario esatto', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(
            exact
                ? 'Gli avvisi arrivano all’ora scelta, anche con il telefono in standby.'
                : 'Senza, Android può ritardare gli avvisi fino a un’ora per risparmiare batteria.',
          ),
          value: exact,
          onChanged: (_) => onExact(),
        ),
        if (!exact)
          Padding(
            padding: const EdgeInsets.fromLTRB(56, 0, 24, 16),
            child: Text(
              'Si apre l’impostazione di Android «Sveglie e promemoria»: attivala e torna qui.',
              style: TextStyle(fontSize: 13, color: p.ink3),
            ),
          ),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsLabel('Puntualità'),
        SettingsGroup([Column(children: rows)]),
      ],
    );
  }
}
