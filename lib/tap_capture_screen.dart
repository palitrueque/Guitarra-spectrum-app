import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import 'analysis/multi_hit.dart';
import 'analysis/pinch_zoom.dart';
import 'analysis/wav_reader.dart';
import 'tap_record_info.dart';
import 'wood_model.dart';
import 'wood_storage.dart';

/// Modo de vibracion de la placa que se va a medir.
enum PlateMode { longitudinal, cross, twist, monopole }

/// Lo que devuelve la pantalla: la frecuencia elegida y, si se guarda, la
/// grabacion de los golpes.
class TapCaptureResult {
  final double frequency;
  final TapRecord? record;

  const TapCaptureResult(this.frequency, this.record);
}

/// Pantalla para medir un modo de la placa con varios golpes:
/// muestra donde sujetar y golpear, graba, promedia los espectros y
/// devuelve (Navigator.pop) la frecuencia media elegida.
class TapCaptureScreen extends StatefulWidget {
  final PlateMode mode;
  final double? panelLengthMm;
  final double? panelWidthMm;
  final double? panelThicknessMm;
  final double? massG;
  final double maxFrequency; // limite superior del espectro (Hz)
  final bool keepRecording; // guardar la grabacion al usar la frecuencia
  final TapRecord? savedTap; // grabacion guardada que se vuelve a abrir

  const TapCaptureScreen({
    super.key,
    required this.mode,
    this.panelLengthMm,
    this.panelWidthMm,
    this.panelThicknessMm,
    this.massG,
    this.maxFrequency = 400,
    this.keepRecording = false,
    this.savedTap,
  });

  @override
  State<TapCaptureScreen> createState() => _TapCaptureScreenState();
}

class _TapCaptureScreenState extends State<TapCaptureScreen> {
  // Posicion de las lineas nodales del primer modo de flexion de una
  // placa libre: 22,4% desde cada extremo.
  static const double _nodeRatio = 0.224;

  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _isRecording = false;
  bool _isAnalyzing = false;
  String? _message;
  Duration _elapsed = Duration.zero;
  Timer? _timer;

  MultiHitResult? _result;
  int? _peakIndex;
  PeakStats? _stats;

  // Rango en el que se busca el pico: automatico, pero se puede cambiar.
  static const double _minFrequency = 20;
  late double _maxFrequency;
  late RangeValues _range;
  final TextEditingController _rangeMinCtrl = TextEditingController();
  final TextEditingController _rangeMaxCtrl = TextEditingController();

  // Grabacion que se esta viendo: una nueva (temporal) o la guardada.
  String? _tempPath;
  DateTime? _recordedAt;
  final TextEditingController _noteCtrl = TextEditingController();
  bool _usingSaved = false;
  bool _isClosing = false;

  // Zoom del grafico con dos dedos. Null si no hay zoom.
  double? _zoomMin;
  double? _zoomMax;
  bool _pinching = false;
  bool _scrollLocked = false;

  // Deteccion de golpes en directo (para el contador y la parada
  // automatica). El analisis final se hace igualmente sobre el archivo.
  static const int _maxSeconds = 30;
  static const double _minLevelDb = -40; // nivel minimo de un golpe
  static const double _jumpDb = 8; // subida minima sobre los 100 ms previos
  static const int _minGapMs = 400;
  int _targetHits = 5;
  int _liveHits = 0;
  DateTime? _lastHitTime;
  final List<double> _recentDb = [];
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _autoStopTimer;

  @override
  void initState() {
    super.initState();
    final expected = _expectedRange();
    // Piezas cortas o gruesas pueden sonar por encima del limite normal.
    _maxFrequency = widget.maxFrequency;
    if (expected != null && expected.end * 1.2 > _maxFrequency) {
      _maxFrequency = math.min(5000.0, expected.end * 1.2);
    }
    final start =
        (expected?.start ?? _minFrequency).clamp(_minFrequency, _maxFrequency - 5);
    final end = (expected?.end ?? _maxFrequency).clamp(start + 5, _maxFrequency);
    _range = RangeValues(start.toDouble(), end.toDouble());

    final saved = widget.savedTap;
    if (saved != null) {
      if (saved.rangeMax > _maxFrequency) {
        _maxFrequency = math.min(5000.0, saved.rangeMax);
      }
      final a = saved.rangeMin.clamp(_minFrequency, _maxFrequency).toDouble();
      final b = saved.rangeMax.clamp(a, _maxFrequency).toDouble();
      _range = RangeValues(a, b);
      _recordedAt = saved.date;
      _noteCtrl.text = saved.note;
      _openSaved(saved);
    }
    _syncRangeFields();
  }

  /// Analiza la grabacion guardada, con el pico que se eligio entonces.
  Future<void> _openSaved(TapRecord saved) async {
    _isAnalyzing = true;
    _usingSaved = true;
    final file = await WoodStorage.tapFile(saved.fileName);
    await _analyzeFile(file.path, savedPeak: saved.peak);
  }

  Future<void> _deleteTemp() async {
    final path = _tempPath;
    _tempPath = null;
    if (path == null) return;
    try {
      await File(path).delete();
    } catch (_) {}
  }

  /// Vuelve a la ficha con la frecuencia y guarda la grabacion.
  Future<void> _useFrequency() async {
    final stats = _stats;
    final result = _result;
    final peakIndex = _peakIndex;
    if (stats == null || result == null || peakIndex == null || _isClosing) {
      return;
    }
    _isClosing = true;

    String? fileName;
    if (widget.keepRecording) {
      if (_usingSaved) {
        fileName = widget.savedTap?.fileName;
      } else if (_tempPath != null) {
        try {
          final name = 'taps_${DateTime.now().millisecondsSinceEpoch}.wav';
          final target = await WoodStorage.tapFile(name);
          await File(_tempPath!).copy(target.path);
          fileName = name;
        } catch (_) {
          // Sin espacio, por ejemplo: la frecuencia se usa igualmente.
          fileName = null;
        }
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop(
      TapCaptureResult(
        double.parse(stats.mean.toStringAsFixed(1)),
        fileName == null
            ? null
            : TapRecord(
                fileName: fileName,
                peak: result.frequencies[peakIndex],
                rangeMin: _range.start,
                rangeMax: _range.end,
                recordedAt: _recordedAt,
                note: _noteCtrl.text.trim(),
              ),
      ),
    );
  }

  @override
  void dispose() {
    _rangeMinCtrl.dispose();
    _rangeMaxCtrl.dispose();
    _noteCtrl.dispose();
    _timer?.cancel();
    _autoStopTimer?.cancel();
    _ampSub?.cancel();
    _audioRecorder.dispose();
    _deleteTemp();
    super.dispose();
  }

  String get _title {
    switch (widget.mode) {
      case PlateMode.longitudinal:
        return 'Golpe longitudinal (fL)';
      case PlateMode.cross:
        return 'Golpe transversal (fC)';
      case PlateMode.twist:
        return 'Golpe de torsión (fT)';
      case PlateMode.monopole:
        return 'Monopolo (golpe en el puente)';
    }
  }

  // ---------------------------------------------------------------------
  // Grabacion
  // ---------------------------------------------------------------------

  Future<void> _startRecording() async {
    final status = await Permission.microphone.request();
    if (!status.isGranted || !await _audioRecorder.hasPermission()) {
      setState(() => _message = 'Permiso de micrófono denegado');
      return;
    }

    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/taps_${DateTime.now().millisecondsSinceEpoch}.wav';

    // Misma configuracion que la grabacion normal de la app.
    const config = RecordConfig(
      encoder: AudioEncoder.wav,
      sampleRate: 44100,
      numChannels: 1,
    );
    await _audioRecorder.start(config, path: path);
    await _deleteTemp(); // la prueba anterior, si la habia
    _tempPath = path;
    _usingSaved = false;
    // Grabacion nueva: fecha nueva y nota en blanco.
    _recordedAt = DateTime.now();
    _noteCtrl.clear();

    _elapsed = Duration.zero;
    _liveHits = 0;
    _lastHitTime = null;
    _recentDb.clear();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _elapsed += const Duration(seconds: 1));
      // Seguridad: si no llegan todos los golpes, para igualmente.
      if (_isRecording && _elapsed.inSeconds >= _maxSeconds) {
        _stopAndAnalyze();
      }
    });

    _ampSub?.cancel();
    _ampSub = _audioRecorder
        .onAmplitudeChanged(const Duration(milliseconds: 20))
        .listen(_onAmplitude);

    setState(() {
      _isRecording = true;
      _result = null;
      _stats = null;
      _peakIndex = null;
      _message = null;
    });
  }

  /// Cuenta un golpe cuando el nivel sube de repente: por encima de
  /// [_minLevelDb] y al menos [_jumpDb] sobre el maximo de los 100 ms
  /// anteriores, con [_minGapMs] de separacion entre golpes.
  void _onAmplitude(Amplitude amp) {
    if (!_isRecording) return;
    final db = amp.current;
    final now = DateTime.now();

    double prevMax = -160;
    for (final v in _recentDb) {
      if (v > prevMax) prevMax = v;
    }
    _recentDb.add(db);
    if (_recentDb.length > 5) _recentDb.removeAt(0);

    final farEnough = _lastHitTime == null ||
        now.difference(_lastHitTime!).inMilliseconds >= _minGapMs;
    if (db >= _minLevelDb && db - prevMax >= _jumpDb && farEnough) {
      _lastHitTime = now;
      setState(() => _liveHits++);
      if (_liveHits >= _targetHits && _autoStopTimer == null) {
        // Vibracion: aviso de que ya estan todos los golpes.
        HapticFeedback.vibrate();
        // Espera 1 s para que la ultima vibracion quede grabada.
        _autoStopTimer = Timer(const Duration(seconds: 1), () {
          if (_isRecording) _stopAndAnalyze();
        });
      }
    }
  }

  Future<void> _stopAndAnalyze() async {
    if (!_isRecording) return;
    _isRecording = false;
    _ampSub?.cancel();
    _ampSub = null;
    _autoStopTimer?.cancel();
    _autoStopTimer = null;
    final path = await _audioRecorder.stop();
    _timer?.cancel();
    setState(() {
      _isRecording = false;
      _isAnalyzing = true;
    });

    if (path == null) {
      setState(() {
        _isAnalyzing = false;
        _message = 'No se pudo guardar la grabación';
      });
      return;
    }

    await _analyzeFile(path);
  }

  Future<void> _analyzeFile(String path, {double? savedPeak}) async {
    try {
      final wav = await WavReader.readFile(path);
      final result = await Future(() => MultiHitAnalyzer.analyze(
            wav,
            fMin: _minFrequency,
            fMax: _maxFrequency,
          ));
      if (!mounted) return;
      if (result == null) {
        setState(() {
          _isAnalyzing = false;
          _message = 'No se ha detectado ningún golpe. Prueba a golpear '
              'más fuerte o a acercar el teléfono.';
        });
      } else {
        setState(() {
          _result = result;
          _zoomMin = null;
          _zoomMax = null;
          _pickPeakInRange();
          if (savedPeak != null) {
            final idx = result.snapToPeak(
              ((savedPeak - result.frequencies.first) /
                      result.frequencyResolution)
                  .round(),
            );
            _peakIndex = idx;
            _stats = result.statsForPeak(idx);
          }
          _isAnalyzing = false;
          _message = result.hitCount == 1
              ? 'Solo se ha detectado 1 golpe. Para promediar, da 3-5 '
                  'golpes dejando 1–1,5 s entre uno y otro.'
              : (_stats != null && _stats!.usedCount < 3
                  ? 'Menos de 3 golpes válidos: conviene repetir la medida.'
                  : null);
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _message = 'Error al analizar: $e';
      });
    }
  }

  void _selectPeak(int rawIndex) {
    final r = _result;
    if (r == null) return;
    final idx = r.snapToPeak(rawIndex);
    if (idx == _peakIndex) return;
    setState(() {
      _peakIndex = idx;
      _stats = r.statsForPeak(idx);
    });
  }

  /// Pico mas alto dentro del rango elegido. Si no hay ninguno, no se
  /// elige nada.
  void _pickPeakInRange() {
    final r = _result;
    if (r == null) return;
    final idx = r.strongestPeakIn(_range.start, _range.end);
    _peakIndex = idx;
    _stats = idx != null ? r.statsForPeak(idx) : null;
  }

  void _setRange(RangeValues range) {
    double start = range.start.clamp(_minFrequency, _maxFrequency).toDouble();
    double end = range.end.clamp(_minFrequency, _maxFrequency).toDouble();
    if (end < start) {
      final t = start;
      start = end;
      end = t;
    }
    if (end - start < 5) {
      end = math.min(_maxFrequency, start + 5);
      start = end - 5;
    }
    setState(() {
      _range = RangeValues(start, end);
      _syncRangeFields();
      _pickPeakInRange();
    });
  }

  void _syncRangeFields() {
    _rangeMinCtrl.text = _range.start.toStringAsFixed(0);
    _rangeMaxCtrl.text = _range.end.toStringAsFixed(0);
  }

  void _applyRangeFields() {
    double? parse(String s) => double.tryParse(s.trim().replaceAll(',', '.'));
    final a = parse(_rangeMinCtrl.text);
    final b = parse(_rangeMaxCtrl.text);
    if (a == null || b == null) {
      setState(_syncRangeFields);
      return;
    }
    // Sin cambios (solo se ha tocado el campo): se respeta el pico elegido.
    if (a.round() == _range.start.round() && b.round() == _range.end.round()) {
      return;
    }
    _setRange(RangeValues(a, b));
  }

  /// Donde deberia caer el pico de cada golpe, segun las medidas de la
  /// pieza. Usa las mismas formulas que el calculo de rigidez, con la
  /// velocidad del sonido habitual en maderas de tapa (ligeras) o de fondo
  /// (densas). Null si faltan medidas.
  RangeValues? _expectedRange() {
    // Boca tapada, con o sin masa añadida.
    if (widget.mode == PlateMode.monopole) return const RangeValues(90, 260);

    final l = (widget.panelLengthMm ?? 0) / 1000;
    final w = (widget.panelWidthMm ?? 0) / 1000;
    final h = (widget.panelThicknessMm ?? 0) / 1000;
    if (l <= 0 || w <= 0 || h <= 0) return null;

    // Sin peso no se sabe si es ligera o densa: rango que cubre las dos.
    final mass = (widget.massG ?? 0) / 1000;
    final density = mass > 0 ? mass / (l * w * h) : null;
    final light = density == null || density < 550;
    final dense = density == null || density >= 550;

    double low; // velocidad del sonido, m/s
    double high;
    double perSpeed; // Hz por cada m/s
    switch (widget.mode) {
      case PlateMode.longitudinal:
        low = dense ? 3200 : 4300;
        high = light ? 6500 : 5300;
        perSpeed = h / (l * l * math.sqrt(0.94146));
        break;
      case PlateMode.cross:
        low = light ? 850 : 1100;
        high = dense ? 2100 : 1800;
        perSpeed = h / (w * w * math.sqrt(0.94146));
        break;
      case PlateMode.twist:
        low = dense ? 900 : 1000;
        high = light ? 1800 : 1600;
        perSpeed = h / (l * w * math.sqrt(1.21585));
        break;
      case PlateMode.monopole:
        return null;
    }
    return RangeValues(low * perSpeed, high * perSpeed);
  }

  /// Aviso si el pico elegido no parece fiable. Null si todo va bien.
  String? _rangeWarning(MultiHitResult r) {
    final idx = _peakIndex;
    if (idx == null) {
      return 'No hay ningún pico en este rango. Amplíalo o toca un pico en '
          'el gráfico.';
    }
    final mag = r.averageMagnitudes;
    final f = r.frequencies[idx];
    if (f < _range.start || f > _range.end) return null; // elegido a mano

    double maxAll = 0;
    double maxInRange = 0;
    for (int i = 0; i < mag.length; i++) {
      if (mag[i] > maxAll) maxAll = mag[i];
      if (r.frequencies[i] >= _range.start &&
          r.frequencies[i] <= _range.end &&
          mag[i] > maxInRange) {
        maxInRange = mag[i];
      }
    }
    if (mag[idx] < 0.999 * maxInRange &&
        mag[idx] == mag[r.strongestPeakIn(_range.start, _range.end) ?? idx]) {
      return 'Hay un pico más fuerte justo en el borde del rango. Comprueba '
          'si es el que buscas.';
    }
    if (mag[idx] < 0.1 * maxAll) {
      return 'Este pico es muy débil. Comprueba que has sujetado y golpeado '
          'donde indica el dibujo.';
    }
    return null;
  }

  /// Rango en el que se busca el pico: deslizador, valores y "Auto".
  Widget _buildRangeControls() {
    final auto = _expectedRange();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Buscar el pico entre',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            RangeSlider(
              values: _range,
              min: _minFrequency,
              max: _maxFrequency,
              onChanged: _setRange,
            ),
            Row(
              children: [
                Expanded(child: _rangeField(_rangeMinCtrl, 'Mínimo')),
                const SizedBox(width: 8),
                Expanded(child: _rangeField(_rangeMaxCtrl, 'Máximo')),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _setRange(
                    auto ?? RangeValues(_minFrequency, _maxFrequency),
                  ),
                  child: const Text('Auto'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              widget.mode == PlateMode.monopole
                  ? 'Zona habitual de la tapa con la boca tapada.'
                  : auto != null
                      ? 'Auto: según las medidas de la ficha.'
                      : 'Pon largo, ancho y grosor en la ficha para que la '
                          'app calcule el rango.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  /// Nota de esta grabacion: para que se hizo, en que estado estaba...
  Widget _buildNote() {
    final date = _recordedAt;
    return TextField(
      controller: _noteCtrl,
      minLines: 1,
      maxLines: 4,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(
        labelText: 'Nota de la grabación',
        hintText: 'Ej: recién cepillada, 55 % de humedad',
        helperText: date == null
            ? 'Se guarda con la grabación.'
            : 'Grabado el ${TapRecordInfo.formatDate(date)}. La nota se '
                'guarda con la grabación.',
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
      ),
    );
  }

  Widget _rangeField(TextEditingController c, String label) {
    return TextField(
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onSubmitted: (_) => _applyRangeFields(),
      onTapOutside: (_) {
        if (!FocusScope.of(context).hasFocus) return;
        FocusScope.of(context).unfocus();
        _applyRangeFields();
      },
      decoration: InputDecoration(
        labelText: label,
        suffixText: 'Hz',
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }

  // ---------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_title), centerTitle: true),
      body: SingleChildScrollView(
        physics:
            _scrollLocked ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildGuide(),
            const SizedBox(height: 16),
            _buildRecordButton(),
            if (_message != null) ...[
              const SizedBox(height: 12),
              Text(
                _message!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.orange.shade800),
              ),
            ],
            if (_isAnalyzing) ...[
              const SizedBox(height: 24),
              const Center(child: CircularProgressIndicator()),
            ],
            if (_result != null) ...[
              if (_peakIndex != null &&
                  _result!.frequencies[_peakIndex!] >=
                      0.95 * _maxFrequency) ...[
                const SizedBox(height: 12),
                Card(
                  color: Colors.orange.shade50,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.warning_amber,
                            color: Colors.orange.shade800),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'El pico está en el límite del rango analizado '
                            '(${_maxFrequency.toStringAsFixed(0)} Hz): '
                            'puede que el modo real esté más arriba. '
                            '¿Es un listón? Usa una ficha de listón.',
                            style: TextStyle(color: Colors.orange.shade900),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _buildChart(_result!),
              const SizedBox(height: 4),
              Text(
                _zoomMin != null
                    ? 'Doble toque para quitar el zoom.'
                    : 'Toca otro pico si el modo que buscas no es el marcado. '
                        'Dos dedos para hacer zoom.',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              if (_rangeWarning(_result!) != null) ...[
                const SizedBox(height: 8),
                Text(
                  _rangeWarning(_result!)!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.orange.shade800),
                ),
              ],
              const SizedBox(height: 12),
              if (_stats != null) _buildStats(_stats!),
              const SizedBox(height: 12),
              _buildRangeControls(),
              if (widget.keepRecording) ...[
                const SizedBox(height: 12),
                _buildNote(),
              ],
            ],
            const SizedBox(height: 32),
          ],
        ),
      ),
      bottomNavigationBar: _stats != null
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: _useFrequency,
                  icon: const Icon(Icons.check),
                  label: Text(
                      'Usar ${_stats!.mean.toStringAsFixed(1)} Hz'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            )
          : null,
    );
  }

  Widget _buildGuide() {
    if (widget.mode == PlateMode.monopole) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _legendRow(Icons.radio_button_unchecked, Colors.brown,
                  'Tapa la boca con una tapa rígida y ligera.'),
              const SizedBox(height: 6),
              _legendRow(Icons.music_off, Colors.brown,
                  'Apaga las cuerdas (por ejemplo, con un trapo entre las '
                  'cuerdas y la tapa).'),
              const SizedBox(height: 6),
              _legendRow(Icons.close, Colors.red,
                  'Golpea suavemente junto al puente, siempre en el mismo '
                  'punto. Si mides con masa añadida, déjala sobre el puente.'),
              const SizedBox(height: 8),
              Text(
                'Pulsa Grabar y da los golpes dejando 1–1,5 s entre uno y '
                'otro. La grabación se para sola y el teléfono vibra al '
                'terminar.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    final l = widget.panelLengthMm;
    final w = widget.panelWidthMm;
    final hasDims = l != null && w != null && l > 0 && w > 0;

    String holdText;
    String tapText;
    switch (widget.mode) {
      case PlateMode.longitudinal:
        holdText = hasDims
            ? 'Sujeta a ${(l! * _nodeRatio).toStringAsFixed(0)} mm de un '
                'extremo, centrado a lo ancho.'
            : 'Sujeta al 22,4% del largo desde un extremo, centrado a lo ancho.';
        tapText = 'Golpea en el centro del extremo.';
        break;
      case PlateMode.cross:
        holdText = hasDims
            ? 'Sujeta a ${(w! * _nodeRatio).toStringAsFixed(0)} mm de un '
                'borde largo, centrado a lo largo.'
            : 'Sujeta al 22,4% del ancho desde un borde largo, centrado a lo largo.';
        tapText = 'Golpea en el centro del borde largo.';
        break;
      case PlateMode.monopole:
        holdText = '';
        tapText = '';
        break;
      case PlateMode.twist:
        holdText = 'Sujeta en el centro de un borde largo '
            '(las líneas nodales son las dos líneas centrales).';
        tapText = 'Golpea cerca de una esquina.';
        break;
    }

    final double aspect =
        hasDims ? (l! / w!).clamp(1.0, 4.0).toDouble() : 2.4;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: aspect,
              child: CustomPaint(
                painter: _PlateModePainter(
                  mode: widget.mode,
                  nodeRatio: _nodeRatio,
                  lineColor: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _legendRow(Icons.circle, Colors.green.shade700, holdText),
            const SizedBox(height: 6),
            _legendRow(Icons.close, Colors.red, tapText),
            const SizedBox(height: 6),
            _legendRow(
              Icons.more_horiz,
              Theme.of(context).colorScheme.primary,
              'Líneas nodales (no vibran).',
            ),
            const SizedBox(height: 8),
            Text(
              'Pulsa Grabar y da los golpes dejando 1–1,5 s entre uno y '
              'otro. La grabación se para sola y el teléfono vibra al '
              'terminar.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _legendRow(IconData icon, Color color, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    );
  }

  Widget _buildRecordButton() {
    final seconds = _elapsed.inSeconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('Golpes:  '),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 3, label: Text('3')),
                ButtonSegment(value: 5, label: Text('5')),
              ],
              selected: {_targetHits},
              onSelectionChanged: _isRecording || _isAnalyzing
                  ? null
                  : (sel) => setState(() => _targetHits = sel.first),
            ),
          ],
        ),
        if (_isRecording) ...[
          const SizedBox(height: 12),
          Text(
            '$_liveHits / $_targetHits',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 56,
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          Text(
            _liveHits >= _targetHits
                ? 'Completado, parando...'
                : 'Deja 1–1,5 s entre golpes. '
                    'Se parará sola al llegar a $_targetHits.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        _recordButton(seconds),
      ],
    );
  }

  Widget _recordButton(int seconds) {
    return FilledButton.icon(
      onPressed: _isAnalyzing
          ? null
          : (_isRecording ? _stopAndAnalyze : _startRecording),
      icon: Icon(_isRecording ? Icons.stop : Icons.mic),
      label: Text(_isRecording ? 'Detener ($seconds s)' : 'Grabar'),
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 14),
        backgroundColor: _isRecording ? Colors.red : null,
      ),
    );
  }

  Widget _buildChart(MultiHitResult r) {
    final xMin = _zoomMin ?? r.frequencies.first;
    final xMax = _zoomMax ?? r.frequencies.last;
    final span = xMax - xMin;
    // Solo lo visible; la altura se ajusta al pico mas alto que se ve.
    final visible = [
      for (int i = 0; i < r.frequencies.length; i++)
        if (r.frequencies[i] >= xMin - r.frequencyResolution &&
            r.frequencies[i] <= xMax + r.frequencyResolution)
          i,
    ];
    final inRange = [
      for (final i in visible)
        if (r.frequencies[i] >= _range.start &&
            r.frequencies[i] <= _range.end)
          FlSpot(r.frequencies[i], r.averageMagnitudes[i]),
    ];
    double maxMag = 0;
    for (final i in visible) {
      if (r.averageMagnitudes[i] > maxMag) maxMag = r.averageMagnitudes[i];
    }
    if (maxMag <= 0) maxMag = 1;
    final selectedFreq = _peakIndex != null ? r.frequencies[_peakIndex!] : null;
    final color = Theme.of(context).colorScheme.primary;

    return SizedBox(
      height: 260,
      child: PinchZoom(
        axisWidth: 0,
        viewMin: xMin,
        viewMax: xMax,
        limit: _maxFrequency,
        minSpan: 30,
        onTouchStart: () => _pinching = false,
        onPinchStart: () => setState(() {
          _pinching = true;
          _scrollLocked = true;
        }),
        onZoom: (min, max) => setState(() {
          _zoomMin = min;
          _zoomMax = max;
        }),
        onTouchEnd: () {
          if (_scrollLocked) setState(() => _scrollLocked = false);
        },
        onDoubleTap: () => setState(() {
          _zoomMin = null;
          _zoomMax = null;
        }),
        child: LineChart(
          duration: Duration.zero,
          LineChartData(
            minX: xMin,
            maxX: xMax,
            minY: 0,
            clipData: const FlClipData.all(),
            maxY: maxMag * 1.1,
            gridData: const FlGridData(show: true),
            borderData: FlBorderData(show: true),
            titlesData: FlTitlesData(
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: span > 1500
                      ? 500
                      : span > 500
                          ? 200
                          : span > 250
                              ? 50
                              : span > 120
                                  ? 20
                                  : span > 60
                                      ? 10
                                      : 5,
                  minIncluded: _zoomMin == null,
                  maxIncluded: _zoomMin == null,
                  reservedSize: 24,
                  getTitlesWidget: (value, meta) => Text(
                    value.toInt().toString(),
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
              ),
              leftTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              topTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              rightTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
            ),
            extraLinesData: ExtraLinesData(
              verticalLines: [
                if (selectedFreq != null &&
                    selectedFreq >= xMin &&
                    selectedFreq <= xMax)
                  VerticalLine(
                    x: selectedFreq,
                    color: Colors.red,
                    strokeWidth: 1.5,
                    dashArray: [4, 4],
                  ),
              ],
            ),
            // Franja del rango elegido; fuera de ella, la curva va en gris.
            rangeAnnotations: RangeAnnotations(
              verticalRangeAnnotations: [
                if (_range.end > xMin && _range.start < xMax)
                  VerticalRangeAnnotation(
                    x1: math.max(_range.start, xMin),
                    x2: math.min(_range.end, xMax),
                    color: color.withAlpha(28),
                  ),
              ],
            ),
            lineBarsData: [
              LineChartBarData(
                spots: [
                  for (final i in visible)
                    FlSpot(r.frequencies[i], r.averageMagnitudes[i]),
                ],
                isCurved: false,
                color: Colors.grey.shade400,
                barWidth: 1.2,
                dotData: const FlDotData(show: false),
              ),
              if (inRange.isNotEmpty)
                LineChartBarData(
                  spots: inRange,
                  isCurved: false,
                  color: color,
                  barWidth: 1.4,
                  dotData: const FlDotData(show: false),
                ),
            ],
            lineTouchData: LineTouchData(
              enabled: true,
              handleBuiltInTouches: false,
              touchCallback: (event, response) {
                if (_pinching ||
                    response == null ||
                    response.lineBarSpots == null ||
                    response.lineBarSpots!.isEmpty) {
                  return;
                }
                // Por frecuencia: las dos curvas no tienen los mismos indices.
                _selectPeak(
                  ((response.lineBarSpots!.first.x - r.frequencies.first) /
                          r.frequencyResolution)
                      .round(),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStats(PeakStats s) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.usedCount > 1
                  ? '${s.mean.toStringAsFixed(1)} Hz ± ${s.stdDev.toStringAsFixed(1)} Hz'
                  : '${s.mean.toStringAsFixed(1)} Hz',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            Text(
              'Media de ${s.usedCount} de ${s.hits.length} golpe(s)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const Divider(height: 24),
            for (final h in s.hits)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Golpe ${h.hitNumber}',
                        style: const TextStyle(color: Colors.grey)),
                    Text(
                      h.discarded
                          ? '${h.frequency.toStringAsFixed(1)} Hz (descartado)'
                          : '${h.frequency.toStringAsFixed(1)} Hz',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: h.discarded ? Colors.red : null,
                        decoration:
                            h.discarded ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Dibuja el panel (largo en horizontal, veta horizontal), las lineas
/// nodales del modo, el punto donde sujetar y la X donde golpear.
class _PlateModePainter extends CustomPainter {
  final PlateMode mode;
  final double nodeRatio;
  final Color lineColor;

  _PlateModePainter({
    required this.mode,
    required this.nodeRatio,
    required this.lineColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;

    // Panel
    canvas.drawRect(rect, Paint()..color = const Color(0xFFF3E2C3));
    // Veta (a lo largo)
    final grain = Paint()
      ..color = const Color(0xFFD9BF91)
      ..strokeWidth = 1;
    for (double y = h / 10; y < h; y += h / 10) {
      canvas.drawLine(Offset(0, y), Offset(w, y), grain);
    }
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.brown
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    final node = Paint()
      ..color = lineColor
      ..strokeWidth = 2.5;

    Offset hold;
    Offset tap;
    switch (mode) {
      case PlateMode.longitudinal:
        _dashed(canvas, Offset(w * nodeRatio, 0), Offset(w * nodeRatio, h), node);
        _dashed(canvas, Offset(w * (1 - nodeRatio), 0),
            Offset(w * (1 - nodeRatio), h), node);
        hold = Offset(w * nodeRatio, h / 2);
        tap = Offset(w - 12, h / 2);
        break;
      case PlateMode.cross:
        _dashed(canvas, Offset(0, h * nodeRatio), Offset(w, h * nodeRatio), node);
        _dashed(canvas, Offset(0, h * (1 - nodeRatio)),
            Offset(w, h * (1 - nodeRatio)), node);
        hold = Offset(w / 2, h * nodeRatio);
        tap = Offset(w / 2, h - 10);
        break;
      case PlateMode.monopole:
        return;
      case PlateMode.twist:
        _dashed(canvas, Offset(w / 2, 0), Offset(w / 2, h), node);
        _dashed(canvas, Offset(0, h / 2), Offset(w, h / 2), node);
        hold = Offset(w / 2, h - 8);
        tap = Offset(12, 10);
        break;
    }

    // Punto de sujecion
    canvas.drawCircle(hold, 7, Paint()..color = Colors.green.shade700);
    canvas.drawCircle(
      hold,
      7,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // X de golpe
    final x = Paint()
      ..color = Colors.red
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    const d = 7.0;
    canvas.drawLine(tap + const Offset(-d, -d), tap + const Offset(d, d), x);
    canvas.drawLine(tap + const Offset(-d, d), tap + const Offset(d, -d), x);
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 6.0;
    const gap = 4.0;
    final total = (b - a).distance;
    if (total == 0) return;
    final dir = (b - a) / total;
    double t = 0;
    while (t < total) {
      final double end = (t + dash).clamp(0.0, total).toDouble();
      canvas.drawLine(a + dir * t, a + dir * end, paint);
      t += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _PlateModePainter old) =>
      old.mode != mode || old.lineColor != lineColor;
}
