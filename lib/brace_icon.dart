import 'package:flutter/material.dart';

/// Icono de la tablilla para varetaje: un prisma alargado en 3D.
class BraceIcon extends StatelessWidget {
  final double size;
  final Color? color;

  const BraceIcon({super.key, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _BracePainter(
        color ?? IconTheme.of(context).color ?? Colors.black,
      ),
    );
  }
}

class _BracePainter extends CustomPainter {
  final Color color;

  _BracePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    // Dibujado sobre una cuadricula de 24 x 24.
    final k = size.width / 24;
    const corner = Offset(6.4, 20); // esquina inferior delantera
    const along = Offset(15.5, -8.9); // largo
    const across = Offset(-4.4, -2.5); // ancho
    const up = Offset(0, -4.6); // grosor

    void face(Offset origin, Offset a, Offset b, int alpha) {
      final path = Path()
        ..addPolygon(
          [
            for (final p in [origin, origin + a, origin + a + b, origin + b])
              p * k,
          ],
          true,
        );
      canvas.drawPath(path, Paint()..color = color.withAlpha(alpha));
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 1.3 * k,
      );
    }

    face(corner, along, up, 110); // lado largo
    face(corner, across, up, 190); // testa
    face(corner + up, along, across, 35); // cara superior
  }

  @override
  bool shouldRepaint(_BracePainter oldDelegate) => oldDelegate.color != color;
}
