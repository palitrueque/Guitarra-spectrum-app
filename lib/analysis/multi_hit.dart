import 'dart:math' as math;

import 'fft_processor.dart';
import 'wav_reader.dart';

/// Frecuencia medida en un golpe concreto.
class HitPeak {
  final int hitNumber; // 1, 2, 3...
  final double frequency;
  final bool discarded; // true si se aleja demasiado de la mediana

  HitPeak({
    required this.hitNumber,
    required this.frequency,
    required this.discarded,
  });
}

/// Estadistica de un pico a traves de todos los golpes.
class PeakStats {
  final List<HitPeak> hits;
  final double mean;
  final double stdDev;
  final int usedCount;

  PeakStats({
    required this.hits,
    required this.mean,
    required this.stdDev,
    required this.usedCount,
  });
}

/// Resultado de analizar una grabacion con varios golpes.
class MultiHitResult {
  final int hitCount;
  final List<double> frequencies; // eje de frecuencias (rango mostrado)
  final List<double> averageMagnitudes; // espectro medio
  final List<List<double>> hitMagnitudes; // espectro de cada golpe
  final double frequencyResolution;

  MultiHitResult({
    required this.hitCount,
    required this.frequencies,
    required this.averageMagnitudes,
    required this.hitMagnitudes,
    required this.frequencyResolution,
  });

  /// Indice del pico mas alto del espectro medio.
  int get strongestPeakIndex {
    int best = 0;
    for (int i = 1; i < averageMagnitudes.length; i++) {
      if (averageMagnitudes[i] > averageMagnitudes[best]) best = i;
    }
    return best;
  }

  /// Igual que [strongestPeakIndex], pero solo entre [fMin] y [fMax].
  /// Null si no hay ningun pico en esa zona.
  int? strongestPeakIn(double fMin, double fMax) {
    final mag = averageMagnitudes;
    int? best;
    for (int i = 1; i < mag.length - 1; i++) {
      if (frequencies[i] < fMin || frequencies[i] > fMax) continue;
      final isPeak = mag[i] > mag[i - 1] && mag[i] >= mag[i + 1];
      if (isPeak && (best == null || mag[i] > mag[best])) best = i;
    }
    return best;
  }

  /// Sube desde [fromIndex] hasta el maximo local mas cercano del
  /// espectro medio (igual que al tocar la grafica del espectro).
  int snapToPeak(int fromIndex) {
    final mag = averageMagnitudes;
    int idx = fromIndex.clamp(0, mag.length - 1);
    while (true) {
      final leftHigher = idx > 0 && mag[idx - 1] > mag[idx];
      final rightHigher = idx < mag.length - 1 && mag[idx + 1] > mag[idx];
      if (!leftHigher && !rightHigher) break;
      if (rightHigher && (!leftHigher || mag[idx + 1] >= mag[idx - 1])) {
        idx++;
      } else {
        idx--;
      }
    }
    return idx;
  }

  /// Limite de busqueda desde [peakIndex] en la direccion [dir] (-1 o 1):
  /// [maxBins] bins, o el punto mas bajo antes de otro pico del espectro
  /// medio que tenga al menos el 25% de su altura.
  int _valleyBefore(int peakIndex, int dir, int maxBins) {
    final mag = averageMagnitudes;
    int lowest = peakIndex;
    // Se mira hasta el doble de lejos: un pico justo fuera de la ventana
    // tambien estorba, porque su ladera entra en ella.
    for (int n = 1; n <= 2 * maxBins; n++) {
      final i = peakIndex + dir * n;
      if (i < 1 || i > mag.length - 2) break;
      if (mag[i] < mag[lowest]) lowest = i;
      final isPeak = mag[i] > mag[i - 1] && mag[i] >= mag[i + 1];
      // Un rizado pequeno junto al pico no cuenta: tiene que haber un
      // valle de verdad entre los dos.
      if (isPeak &&
          mag[i] >= 0.25 * mag[peakIndex] &&
          mag[lowest] < 0.95 * math.min(mag[i], mag[peakIndex])) {
        return (lowest - peakIndex).abs() < maxBins
            ? lowest
            : peakIndex + dir * maxBins;
      }
    }
    return peakIndex + dir * maxBins;
  }

  /// Frecuencia de cada golpe alrededor del pico elegido [peakIndex]
  /// del espectro medio, con interpolacion parabolica, y su media.
  /// Los golpes que se alejan mas de un 3% de la mediana se descartan.
  PeakStats statsForPeak(int peakIndex) {
    final f0 = frequencies[peakIndex];
    // Ventana de busqueda: ±8% de la frecuencia (minimo 3 Hz)
    final halfWidthHz = math.max(3.0, 0.08 * f0);
    final halfBins = math.max(2, (halfWidthHz / frequencyResolution).round());

    // Si hay otro pico importante dentro de esa ventana, se corta en el
    // valle que los separa: si no, se mediria el pico vecino.
    final from = _valleyBefore(peakIndex, -1, halfBins);
    final to = _valleyBefore(peakIndex, 1, halfBins);

    final freqs = <double>[];
    for (final mags in hitMagnitudes) {
      final lo = math.max(1, from);
      final hi = math.min(mags.length - 2, to);
      int k = lo;
      for (int i = lo; i <= hi; i++) {
        if (mags[i] > mags[k]) k = i;
      }
      freqs.add(_interpolatedFrequency(mags, k));
    }

    final sorted = [...freqs]..sort();
    final median = sorted.length.isOdd
        ? sorted[sorted.length ~/ 2]
        : (sorted[sorted.length ~/ 2 - 1] + sorted[sorted.length ~/ 2]) / 2;

    final hits = <HitPeak>[];
    final kept = <double>[];
    for (int i = 0; i < freqs.length; i++) {
      final discard = (freqs[i] - median).abs() > 0.03 * median;
      hits.add(HitPeak(
        hitNumber: i + 1,
        frequency: freqs[i],
        discarded: discard,
      ));
      if (!discard) kept.add(freqs[i]);
    }

    final mean = kept.reduce((a, b) => a + b) / kept.length;
    double variance = 0;
    if (kept.length > 1) {
      for (final f in kept) {
        variance += (f - mean) * (f - mean);
      }
      variance /= (kept.length - 1);
    }

    return PeakStats(
      hits: hits,
      mean: mean,
      stdDev: math.sqrt(variance),
      usedCount: kept.length,
    );
  }

  /// Interpolacion parabolica (sobre el logaritmo de la magnitud) para
  /// afinar la frecuencia del pico por debajo de la resolucion de la FFT.
  double _interpolatedFrequency(List<double> mags, int k) {
    final f = frequencies[k];
    if (k <= 0 || k >= mags.length - 1) return f;
    const eps = 1e-12;
    final a = math.log(mags[k - 1] + eps);
    final b = math.log(mags[k] + eps);
    final c = math.log(mags[k + 1] + eps);
    final denom = a - 2 * b + c;
    if (denom == 0) return f;
    final double delta =
        (0.5 * (a - c) / denom).clamp(-0.5, 0.5).toDouble();
    return f + delta * frequencyResolution;
  }
}

/// Analisis de una grabacion con varios golpes: detecta cada golpe,
/// calcula su espectro con [FftProcessor.computeSpectrum] (el mismo
/// metodo que el resto de la app) y promedia los espectros.
class MultiHitAnalyzer {
  /// Detecta el inicio de cada golpe (en muestras).
  /// Trabaja con la envolvente en bloques de 10 ms: un golpe es un bloque
  /// que supera el 20% del maximo de la grabacion y es al menos 2,5 veces
  /// mas fuerte que los 50 ms anteriores. Entre golpes, minimo [minGapS].
  static List<int> detectHits(
    List<double> samples,
    int sampleRate, {
    double minGapS = 0.4,
  }) {
    final block = math.max(1, (0.01 * sampleRate).round());
    final nBlocks = samples.length ~/ block;
    if (nBlocks == 0) return [];

    final env = List<double>.filled(nBlocks, 0.0);
    double globalMax = 0;
    for (int b = 0; b < nBlocks; b++) {
      double m = 0;
      for (int i = b * block; i < (b + 1) * block; i++) {
        final a = samples[i].abs();
        if (a > m) m = a;
      }
      env[b] = m;
      if (m > globalMax) globalMax = m;
    }
    if (globalMax <= 0.01) return [];

    final threshold = 0.2 * globalMax;
    final gapBlocks = (minGapS / 0.01).round();
    final starts = <int>[];

    int b = 0;
    while (b < nBlocks) {
      if (env[b] >= threshold) {
        double before = 0;
        for (int j = math.max(0, b - 5); j < b; j++) {
          if (env[j] > before) before = env[j];
        }
        if (env[b] >= 2.5 * before) {
          // Pico del golpe en los 30 ms siguientes
          final from = b * block;
          final to = math.min(samples.length, (b + 3) * block);
          int peakIdx = from;
          for (int i = from; i < to; i++) {
            if (samples[i].abs() > samples[peakIdx].abs()) peakIdx = i;
          }
          final peak = samples[peakIdx].abs();
          // Inicio: retrocede hasta 20 ms buscando el 10% del pico
          int start = peakIdx;
          final back = math.max(0, peakIdx - (0.02 * sampleRate).round());
          for (int i = back; i < peakIdx; i++) {
            if (samples[i].abs() >= 0.1 * peak) {
              start = i;
              break;
            }
          }
          starts.add(start);
          b += gapBlocks;
          continue;
        }
      }
      b++;
    }
    return starts;
  }

  /// Devuelve null si no se detecta ningun golpe.
  static MultiHitResult? analyze(
    WavData wav, {
    int nfft = 65536,
    double fMin = 20,
    double fMax = 400,
    bool longWindow = false,
  }) {
    final samples = wav.samples;
    final starts = detectHits(samples, wav.sampleRate);
    if (starts.isEmpty) return null;

    final hitSpectra = <SpectrumResult>[];
    for (int h = 0; h < starts.length; h++) {
      final start = starts[h];
      final end = h + 1 < starts.length ? starts[h + 1] : samples.length;
      if (end - start < 16) continue;
      final segment = WavData(
        samples: samples.sublist(start, end),
        sampleRate: wav.sampleRate,
        numChannels: wav.numChannels,
        numChannelsRaw: wav.numChannelsRaw,
        bitsPerSample: wav.bitsPerSample,
        audioFormat: wav.audioFormat,
      );
      hitSpectra.add(
        FftProcessor.computeSpectrum(
          segment,
          nfft: nfft,
          longWindow: longWindow,
        ).sliceRange(fMin, fMax),
      );
    }
    if (hitSpectra.isEmpty) return null;

    final len = hitSpectra.first.magnitudes.length;
    final avg = List<double>.filled(len, 0.0);
    for (final s in hitSpectra) {
      for (int i = 0; i < len; i++) {
        avg[i] += s.magnitudes[i];
      }
    }
    for (int i = 0; i < len; i++) {
      avg[i] /= hitSpectra.length;
    }

    return MultiHitResult(
      hitCount: hitSpectra.length,
      frequencies: hitSpectra.first.frequencies,
      averageMagnitudes: avg,
      hitMagnitudes: [for (final s in hitSpectra) s.magnitudes],
      frequencyResolution: hitSpectra.first.frequencyResolution,
    );
  }
}
