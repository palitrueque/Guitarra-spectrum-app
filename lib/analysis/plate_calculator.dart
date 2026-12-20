import 'dart:math' as math;

/// Resultados del calculo de una placa (tapa o fondo) o de un liston
/// para varetas. Cada valor es null si faltan los datos para calcularlo.
/// Unidades: densidad en kg/m³, modulos en Pa, grosor en mm, masa en g.
class PlateResult {
  final double density;
  final double? eL; // necesita fL
  final double? eC; // necesita fC
  final double? gLC; // necesita fT
  final double? targetThicknessMm; // necesita los tres golpes y la guitarra
  final double? projectedMassG;

  // Seccion de la pieza (m), para la rigidez a flexion EI
  final double widthM;
  final double thicknessM;

  PlateResult({
    required this.density,
    required this.widthM,
    required this.thicknessM,
    this.eL,
    this.eC,
    this.gLC,
    this.targetThicknessMm,
    this.projectedMassG,
  });

  double? get eLOverEC =>
      (eL != null && eC != null && eC! > 0) ? eL! / eC! : null;

  /// Velocidad del sonido a lo largo de la veta: c = √(EL/ρ), en m/s.
  double? get speedL => eL != null ? math.sqrt(eL! / density) : null;

  /// Velocidad del sonido a traves de la veta: c = √(EC/ρ), en m/s.
  double? get speedC => eC != null ? math.sqrt(eC! / density) : null;

  /// Indice de radiacion a lo largo de la veta: R = cL/ρ, en m⁴/(kg·s).
  double? get radiationRatio => speedL != null ? speedL! / density : null;

  /// Rigidez a flexion de la pieza entera: EI = EL · w · h³ / 12, en N·m².
  double? get bendingStiffness => eL != null
      ? eL! * widthM * thicknessM * thicknessM * thicknessM / 12
      : null;
}

/// Calculo de grosor de placa segun Gore & Gilet, "Design" (4.5.2-4.5.3),
/// con las mismas formulas que la calculadora "Plate Thickness" de
/// Rick Molloy. Validado con el ejemplo de esa pagina:
/// panel 555 x 227 x 4,1 mm, 211,4 g, fL 74, fC 109, fT 42 Hz,
/// objetivo 75 Hz, caja 494 mm, lobulo inferior 381 mm
/// -> 409,3 kg/m³, EL 11,91 GPa, EC 0,72 GPa, GLC 0,83 GPa, 2,80 mm, 144,5 g.
class PlateCalculator {
  /// Medidas en mm y g, frecuencias en Hz.
  /// Con medidas y peso se obtiene la densidad; cada golpe (fL, fC, fT)
  /// anade lo que permite calcular. Para el grosor objetivo hacen falta
  /// los tres golpes, [targetFreq], [boxLengthMm] (a = largo de la caja)
  /// y [lowerBoutMm] (b = ancho del lobulo inferior).
  static PlateResult? compute({
    required double? panelLengthMm,
    required double? panelWidthMm,
    required double? panelThicknessMm,
    required double? massG,
    double? fL,
    double? fC,
    double? fT,
    double? targetFreq,
    double? boxLengthMm,
    double? lowerBoutMm,
  }) {
    if (panelLengthMm == null ||
        panelWidthMm == null ||
        panelThicknessMm == null ||
        massG == null) {
      return null;
    }
    if (panelLengthMm <= 0 ||
        panelWidthMm <= 0 ||
        panelThicknessMm <= 0 ||
        massG <= 0) {
      return null;
    }

    final l = panelLengthMm / 1000;
    final w = panelWidthMm / 1000;
    final h = panelThicknessMm / 1000;
    final m = massG / 1000;

    final rho = m / (h * l * w);
    // E = 0,94146 · ρ · l⁴ · f² / h²  (EL con el largo, EC con el ancho)
    final double? eL = (fL != null && fL > 0)
        ? 0.94146 * rho * math.pow(l, 4) * fL * fL / (h * h)
        : null;
    final double? eC = (fC != null && fC > 0)
        ? 0.94146 * rho * math.pow(w, 4) * fC * fC / (h * h)
        : null;
    // G = 1,21585 · ρ · l² · w² · f² / h²
    final double? gLC = (fT != null && fT > 0)
        ? 1.21585 * rho * l * l * w * w * fT * fT / (h * h)
        : null;

    double? thicknessMm;
    double? projectedMassG;
    if (eL != null &&
        eC != null &&
        gLC != null &&
        targetFreq != null &&
        boxLengthMm != null &&
        lowerBoutMm != null &&
        targetFreq > 0 &&
        boxLengthMm > 0 &&
        lowerBoutMm > 0) {
      final a = boxLengthMm / 1000;
      final b = lowerBoutMm / 1000;
      final r = a / b;
      final double denom = eL +
          math.pow(r, 4) * eC +
          r * r * (0.02857 * eL + 1.12 * gLC);
      if (denom > 0) {
        final hTarget =
            0.95977 * targetFreq * a * a * math.sqrt(rho) / math.sqrt(denom);
        thicknessMm = hTarget * 1000;
        projectedMassG = rho * hTarget * l * w * 1000;
      }
    }

    return PlateResult(
      density: rho,
      widthM: w,
      thicknessM: h,
      eL: eL,
      eC: eC,
      gLC: gLC,
      targetThicknessMm: thicknessMm,
      projectedMassG: projectedMassG,
    );
  }
}
