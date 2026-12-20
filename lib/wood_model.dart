import 'dart:convert';

import 'analysis/plate_calculator.dart';

/// Ficha de una placa de madera analizada (tapa o fondo).
/// Medidas en mm, peso en g, frecuencias en Hz.
/// Tipo de ficha: placa (tapa/fondo, tres golpes) o liston para
/// varetas (solo golpe longitudinal).
enum WoodKind { plate, brace }

class WoodModel {
  final String id;
  final WoodKind kind;
  String name;
  String species;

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

  WoodModel({
    required this.id,
    required this.name,
    this.kind = WoodKind.plate,
    this.species = '',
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
  });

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
      };

  static double? _d(dynamic v) => (v as num?)?.toDouble();

  factory WoodModel.fromJson(Map<String, dynamic> json) => WoodModel(
        id: json['id'] as String,
        name: json['name'] as String? ?? '',
        kind: json['kind'] == 'brace' ? WoodKind.brace : WoodKind.plate,
        species: json['species'] as String? ?? '',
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
      );

  static List<WoodModel> listFromJson(String jsonStr) {
    final list = jsonDecode(jsonStr) as List<dynamic>;
    return list
        .map((e) => WoodModel.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static String listToJson(List<WoodModel> woods) =>
      jsonEncode(woods.map((e) => e.toJson()).toList());
}
