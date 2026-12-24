import 'package:flutter/material.dart';

import 'monopole_model.dart';
import 'monopole_storage.dart';
import 'sheet_note.dart';
import 'tap_capture_screen.dart';
import 'tap_record_info.dart';
import 'unsaved_changes_guard.dart';
import 'wood_storage.dart';

/// Ficha de movilidad de monopolo: metodo dinamico (masa añadida) o
/// estatico (soporte de Gore), con resultados en vivo.
class MonopoleScreen extends StatefulWidget {
  final MonopoleModel item;

  const MonopoleScreen({super.key, required this.item});

  @override
  State<MonopoleScreen> createState() => _MonopoleScreenState();
}

class _MonopoleScreenState extends State<MonopoleScreen> {
  late MonopoleModel _item;
  bool _isDirty = false;

  // Grabaciones que pueden sobrar (nuevas o sustituidas): al salir se borran
  // las que no use ninguna ficha.
  final Set<String> _tapsToCheck = {};

  late final TextEditingController _nameCtrl;
  late final TextEditingController _f0Ctrl;
  late final TextEditingController _f1Ctrl;
  late final TextEditingController _addedMassCtrl;
  late final TextEditingController _fuCtrl;
  late final TextEditingController _testMassCtrl;
  late final TextEditingController _deflectionCtrl;

  static String _fmt(double? v) {
    if (v == null) return '';
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  }

  static double? _parse(String s) =>
      double.tryParse(s.trim().replaceAll(',', '.'));

  @override
  void initState() {
    super.initState();
    _item = widget.item;
    _nameCtrl = TextEditingController(text: _item.name);
    _f0Ctrl = TextEditingController(text: _fmt(_item.f0));
    _f1Ctrl = TextEditingController(text: _fmt(_item.f1));
    _addedMassCtrl = TextEditingController(text: _fmt(_item.addedMassG));
    _fuCtrl = TextEditingController(text: _fmt(_item.fu));
    // La masa se escribe en gramos; el modelo la guarda en kg.
    _testMassCtrl = TextEditingController(
        text: _fmt(_item.testMassKg == null ? null : _item.testMassKg! * 1000));
    _deflectionCtrl = TextEditingController(text: _fmt(_item.deflectionMm));
  }

  @override
  void dispose() {
    WoodStorage.deleteUnusedTaps(_tapsToCheck.toList());
    for (final c in [
      _nameCtrl,
      _f0Ctrl,
      _f1Ctrl,
      _addedMassCtrl,
      _fuCtrl,
      _testMassCtrl,
      _deflectionCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onChanged() {
    setState(() {
      _item.name = _nameCtrl.text;
      _item.f0 = _parse(_f0Ctrl.text);
      _item.f1 = _parse(_f1Ctrl.text);
      _item.addedMassG = _parse(_addedMassCtrl.text);
      _item.fu = _parse(_fuCtrl.text);
      final testMassG = _parse(_testMassCtrl.text);
      _item.testMassKg = testMassG == null ? null : testMassG / 1000;
      _item.deflectionMm = _parse(_deflectionCtrl.text);
      _isDirty = true;
    });
  }

  Future<void> _save() async {
    await MonopoleStorage.update(_item);
    if (!mounted) return;
    setState(() => _isDirty = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Medida guardada')),
    );
  }

  /// [key]: 'f0', 'f1' o 'fu'. Con [openSaved] abre la grabacion guardada.
  Future<void> _measure(
    TextEditingController c,
    String key, {
    bool openSaved = false,
  }) async {
    final saved = openSaved ? _item.taps[key] : null;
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
          mode: PlateMode.monopole,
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
    final previous = _item.taps[key];
    if (previous != null) _tapsToCheck.add(previous.fileName);
    if (record != null) {
      _item.taps[key] = record;
    } else {
      _item.taps.remove(key);
    }
    c.text = result.frequency.toStringAsFixed(1);
    _onChanged();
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
    final isDynamic = _item.method == MonopoleMethod.massLoading;
    return Scaffold(
      appBar: AppBar(
        title: Text(_item.name.isEmpty ? 'Monopolo' : _item.name),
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              onChanged: (_) => _onChanged(),
              decoration: const InputDecoration(
                labelText: 'Nombre',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Text('Tipo de guitarra',
                style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            SegmentedButton<GuitarType>(
              segments: const [
                ButtonSegment(
                    value: GuitarType.classical, label: Text('Clásica')),
                ButtonSegment(
                    value: GuitarType.steel,
                    label: Text('Cuerdas de acero',
                        textAlign: TextAlign.center)),
                ButtonSegment(value: GuitarType.other, label: Text('Otra')),
              ],
              selected: {_item.guitarType},
              onSelectionChanged: (sel) => setState(() {
                _item.guitarType = sel.first;
                _isDirty = true;
              }),
            ),
            const SizedBox(height: 16),
            _buildResults(),
            const SizedBox(height: 24),
            Text('Método', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            SegmentedButton<MonopoleMethod>(
              segments: const [
                ButtonSegment(
                    value: MonopoleMethod.massLoading,
                    label: Text('Dinámico (masa añadida)')),
                ButtonSegment(
                    value: MonopoleMethod.goreJig,
                    label: Text('Estático (Gore)')),
              ],
              selected: {_item.method},
              onSelectionChanged: (sel) => setState(() {
                _item.method = sel.first;
                _isDirty = true;
              }),
            ),
            const SizedBox(height: 16),
            if (isDynamic) ..._dynamicFields() else ..._staticFields(),
            const SizedBox(height: 16),
            Text(
              'Antes de medir: tapa la boca con una tapa rígida y ligera, y '
              'apaga las cuerdas. Fórmulas de la herramienta Monopole '
              'Mobility de Rick Molloy.',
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

  List<Widget> _dynamicFields() => [
        _freqField(_f0Ctrl, 'f0', 'f0: frecuencia sin masa'),
        const SizedBox(height: 12),
        _numberField(_addedMassCtrl, 'Masa añadida sobre el puente', 'g'),
        const SizedBox(height: 12),
        _freqField(_f1Ctrl, 'f1', 'f1: frecuencia con la masa'),
        const SizedBox(height: 8),
        Text(
          'Mide f0, pon la masa sobre el puente y mide f1. Usa entre 50 y '
          '100 g, compacta y bien sujeta justo sobre el puente, y pésala con '
          'precisión. f1 tiene que salir más baja que f0.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ];

  List<Widget> _staticFields() => [
        _freqField(_fuCtrl, 'fu', 'fu: frecuencia del monopolo'),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
                child: _numberField(_testMassCtrl, 'Masa de prueba', 'g')),
            const SizedBox(width: 12),
            Expanded(
                child: _numberField(_deflectionCtrl, 'Deflexión', 'mm')),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Carga la masa sobre el puente con el soporte de Gore y lee la '
          'deflexión en el comparador.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ];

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

  /// Frecuencia, con un boton para medirla y, si hay una grabacion
  /// guardada, otro para volver a abrirla (igual que en las maderas).
  Widget _freqField(TextEditingController c, String key, String label) {
    final hasRecording = _item.taps.containsKey(key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _numberField(c, label, 'Hz'),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _measure(c, key),
                icon: const Icon(Icons.mic, size: 18),
                label: Text(hasRecording ? 'Medir de nuevo' : 'Medir'),
              ),
            ),
            if (hasRecording) ...[
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _measure(c, key, openSaved: true),
                  icon: const Icon(Icons.graphic_eq, size: 18),
                  label: const Text('Ver y ajustar'),
                ),
              ),
            ],
          ],
        ),
        if (hasRecording) TapRecordInfo(record: _item.taps[key]!),
      ],
    );
  }

  Widget _buildNote() {
    return SheetNote(
      note: _item.note,
      // La nota se guarda al momento; el resto, con "Guardar cambios".
      onChanged: (note) async {
        setState(() => _item.note = note);
        await MonopoleStorage.updateNote(_item.id, note);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nota guardada')),
        );
      },
    );
  }

  Widget _buildResults() {
    final r = _item.result;
    if (r == null) {
      final bad = _item.method == MonopoleMethod.massLoading &&
          _item.f0 != null &&
          _item.f1 != null &&
          _item.f1! >= _item.f0!;
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildNote(),
              const SizedBox(height: 8),
              Text(
                bad
                    ? 'f1 tiene que ser más baja que f0: la masa añadida baja la '
                        'frecuencia. Revisa las medidas.'
                    : 'Rellena los datos del método para ver los resultados.',
                style: TextStyle(color: bad ? Colors.red : null),
              ),
            ],
          ),
        ),
      );
    }

    final threshold = _item.scoreThreshold;
    final high = threshold != null && r.score > threshold;
    final color = threshold == null
        ? Theme.of(context).colorScheme.primary
        : (high ? Colors.orange.shade800 : Colors.green.shade700);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildNote(),
            const Divider(height: 20),
            Text('Puntuación de movilidad',
                style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(
              r.score.toStringAsFixed(1),
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            if (threshold != null)
              Text(
                high
                    ? 'Por encima de ~${threshold.toStringAsFixed(0)}: tapa muy '
                        'móvil, puede necesitar construcción compuesta para durar.'
                    : 'Por debajo de ~${threshold.toStringAsFixed(0)}: dentro '
                        'del rango habitual.',
                style: TextStyle(color: color),
              ),
            if (_item.method == MonopoleMethod.massLoading &&
                _item.f0 != null &&
                _item.f1 != null &&
                _item.f1! > 0.9 * _item.f0!) ...[
              const SizedBox(height: 8),
              Text(
                'La frecuencia ha bajado menos de un 10 %: el resultado es '
                'poco fiable. Usa una masa mayor (50–100 g).',
                style: TextStyle(color: Colors.orange.shade800),
              ),
            ],
            const Divider(height: 24),
            _row('Rigidez K', '${r.stiffness.toStringAsFixed(0)} N/m'),
            _row('Masa efectiva Meff',
                '${(r.effectiveMassKg * 1000).toStringAsFixed(1)} g'),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value) {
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
