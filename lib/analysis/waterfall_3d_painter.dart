import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'waterfall_processor.dart';

/// Superficie lista para dibujar: el rango de frecuencias visible reducido
/// a unas pocas columnas. Cada columna guarda el valor mas alto de su
/// tramo, para no perder ningun pico.
class WaterfallGrid {
  final double fMin;
  final double fMax;
  final List<double> times;
  final List<List<double>> rows; // [tiempo][columna], de 0 a 1

  WaterfallGrid._(this.fMin, this.fMax, this.times, this.rows);

  /// [reference]: magnitud que corresponde a 1 (ver [maxIn]).
  factory WaterfallGrid.build(
    WaterfallResult result, {
    required double fMin,
    required double fMax,
    required int columns,
    required double reference,
  }) {
    final resolution = result.frequencies[1] - result.frequencies[0];
    final last = result.frequencies.length - 1;
    final step = (fMax - fMin) / (columns - 1);

    final rows = <List<double>>[];
    for (final mags in result.magnitudes) {
      final row = List<double>.filled(columns, 0);
      for (int c = 0; c < columns; c++) {
        final f = fMin + c * step;
        final a = ((f - step / 2) / resolution).round().clamp(0, last);
        final b = ((f + step / 2) / resolution).round().clamp(a, last);
        double m = 0;
        for (int i = a; i <= b; i++) {
          if (mags[i] > m) m = mags[i];
        }
        row[c] = m / reference;
      }
      rows.add(row);
    }
    return WaterfallGrid._(fMin, fMax, result.times, rows);
  }

  /// Magnitud mas alta entre [fMin] y [fMax]. No cuenta por debajo de 50 Hz,
  /// donde solo hay ruido.
  static double maxIn(WaterfallResult result, double fMin, double fMax) {
    final from = math.max(50.0, fMin);
    double m = 0;
    for (final row in result.magnitudes) {
      for (int i = 0; i < row.length; i++) {
        final f = result.frequencies[i];
        if (f < from) continue;
        if (f > fMax) break;
        if (row[i] > m) m = row[i];
      }
    }
    return m > 0 ? m : 1;
  }
}

/// Caida de un modo (aire, tapa o fondo) a lo largo del tiempo.
class WaterfallTrace {
  final double frequency;
  final Color color;
  final List<double> values; // de 0 a 1, uno por instante

  const WaterfallTrace({
    required this.frequency,
    required this.color,
    required this.values,
  });
}

/// Waterfall en 3D, visto desde el angulo [yaw] (giro) y [pitch] (altura).
/// Con [yaw] 0 se ven las frecuencias de frente; con 90 grados, el tiempo.
class Waterfall3DPainter extends CustomPainter {
  static const double dbRange = 50; // dB desde el maximo hasta el suelo

  final WaterfallGrid grid;
  final List<WaterfallTrace> traces;
  final double yaw;
  final double pitch;
  final double zoom;
  final Offset pan;
  final bool useDb;
  final Color lineColor;
  final Color surfaceColor;
  final Color textColor;

  Waterfall3DPainter({
    required this.grid,
    required this.traces,
    required this.yaw,
    required this.pitch,
    required this.zoom,
    required this.pan,
    required this.useDb,
    required this.lineColor,
    required this.surfaceColor,
    required this.textColor,
  });

  double _height(double value) {
    if (!useDb) return value.clamp(0.0, 1.0).toDouble();
    if (value <= 0) return 0;
    final db = 20 * math.log(value) / math.ln10;
    return (1 + db / dbRange).clamp(0.0, 1.0).toDouble();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);

    final cosY = math.cos(yaw);
    final sinY = math.sin(yaw);
    final cosP = math.cos(pitch);
    final sinP = math.sin(pitch);
    final floorScale = size.width / 2.95 * zoom;
    final heightScale =
        math.min(size.height * 0.5, size.width * 0.9) * zoom;
    final origin = Offset(
      size.width / 2 + pan.dx,
      size.height / 2 + heightScale * cosP / 2 + pan.dy,
    );

    // x: frecuencia (-1 a 1); y: altura (0 a 1); z: tiempo (golpe al fondo).
    Offset project(double x, double y, double z) {
      final sideways = x * cosY + z * sinY;
      final depth = -x * sinY + z * cosY;
      return origin +
          Offset(
            sideways * floorScale,
            depth * sinP * floorScale - y * cosP * heightScale,
          );
    }

    final tMax = math.max(grid.times.last, 0.001);
    double xOf(double f) =>
        (f - grid.fMin) / (grid.fMax - grid.fMin) * 2 - 1;
    double zOf(double t) => t / tMax * 1.5 - 0.75;

    // Suelo con las lineas de los ejes.
    final span = grid.fMax - grid.fMin;
    final fStep = span > 600 ? 200.0 : 100.0;
    const tStep = 0.2;
    final gridPaint = Paint()
      ..color = textColor.withAlpha(70)
      ..strokeWidth = 0.7;
    final firstTick = (grid.fMin / fStep).ceil() * fStep;
    for (double f = firstTick; f <= grid.fMax; f += fStep) {
      canvas.drawLine(
          project(xOf(f), 0, -0.75), project(xOf(f), 0, 0.75), gridPaint);
    }
    for (double t = 0; t <= tMax + 1e-6; t += tStep / 2) {
      canvas.drawLine(
          project(-1, 0, zOf(t)), project(1, 0, zOf(t)), gridPaint);
    }

    // Del fondo (el golpe) hacia delante: lo cercano tapa lo lejano.
    final fill = Paint()..color = surfaceColor.withAlpha(210);
    final nTime = grid.rows.length;
    for (int k = 0; k < nTime; k++) {
      final row = grid.rows[k];
      final z = zOf(grid.times[k]);
      final line = Path();
      for (int c = 0; c < row.length; c++) {
        final p = project(c / (row.length - 1) * 2 - 1, _height(row[c]), z);
        if (c == 0) {
          line.moveTo(p.dx, p.dy);
        } else {
          line.lineTo(p.dx, p.dy);
        }
      }
      final right = project(1, 0, z);
      final left = project(-1, 0, z);
      final area = Path.from(line)
        ..lineTo(right.dx, right.dy)
        ..lineTo(left.dx, left.dy)
        ..close();
      canvas.drawPath(area, fill);
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = lineColor.withAlpha(255 - (150 * k / nTime).round()),
      );
    }

    // Caida de aire, tapa y fondo, siempre visible por encima.
    for (final trace in traces) {
      final path = Path();
      for (int k = 0; k < trace.values.length; k++) {
        final p = project(
          xOf(trace.frequency),
          _height(trace.values[k]),
          zOf(grid.times[k]),
        );
        if (k == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 2.6
          ..color = trace.color,
      );
    }

    // Numeros de los ejes; se esconden cuando su eje se ve de punta.
    if (cosY.abs() > 0.3) {
      for (double f = firstTick; f <= grid.fMax; f += fStep) {
        _text(canvas, size, '${f.toInt()}',
            project(xOf(f), 0, 0.75) + const Offset(0, 10));
      }
    }
    if (sinY.abs() > 0.25) {
      final side = sinY > 0 ? 1.0 : -1.0;
      final offset =
          cosY.abs() > 0.3 ? Offset(24 * side, 2) : const Offset(0, 10);
      for (double t = 0; t <= tMax + 1e-6; t += tStep) {
        _text(canvas, size, '${(t * 1000).round()} ms',
            project(side, 0, zOf(t)) + offset);
      }
    }
  }

  void _text(Canvas canvas, Size size, String text, Offset center) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: textColor, fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // Los numeros del borde se meten hacia dentro si no caben.
    double x = center.dx - painter.width / 2;
    if (center.dx >= 0 && center.dx <= size.width) {
      x = math.max(0.0, math.min(x, size.width - painter.width));
    }
    painter.paint(canvas, Offset(x, center.dy - painter.height / 2));
  }

  @override
  bool shouldRepaint(Waterfall3DPainter oldDelegate) => true;
}
