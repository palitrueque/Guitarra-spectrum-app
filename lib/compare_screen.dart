import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'analysis/body_modes.dart';
import 'analysis/decay_q.dart';
import 'analysis/fft_processor.dart';
import 'analysis/multi_hit.dart';
import 'analysis/octave_bands.dart';
import 'analysis/pinch_zoom.dart';
import 'analysis/waterfall_painter.dart';
import 'analysis/waterfall_processor.dart';
import 'analysis/wav_reader.dart';
import 'recording_modes.dart';

/// Paleta fija de colores para diferenciar cada grabacion comparada.
const List<Color> kCompareColors = [
  Colors.red,
  Colors.blue,
  Colors.green,
  Colors.orange,
  Colors.purple,
];

/// Frecuencia y Q de un modo (aire, tapa o fondo) en una grabacion.
class _ModeValue {
  final double frequency;
  final double? q; // null si no se puede medir

  const _ModeValue(this.frequency, this.q);
}

class CompareScreen extends StatefulWidget {
  final List<String> wavPaths;
  final List<String> names;

  const CompareScreen({
    super.key,
    required this.wavPaths,
    required this.names,
  });

  @override
  State<CompareScreen> createState() => _CompareScreenState();
}

class _CompareScreenState extends State<CompareScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  List<SpectrumResult> _spectra = [];
  List<List<OctaveBand>> _bandsList = [];
  List<List<OctaveIndex>> _indicesList = [];
  List<WaterfallResult> _waterfalls = [];
  List<WavData> _wavs = [];
  List<Map<BodyMode, double>?> _savedModes = []; // null: automaticas
  List<double> _references = []; // pico mas alto de cada curva
  List<Map<BodyMode, _ModeValue>> _modeValues = [];
  double? _selectedFrequency;

  // Vista del grafico.
  bool _longWindow = true; // 400 ms; false: 100 ms
  bool _normalized = true; // cada curva, en % de su pico mas alto
  bool _fullRange = false; // false: 50-500 Hz; true: 0-1190 Hz
  double? _zoomMin; // null si no hay zoom
  double? _zoomMax;
  bool _pinching = false;
  bool _scrollLocked = false; // la pagina no se mueve con dos dedos
  double? _selectedBeforeTouch;
  static const double _axisWidth = 40;

  bool get _isZoomed => _zoomMin != null;
  double get _viewMin => _zoomMin ?? (_fullRange ? 0 : 50);
  double get _viewMax => _zoomMax ?? (_fullRange ? _fMax : 500);

  void _resetZoom() {
    _zoomMin = null;
    _zoomMax = null;
  }

  double get _axisInterval {
    final span = _viewMax - _viewMin;
    if (span > 600) return 100;
    if (span > 250) return 50;
    if (span > 120) return 20;
    if (span > 60) return 10;
    return 5;
  }

  // Parametros ORIGINALES de plot_wf.m / spectrum.m (no los ampliados
  // de la pantalla individual): 15 ventanas x 20ms = 280ms.
  static const int _wfNshift = 15;
  static const double _wfTshift = 0.02;

  static const int _nfft = 65536;
  static const double _fMax = 1190.0;
  static const double _dbOffset = 30.0;

  @override
  void initState() {
    super.initState();
    _compute();
  }

  Future<void> _compute() async {
    try {
      final table = await OctaveBandsCalculator.loadTable();
      final wavs = <WavData>[];
      final savedModes = <Map<BodyMode, double>?>[];
      final bandsList = <List<OctaveBand>>[];
      final indicesList = <List<OctaveIndex>>[];
      final waterfalls = <WaterfallResult>[];

      for (final path in widget.wavPaths) {
        final wav = await WavReader.readFile(path);
        final fullSpectrum = FftProcessor.computeSpectrum(wav, nfft: _nfft);
        final bands = OctaveBandsCalculator.compute(fullSpectrum, table);
        final indices = OctaveIndexCalculator.compute(bands);
        final waterfall = WaterfallProcessor.compute(
          wav,
          nfft: _nfft,
          nshift: _wfNshift,
          tshift: _wfTshift,
        );
        wavs.add(wav);
        savedModes.add(await RecordingModes.get(path));
        bandsList.add(bands);
        indicesList.add(indices);
        waterfalls.add(waterfall);
      }

      if (!mounted) return;
      setState(() {
        _wavs = wavs;
        _savedModes = savedModes;
        _computeSpectra();
        _bandsList = bandsList;
        _indicesList = indicesList;
        _waterfalls = waterfalls;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Error al comparar las grabaciones: $e';
        _isLoading = false;
      });
    }
  }

  /// Curvas y tabla de modos con la ventana elegida. Si la grabacion tiene
  /// varios golpes, se usa la media de todos.
  void _computeSpectra() {
    final spectra = <SpectrumResult>[];
    final references = <double>[];
    final modeValues = <Map<BodyMode, _ModeValue>>[];

    for (int w = 0; w < _wavs.length; w++) {
      final wav = _wavs[w];
      final multi = MultiHitAnalyzer.analyze(
        wav,
        nfft: _nfft,
        fMin: 0,
        fMax: _fMax,
        longWindow: _longWindow,
      );
      final averaged = multi != null && multi.hitCount >= 2;
      final spectrum = averaged
          ? SpectrumResult(
              frequencies: multi.frequencies,
              magnitudes: multi.averageMagnitudes,
              frequencyResolution: multi.frequencyResolution,
              // sliceRange vuelve a buscar el pico mas alto.
              peakFrequency: 0,
              peakMagnitude: 0,
            ).sliceRange(0, _fMax)
          : FftProcessor.computeSpectrum(
              wav,
              nfft: _nfft,
              longWindow: _longWindow,
            ).sliceRange(0, _fMax);

      // Por debajo de 50 Hz solo hay ruido: no cuenta como pico mas alto.
      double reference = 0;
      for (int i = 0; i < spectrum.frequencies.length; i++) {
        if (spectrum.frequencies[i] >= 50 &&
            spectrum.magnitudes[i] > reference) {
          reference = spectrum.magnitudes[i];
        }
      }

      final starts = DecayQ.hitStarts(wav);
      final saved = _savedModes[w];
      final modes = saved == null
          ? BodyModeDetector.detect(spectrum)
          : modesFromFrequencies(spectrum, saved);
      spectra.add(spectrum);
      references.add(reference > 0 ? reference : 1);
      modeValues.add({
        for (final e in modes.entries)
          e.key: _ModeValue(
            averaged
                ? multi.statsForPeak(e.value).mean
                : spectrum.frequencies[e.value],
            DecayQ.compute(wav, starts, spectrum.frequencies[e.value]),
          ),
      });
    }

    _spectra = spectra;
    _references = references;
    _modeValues = modeValues;
  }

  void _setLongWindow(bool value) {
    if (value == _longWindow) return;
    setState(() {
      _longWindow = value;
      _computeSpectra();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Comparar grabaciones'),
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
            Text('Calculando espectros...'),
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

    return SingleChildScrollView(
      physics: _scrollLocked ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildLegend(),
          const SizedBox(height: 20),
          Text(
            'Espectro de frecuencias',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          _buildViewControls(),
          const SizedBox(height: 12),
          SizedBox(height: 380, child: _buildSpectrumChart()),
          const SizedBox(height: 8),
          Center(
            child: Text(
              _isZoomed
                  ? 'Frecuencia [Hz] · doble toque para quitar el zoom'
                  : 'Frecuencia [Hz] · dos dedos para hacer zoom',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 8),
          _buildSelectedInfo(),
          const SizedBox(height: 28),
          Text(
            'Aire, tapa y fondo',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          _buildModesTable(),
          const SizedBox(height: 28),
          Text(
            'Nivel medio por bandas de octava (dB)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          SizedBox(height: 380, child: _buildOctaveBandsChart()),
          const SizedBox(height: 8),
          Center(
            child: Text(
              'Frecuencia central [Hz]  (desliza para ver todas las bandas)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 28),
          Text(
            'Indices agregados por rango de frecuencia',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          _buildIndicesTable(),
          const SizedBox(height: 28),
          Text(
            'Waterfall (parametros originales: 15 ventanas x 20ms)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          _buildMiniWaterfalls(),
        ],
      ),
    );
  }

  Widget _buildMiniWaterfalls() {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (int i = 0; i < _waterfalls.length; i++)
          SizedBox(
            width: 160,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: kCompareColors[i % kCompareColors.length],
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.names[i],
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  height: 140,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: CustomPaint(
                    painter: WaterfallPainter(
                      _waterfalls[i],
                      _fMax,
                      kCompareColors[i % kCompareColors.length],
                    ),
                    child: Container(),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildIndicesTable() {
    if (_indicesList.isEmpty || _indicesList.first.isEmpty) {
      return const SizedBox();
    }
    final numIndices = _indicesList.first.length;
    final numRecordings = _indicesList.length;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        border: TableBorder.all(color: Colors.grey.shade300),
        defaultColumnWidth: const IntrinsicColumnWidth(),
        children: [
          TableRow(
            decoration: BoxDecoration(color: Colors.grey.shade200),
            children: [
              const _TableHeaderCell('Rango'),
              for (int r = 0; r < numRecordings; r++)
                _TableHeaderCell(
                  '',
                  dotColor: kCompareColors[r % kCompareColors.length],
                ),
            ],
          ),
          for (int i = 0; i < numIndices; i++)
            TableRow(
              decoration: BoxDecoration(
                color: _indicesList.first[i].label.startsWith('Diferencia')
                    ? Colors.amber.shade50
                    : null,
              ),
              children: [
                _TableCell(
                  _indicesList.first[i].label,
                  bold: _indicesList.first[i].label.startsWith('Diferencia'),
                ),
                for (int r = 0; r < numRecordings; r++)
                  _TableCell(
                    _indicesList[r][i].valueDb.isNaN
                        ? '-'
                        : _indicesList[r][i].valueDb.toStringAsFixed(2),
                    bold: _indicesList.first[i].label.startsWith('Diferencia'),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildLegend() {
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      children: [
        for (int i = 0; i < widget.names.length; i++)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: kCompareColors[i % kCompareColors.length],
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(widget.names[i], style: const TextStyle(fontSize: 13)),
            ],
          ),
      ],
    );
  }

  /// Indice de [spectrum] mas cercano a [frequency]. Las grabaciones
  /// importadas pueden tener otra frecuencia de muestreo, asi que el mismo
  /// indice no es la misma frecuencia en todas.
  int _indexAt(SpectrumResult spectrum, double frequency) =>
      ((frequency - spectrum.frequencies.first) / spectrum.frequencyResolution)
          .round()
          .clamp(0, spectrum.frequencies.length - 1);

  /// Altura en el grafico: porcentaje del pico mas alto de esa grabacion, o
  /// la amplitud real.
  double _yValue(int recording, int index) {
    final m = _spectra[recording].magnitudes[index];
    return _normalized ? 100 * m / _references[recording] : m;
  }

  /// Desde la frecuencia tocada, sube hacia el pico mas cercano usando el
  /// MAXIMO entre todas las curvas en cada punto (asi el "pico" tiene en
  /// cuenta a la grabacion que mas resalte ahi, sea cual sea).
  double _snapToNearestPeak(double frequency) {
    final base = _spectra.first;
    final n = base.frequencies.length;
    double combinedAt(int i) {
      double m = 0;
      for (int r = 0; r < _spectra.length; r++) {
        final y = _yValue(r, _indexAt(_spectra[r], base.frequencies[i]));
        if (y > m) m = y;
      }
      return m;
    }

    int idx = _indexAt(base, frequency);
    while (true) {
      final current = combinedAt(idx);
      final left = idx > 0 ? combinedAt(idx - 1) : -1.0;
      final right = idx < n - 1 ? combinedAt(idx + 1) : -1.0;
      if (left <= current && right <= current) break;
      idx += right >= left ? 1 : -1;
    }
    return base.frequencies[idx];
  }

  /// Rango visible, curvas igualadas y ventana de analisis.
  Widget _buildViewControls() {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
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
          label: const Text('Igualar curvas'),
          selected: _normalized,
          onSelected: (value) => setState(() => _normalized = value),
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

  Widget _buildSpectrumChart() {
    final xMin = _viewMin;
    final xMax = _viewMax;

    // Solo los puntos visibles (y uno mas a cada lado): con varias curvas,
    // asi el zoom va mas fluido.
    final bars = <LineChartBarData>[];
    double maxY = 0;
    for (int r = 0; r < _spectra.length; r++) {
      final s = _spectra[r];
      final from = (_indexAt(s, xMin) - 1).clamp(0, s.frequencies.length - 1);
      final to = (_indexAt(s, xMax) + 1).clamp(0, s.frequencies.length - 1);
      final spots = <FlSpot>[];
      for (int i = from; i <= to; i++) {
        final y = _yValue(r, i);
        if (y > maxY) maxY = y;
        spots.add(FlSpot(s.frequencies[i], y));
      }
      final f = _selectedFrequency;
      final selected =
          f != null && f >= xMin && f <= xMax ? _indexAt(s, f) - from : null;
      bars.add(
        LineChartBarData(
          spots: spots,
          isCurved: false,
          color: kCompareColors[r % kCompareColors.length],
          barWidth: 1.3,
          dotData: const FlDotData(show: false),
          showingIndicators:
              selected != null && selected >= 0 && selected < spots.length
                  ? [selected]
                  : [],
        ),
      );
    }
    if (maxY <= 0) maxY = 1;

    return PinchZoom(
      axisWidth: _axisWidth,
      viewMin: xMin,
      viewMax: xMax,
      limit: _fMax,
      onTouchStart: () {
        _pinching = false;
        _selectedBeforeTouch = _selectedFrequency;
      },
      onPinchStart: () => setState(() {
        _pinching = true;
        _scrollLocked = true;
        // El primer dedo pudo cambiar el pico tocado: se deja como estaba.
        _selectedFrequency = _selectedBeforeTouch;
      }),
      onZoom: (min, max) => setState(() {
        _zoomMin = min;
        _zoomMax = max;
      }),
      onTouchEnd: () {
        if (_scrollLocked) setState(() => _scrollLocked = false);
      },
      onDoubleTap: () {
        if (_isZoomed) setState(_resetZoom);
      },
      child: LineChart(
        duration: Duration.zero,
        LineChartData(
          minX: xMin,
          maxX: xMax,
          minY: 0,
          maxY: maxY * 1.1,
          clipData: const FlClipData.all(),
          gridData: const FlGridData(show: true),
          borderData: FlBorderData(show: true),
          titlesData: FlTitlesData(
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: _axisInterval,
                minIncluded: !_isZoomed,
                maxIncluded: !_isZoomed,
                reservedSize: 28,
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
                maxIncluded: false,
                getTitlesWidget: (value, meta) => _normalized
                    ? Text(
                        '${value.toStringAsFixed(value < 10 ? 1 : 0)}%',
                        style: const TextStyle(fontSize: 10),
                      )
                    : defaultGetTitle(value, meta),
              ),
            ),
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          ),
          lineBarsData: bars,
          lineTouchData: LineTouchData(
            enabled: true,
            handleBuiltInTouches: false,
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
                  const FlLine(color: Colors.transparent),
                  FlDotData(
                    getDotPainter: (spot, percent, bar, index) =>
                        FlDotCirclePainter(
                      radius: 4,
                      color: bar.color ?? Colors.black,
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
              final f = _snapToNearestPeak(response.lineBarSpots!.first.x);
              if (f != _selectedFrequency) {
                setState(() => _selectedFrequency = f);
              }
            },
          ),
        ),
      ),
    );
  }

  /// Altura de cada curva en la frecuencia tocada.
  Widget _buildSelectedInfo() {
    final f = _selectedFrequency;
    if (f == null) {
      return Text(
        'Toca un pico para ver su valor en cada grabación.',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Frecuencia tocada: ${f.toStringAsFixed(1)} Hz',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            for (int r = 0; r < _spectra.length; r++)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    _dot(r),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.names[r],
                        style: const TextStyle(fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      _normalized
                          ? '${_yValue(r, _indexAt(_spectra[r], f)).toStringAsFixed(0)} %'
                          : _yValue(r, _indexAt(_spectra[r], f))
                              .toStringAsFixed(1),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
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

  Widget _dot(int recording) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: kCompareColors[recording % kCompareColors.length],
        shape: BoxShape.circle,
      ),
    );
  }

  /// Aire, tapa y fondo de cada grabacion, con su frecuencia y su Q.
  Widget _buildModesTable() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Table(
          border: TableBorder.all(color: Colors.grey.shade300),
          columnWidths: const {0: FlexColumnWidth(1.3)},
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            TableRow(
              decoration: BoxDecoration(color: Colors.grey.shade200),
              children: [
                const _TableHeaderCell('Guitarra'),
                for (final mode in BodyMode.values)
                  _TableHeaderCell(mode.label),
              ],
            ),
            for (int r = 0; r < _modeValues.length; r++)
              TableRow(
                children: [
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                    child: Row(
                      children: [
                        _dot(r),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            widget.names[r],
                            style: const TextStyle(fontSize: 12),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final mode in BodyMode.values)
                    _TableCell(_modeText(_modeValues[r][mode])),
                ],
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'La app propone qué pico es cada uno. Si alguno no cuadra, abre esa '
          'grabación y corrígelo con "Marcar como": aquí se usará tu marca.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  String _modeText(_ModeValue? value) {
    if (value == null) return '—';
    final q = value.q?.toStringAsFixed(1) ?? '—';
    return '${value.frequency.toStringAsFixed(1)} Hz\nQ $q';
  }

  Widget _buildOctaveBandsChart() {
    if (_bandsList.isEmpty) return const SizedBox();
    final numBands = _bandsList.first.length;

    double minDb = 0;
    double maxDb = 0;
    for (final bands in _bandsList) {
      for (final b in bands) {
        if (b.averageDb.isNaN) continue;
        if (b.averageDb < minDb) minDb = b.averageDb;
        if (b.averageDb > maxDb) maxDb = b.averageDb;
      }
    }
    final screenMax = ((maxDb + _dbOffset) + 5).clamp(40.0, 200.0).ceilToDouble();
    final lowestScreenValue = minDb + _dbOffset;
    final effectiveMin = lowestScreenValue < 0 ? lowestScreenValue - 5 : 0.0;

    const groupWidth = 14.0;
    final barsPerGroup = _bandsList.length;
    final chartWidth = numBands * (groupWidth * barsPerGroup + 14) + 20;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: chartWidth,
        child: BarChart(
          BarChartData(
            minY: effectiveMin,
            maxY: screenMax,
            gridData: const FlGridData(show: true),
            borderData: FlBorderData(show: true),
            titlesData: FlTitlesData(
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 36,
                  getTitlesWidget: (value, meta) {
                    final i = value.toInt();
                    if (i < 0 || i >= numBands) return const SizedBox();
                    return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _bandsList.first[i].centerFrequency.toStringAsFixed(0),
                        style: const TextStyle(fontSize: 9),
                      ),
                    );
                  },
                ),
              ),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 44,
                  interval: 10,
                  getTitlesWidget: (value, meta) {
                    final realDb = value - _dbOffset;
                    return Text(
                      realDb.toStringAsFixed(0),
                      style: const TextStyle(fontSize: 10),
                    );
                  },
                ),
              ),
              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            ),
            barGroups: [
              for (int bandIdx = 0; bandIdx < numBands; bandIdx++)
                BarChartGroupData(
                  x: bandIdx,
                  barsSpace: 2,
                  barRods: [
                    for (int r = 0; r < _bandsList.length; r++)
                      BarChartRodData(
                        toY: _bandsList[r][bandIdx].averageDb.isNaN
                            ? 0
                            : _bandsList[r][bandIdx].averageDb + _dbOffset,
                        width: groupWidth,
                        color: kCompareColors[r % kCompareColors.length],
                        borderRadius: BorderRadius.zero,
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TableHeaderCell extends StatelessWidget {
  final String text;
  final Color? dotColor;
  const _TableHeaderCell(this.text, {this.dotColor});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
            ),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _TableCell extends StatelessWidget {
  final String text;
  final bool bold;
  const _TableCell(this.text, {this.bold = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }
}
