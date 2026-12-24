import 'dart:convert';
import 'dart:math' as math;

import 'wood_model.dart' show TapRecord;

/// Tipo de guitarra (decide el umbral de referencia de la puntuacion).
enum GuitarType { classical, steel, other }

/// Metodo de medida de la movilidad de monopolo.
/// - dynamic: masa añadida sobre el puente y descenso de frecuencia.
/// - static: soporte de Gore (masa, deflexion con comparador) + frecuencia.
enum MonopoleMethod { massLoading, goreJig }

class MonopoleResult {
  final double stiffness; // K, N/m
  final double effectiveMassKg; // Meff, kg

  MonopoleResult({required this.stiffness, required this.effectiveMassKg});

  /// Puntuacion de movilidad: 1000 / √(K · Meff)
  double get score => 1000 / math.sqrt(stiffness * effectiveMassKg);
}

/// Ficha de movilidad de monopolo de una guitarra (o de una fase de
/// construccion). Formulas de la herramienta "Monopole Mobility" de
/// Rick Molloy. Validado con su ejemplo estatico:
/// m = 1,02 kg, x = 0,18 mm, fu = 153 Hz
/// -> K ≈ 55.570 N/m, Meff ≈ 60 g, puntuacion ≈ 17,3.
class MonopoleModel {
  static const double gravity = 9.80665;

  final String id;
  String name;
  String note;
  String? recordingPath; // grabacion a la que pertenece esta medida
  GuitarType guitarType;
  MonopoleMethod method;

  // Dinamico
  double? f0; // frecuencia sin masa (Hz)
  double? f1; // frecuencia con masa añadida (Hz)
  double? addedMassG; // masa añadida (g)

  // Estatico
  double? fu; // frecuencia del monopolo (Hz)
  double? testMassKg; // masa de prueba (kg)
  double? deflectionMm; // deflexion del puente (mm)

  // Grabaciones de los golpes: 'f0', 'f1', 'fu'
  final Map<String, TapRecord> taps;

  MonopoleModel({
    required this.id,
    required this.name,
    this.note = '',
    this.recordingPath,
    this.guitarType = GuitarType.classical,
    this.method = MonopoleMethod.massLoading,
    this.f0,
    this.f1,
    this.addedMassG,
    this.fu,
    this.testMassKg,
    this.deflectionMm,
    Map<String, TapRecord>? taps,
  }) : taps = taps ?? {};

  /// Umbral orientativo: por encima, la tapa puede necesitar
  /// construccion compuesta para durar. Null si no hay referencia.
  double? get scoreThreshold {
    switch (guitarType) {
      case GuitarType.classical:
        return 30;
      case GuitarType.steel:
        return 20;
      case GuitarType.other:
        return null;
    }
  }

  /// Devuelve null si faltan datos o no son validos.
  MonopoleResult? get result {
    if (method == MonopoleMethod.massLoading) {
      final a = f0, b = f1, mg = addedMassG;
      if (a == null || b == null || mg == null) return null;
      if (a <= 0 || b <= 0 || mg <= 0 || b >= a) return null;
      final m = mg / 1000;
      // Meff = f1² · m / (f0² − f1²);  K = (2π·f0)² · Meff
      final meff = b * b * m / (a * a - b * b);
      final w = 2 * math.pi * a;
      return MonopoleResult(stiffness: w * w * meff, effectiveMassKg: meff);
    } else {
      final f = fu, m = testMassKg, x = deflectionMm;
      if (f == null || m == null || x == null) return null;
      if (f <= 0 || m <= 0 || x <= 0) return null;
      // F = m·g;  K = F / x;  Meff = K / (2π·fu)²
      final k = m * gravity / (x / 1000);
      final w = 2 * math.pi * f;
      return MonopoleResult(stiffness: k, effectiveMassKg: k / (w * w));
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'note': note,
        'recordingPath': recordingPath,
        'guitarType': guitarType.name,
        'method': method.name,
        'f0': f0,
        'f1': f1,
        'addedMassG': addedMassG,
        'fu': fu,
        'testMassKg': testMassKg,
        'deflectionMm': deflectionMm,
        if (taps.isNotEmpty)
          'taps': {for (final e in taps.entries) e.key: e.value.toJson()},
      };

  static double? _d(dynamic v) => (v as num?)?.toDouble();

  factory MonopoleModel.fromJson(Map<String, dynamic> json) {
    final taps = TapRecord.mapFromJson(json['taps']);
    return MonopoleModel(
        id: json['id'] as String,
        name: json['name'] as String? ?? '',
        note: TapRecord.notesOf(json['note'], taps),
        recordingPath: json['recordingPath'] as String?,
        guitarType: GuitarType.values.firstWhere(
          (t) => t.name == json['guitarType'],
          orElse: () => GuitarType.classical,
        ),
        method: json['method'] == 'goreJig'
            ? MonopoleMethod.goreJig
            : MonopoleMethod.massLoading,
        f0: _d(json['f0']),
        f1: _d(json['f1']),
        addedMassG: _d(json['addedMassG']),
        fu: _d(json['fu']),
        testMassKg: _d(json['testMassKg']),
        deflectionMm: _d(json['deflectionMm']),
        taps: taps,
      );
  }

  static List<MonopoleModel> listFromJson(String jsonStr) {
    final list = jsonDecode(jsonStr) as List<dynamic>;
    return list
        .map((e) => MonopoleModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static String listToJson(List<MonopoleModel> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());
}
