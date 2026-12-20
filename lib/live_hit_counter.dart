/// Cuenta golpes en directo a partir del nivel del microfono (dBFS),
/// para el contador y la parada automatica de la grabacion.
/// Misma logica que la captura de las fichas de madera: un golpe es una
/// subida brusca por encima de [minLevelDb], al menos [jumpDb] sobre el
/// maximo de las ultimas lecturas, con [minGapMs] entre golpes.
class LiveHitCounter {
  final double minLevelDb;
  final double jumpDb;
  final int minGapMs;
  final int historyLength;

  int count = 0;
  DateTime? _lastHit;
  final List<double> _recent = [];

  LiveHitCounter({
    this.minLevelDb = -40,
    this.jumpDb = 8,
    this.minGapMs = 400,
    this.historyLength = 5, // 5 lecturas x 20 ms = 100 ms
  });

  void reset() {
    count = 0;
    _lastHit = null;
    _recent.clear();
  }

  /// Procesa una lectura de nivel. Devuelve true si es un golpe nuevo.
  bool feed(double db, [DateTime? now]) {
    final t = now ?? DateTime.now();
    double prevMax = -160;
    for (final v in _recent) {
      if (v > prevMax) prevMax = v;
    }
    _recent.add(db);
    if (_recent.length > historyLength) _recent.removeAt(0);

    final farEnough =
        _lastHit == null || t.difference(_lastHit!).inMilliseconds >= minGapMs;
    if (db >= minLevelDb && db - prevMax >= jumpDb && farEnough) {
      _lastHit = t;
      count++;
      return true;
    }
    return false;
  }
}
