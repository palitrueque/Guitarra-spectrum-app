import 'dart:math' as math;

import 'fft_processor.dart';
import 'multi_hit.dart';
import 'wav_reader.dart';

/// Factor Q medido por como se apaga cada modo, no por la anchura del
/// pico. Con la ventana de 100 ms del espectro, la anchura la marca la
/// propia ventana y el Q sale casi igual para todas las guitarras.
///
/// Se sigue el nivel de una sola frecuencia con ventanas de Hann de
/// 200 ms que avanzan 4 ms, y se ajusta una recta a su caida en dB. Esa
/// ventana separa modos a unos 10 Hz; si con ella no se puede medir, se
/// prueba con 100 ms:
/// Q = 27,2875 · f / (caida en dB por segundo).
class DecayQ {
  static const List<double> _windowsS = [0.2, 0.1];
  static const double _stepS = 0.004;
  static const double _skipS = 0.008; // contacto del golpe
  static const double _searchS = 0.06; // zona donde buscar el maximo
  static const double _maxDropDb = 25; // caida que se usa en el ajuste
  static const double _noiseMarginDb = 8;
  static const double _minDropDb = 8;
  static const int _minPoints = 6;
  static const double _minR2 = 0.95;

  /// Inicio de cada golpe de la grabacion (al menos uno).
  static List<int> hitStarts(WavData wav) {
    final starts = MultiHitAnalyzer.detectHits(wav.samples, wav.sampleRate);
    if (starts.isNotEmpty) return starts;
    return [FftProcessor.findHitStart(wav.samples, wav.sampleRate)];
  }

  /// Mediana del Q de todos los golpes en los que se puede medir. Null si
  /// en ninguno la caida es limpia (ruido, golpes muy seguidos, dos modos
  /// casi juntos...).
  static double? compute(WavData wav, List<int> starts, double frequency) {
    final values = <double>[];
    for (int h = 0; h < starts.length; h++) {
      final end = h + 1 < starts.length ? starts[h + 1] : wav.samples.length;
      for (final windowS in _windowsS) {
        final q = _forHit(
          wav.samples,
          wav.sampleRate,
          starts[h],
          end,
          frequency,
          windowS,
        );
        if (q != null) {
          values.add(q);
          break;
        }
      }
    }
    if (values.isEmpty) return null;
    values.sort();
    final mid = values.length ~/ 2;
    return values.length.isOdd
        ? values[mid]
        : (values[mid - 1] + values[mid]) / 2;
  }

  static double? _forHit(
    List<double> samples,
    int sampleRate,
    int start,
    int end,
    double frequency,
    double windowS,
  ) {
    if (frequency <= 0) return null;
    final length = (windowS * sampleRate).round();
    final step = (_stepS * sampleRate).round();
    final first = start + (_skipS * sampleRate).round();
    // Como mucho 1,5 s de cada golpe.
    final limit = math.min(end, start + (1.5 * sampleRate).round());
    final frames = (limit - length - first) ~/ step;
    final searchFrames = (_searchS / _stepS).round();
    if (frames < searchFrames + 10) return null;

    final cosTable = List<double>.filled(length, 0);
    final sinTable = List<double>.filled(length, 0);
    for (int i = 0; i < length; i++) {
      final window = 0.5 * (1 - math.cos(2 * math.pi * i / length));
      final phase = 2 * math.pi * frequency * i / sampleRate;
      cosTable[i] = window * math.cos(phase);
      sinTable[i] = window * math.sin(phase);
    }

    double levelDb(int frame) {
      final offset = first + frame * step;
      double re = 0;
      double im = 0;
      for (int i = 0; i < length; i++) {
        final s = samples[offset + i];
        re += s * cosTable[i];
        im += s * sinTable[i];
      }
      return 10 * math.log(re * re + im * im + 1e-20) / math.ln10;
    }

    // Ruido de fondo: nivel de los ultimos instantes antes del final.
    final tail = [for (int i = frames - 10; i < frames; i++) levelDb(i)]
      ..sort();
    final noise = tail[tail.length ~/ 2];

    final levels = [for (int i = 0; i < searchFrames; i++) levelDb(i)];
    int peak = 0;
    for (int i = 1; i < levels.length; i++) {
      if (levels[i] > levels[peak]) peak = i;
    }
    final floor =
        math.max(levels[peak] - _maxDropDb, noise + _noiseMarginDb);
    if (levels[peak] - floor < _minDropDb) return null;

    final xs = <double>[];
    final ys = <double>[];
    for (int i = peak; i < frames; i++) {
      final level = i < levels.length ? levels[i] : levelDb(i);
      if (level <= floor) break;
      xs.add(i * _stepS);
      ys.add(level);
    }
    if (xs.length < _minPoints) return null;

    final n = xs.length;
    final meanX = xs.reduce((a, b) => a + b) / n;
    final meanY = ys.reduce((a, b) => a + b) / n;
    double sxx = 0;
    double sxy = 0;
    double syy = 0;
    for (int i = 0; i < n; i++) {
      final dx = xs[i] - meanX;
      final dy = ys[i] - meanY;
      sxx += dx * dx;
      sxy += dx * dy;
      syy += dy * dy;
    }
    if (sxx <= 0 || syy <= 0) return null;
    final slope = sxy / sxx; // dB por segundo
    final r2 = sxy * sxy / (sxx * syy);
    if (slope >= 0 || r2 < _minR2) return null;
    return 27.2875 * frequency / -slope;
  }
}
