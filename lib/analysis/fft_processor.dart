import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

import 'wav_reader.dart';

/// Resultado del calculo de espectro: frecuencias (Hz) y su magnitud
/// correspondiente, ya recortado a la mitad util del espectro (0 a Fs/2).
class SpectrumResult {
  final List<double> frequencies;
  final List<double> magnitudes;
  final double frequencyResolution;
  final double peakFrequency;
  final double peakMagnitude;

  SpectrumResult({
    required this.frequencies,
    required this.magnitudes,
    required this.frequencyResolution,
    required this.peakFrequency,
    required this.peakMagnitude,
  });

  /// Recorta el espectro a un rango de frecuencias [fMin, fMax],
  /// util para mostrar solo 0-1190 Hz como en la Figura 2 de MATLAB.
  SpectrumResult sliceRange(double fMin, double fMax) {
    final freqs = <double>[];
    final mags = <double>[];
    for (int i = 0; i < frequencies.length; i++) {
      if (frequencies[i] >= fMin && frequencies[i] <= fMax) {
        freqs.add(frequencies[i]);
        mags.add(magnitudes[i]);
      }
    }
    double pf = 0, pm = -1;
    for (int i = 0; i < mags.length; i++) {
      if (mags[i] > pm) {
        pm = mags[i];
        pf = freqs[i];
      }
    }
    return SpectrumResult(
      frequencies: freqs,
      magnitudes: mags,
      frequencyResolution: frequencyResolution,
      peakFrequency: pf,
      peakMagnitude: pm,
    );
  }
}

/// Puerto a Dart de la logica de `compute_fft.m`:
/// ventana de Hann (100 ms) + zero-padding + FFT + magnitud,
/// con el mismo factor de escala sqrt(2*pi) usado en el script original
/// para mantener consistencia con las mediciones previas en MATLAB.
class FftProcessor {
  static const double longWindowSeconds = 0.4;
  static const double _longWindowFadeIn = 0.002;

  /// Indice de la muestra donde empieza el golpe: busca el pico mas fuerte
  /// de la grabacion, retrocede hasta 20 ms y devuelve la primera muestra
  /// que llega al 10% de ese pico. Asi el toque en "Grabar" o el ruido de
  /// la sala no disparan el analisis antes del golpe real.
  /// Si toda la grabacion esta por debajo de [ythreshold], devuelve 0.
  static int findHitStart(
    List<double> samples,
    int sampleRate, {
    double ythreshold = 0.01,
  }) {
    int peakIndex = 0;
    double peak = 0.0;
    for (int i = 0; i < samples.length; i++) {
      final a = samples[i].abs();
      if (a > peak) {
        peak = a;
        peakIndex = i;
      }
    }
    if (peak <= ythreshold) return 0;

    final from = math.max(0, peakIndex - (0.02 * sampleRate).round());
    for (int i = from; i < peakIndex; i++) {
      if (samples[i].abs() >= 0.1 * peak) return i;
    }
    return peakIndex;
  }

  /// nfft: numero de muestras de la FFT (con zero-padding). 65536 (2^16)
  /// por defecto, igual que en el script de MATLAB.
  /// thannSeconds: duracion de la ventana de Hann aplicada al inicio
  /// de la grabacion (100 ms por defecto, igual que en MATLAB).
  /// longWindow: 400 ms (por defecto) en vez de [thannSeconds]. Sube en
  /// 2 ms, para no crear agudos falsos, y baja suavemente hasta cero;
  /// separa mejor los modos que estan muy juntos. Las amplitudes no son
  /// comparables con las de 100 ms.
  static SpectrumResult computeSpectrum(
    WavData wav, {
    int nfft = 65536,
    double thannSeconds = 0.1,
    double ythreshold = 0.01,
    bool longWindow = true,
  }) {
    final fs = wav.sampleRate.toDouble();
    final allSamples = wav.samples;

    // 0. Empezar el analisis en el golpe (ver findHitStart).
    final y = allSamples.sublist(
      findHitStart(allSamples, wav.sampleRate, ythreshold: ythreshold),
    );
    final n = y.length;

    // 1. Ventana de Hann aplicada solo durante los primeros `thannSeconds`,
    //    el resto de la senal queda a cero (igual que en MATLAB:
    //    hw = 0.5*(1-cos(2*pi*t/Thann)).*(t<Thann)).
    final yw = Float64List(n);
    for (int i = 0; i < n; i++) {
      final t = i / fs;
      if (longWindow) {
        if (t < longWindowSeconds) {
          double hw = 0.5 * (1 + math.cos(math.pi * t / longWindowSeconds));
          if (t < _longWindowFadeIn) {
            hw *= 0.5 * (1 - math.cos(math.pi * t / _longWindowFadeIn));
          }
          yw[i] = y[i] * hw;
        } else {
          yw[i] = 0.0;
        }
      } else if (t < thannSeconds) {
        final hw = 0.5 * (1 - math.cos(2 * math.pi * t / thannSeconds));
        yw[i] = y[i] * hw;
      } else {
        yw[i] = 0.0;
      }
    }

    // 2. Eliminar la componente DC (resta de la media), igual que en MATLAB.
    double mean = 0.0;
    for (final v in yw) {
      mean += v;
    }
    mean /= n;
    for (int i = 0; i < n; i++) {
      yw[i] -= mean;
    }

    // 3. Zero-padding hasta `nfft` muestras (o truncado si la grabacion
    //    fuese mas larga que nfft, caso poco probable aqui).
    final padded = Float64List(nfft);
    final copyLen = math.min(n, nfft);
    for (int i = 0; i < copyLen; i++) {
      padded[i] = yw[i];
    }

    // 4. FFT
    final fft = FFT(nfft);
    final freqDomain = fft.realFft(padded);

    // 5. Magnitud: 2*abs(Y) * sqrt(2*pi), igual que en MATLAB.
    //    discardConjugates() se queda solo con la mitad util del espectro
    //    (0 a Fs/2), equivalente a Y(1:nfft/2+1) en MATLAB.
    final half = freqDomain.discardConjugates();
    final rawMagnitudes = half.magnitudes();
    final scale = 2.0 * math.sqrt(2 * math.pi);

    final magnitudes = List<double>.filled(rawMagnitudes.length, 0.0);
    final frequencies = List<double>.filled(rawMagnitudes.length, 0.0);
    final freqResolution = fs / nfft;

    double peakMag = -1;
    double peakFreq = 0;
    for (int k = 0; k < rawMagnitudes.length; k++) {
      magnitudes[k] = rawMagnitudes[k] * scale;
      frequencies[k] = k * freqResolution;
      if (magnitudes[k] > peakMag) {
        peakMag = magnitudes[k];
        peakFreq = frequencies[k];
      }
    }

    return SpectrumResult(
      frequencies: frequencies,
      magnitudes: magnitudes,
      frequencyResolution: freqResolution,
      peakFrequency: peakFreq,
      peakMagnitude: peakMag,
    );
  }
}
