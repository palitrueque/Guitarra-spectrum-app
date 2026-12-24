import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'body_modes.dart';
import 'wav_reader.dart';
import 'waterfall_3d_painter.dart';
import 'waterfall_processor.dart';

class WaterfallScreen extends StatefulWidget {
  final WavData wav;
  final Map<BodyMode, double> modeFrequencies; // marcados en el espectro

  const WaterfallScreen({
    super.key,
    required this.wav,
    this.modeFrequencies = const {},
  });

  @override
  State<WaterfallScreen> createState() => _WaterfallScreenState();
}

class _WaterfallScreenState extends State<WaterfallScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  WaterfallResult? _result;

  // Probando con mas rango temporal para ver mejor la caida de la
  // resonancia: 30 ventanas x 25ms = 0.75s en total (en vez de los
  // 15 x 20ms = 280ms originales de plot_wf.m).
  static const int _nfft = 65536;
  static const int _nshift = 30;
  static const double _tshift = 0.025;
  static const double _fMax = 1190.0;

  // Punto de vista.
  static const double _yaw3D = 0.42;
  static const double _pitch3D = 0.5;
  static const double _pitchFlat = 0.02;
  double _yaw = _yaw3D;
  double _pitch = _pitch3D;
  double _zoom = 1;
  double _zoomAtStart = 1;
  Offset _pan = Offset.zero;
  bool _moving = false;

  bool _useDb = false;
  bool _fullRange = false; // false: 50-500 Hz; true: 0-1190 Hz
  WaterfallGrid? _fineGrid;
  WaterfallGrid? _coarseGrid; // mientras se mueve
  List<WaterfallTrace> _traces = [];

  @override
  void initState() {
    super.initState();
    _compute();
  }

  Future<void> _compute() async {
    try {
      final result = await Future(() => WaterfallProcessor.compute(
            widget.wav,
            nfft: _nfft,
            nshift: _nshift,
            tshift: _tshift,
          ));
      if (!mounted) return;
      setState(() {
        _result = result;
        _prepare();
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Error al calcular el waterfall: $e';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Waterfall (evolucion en el tiempo)'),
        centerTitle: true,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text('Calculando $_nshift ventanas de FFT...'),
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

    return LayoutBuilder(
      builder: (context, constraints) {
        // En horizontal hay poca altura: los botones van al lado.
        if (constraints.maxHeight < 420) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildChart()),
                const SizedBox(width: 12),
                SizedBox(
                  width: 220,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildControls(),
                        const SizedBox(height: 8),
                        _buildLegend(),
                        const SizedBox(height: 8),
                        _buildHelp(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildControls(),
              const SizedBox(height: 8),
              Expanded(child: _buildChart()),
              const SizedBox(height: 8),
              _buildLegend(),
              const SizedBox(height: 8),
              _buildHelp(),
            ],
          ),
        );
      },
    );
  }

  /// Prepara lo que se dibuja para el rango elegido.
  void _prepare() {
    final result = _result!;
    final fMin = _fullRange ? 0.0 : 50.0;
    final fMax = _fullRange ? _fMax : 500.0;
    final reference = WaterfallGrid.maxIn(result, fMin, fMax);
    _fineGrid = WaterfallGrid.build(result,
        fMin: fMin, fMax: fMax, columns: 320, reference: reference);
    _coarseGrid = WaterfallGrid.build(result,
        fMin: fMin, fMax: fMax, columns: 120, reference: reference);

    final resolution = result.frequencies[1] - result.frequencies[0];
    _traces = [
      for (final e in widget.modeFrequencies.entries)
        if (e.value >= fMin && e.value <= fMax)
          WaterfallTrace(
            frequency: e.value,
            color: e.key.color,
            values: [
              for (final row in result.magnitudes)
                row[(e.value / resolution).round()] / reference,
            ],
          ),
    ];
  }

  void _setView(double yaw, double pitch) {
    setState(() {
      _yaw = yaw;
      _pitch = pitch;
      _zoom = 1;
      _pan = Offset.zero;
    });
  }

  bool _isView(double yaw, double pitch) => _yaw == yaw && _pitch == pitch;

  Widget _buildControls() {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        ChoiceChip(
          label: const Text('3D'),
          selected: _isView(_yaw3D, _pitch3D),
          onSelected: (_) => _setView(_yaw3D, _pitch3D),
        ),
        ChoiceChip(
          label: const Text('Frente'),
          selected: _isView(0, _pitchFlat),
          onSelected: (_) => _setView(0, _pitchFlat),
        ),
        ChoiceChip(
          label: const Text('Lado'),
          selected: _isView(math.pi / 2, _pitchFlat),
          onSelected: (_) => _setView(math.pi / 2, _pitchFlat),
        ),
        FilterChip(
          label: const Text('dB'),
          selected: _useDb,
          onSelected: (value) => setState(() => _useDb = value),
        ),
        ChoiceChip(
          label: const Text('50–500 Hz'),
          selected: !_fullRange,
          onSelected: (_) => setState(() {
            _fullRange = false;
            _prepare();
          }),
        ),
        ChoiceChip(
          label: const Text('0–1190 Hz'),
          selected: _fullRange,
          onSelected: (_) => setState(() {
            _fullRange = true;
            _prepare();
          }),
        ),
      ],
    );
  }

  Widget _buildChart() {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: (_) => setState(() {
        _moving = true;
        _zoomAtStart = _zoom;
      }),
      onScaleUpdate: (details) => setState(() {
        if (details.pointerCount >= 2) {
          _zoom = (_zoomAtStart * details.scale).clamp(0.7, 5.0).toDouble();
          _pan += details.focalPointDelta;
        } else {
          _yaw = (_yaw + details.focalPointDelta.dx * 0.008)
              .clamp(-math.pi / 2, math.pi / 2)
              .toDouble();
          _pitch = (_pitch + details.focalPointDelta.dy * 0.006)
              .clamp(_pitchFlat, 1.4)
              .toDouble();
        }
      }),
      onScaleEnd: (_) => setState(() => _moving = false),
      onDoubleTap: () => _setView(_yaw3D, _pitch3D),
      child: CustomPaint(
        size: Size.infinite,
        painter: Waterfall3DPainter(
          // Menos puntos mientras se mueve, para que gire con fluidez.
          grid: _moving ? _coarseGrid! : _fineGrid!,
          traces: _traces,
          yaw: _yaw,
          pitch: _pitch,
          zoom: _zoom,
          pan: _pan,
          useDb: _useDb,
          lineColor: scheme.primary,
          surfaceColor: scheme.surface,
          textColor: scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildLegend() {
    final small = Theme.of(context).textTheme.bodySmall;
    if (widget.modeFrequencies.isEmpty) {
      return Text(
        'Marca aire, tapa y fondo en el espectro para ver aquí su caída.',
        style: small,
      );
    }
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        for (final e in widget.modeFrequencies.entries)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 10, color: e.key.color),
              const SizedBox(width: 6),
              Text(
                '${e.key.label} ${e.value.toStringAsFixed(1)} Hz',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildHelp() {
    return Text(
      'Cada línea es el espectro en un instante: al fondo está el golpe y '
      'hacia delante se ve cómo se apaga. Gira con un dedo, acerca con dos y '
      'toca dos veces para volver. En "Lado" con "dB", cuanto más inclinada '
      'es una línea de color, antes se apaga ese modo.',
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}
