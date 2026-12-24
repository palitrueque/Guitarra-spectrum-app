import 'package:flutter/material.dart';

import 'fft_processor.dart';

/// Los tres modos principales de una guitarra terminada.
enum BodyMode {
  air('Aire', Color(0xFFD84315)),
  top('Tapa', Color(0xFF00796B)),
  back('Fondo', Color(0xFF8E24AA));

  final String label;
  final Color color;

  const BodyMode(this.label, this.color);
}

/// Propone que pico es aire, tapa y fondo. Es solo un punto de partida:
/// el usuario puede cambiarlo en la pantalla del espectro.
class BodyModeDetector {
  /// Devuelve el indice de cada modo dentro de [spectrum]. Un modo no
  /// aparece si no hay ningun pico claro en su zona.
  ///
  /// - Aire: el pico mas alto entre 75 y 135 Hz.
  /// - Tapa y fondo: los dos picos mas altos entre 140 y 300 Hz; el de
  ///   menor frecuencia es la tapa. Si solo hay uno, es la tapa.
  static Map<BodyMode, int> detect(SpectrumResult spectrum) {
    final f = spectrum.frequencies;
    final mag = spectrum.magnitudes;

    double reference = 0;
    for (int i = 0; i < f.length; i++) {
      if (f[i] >= 60 && f[i] <= 500 && mag[i] > reference) reference = mag[i];
    }
    if (reference <= 0) return {};

    int? air;
    final upper = <int>[];
    for (int i = 1; i < mag.length - 1; i++) {
      if (f[i] < 75) continue;
      if (f[i] > 300) break;
      final isPeak = mag[i] > mag[i - 1] && mag[i] >= mag[i + 1];
      // Por debajo del 5% (-26 dB) del pico mas alto no se considera modo.
      if (!isPeak || mag[i] < 0.05 * reference) continue;
      if (f[i] <= 135) {
        if (air == null || mag[i] > mag[air]) air = i;
      } else if (f[i] >= 140) {
        upper.add(i);
      }
    }

    upper.sort((a, b) => mag[b].compareTo(mag[a]));
    final body = upper.take(2).toList()..sort();

    return {
      if (air != null) BodyMode.air: air,
      if (body.isNotEmpty) BodyMode.top: body[0],
      if (body.length > 1) BodyMode.back: body[1],
    };
  }
}

/// Coloca en un espectro las marcas guardadas (en Hz): cada una en el pico
/// mas cercano, porque la frecuencia cambia un poco con la ventana.
Map<BodyMode, int> modesFromFrequencies(
  SpectrumResult spectrum,
  Map<BodyMode, double> frequencies,
) {
  final mag = spectrum.magnitudes;
  if (mag.isEmpty) return {};

  int nearestPeak(double f) {
    int i = ((f - spectrum.frequencies.first) / spectrum.frequencyResolution)
        .round()
        .clamp(0, mag.length - 1);
    while (true) {
      final left = i > 0 ? mag[i - 1] : -1.0;
      final right = i < mag.length - 1 ? mag[i + 1] : -1.0;
      if (left <= mag[i] && right <= mag[i]) return i;
      i += right >= left ? 1 : -1;
    }
  }

  return {for (final e in frequencies.entries) e.key: nearestPeak(e.value)};
}

/// Punto ya colocado en pixeles, listo para dibujar.
class ModeMarker {
  final BodyMode mode;
  final Offset point;
  final String frequencyText;

  const ModeMarker({
    required this.mode,
    required this.point,
    required this.frequencyText,
  });
}

/// Dibuja sobre el grafico las etiquetas de aire, tapa y fondo, cada una
/// unida a su pico con una linea. Si dos quedan muy juntas, la segunda
/// baja un escalon para que no se tapen.
class ModeMarkersPainter extends CustomPainter {
  static const double labelWidth = 66;
  static const double labelHeight = 34;
  static const double laneHeight = labelHeight + 4;

  final List<ModeMarker> markers; // de menor a mayor frecuencia
  final Color background;

  ModeMarkersPainter({required this.markers, required this.background});

  /// Escalon de cada etiqueta segun la posicion horizontal de su pico.
  static List<int> assignLanes(List<double> xs, double left, double right) {
    final laneEnds = <double>[];
    final lanes = <int>[];
    for (final x in xs) {
      final start = labelLeft(x, left, right);
      int lane = laneEnds.indexWhere((end) => start >= end + 4);
      if (lane < 0) {
        lane = laneEnds.length;
        laneEnds.add(0);
      }
      laneEnds[lane] = start + labelWidth;
      lanes.add(lane);
    }
    return lanes;
  }

  static double labelLeft(double x, double left, double right) {
    final maxLeft = right - labelWidth;
    if (maxLeft <= left) return left;
    return (x - labelWidth / 2).clamp(left, maxLeft).toDouble();
  }

  @override
  void paint(Canvas canvas, Size size) {
    // size es la zona de dibujo del grafico, sin los ejes.
    final lanes = assignLanes(
      [for (final m in markers) m.point.dx],
      0,
      size.width,
    );

    // Primero todas las lineas y puntos; las etiquetas van encima.
    for (int i = 0; i < markers.length; i++) {
      final m = markers[i];
      final labelBottom = 2 + lanes[i] * laneHeight + labelHeight;
      canvas.drawLine(
        Offset(m.point.dx, labelBottom),
        m.point,
        Paint()
          ..color = m.mode.color
          ..strokeWidth = 1.2,
      );
      canvas.drawCircle(
        m.point,
        9,
        Paint()..color = m.mode.color.withAlpha(60),
      );
      canvas.drawCircle(m.point, 5, Paint()..color = m.mode.color);
      canvas.drawCircle(m.point, 2.5, Paint()..color = Colors.white);
    }

    for (int i = 0; i < markers.length; i++) {
      final m = markers[i];
      final rect = Rect.fromLTWH(
        labelLeft(m.point.dx, 0, size.width),
        2 + lanes[i] * laneHeight,
        labelWidth,
        labelHeight,
      );
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
      canvas.drawRRect(rrect, Paint()..color = background);
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = m.mode.color,
      );
      final text = TextPainter(
        text: TextSpan(
          style: TextStyle(color: m.mode.color, fontSize: 11),
          children: [
            TextSpan(text: '${m.mode.label}\n'),
            TextSpan(
              text: m.frequencyText,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(minWidth: labelWidth, maxWidth: labelWidth);
      text.paint(
        canvas,
        Offset(rect.left, rect.top + (labelHeight - text.height) / 2),
      );
    }
  }

  @override
  bool shouldRepaint(ModeMarkersPainter oldDelegate) => true;
}
