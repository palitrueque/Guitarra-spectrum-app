import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Gestos de zoom en frecuencia para un grafico: dos dedos para acercar,
/// alejar y desplazarse; doble toque para volver a la vista normal.
/// Los toques con un dedo siguen llegando al grafico.
class PinchZoom extends StatefulWidget {
  final double axisWidth; // ancho del eje vertical, a la izquierda
  final double viewMin; // rango que se esta viendo (Hz)
  final double viewMax;
  final double limit; // frecuencia maxima
  final double minSpan;
  final VoidCallback onTouchStart; // primer dedo
  final VoidCallback onPinchStart; // segundo dedo
  final void Function(double min, double max) onZoom;
  final VoidCallback onTouchEnd; // se ha levantado el ultimo dedo
  final VoidCallback onDoubleTap;
  final Widget child;

  const PinchZoom({
    super.key,
    required this.axisWidth,
    required this.viewMin,
    required this.viewMax,
    required this.onTouchStart,
    required this.onPinchStart,
    required this.onZoom,
    required this.onTouchEnd,
    required this.onDoubleTap,
    required this.child,
    this.limit = 1190,
    this.minSpan = 40,
  });

  @override
  State<PinchZoom> createState() => _PinchZoomState();
}

class _PinchZoomState extends State<PinchZoom> {
  final Map<int, Offset> _pointers = {};
  bool _pinched = false;
  bool _moved = false;
  double _distance = 1;
  double _anchorHz = 0; // frecuencia que queda entre los dos dedos
  double _span = 0;
  Offset _downPosition = Offset.zero;
  DateTime? _lastTapTime;
  Offset _lastTapPosition = Offset.zero;

  double get _plotWidth =>
      math.max(1.0, (context.size?.width ?? 0) - widget.axisWidth);

  double _center(List<Offset> p) =>
      (p[0].dx + p[1].dx) / 2 - widget.axisWidth;

  double _spread(List<Offset> p) => math.max(20.0, (p[0] - p[1]).distance);

  void _start() {
    final points = _pointers.values.toList();
    _distance = _spread(points);
    _span = widget.viewMax - widget.viewMin;
    _anchorHz = widget.viewMin + _center(points) / _plotWidth * _span;
  }

  void _down(PointerDownEvent event) {
    if (_pointers.isEmpty) {
      _pinched = false;
      _moved = false;
      _downPosition = event.localPosition;
      widget.onTouchStart();
    }
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) {
      _pinched = true;
      _start();
      widget.onPinchStart();
    }
  }

  void _move(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    if ((event.localPosition - _downPosition).distance > 12) _moved = true;
    if (_pointers.length != 2) return;

    final points = _pointers.values.toList();
    final span = (_span * _distance / _spread(points))
        .clamp(widget.minSpan, widget.limit)
        .toDouble();
    final start = (_anchorHz - _center(points) / _plotWidth * span)
        .clamp(0.0, widget.limit - span)
        .toDouble();
    widget.onZoom(start, start + span);
  }

  void _up(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.length == 2) _start();
    if (_pointers.isNotEmpty) return;
    widget.onTouchEnd();

    if (_pinched || _moved || event is PointerCancelEvent) {
      _lastTapTime = null;
      return;
    }
    final now = DateTime.now();
    if (_lastTapTime != null &&
        now.difference(_lastTapTime!).inMilliseconds < 350 &&
        (event.localPosition - _lastTapPosition).distance < 40) {
      _lastTapTime = null;
      widget.onDoubleTap();
    } else {
      _lastTapTime = now;
      _lastTapPosition = event.localPosition;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: widget.child,
    );
  }
}
