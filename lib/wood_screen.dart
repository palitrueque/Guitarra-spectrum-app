import 'package:flutter/material.dart';

import 'analysis/plate_calculator.dart';
import 'sheet_note.dart';
import 'tap_capture_screen.dart';
import 'tap_record_info.dart';
import 'unsaved_changes_guard.dart';
import 'wood_model.dart';
import 'wood_storage.dart';

/// Ficha de una placa de madera: datos de entrada y resultados en vivo
/// (grosor recomendado segun Gore & Gilet).
class WoodScreen extends StatefulWidget {
  final WoodModel wood;

  const WoodScreen({super.key, required this.wood});

  @override
  State<WoodScreen> createState() => _WoodScreenState();
}

class _WoodScreenState extends State<WoodScreen> {
  late WoodModel _wood;
  bool _isDirty = false;
  late String _savedName; // nombre con el que esta guardada la ficha

  // Grabaciones que pueden sobrar (nuevas o sustituidas): al guardar o al
  // salir se borran las que no use ninguna ficha.
  final Set<String> _tapsToCheck = {};

  late final TextEditingController _nameCtrl;
  late final TextEditingController _speciesCtrl;
  late final TextEditingController _targetFreqCtrl;
  late final TextEditingController _boxLengthCtrl;
  late final TextEditingController _lowerBoutCtrl;
  late final TextEditingController _panelLengthCtrl;
  late final TextEditingController _panelWidthCtrl;
  late final TextEditingController _panelThicknessCtrl;
  late final TextEditingController _massCtrl;
  late final TextEditingController _fLCtrl;
  late final TextEditingController _fCCtrl;
  late final TextEditingController _fTCtrl;

  static String _fmt(double? v) {
    if (v == null) return '';
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  }

  /// Acepta coma o punto como separador decimal.
  static double? _parse(String s) =>
      double.tryParse(s.trim().replaceAll(',', '.'));

  @override
  void initState() {
    super.initState();
    _wood = widget.wood;
    _savedName = _wood.name.trim();
    _nameCtrl = TextEditingController(text: _wood.name);
    _speciesCtrl = TextEditingController(text: _wood.species);
    _targetFreqCtrl = TextEditingController(text: _fmt(_wood.targetFreq));
    _boxLengthCtrl = TextEditingController(text: _fmt(_wood.boxLength));
    _lowerBoutCtrl = TextEditingController(text: _fmt(_wood.lowerBout));
    _panelLengthCtrl = TextEditingController(text: _fmt(_wood.panelLength));
    _panelWidthCtrl = TextEditingController(text: _fmt(_wood.panelWidth));
    _panelThicknessCtrl =
        TextEditingController(text: _fmt(_wood.panelThickness));
    _massCtrl = TextEditingController(text: _fmt(_wood.mass));
    _fLCtrl = TextEditingController(text: _fmt(_wood.fL));
    _fCCtrl = TextEditingController(text: _fmt(_wood.fC));
    _fTCtrl = TextEditingController(text: _fmt(_wood.fT));
  }

  @override
  void dispose() {
    WoodStorage.deleteUnusedTaps(_tapsToCheck.toList());
    for (final c in [
      _nameCtrl,
      _speciesCtrl,
      _targetFreqCtrl,
      _boxLengthCtrl,
      _lowerBoutCtrl,
      _panelLengthCtrl,
      _panelWidthCtrl,
      _panelThicknessCtrl,
      _massCtrl,
      _fLCtrl,
      _fCCtrl,
      _fTCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _isBrace => _wood.kind == WoodKind.brace;

  void _onChanged() {
    setState(() {
      _wood.name = _nameCtrl.text;
      _wood.species = _speciesCtrl.text;
      _wood.targetFreq = _parse(_targetFreqCtrl.text);
      _wood.boxLength = _parse(_boxLengthCtrl.text);
      _wood.lowerBout = _parse(_lowerBoutCtrl.text);
      _wood.panelLength = _parse(_panelLengthCtrl.text);
      _wood.panelWidth = _parse(_panelWidthCtrl.text);
      _wood.panelThickness = _parse(_panelThicknessCtrl.text);
      _wood.mass = _parse(_massCtrl.text);
      _wood.fL = _parse(_fLCtrl.text);
      _wood.fC = _parse(_fCCtrl.text);
      _wood.fT = _parse(_fTCtrl.text);
      _isDirty = true;
    });
  }

  /// Con el mismo nombre actualiza la ficha. Si el nombre ha cambiado,
  /// guarda una ficha nueva y la original se queda como estaba.
  /// (Para cambiar solo el nombre esta "Renombrar" en la lista.)
  Future<void> _save() async {
    final name = _wood.name.trim();
    final isNew = name.isNotEmpty && name != _savedName;
    if (isNew) {
      final json = _wood.toJson();
      json['id'] = WoodStorage.generateId();
      json['name'] = name;
      _wood = WoodModel.fromJson(json);
      _savedName = name;
    }
    await WoodStorage.update(_wood);
    if (!mounted) return;
    setState(() => _isDirty = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isNew ? 'Guardada como ficha nueva: "$name"' : 'Ficha guardada',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return UnsavedChangesGuard(
      hasChanges: _isDirty,
      onSave: _save,
      child: _buildPage(context),
    );
  }

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_wood.name.isEmpty ? 'Ficha de madera' : _wood.name),
        centerTitle: true,
        actions: [
          if (_isDirty)
            IconButton(
              onPressed: _save,
              icon: const Icon(Icons.save),
              tooltip: 'Guardar',
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _textField(_nameCtrl, 'Nombre', bold: true),
            const SizedBox(height: 12),
            _textField(_speciesCtrl, 'Especie', hint: 'Ej: Abeto alemán'),
            const SizedBox(height: 16),
            _buildResults(),
            const SizedBox(height: 24),
            if (!_isBrace) ...[
              _sectionTitle('Guitarra objetivo'),
              const SizedBox(height: 12),
              _numberField(_targetFreqCtrl, 'Frecuencia objetivo', 'Hz'),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                      child: _numberField(_boxLengthCtrl, 'Largo caja', 'mm')),
                  const SizedBox(width: 12),
                  Expanded(
                      child:
                          _numberField(_lowerBoutCtrl, 'Lóbulo inferior', 'mm')),
                ],
              ),
              const SizedBox(height: 24),
            ],
            _sectionTitle(_isBrace ? 'Listón' : 'Panel'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _numberField(_panelLengthCtrl, 'Largo', 'mm')),
                const SizedBox(width: 12),
                Expanded(child: _numberField(_panelWidthCtrl, 'Ancho', 'mm')),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                    child: _numberField(_panelThicknessCtrl, 'Grosor', 'mm')),
                const SizedBox(width: 12),
                Expanded(child: _numberField(_massCtrl, 'Peso', 'g')),
              ],
            ),
            const SizedBox(height: 24),
            _sectionTitle('Golpes medidos'),
            const SizedBox(height: 12),
            _tapField(_fLCtrl, 'Longitudinal fL', PlateMode.longitudinal),
            if (!_isBrace) ...[
              const SizedBox(height: 20),
              _tapField(_fCCtrl, 'Transversal fC', PlateMode.cross),
              const SizedBox(height: 20),
              _tapField(_fTCtrl, 'Torsión fT', PlateMode.twist),
            ],
            const SizedBox(height: 8),
            Text(
              'Pulsa "Medir" para grabar cada golpe (media de varios). '
              'Con "Ver y ajustar" vuelves a abrir la grabación para cambiar '
              'el rango o la frecuencia.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Text(
              _isBrace
                  ? 'Golpea el listón de plano: el grosor es la medida en la '
                      'dirección del golpe. Conviene que sea al menos 20 veces '
                      'más largo que grueso.'
                  : 'Cálculo según Gore & Gilet, "Design" (4.5.2–4.5.3), '
                      'igual que la calculadora Plate Thickness de Rick Molloy.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
      bottomNavigationBar: _isDirty
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.save),
                  label: const Text('Guardar cambios'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            )
          : null,
    );
  }

  Widget _sectionTitle(String title) {
    return Text(title, style: Theme.of(context).textTheme.titleMedium);
  }

  Widget _textField(TextEditingController c, String label,
      {String? hint, bool bold = false}) {
    return TextField(
      controller: c,
      onChanged: (_) => _onChanged(),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      style: bold
          ? const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)
          : null,
    );
  }

  Widget _numberField(TextEditingController c, String label, String unit) {
    return TextField(
      controller: c,
      onChanged: (_) => _onChanged(),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        suffixText: unit,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }

  /// Campo de frecuencia de golpe. Debajo, un boton para medirla con el
  /// microfono y, si hay una grabacion guardada, otro para volver a abrirla.
  Widget _tapField(
      TextEditingController c, String label, PlateMode mode) {
    final hasRecording = _wood.taps.containsKey(_tapKey(mode));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _numberField(c, label, 'Hz'),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _measure(c, mode),
                icon: const Icon(Icons.mic, size: 18),
                label: Text(hasRecording ? 'Medir de nuevo' : 'Medir'),
              ),
            ),
            if (hasRecording) ...[
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _measure(c, mode, openSaved: true),
                  icon: const Icon(Icons.graphic_eq, size: 18),
                  label: const Text('Ver y ajustar'),
                ),
              ),
            ],
          ],
        ),
        if (hasRecording) TapRecordInfo(record: _wood.taps[_tapKey(mode)]!),
      ],
    );
  }

  static String _tapKey(PlateMode mode) {
    switch (mode) {
      case PlateMode.longitudinal:
        return 'fL';
      case PlateMode.cross:
        return 'fC';
      case PlateMode.twist:
        return 'fT';
      case PlateMode.monopole:
        return 'monopole';
    }
  }

  Future<void> _measure(
    TextEditingController c,
    PlateMode mode, {
    bool openSaved = false,
  }) async {
    final key = _tapKey(mode);
    final saved = openSaved ? _wood.taps[key] : null;
    if (saved != null) {
      final file = await WoodStorage.tapFile(saved.fileName);
      final exists = await file.exists();
      if (!mounted) return;
      if (!exists) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se encuentra la grabación')),
        );
        return;
      }
    }

    final result = await Navigator.of(context).push<TapCaptureResult>(
      MaterialPageRoute(
        builder: (_) => TapCaptureScreen(
          mode: mode,
          panelLengthMm: _wood.panelLength,
          panelWidthMm: _wood.panelWidth,
          panelThicknessMm: _wood.panelThickness,
          massG: _wood.mass,
          maxFrequency: _isBrace ? 1200 : 400,
          keepRecording: true,
          savedTap: saved,
        ),
      ),
    );
    if (result == null) return;
    final record = result.record;
    if (record != null) _tapsToCheck.add(record.fileName);
    if (!mounted) {
      WoodStorage.deleteUnusedTaps(_tapsToCheck.toList());
      return;
    }
    final previous = _wood.taps[key];
    if (previous != null) _tapsToCheck.add(previous.fileName);
    if (record != null) {
      _wood.taps[key] = record;
    } else {
      _wood.taps.remove(key);
    }
    c.text = result.frequency.toStringAsFixed(1);
    _onChanged();
  }

  Widget _buildNote() {
    return SheetNote(
      note: _wood.note,
      // La nota se guarda al momento; el resto, con "Guardar cambios".
      onChanged: (note) async {
        setState(() => _wood.note = note);
        await WoodStorage.updateNote(_wood.id, note);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nota guardada')),
        );
      },
    );
  }

  Widget _buildResults() {
    final PlateResult? r = _wood.result;
    final scheme = Theme.of(context).colorScheme;

    if (r == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildNote(),
              const SizedBox(height: 8),
              Text(
                _isBrace
                    ? 'Rellena las medidas del listón, el peso y el golpe fL '
                        'para ver los resultados.'
                    : 'Rellena las medidas del panel, el peso y los tres golpes '
                        'para ver los resultados.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      );
    }

    const dash = '—';
    String gpa(double? pa) =>
        pa == null ? dash : '${(pa / 1e9).toStringAsFixed(2)} GPa';
    String fix(double? v, int d, [String unit = '']) =>
        v == null ? dash : '${v.toStringAsFixed(d)}$unit';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildNote(),
            const Divider(height: 20),
            if (!_isBrace) ...[
              Text('Grosor recomendado',
                  style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              Text(
                r.targetThicknessMm != null
                    ? '${r.targetThicknessMm!.toStringAsFixed(2)} mm'
                    : '$dash (faltan golpes o la guitarra objetivo)',
                style: TextStyle(
                  fontSize: r.targetThicknessMm != null ? 32 : 16,
                  fontWeight: FontWeight.bold,
                  color: scheme.primary,
                ),
              ),
              const Divider(height: 24),
              _resultRow('Peso final del panel', fix(r.projectedMassG, 1, ' g')),
            ],
            _resultRow('Densidad ρ', fix(r.density, 1, ' kg/m³')),
            _resultRow('EL', gpa(r.eL)),
            if (!_isBrace) ...[
              _resultRow('EC', gpa(r.eC)),
              _resultRow('EL / EC', fix(r.eLOverEC, 2)),
              _resultRow('GLC', gpa(r.gLC)),
            ],
            const Divider(height: 24),
            _resultRow('Velocidad cL', fix(r.speedL, 0, ' m/s')),
            if (!_isBrace) _resultRow('Velocidad cC', fix(r.speedC, 0, ' m/s')),
            _resultRow('Índice de radiación R', fix(r.radiationRatio, 1)),
            if (_isBrace)
              _resultRow('Rigidez a flexión EI', fix(r.bendingStiffness, 2, ' N·m²')),
          ],
        ),
      ),
    );
  }

  Widget _resultRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.grey)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
