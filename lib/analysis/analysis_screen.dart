import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'body_modes.dart';
import 'decay_q.dart';
import 'fft_processor.dart';
import 'more_analysis_screen.dart';
import 'multi_hit.dart';
import '../recording_modes.dart';
import '../recording_notes.dart';
import 'note_map.dart';
import 'wav_reader.dart';

class AnalysisScreen extends StatefulWidget {
  final String wavFilePath;

  const AnalysisScreen({super.key, required this.wavFilePath});

  @override
  State<AnalysisScreen> createState() => _AnalysisScreenState();
}

class _AnalysisScreenState extends State<AnalysisScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  SpectrumResult? _spectrum;
  SpectrumResult? _fullSpectrum;
  WavData? _wav;
  final int _nfft = 65536;
  bool? _lastIsLandscape;
  int? _selectedIndex;

  // Varios golpes: espectro medio (si hay 2 o mas) y el del golpe mas
  // fuerte (el analisis de siempre). El interruptor elige cual se muestra.
  MultiHitResult? _multi;
  SpectrumResult? _singleFull;
  SpectrumResult? _avgFull;
  bool _useAverage = true;
  String? _note;

  // Picos marcados como aire, tapa y fondo (indices dentro de _spectrum).
  Map<BodyMode, int> _modes = {};
  // Marcas corregidas a mano (en Hz) y guardadas. Null: las automaticas.
  Map<BodyMode, double>? _savedModes;

  // Vista del grafico. No cambia los calculos, solo lo que se ve.
  bool _fullRange = false; // false: 50-500 Hz; true: 0-1190 Hz
  bool _useDb = false;

  // Ventana de analisis: 400 ms, o 100 ms (la original de MATLAB).
  bool _longWindow = true;

  // Q por caida de cada pico ya calculado (indice -> Q).
  List<int> _hitStarts = [];
  final Map<int, double?> _qCache = {};

  static const double _axisWidth = 40; // eje vertical
  static const double _axisHeight = 28; // eje horizontal
  static const double _dbFloor = -60;

  // Zoom con dos dedos: rango visible en Hz. Null si no hay zoom.
  double? _zoomMin;
  double? _zoomMax;
  static const double _freqLimit = 1190;
  static const double _minZoomSpan = 40;

  bool get _isZoomed => _zoomMin != null;
  double get _viewMin => _zoomMin ?? (_fullRange ? 0 : 50);
  double get _viewMax => _zoomMax ?? (_fullRange ? _freqLimit : 500);

  // Dedos sobre el grafico y estado al empezar a separar o juntar.
  final Map<int, Offset> _pointers = {};
  bool _pinching = false; // hasta que se vuelve a tocar con un solo dedo
  bool _scrollLocked = false; // la pagina no se mueve con dos dedos
  double _pinchDistance = 1;
  double _pinchAnchorHz = 0; // frecuencia que queda entre los dos dedos
  double _pinchSpan = 0;
  int? _selectedBeforeTouch;

  // Para reconocer el doble toque.
  Offset _downPosition = Offset.zero;
  bool _touchMoved = false;
  DateTime? _lastTapTime;
  Offset _lastTapPosition = Offset.zero;

  int? _sampleRate;
  int? _bitsPerSample;
  int? _audioFormat;
  int? _numChannelsRaw;
  double? _calculatedDuration;

  @override
  void dispose() {
    // Al salir de esta pantalla, restauramos la barra de sistema normal
    // por si nos vamos en modo inmersivo (horizontal).
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _runAnalysis();
  }

  Future<void> _runAnalysis() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final wav = await WavReader.readFile(widget.wavFilePath);
      final note = await RecordingNotes.get(widget.wavFilePath);
      final savedModes = await RecordingModes.get(widget.wavFilePath);
      final singleFull = FftProcessor.computeSpectrum(
        wav,
        nfft: _nfft,
        longWindow: _longWindow,
      );

      // Si la grabacion tiene varios golpes, espectro medio de todos.
      MultiHitResult? multi;
      SpectrumResult? avgFull;
      final hits = MultiHitAnalyzer.detectHits(wav.samples, wav.sampleRate);
      if (hits.length >= 2) {
        multi = MultiHitAnalyzer.analyze(
          wav,
          nfft: _nfft,
          fMin: 0,
          fMax: wav.sampleRate / 2,
          longWindow: _longWindow,
        );
        if (multi != null && multi.hitCount >= 2) {
          avgFull = SpectrumResult(
            frequencies: multi.frequencies,
            magnitudes: multi.averageMagnitudes,
            frequencyResolution: multi.frequencyResolution,
            peakFrequency: 0,
            peakMagnitude: 0,
          ).sliceRange(0, wav.sampleRate / 2); // calcula el pico
        } else {
          multi = null;
        }
      }

      final fullSpectrum =
          (_useAverage && avgFull != null) ? avgFull : singleFull;
      // Nos quedamos con el rango 0-1190 Hz, igual que la Figura 2 de MATLAB.
      final spectrum = fullSpectrum.sliceRange(0, 1190);

      setState(() {
        _note = note;
        _multi = multi;
        _singleFull = singleFull;
        _avgFull = avgFull;
        _spectrum = spectrum;
        _fullSpectrum = fullSpectrum;
        // Seleccionado desde el inicio el pico de mayor amplitud.
        _selectedIndex = _strongestPeakIndex(spectrum);
        _savedModes = savedModes;
        _modes = _modesFor(spectrum);
        _hitStarts = DecayQ.hitStarts(wav);
        _wav = wav;
        _sampleRate = wav.sampleRate;
        _bitsPerSample = wav.bitsPerSample;
        _audioFormat = wav.audioFormat;
        _numChannelsRaw = wav.numChannelsRaw;
        _calculatedDuration = wav.samples.length / wav.sampleRate;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'Error al analizar el audio: $e';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Espectro de frecuencias'),
        centerTitle: true,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Calculando FFT...'),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Text(
            _errorMessage!,
            style: const TextStyle(color: Colors.red),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final spectrum = _spectrum!;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    // Modo inmersivo en horizontal: ocultamos la barra de estado
    // (bateria, senal, etc.) para aprovechar toda la pantalla. En
    // vertical, restauramos la barra normal.
    if (_lastIsLandscape != isLandscape) {
      _lastIsLandscape = isLandscape;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        SystemChrome.setEnabledSystemUIMode(
          isLandscape ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        );
      });
    }

    final infoCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _infoColumn(
                  'Frecuencia de pico',
                  '${spectrum.peakFrequency.toStringAsFixed(2)} Hz',
                ),
                _infoColumn(
                  'Amplitud',
                  spectrum.peakMagnitude.toStringAsFixed(2),
                ),
                _infoColumn(
                  'Resolucion',
                  '${spectrum.frequencyResolution.toStringAsFixed(3)} Hz',
                ),
              ],
            ),
            if (_note != null && _note!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.sticky_note_2_outlined,
                        size: 16, color: Colors.grey.shade700),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _note!,
                        style: TextStyle(
                          fontSize: 12,
                          fontStyle: FontStyle.italic,
                          color: Colors.grey.shade800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_multi != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _showingAverage
                          ? 'Media de ${_multi!.hitCount} golpes'
                          : 'Solo el golpe más fuerte',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const Text('Media', style: TextStyle(fontSize: 12)),
                  Switch(
                    value: _useAverage,
                    onChanged: _setUseAverage,
                  ),
                ],
              ),
            // DIAGNOSTICO (oculto visualmente, mantener para uso futuro):
            // descomenta el bloque siguiente para ver sample rate, bits,
            // canales y duracion calculada del archivo WAV.
            // const SizedBox(height: 6),
            // Container(
            //   width: double.infinity,
            //   padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            //   decoration: BoxDecoration(
            //     color: Colors.grey.shade100,
            //     borderRadius: BorderRadius.circular(4),
            //   ),
            //   child: Text(
            //     'Fs: ${_sampleRate ?? "?"} Hz  |  '
            //     'Bits: ${_bitsPerSample ?? "?"}  |  '
            //     'Canales: ${_numChannelsRaw ?? "?"}  |  '
            //     'Duracion calculada: ${_calculatedDuration?.toStringAsFixed(2) ?? "?"} s',
            //     style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
            //   ),
            // ),
          ],
        ),
      ),
    );

    final noteLabelsRow = SizedBox(
      height: 20,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth - _axisWidth;
          final span = _viewMax - _viewMin;
          return Stack(
            children: [
              for (final marker in NoteMap.buildMarkers())
                if (marker.isOctaveMarker &&
                    marker.frequency >= _viewMin &&
                    marker.frequency <= _viewMax)
                  Positioned(
                    left: _axisWidth +
                        (marker.frequency - _viewMin) / span * width -
                        8,
                    child: Text(
                      marker.label ?? '',
                      style: TextStyle(
                        color: Colors.red.shade800,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    );

    final chart = _buildChart(spectrum);

    final freqCaption = Center(
      child: Text(
        _isZoomed
            ? 'Frecuencia [Hz] · doble toque para quitar el zoom'
            : 'Frecuencia [Hz] · dos dedos para hacer zoom',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );

    final moreAnalysisButton = SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => MoreAnalysisScreen(
                fullSpectrum: _fullSpectrum!,
                wav: _wav!,
                recordingPath: widget.wavFilePath,
                selectedFrequency: _selectedFrequency(),
                topFrequency: _modes[BodyMode.top] != null
                    ? _frequencyAt(_modes[BodyMode.top]!)
                    : null,
                modeFrequencies: {
                  for (final mode in BodyMode.values)
                    if (_modes[mode] != null)
                      mode: _frequencyAt(_modes[mode]!),
                },
              ),
            ),
          );
        },
        icon: const Icon(Icons.analytics_outlined),
        label: const Text('Mas analisis (octavas, Q-factor, waterfall...)'),
      ),
    );

    // En horizontal hay mucha menos altura disponible (la tarjeta, las
    // etiquetas y los botones dejan muy poco sitio), asi que en ese caso
    // hacemos la pantalla desplazable y le damos al grafico una altura
    // fija razonable en vez de "Expanded" (que se quedaria sin espacio).
    if (isLandscape) {
      return SingleChildScrollView(
        physics:
            _scrollLocked ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            infoCard,
            const SizedBox(height: 16),
            _buildViewControls(),
            const SizedBox(height: 8),
            noteLabelsRow,
            const SizedBox(height: 4),
            SizedBox(height: 320, child: chart),
            const SizedBox(height: 8),
            freqCaption,
            const SizedBox(height: 8),
            _buildSelectedPeak(spectrum),
            const SizedBox(height: 8),
            _buildModeCards(),
            const SizedBox(height: 12),
            moreAnalysisButton,
          ],
        ),
      );
    }

    // En vertical tambien es desplazable: con las tarjetas de aire, tapa y
    // fondo no cabe todo en los telefonos pequenos.
    final chartHeight =
        (MediaQuery.of(context).size.height * 0.4).clamp(260.0, 420.0);
    return SingleChildScrollView(
      physics: _scrollLocked ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          infoCard,
          const SizedBox(height: 12),
          _buildViewControls(),
          const SizedBox(height: 8),
          noteLabelsRow,
          const SizedBox(height: 4),
          SizedBox(height: chartHeight, child: chart),
          const SizedBox(height: 4),
          freqCaption,
          const SizedBox(height: 8),
          _buildSelectedPeak(spectrum),
          const SizedBox(height: 8),
          _buildModeCards(),
          const SizedBox(height: 12),
          moreAnalysisButton,
        ],
      ),
    );
  }

  /// Desde el indice tocado, "escala" hacia el pico local mas cercano
  /// (sube por la pendiente mas empinada hasta que ya no se puede subir
  /// mas), asi el punto seleccionado cae siempre justo en la cresta de
  /// un pico en vez de en cualquier punto intermedio de la curva.
  /// Frecuencia del pico seleccionado (media de los golpes si se esta
  /// viendo el espectro medio). Null si no hay pico seleccionado.
  double? _selectedFrequency() {
    final s = _spectrum;
    final i = _selectedIndex;
    if (s == null || i == null || i < 0 || i >= s.frequencies.length) {
      return null;
    }
    return _frequencyAt(i);
  }

  /// Frecuencia de un pico: media de los golpes si se esta viendo el
  /// espectro medio; si no, la del propio espectro.
  double _frequencyAt(int index) {
    if (_showingAverage) return _multi!.statsForPeak(index).mean;
    return _spectrum!.frequencies[index];
  }

  bool get _showingAverage => _useAverage && _avgFull != null;

  void _setUseAverage(bool value) {
    final full = (value && _avgFull != null) ? _avgFull! : _singleFull!;
    final spectrum = full.sliceRange(0, 1190);
    setState(() {
      _useAverage = value;
      _fullSpectrum = full;
      _spectrum = spectrum;
      _selectedIndex = _strongestPeakIndex(spectrum);
      _modes = _modesFor(spectrum);
    });
  }

  /// Modos para un espectro nuevo. Lo que el usuario ha marcado a mano se
  /// conserva, ajustado al pico mas cercano.
  Map<BodyMode, int> _modesFor(SpectrumResult spectrum) {
    final saved = _savedModes;
    return saved == null
        ? BodyModeDetector.detect(spectrum)
        : modesFromFrequencies(spectrum, saved);
  }

  /// Q del pico [index], por como se apaga. Null si no se puede medir.
  double? _qAt(int index) {
    if (!_qCache.containsKey(index)) {
      _qCache[index] =
          DecayQ.compute(_wav!, _hitStarts, _spectrum!.frequencies[index]);
    }
    return _qCache[index];
  }

  void _setLongWindow(bool value) {
    if (value == _longWindow) return;
    _longWindow = value;
    _runAnalysis();
  }

  int? _strongestPeakIndex(SpectrumResult spectrum) {
    final mag = spectrum.magnitudes;
    if (mag.isEmpty) return null;
    int best = 0;
    for (int i = 1; i < mag.length; i++) {
      if (mag[i] > mag[best]) best = i;
    }
    return best;
  }

  int _snapToNearestPeak(SpectrumResult spectrum, int fromIndex) {
    final mag = spectrum.magnitudes;
    int idx = fromIndex.clamp(0, mag.length - 1);

    while (true) {
      final hasLeft = idx > 0;
      final hasRight = idx < mag.length - 1;
      final leftHigher = hasLeft && mag[idx - 1] > mag[idx];
      final rightHigher = hasRight && mag[idx + 1] > mag[idx];

      if (!leftHigher && !rightHigher) {
        break; // ya estamos en un pico local (o en un extremo)
      }
      if (rightHigher && (!leftHigher || mag[idx + 1] >= mag[idx - 1])) {
        idx++;
      } else {
        idx--;
      }
    }
    return idx;
  }

  /// Altura de un punto en el grafico: amplitud tal cual, o en dB
  /// respecto al pico mas alto [reference].
  double _yValue(double magnitude, double reference) {
    if (!_useDb) return magnitude;
    if (magnitude <= 0 || reference <= 0) return _dbFloor;
    final db = 20 * math.log(magnitude / reference) / math.ln10;
    return math.max(_dbFloor, db);
  }

  void _resetZoom() {
    _zoomMin = null;
    _zoomMax = null;
  }

  /// Separacion entre lineas verticales segun lo que se ve.
  double get _axisInterval {
    final span = _viewMax - _viewMin;
    if (span > 600) return 100;
    if (span > 250) return 50;
    if (span > 120) return 20;
    if (span > 60) return 10;
    return 5;
  }

  void _onChartPointerDown(PointerDownEvent event, double plotWidth) {
    if (_pointers.isEmpty) {
      _pinching = false;
      _touchMoved = false;
      _downPosition = event.localPosition;
      _selectedBeforeTouch = _selectedIndex;
    }
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) {
      _startPinch(plotWidth);
      setState(() {
        _pinching = true;
        _scrollLocked = true;
        // El primer dedo pudo cambiar el pico tocado: se deja como estaba.
        _selectedIndex = _selectedBeforeTouch;
      });
    }
  }

  void _startPinch(double plotWidth) {
    final points = _pointers.values.toList();
    final center = (points[0].dx + points[1].dx) / 2 - _axisWidth;
    _pinchDistance = math.max(20.0, (points[0] - points[1]).distance);
    _pinchSpan = _viewMax - _viewMin;
    _pinchAnchorHz = _viewMin + center / plotWidth * _pinchSpan;
  }

  void _onChartPointerMove(PointerMoveEvent event, double plotWidth) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    if ((event.localPosition - _downPosition).distance > 12) {
      _touchMoved = true;
    }
    if (!_pinching || _pointers.length != 2 || plotWidth <= 0) return;

    final points = _pointers.values.toList();
    final center = (points[0].dx + points[1].dx) / 2 - _axisWidth;
    final distance = math.max(20.0, (points[0] - points[1]).distance);
    final span = (_pinchSpan * _pinchDistance / distance)
        .clamp(_minZoomSpan, _freqLimit)
        .toDouble();
    final start = (_pinchAnchorHz - center / plotWidth * span)
        .clamp(0.0, _freqLimit - span)
        .toDouble();
    setState(() {
      _zoomMin = start;
      _zoomMax = start + span;
    });
  }

  void _onChartPointerUp(PointerEvent event, double plotWidth) {
    _pointers.remove(event.pointer);
    if (_pointers.length == 2) _startPinch(plotWidth);
    if (_pointers.isNotEmpty) return;

    if (_scrollLocked) setState(() => _scrollLocked = false);
    if (_pinching || _touchMoved || event is PointerCancelEvent) {
      _lastTapTime = null;
      return;
    }

    final now = DateTime.now();
    final isDoubleTap = _lastTapTime != null &&
        now.difference(_lastTapTime!).inMilliseconds < 350 &&
        (event.localPosition - _lastTapPosition).distance < 40;
    if (isDoubleTap) {
      _lastTapTime = null;
      if (_isZoomed) setState(_resetZoom);
    } else {
      _lastTapTime = now;
      _lastTapPosition = event.localPosition;
    }
  }

  Widget _buildChart(SpectrumResult spectrum) {
    final xMin = _viewMin;
    final xMax = _viewMax;

    bool isVisible(int i) =>
        spectrum.frequencies[i] >= xMin && spectrum.frequencies[i] <= xMax;

    // La altura se ajusta al pico mas alto de la zona visible.
    double maxMag = 0;
    for (int i = 0; i < spectrum.magnitudes.length; i++) {
      if (isVisible(i) && spectrum.magnitudes[i] > maxMag) {
        maxMag = spectrum.magnitudes[i];
      }
    }
    if (maxMag <= 0) maxMag = 1;

    final yMin = _useDb ? _dbFloor : 0.0;
    final yTop = _useDb ? 0.0 : maxMag;

    final selected = _selectedIndex != null &&
            _selectedIndex! >= 0 &&
            _selectedIndex! < spectrum.frequencies.length &&
            isVisible(_selectedIndex!)
        ? _selectedIndex!
        : null;

    final visibleModes = _modes.entries
        .where((e) => isVisible(e.value))
        .toList()
      ..sort((a, b) => a.value.compareTo(b.value));

    return LayoutBuilder(
      builder: (context, constraints) {
        final plotWidth = constraints.maxWidth - _axisWidth;
        final plotHeight = constraints.maxHeight - _axisHeight;

        double xPixel(int i) =>
            (spectrum.frequencies[i] - xMin) / (xMax - xMin) * plotWidth;

        // Hueco arriba para las etiquetas, para que no tapen los picos.
        final lanes = ModeMarkersPainter.assignLanes(
          [for (final e in visibleModes) xPixel(e.value)],
          0,
          plotWidth,
        );
        final laneCount = lanes.isEmpty ? 0 : lanes.reduce(math.max) + 1;
        final header = laneCount * ModeMarkersPainter.laneHeight + 16;
        final yMax =
            yMin + (yTop - yMin) / (1 - math.min(0.6, header / plotHeight));

        double yPixel(int i) =>
            (1 -
                (_yValue(spectrum.magnitudes[i], maxMag) - yMin) /
                    (yMax - yMin)) *
            plotHeight;

        return Listener(
          onPointerDown: (e) => _onChartPointerDown(e, plotWidth),
          onPointerMove: (e) => _onChartPointerMove(e, plotWidth),
          onPointerUp: (e) => _onChartPointerUp(e, plotWidth),
          onPointerCancel: (e) => _onChartPointerUp(e, plotWidth),
          child: Stack(
            children: [
              LineChart(
                // Sin animacion: con ella, la curva iria por detras de las
                // etiquetas al hacer zoom.
                duration: Duration.zero,
                LineChartData(
                  minX: xMin,
                  maxX: xMax,
                  minY: yMin,
                  maxY: yMax,
                  clipData: const FlClipData.all(),
                  gridData: const FlGridData(show: true),
                  borderData: FlBorderData(show: true),
                  titlesData: FlTitlesData(
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: _axisInterval,
                        // Con zoom, los extremos no son numeros redondos.
                        minIncluded: !_isZoomed,
                        maxIncluded: !_isZoomed,
                        reservedSize: _axisHeight,
                        getTitlesWidget: (value, meta) => Text(
                          value.toInt().toString(),
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: _axisWidth,
                        interval: _useDb ? 20 : null,
                        maxIncluded: false,
                        // Por encima del pico mas alto solo hay etiquetas.
                        getTitlesWidget: (value, meta) => value > yTop
                            ? const SizedBox.shrink()
                            : defaultGetTitle(value, meta),
                      ),
                    ),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: [
                        for (int i = 0; i < spectrum.frequencies.length; i++)
                          FlSpot(
                            spectrum.frequencies[i],
                            _yValue(spectrum.magnitudes[i], maxMag),
                          ),
                      ],
                      isCurved: false,
                      color: Theme.of(context).colorScheme.primary,
                      barWidth: 1.2,
                      dotData: const FlDotData(show: false),
                      showingIndicators: selected != null ? [selected] : [],
                    ),
                  ],
                  lineTouchData: LineTouchData(
                    enabled: true,
                    handleBuiltInTouches: false,
                    // No usamos el tooltip nativo (desaparece al levantar el
                    // dedo); guardamos el punto tocado en el estado y sus
                    // datos se muestran debajo del grafico.
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => Colors.transparent,
                      getTooltipItems: (touchedSpots) => touchedSpots
                          .map((_) => null)
                          .toList()
                          .cast<LineTooltipItem?>(),
                    ),
                    getTouchedSpotIndicator: (barData, spotIndexes) {
                      return spotIndexes.map((index) {
                        return TouchedSpotIndicatorData(
                          FlLine(color: Colors.red.withOpacity(0.5), strokeWidth: 1.5),
                          FlDotData(
                            getDotPainter: (spot, percent, bar, index) =>
                                FlDotCirclePainter(
                              radius: 5,
                              color: Colors.red,
                              strokeWidth: 1.5,
                              strokeColor: Colors.white,
                            ),
                          ),
                        );
                      }).toList();
                    },
                    touchCallback: (event, response) {
                      if (_pinching ||
                          response == null ||
                          response.lineBarSpots == null ||
                          response.lineBarSpots!.isEmpty) {
                        return;
                      }
                      final rawIndex = response.lineBarSpots!.first.spotIndex;
                      final peakIndex = _snapToNearestPeak(spectrum, rawIndex);
                      if (peakIndex != _selectedIndex) {
                        setState(() => _selectedIndex = peakIndex);
                      }
                    },
                  ),
                ),
              ),
              Positioned(
                left: _axisWidth,
                top: 0,
                width: plotWidth,
                height: plotHeight,
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: ModeMarkersPainter(
                      background: Theme.of(context).colorScheme.surface,
                      markers: [
                        for (final e in visibleModes)
                          ModeMarker(
                            mode: e.key,
                            point: Offset(xPixel(e.value), yPixel(e.value)),
                            frequencyText:
                                '${_frequencyAt(e.value).toStringAsFixed(1)} Hz',
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Rango visible, escala en dB y duracion de la ventana de analisis.
  Widget _buildViewControls() {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ChoiceChip(
          label: const Text('50–500 Hz'),
          selected: !_fullRange && !_isZoomed,
          onSelected: (_) => setState(() {
            _fullRange = false;
            _resetZoom();
          }),
        ),
        ChoiceChip(
          label: const Text('0–1190 Hz'),
          selected: _fullRange && !_isZoomed,
          onSelected: (_) => setState(() {
            _fullRange = true;
            _resetZoom();
          }),
        ),
        FilterChip(
          label: const Text('dB'),
          selected: _useDb,
          onSelected: (value) => setState(() => _useDb = value),
        ),
        ChoiceChip(
          label: const Text('100 ms'),
          selected: !_longWindow,
          onSelected: (_) => _setLongWindow(false),
        ),
        ChoiceChip(
          label: const Text('400 ms'),
          selected: _longWindow,
          onSelected: (_) => _setLongWindow(true),
        ),
      ],
    );
  }

  /// Datos del pico tocado y boton para marcarlo como aire, tapa o fondo.
  Widget _buildSelectedPeak(SpectrumResult spectrum) {
    final i = _selectedIndex;
    if (i == null || i < 0 || i >= spectrum.frequencies.length) {
      return const SizedBox.shrink();
    }
    final f = _frequencyAt(i);
    final small = Theme.of(context).textTheme.bodySmall;
    final stats = _showingAverage ? _multi!.statsForPeak(i) : null;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(
          children: [
            const Icon(Icons.circle, size: 10, color: Colors.red),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Pico tocado: ${f.toStringAsFixed(2)} Hz',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '${NoteMap.nearestNoteName(f)}, ${NoteMap.centsText(f)}',
                    style: small,
                  ),
                  if (stats != null)
                    Text(
                      '± ${stats.stdDev.toStringAsFixed(2)} Hz '
                      '(${stats.usedCount} de ${stats.hits.length} golpes)',
                      style: small,
                    ),
                  Text(
                    'Amplitud: ${spectrum.magnitudes[i].toStringAsFixed(3)}',
                    style: small,
                  ),
                ],
              ),
            ),
            PopupMenuButton<VoidCallback>(
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                for (final mode in BodyMode.values)
                  PopupMenuItem(
                    value: () => _assignMode(mode, i),
                    child: Row(
                      children: [
                        Icon(Icons.circle, size: 12, color: mode.color),
                        const SizedBox(width: 8),
                        Text(mode.label),
                      ],
                    ),
                  ),
                if (_modes.containsValue(i))
                  PopupMenuItem(
                    value: () => _clearModeAt(i),
                    child: const Text('Quitar marca'),
                  ),
              ],
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Marcar como'),
                    Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _assignMode(BodyMode mode, int index) {
    setState(() {
      // Un mismo pico no puede ser dos modos a la vez.
      _modes = {
        for (final e in _modes.entries)
          if (e.value != index && e.key != mode) e.key: e.value,
        mode: index,
      };
    });
    _saveModes();
  }

  void _clearModeAt(int index) {
    setState(() {
      _modes = {
        for (final e in _modes.entries)
          if (e.value != index) e.key: e.value,
      };
    });
    _saveModes();
  }

  /// Guarda las marcas de esta grabacion, para esta pantalla y las demas.
  Future<void> _saveModes() async {
    final spectrum = _spectrum!;
    // Las marcas que no se han tocado conservan su frecuencia guardada: con
    // 100 ms, dos modos juntos caen en el mismo pico y se perderia una.
    final saved = _savedModes ?? const <BodyMode, double>{};
    final placed = modesFromFrequencies(spectrum, saved);
    final modes = {
      for (final e in _modes.entries)
        e.key: placed[e.key] == e.value
            ? saved[e.key]!
            : spectrum.frequencies[e.value],
    };
    setState(() => _savedModes = modes);
    await RecordingModes.set(widget.wavFilePath, modes);
  }

  /// Olvida las correcciones y vuelve a la propuesta de la app.
  Future<void> _restoreAutomaticModes() async {
    setState(() {
      _savedModes = null;
      _modes = _modesFor(_spectrum!);
    });
    await RecordingModes.delete(widget.wavFilePath);
  }

  /// Una tarjeta por modo. Al tocarla se selecciona su pico.
  Widget _buildModeCards() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final mode in BodyMode.values) ...[
              if (mode != BodyMode.values.first) const SizedBox(width: 8),
              Expanded(child: _buildModeCard(mode)),
            ],
          ],
        ),
        if (_savedModes != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  'Marcas corregidas por ti y guardadas.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              TextButton.icon(
                onPressed: _restoreAutomaticModes,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Automático'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildModeCard(BodyMode mode) {
    final index = _modes[mode];
    final f = index != null ? _frequencyAt(index) : null;
    final cents = f != null ? NoteMap.centsFromNearest(f).round() : 0;

    return Material(
      color: mode.color.withAlpha(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: mode.color),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: index == null
            ? null
            : () => setState(() => _selectedIndex = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                mode.label,
                style: TextStyle(color: mode.color, fontSize: 12),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  f != null ? '${f.toStringAsFixed(1)} Hz' : '—',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Text(
                f != null
                    ? '${NoteMap.nearestNoteName(f)}  '
                        '${cents > 0 ? '+' : ''}$cents ¢'
                    : 'Sin marcar',
                style: const TextStyle(fontSize: 12),
              ),
              Text(
                index != null
                    ? 'Q ${_qAt(index)?.toStringAsFixed(1) ?? '—'}'
                    : '',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoColumn(String label, String value) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
