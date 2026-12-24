import 'dart:convert';

import 'analysis/plate_calculator.dart';

/// Ficha de una placa de madera analizada (tapa o fondo).
/// Medidas en mm, peso en g, frecuencias en Hz.
/// Tipo de ficha: placa (tapa/fondo, tres golpes) o liston para
/// varetas (solo golpe longitudinal).
enum WoodKind { plate, brace }

/// Grabacion guardada de los golpes de un modo, con el rango y el pico
/// elegidos, para poder volver a abrirla. El archivo esta en la carpeta
/// de [WoodStorage.tapFile].
class TapRecord {
  final String fileName;
  final double peak; // Hz
  final double rangeMin;
  final double rangeMax;
  final DateTime? recordedAt;
  final String note; // ya no se usa: ver [notesOf]

  const TapRecord({
    required this.fileName,
    required this.peak,
    required this.rangeMin,
    required this.rangeMax,
    this.recordedAt,
    this.note = '',
  });

  /// Cuando se grabo. Las primeras grabaciones guardadas no tienen fecha,
  /// pero esta en el nombre del archivo (taps_<milisegundos>.wav).
  DateTime? get date {
    if (recordedAt != null) return recordedAt;
    final match = RegExp(r'taps_(\d+)').firstMatch(fileName);
    final ms = match == null ? null : int.tryParse(match.group(1)!);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Map<String, dynamic> toJson() => {
        'file': fileName,
        'peak': peak,
        'rangeMin': rangeMin,
        'rangeMax': rangeMax,
        if (recordedAt != null) 'date': recordedAt!.toIso8601String(),
      };

  /// Nota de una ficha. Al principio cada grabacion de golpes tenia la suya:
  /// si la ficha es de entonces, se juntan todas.
  static String notesOf(dynamic sheetNote, Map<String, TapRecord> taps) {
    if (sheetNote is String) return sheetNote;
    return [
      for (final e in taps.entries)
        if (e.value.note.isNotEmpty) '${e.key}: ${e.value.note}',
    ].join('\n');
  }

  static Map<String, TapRecord> mapFromJson(dynamic json) {
    final result = <String, TapRecord>{};
    if (json is Map) {
      for (final e in json.entries) {
        final record = TapRecord.fromJson(e.value);
        if (record != null) result[e.key.toString()] = record;
      }
    }
    return result;
  }

  static TapRecord? fromJson(dynamic json) {
    if (json is! Map) return null;
    final file = json['file'];
    final peak = json['peak'];
    final min = json['rangeMin'];
    final max = json['rangeMax'];
    if (file is! String || peak is! num || min is! num || max is! num) {
      return null;
    }
    final date = json['date'];
    final note = json['note'];
    return TapRecord(
      fileName: file,
      peak: peak.toDouble(),
      rangeMin: min.toDouble(),
      rangeMax: max.toDouble(),
      recordedAt: date is String ? DateTime.tryParse(date) : null,
      note: note is String ? note : '',
    );
  }
}

class WoodModel {
  final String id;
  final WoodKind kind;
  String name;
  String species;
  String note;

  // Guitarra objetivo
  double? targetFreq;
  double? boxLength;
  double? lowerBout;

  // Panel actual
  double? panelLength;
  double? panelWidth;
  double? panelThickness;
  double? mass;

  // Golpes medidos
  double? fL;
  double? fC;
  double? fT;

  // Grabaciones de los golpes: 'fL', 'fC', 'fT'
  final Map<String, TapRecord> taps;

  WoodModel({
    required this.id,
    required this.name,
    this.kind = WoodKind.plate,
    this.species = '',
    this.note = '',
    this.targetFreq,
    this.boxLength,
    this.lowerBout,
    this.panelLength,
    this.panelWidth,
    this.panelThickness,
    this.mass,
    this.fL,
    this.fC,
    this.fT,
    Map<String, TapRecord>? taps,
  }) : taps = taps ?? {};

  PlateResult? get result => PlateCalculator.compute(
        panelLengthMm: panelLength,
        panelWidthMm: panelWidth,
        panelThicknessMm: panelThickness,
        massG: mass,
        fL: fL,
        fC: fC,
        fT: fT,
        targetFreq: targetFreq,
        boxLengthMm: boxLength,
        lowerBoutMm: lowerBout,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'species': species,
        'note': note,
        'targetFreq': targetFreq,
        'boxLength': boxLength,
        'lowerBout': lowerBout,
        'panelLength': panelLength,
        'panelWidth': panelWidth,
        'panelThickness': panelThickness,
        'mass': mass,
        'fL': fL,
        'fC': fC,
        'fT': fT,
        if (taps.isNotEmpty)
          'taps': {for (final e in taps.entries) e.key: e.value.toJson()},
      };

  static double? _d(dynamic v) => (v as num?)?.toDouble();

  factory WoodModel.fromJson(Map<String, dynamic> json) {
    final taps = TapRecord.mapFromJson(json['taps']);
    return WoodModel(
        id: json['id'] as String,
        name: json['name'] as String? ?? '',
        kind: json['kind'] == 'brace' ? WoodKind.brace : WoodKind.plate,
        species: json['species'] as String? ?? '',
        note: TapRecord.notesOf(json['note'], taps),
        targetFreq: _d(json['targetFreq']),
        boxLength: _d(json['boxLength']),
        lowerBout: _d(json['lowerBout']),
        panelLength: _d(json['panelLength']),
        panelWidth: _d(json['panelWidth']),
        panelThickness: _d(json['panelThickness']),
        mass: _d(json['mass']),
        fL: _d(json['fL']),
        fC: _d(json['fC']),
        fT: _d(json['fT']),
        taps: taps,
      );
  }

  static List<WoodModel> listFromJson(String jsonStr) {
    final list = jsonDecode(jsonStr) as List<dynamic>;
    return list
        .map((e) => WoodModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static String listToJson(List<WoodModel> woods) =>
      jsonEncode(woods.map((e) => e.toJson()).toList());
}
