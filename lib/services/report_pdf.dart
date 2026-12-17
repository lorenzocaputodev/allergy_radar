import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/allergen.dart';
import '../models/diary_entry.dart';
import '../models/level.dart';
import '../state/diary_state.dart';
import '../theme/palette.dart';
import '../utils/days.dart';
import '../utils/format.dart';

class ReportPdf {
  static const days = 90;
  static const _maxWideAllergens = 7;

  static final _ink = _pdf(AppPalette.light.ink);
  static final _muted = _pdf(AppPalette.light.ink3);
  static final _line = _pdf(AppPalette.light.line);
  static const _zebra = PdfColor.fromInt(0xFFF7F6F1);
  static final _soft = _pdf(AppPalette.light.pineSoft);
  static final _pine = _pdf(AppPalette.light.pine);

  static PdfColor _pdf(Color c) => PdfColor.fromInt(c.toARGB32());
  static String _date(DateTime d) => '${d.day} ${Fmt.month(d.month)} ${d.year}';
  static String _days(int n) => n == 1 ? '1 giorno' : '$n giorni';

  static Future<Uint8List> build({
    required DiaryState diary,
    required List<Allergen> allergens,
    required String placeName,
    required DateTime now,
    required Level Function(Allergen) thresholdOf,
  }) async {
    final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Figtree-400.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Figtree-700.ttf'));
    const palette = AppPalette.light;
    final today = DiaryEntry.day(now);
    final from = today.plusDays(1 - days);
    final entries = diary.between(from, now);
    final start = entries.isEmpty ? from : entries.first.date;
    final span = today.daysSince(start) + 1;
    final medDays = <String, int>{};
    for (final e in entries) {
      for (final m in e.meds) {
        medDays[m] = (medDays[m] ?? 0) + 1;
      }
    }
    final withMeds = entries.where((e) => e.meds.isNotEmpty).length;
    final avg = entries.isEmpty ? null : entries.fold<double>(0, (s, e) => s + e.score) / entries.length;
    final insights = [for (final a in allergens) ?diary.insight(a, now, threshold: thresholdOf(a), days: days)]
      ..sort((x, y) => (y.highMean - y.lowMean).compareTo(x.highMean - x.lowMean));

    // --- Stili e celle ---
    pw.Widget small(String s, {PdfColor? color}) =>
        pw.Text(s, style: pw.TextStyle(fontSize: 8.5, color: color ?? _muted));
    pw.Widget heading(String s) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 18, bottom: 8),
      child: pw.Text(s, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
    );

    pw.Widget summary(String title, String value, String note) => pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.fromLTRB(10, 9, 10, 10),
        decoration: pw.BoxDecoration(color: _soft, borderRadius: pw.BorderRadius.circular(8)),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            small(title.toUpperCase()),
            pw.SizedBox(height: 4),
            pw.Text(
              value,
              style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: _pine),
            ),
            pw.SizedBox(height: 2),
            small(note, color: _ink),
          ],
        ),
      ),
    );

    pw.Widget cell(String s, {PdfColor? fill, PdfColor? color, bool center = false}) => pw.Container(
      color: fill,
      alignment: center ? pw.Alignment.center : pw.Alignment.centerLeft,
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: pw.Text(s, style: pw.TextStyle(fontSize: 8, color: color ?? _ink)),
    );
    pw.Widget symptom(int v) => cell(
      v == 0 ? '–' : DiaryEntry.intensityNames[v].toLowerCase(),
      fill: _pdf(palette.symFill[v]),
      color: _pdf(palette.symOnFill[v]),
      center: true,
    );
    final compact = allergens.length > _maxWideAllergens;
    pw.Widget pollen(int? v) => v == null
        ? cell('', center: true)
        : cell(
            compact ? '$v' : Level.fromIndex(v).label.toLowerCase(),
            fill: _pdf(palette.riskFill[v]),
            color: _pdf(palette.riskOnFill[v]),
            center: true,
          );
    pw.Widget head(String s, {double size = 8}) => pw.Container(
      alignment: pw.Alignment.center,
      padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 5),
      child: pw.Text(
        s,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(fontSize: size, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
      ),
    );

    pw.Widget swatch(Color fill, String name) => pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Container(
          width: 9,
          height: 9,
          decoration: pw.BoxDecoration(color: _pdf(fill), borderRadius: pw.BorderRadius.circular(2)),
        ),
        pw.SizedBox(width: 4),
        small(name),
        pw.SizedBox(width: 10),
      ],
    );

    // --- Documento ---
    final doc = pw.Document(title: 'Diario allergie', author: 'Allergy Radar');
    doc.addPage(
      pw.MultiPage(
        pageFormat: allergens.length > 4 ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 40),
        theme: pw.ThemeData.withFont(
          base: regular,
          bold: bold,
        ).copyWith(defaultTextStyle: pw.TextStyle(color: _ink, fontSize: 10)),
        footer: (ctx) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            small('Allergy Radar · l’app informa, non sostituisce il medico'),
            small('Pagina ${ctx.pageNumber} di ${ctx.pagesCount}'),
          ],
        ),
        build: (ctx) => [
          pw.Row(
            children: [
              pw.SizedBox(width: 34, height: 34, child: pw.CustomPaint(painter: _mark)),
              pw.SizedBox(width: 12),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Diario dei sintomi',
                      style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold, color: _pine),
                    ),
                    small('Allergy Radar · $placeName'),
                  ],
                ),
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    start == today ? _date(today) : '${_date(start)} – ${_date(today)}',
                    style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                  ),
                  small('Generato il ${_date(now)}'),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 16),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              summary('Giorni registrati', '${entries.length}', 'su ${_days(span)}'),
              pw.SizedBox(width: 8),
              summary(
                'Intensità media',
                avg == null ? '–' : '${Fmt.mean(avg)} su 3',
                avg == null ? 'nessuna voce' : DiaryEntry.intensityNames[avg.round()].toLowerCase(),
              ),
              pw.SizedBox(width: 8),
              summary(
                'Giorni con farmaci',
                '$withMeds',
                medDays.isEmpty
                    ? 'nessun farmaco'
                    : medDays.entries.map((e) => '${e.key} · ${_days(e.value)}').join('\n'),
              ),
              pw.SizedBox(width: 8),
              summary(
                'Allergeni seguiti',
                '${allergens.length}',
                allergens.isEmpty ? 'nessuno' : allergens.map((a) => a.name).join(', '),
              ),
            ],
          ),
          heading('Cosa emerge'),
          if (insights.isEmpty)
            pw.Text(
              'Per un confronto servono almeno ${DiaryState.minDaysForInsight} giorni registrati con un valore del '
              'polline: almeno 3 al livello scelto dal paziente o sopra e 3 sotto.',
              style: pw.TextStyle(fontSize: 10, color: _muted),
            )
          else
            for (final i in insights)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 5),
                child: pw.RichText(
                  text: pw.TextSpan(
                    style: const pw.TextStyle(fontSize: 10, lineSpacing: 2),
                    children: [
                      pw.TextSpan(
                        text: '${i.allergen.name}: ',
                        style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                      ),
                      pw.TextSpan(
                        text:
                            'punteggio sintomi + farmaci ${Fmt.mean(i.highMean)} su ${DiaryInsight.maxScore} nei giorni '
                            'al livello scelto o sopra (${_days(i.highDays)}), ${Fmt.mean(i.lowMean)} negli altri '
                            '(${_days(i.lowDays)}).',
                      ),
                    ],
                  ),
                ),
              ),
          heading('Giorno per giorno'),
          if (entries.isEmpty)
            pw.Text('Nessuna voce nel periodo.', style: pw.TextStyle(fontSize: 10, color: _muted))
          else
            pw.Table(
              border: pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.5)),
              columnWidths: {
                0: const pw.FixedColumnWidth(30),
                for (var c = 1; c <= 4; c++) c: const pw.FixedColumnWidth(34),
                5: const pw.FixedColumnWidth(34),
                6: pw.FlexColumnWidth(compact ? 2 : 3),
                for (var c = 0; c < allergens.length; c++) 7 + c: pw.FixedColumnWidth(compact ? 22 : 46),
                7 + allergens.length: pw.FlexColumnWidth(compact ? 3 : 2),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: _pine),
                  repeat: true,
                  children: [
                    for (final h in ['Data', 'Naso', 'Occhi', 'Gola', 'Respiro', 'Sonno', 'Farmaci']) head(h),
                    for (final a in allergens)
                      compact
                          ? pw.Container(
                              alignment: pw.Alignment.bottomCenter,
                              padding: const pw.EdgeInsets.symmetric(vertical: 5),
                              child: pw.Transform.rotateBox(
                                angle: math.pi / 2,
                                unconstrained: true,
                                child: pw.Text(
                                  a.name,
                                  style: pw.TextStyle(
                                    fontSize: 7,
                                    fontWeight: pw.FontWeight.bold,
                                    color: PdfColors.white,
                                  ),
                                ),
                              ),
                            )
                          : head(a.name, size: 7),
                    head('Nota'),
                  ],
                ),
                for (final (n, e) in entries.indexed)
                  pw.TableRow(
                    decoration: n.isOdd ? const pw.BoxDecoration(color: _zebra) : null,
                    verticalAlignment: pw.TableCellVerticalAlignment.full,
                    children: [
                      cell('${e.date.day}/${e.date.month}'),
                      symptom(e.nose),
                      symptom(e.eyes),
                      symptom(e.throat),
                      symptom(e.breath),
                      cell(e.badSleep ? 'male' : '', center: true),
                      cell(e.meds.join(', ')),
                      for (final a in allergens) pollen(e.pollen[a.id]),
                      cell(e.note),
                    ],
                  ),
              ],
            ),
          pw.SizedBox(height: 10),
          pw.Wrap(
            runSpacing: 4,
            children: [
              small('Sintomi:  '),
              for (var i = 0; i < 4; i++)
                swatch(palette.symFill[i], '$i ${DiaryEntry.intensityNames[i].toLowerCase()}'),
            ],
          ),
          if (allergens.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            pw.Wrap(
              runSpacing: 4,
              children: [
                small('Pollini:  '),
                for (final l in Level.values)
                  swatch(
                    palette.riskFill[l.index],
                    compact ? '${l.index} ${l.label.toLowerCase()}' : l.label.toLowerCase(),
                  ),
              ],
            ),
          ],
          pw.SizedBox(height: 10),
          small(
            'Intensità: il sintomo peggiore del giorno, da 0 a 3. Punteggio sintomi + farmaci (adattato dal CSMS '
            'EAACI): intensità più farmaci del giorno, antistaminico o collirio 1, cortisone 2. Pollini del giorno: '
            '${_sources(allergens)}; le stime non entrano nei confronti. '
            'I confronti sono correlazioni, non diagnosi.',
          ),
        ],
      ),
    );
    return doc.save();
  }

  static String _sources(List<Allergen> allergens) {
    String names(DataKind k) => Fmt.list([for (final a in allergens.where((a) => a.diaryKind == k)) a.name]);
    final forecast = names(DataKind.forecast);
    final measured = names(DataKind.measured);
    return [
      if (forecast.isNotEmpty) 'previsione Open-Meteo (CAMS) per $forecast',
      if (measured.isNotEmpty) 'misura POLLnet-ISPRA per $measured',
    ].join(', ');
  }

  // --- Marchio ---
  static void _mark(PdfGraphics g, PdfPoint size) {
    final s = size.x / 48;
    double x(double v) => v * s;
    double y(double v) => size.y - v * s;
    const stroke = 3.4;
    g
      ..setStrokeColor(_pine)
      ..setFillColor(_pine)
      ..setLineWidth(stroke * s)
      ..setLineCap(PdfLineCap.round)
      ..drawEllipse(x(24), y(24), x(20 - stroke / 2), x(20 - stroke / 2))
      ..strokePath()
      ..drawEllipse(x(24), y(24), x(11), x(11))
      ..strokePath()
      ..moveTo(x(24), y(24))
      ..lineTo(x(34.2), y(13.8))
      ..strokePath()
      ..drawEllipse(x(24), y(24), x(3.5), x(3.5))
      ..fillPath()
      ..drawEllipse(x(11.3), y(31.4), x(1.8), x(1.8))
      ..fillPath();
  }
}
