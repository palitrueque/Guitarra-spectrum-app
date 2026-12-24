import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'monopole_model.dart';
import 'monopole_screen.dart';
import 'monopole_storage.dart';
import 'sheet_note.dart';

/// Lista de fichas de movilidad de monopolo (una por guitarra o por fase
/// de construccion).
class MonopoleListScreen extends StatefulWidget {
  const MonopoleListScreen({super.key});

  @override
  State<MonopoleListScreen> createState() => _MonopoleListScreenState();
}

class _MonopoleListScreenState extends State<MonopoleListScreen> {
  List<MonopoleModel> _items = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final items = await MonopoleStorage.load();
    if (!mounted) return;
    setState(() {
      _items = items;
      _isLoading = false;
    });
  }

  Future<String?> _askForName({
    required String title,
    String initialValue = '',
  }) {
    final controller = TextEditingController(text: initialValue);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nombre'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  Future<void> _createNew() async {
    final created = await askNameAndNote(
      context,
      title: 'Nueva medida de monopolo',
      nameHint: 'Ej: Maestro 2026 – caja cerrada',
    );
    if (created == null || created.name.isEmpty) return;
    final item = MonopoleModel(
      id: MonopoleStorage.generateId(),
      name: created.name,
      note: created.note,
    );
    await MonopoleStorage.add(item);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => MonopoleScreen(item: item)),
    );
    _load();
  }

  Future<void> _editNote(MonopoleModel item) async {
    final note = await askNote(
      context,
      title: 'Nota: ${item.name}',
      note: item.note,
    );
    if (note == null) return;
    item.note = note;
    await MonopoleStorage.update(item);
    _load();
  }

  Future<void> _rename(MonopoleModel item) async {
    final name = await _askForName(
      title: 'Renombrar medida',
      initialValue: item.name,
    );
    if (name == null || name.trim().isEmpty || name.trim() == item.name) {
      return;
    }
    item.name = name.trim();
    await MonopoleStorage.update(item);
    _load();
  }

  String _summary(MonopoleModel item) {
    final r = item.result;
    final lines = <String>[
      'Movilidad de monopolo: ${item.name}',
      if (item.note.isNotEmpty) 'Nota: ${item.note}',
    ];
    lines.add(item.method == MonopoleMethod.massLoading
        ? 'Metodo dinamico: f0 ${item.f0 ?? '-'} Hz, f1 ${item.f1 ?? '-'} Hz, '
            'masa ${item.addedMassG ?? '-'} g'
        : 'Metodo estatico: fu ${item.fu ?? '-'} Hz, masa '
            '${item.testMassKg == null ? '-' : (item.testMassKg! * 1000).toStringAsFixed(0)} g, deflexion ${item.deflectionMm ?? '-'} mm');
    if (r != null) {
      lines.add('K: ${r.stiffness.toStringAsFixed(0)} N/m');
      lines.add('Meff: ${(r.effectiveMassKg * 1000).toStringAsFixed(1)} g');
      lines.add('Puntuacion: ${r.score.toStringAsFixed(1)}');
    }
    return lines.join('\n');
  }

  Future<void> _share(MonopoleModel item) async {
    final dir = await getTemporaryDirectory();
    final safeName = item.name.replaceAll(RegExp(r'[^\w\- ]'), '_').trim();
    final file = File(
        '${dir.path}/${safeName.isEmpty ? 'monopolo' : safeName}.json');
    await file.writeAsString(
      // Sin las grabaciones de los golpes: se quedan en este telefono.
      const JsonEncoder.withIndent('  ')
          .convert(item.toJson()..remove('taps')),
    );
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: _summary(item)),
    );
  }

  Future<void> _import() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;

    String message;
    try {
      final decoded = jsonDecode(await File(path).readAsString());
      final items = decoded is List ? decoded : [decoded];
      int count = 0;
      for (final it in items) {
        final json = Map<String, dynamic>.from(it as Map);
        if (!json.containsKey('method') && !json.containsKey('f0')) {
          throw const FormatException('no es una ficha de monopolo');
        }
        json['id'] = '${MonopoleStorage.generateId()}_$count';
        json.remove('taps');
        await MonopoleStorage.add(MonopoleModel.fromJson(json));
        count++;
      }
      message = count == 1 ? 'Medida importada' : '$count medidas importadas';
    } catch (_) {
      message = 'No se pudo importar: el archivo no es una medida de monopolo';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
    _load();
  }

  Future<void> _delete(MonopoleModel item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Borrar medida'),
        content: Text('¿Seguro que quieres borrar "${item.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Borrar'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await MonopoleStorage.delete(item.id);
      _load();
    }
  }

  String _subtitle(MonopoleModel item) {
    final r = item.result;
    final method =
        item.method == MonopoleMethod.massLoading ? 'Dinámico' : 'Estático';
    if (r == null) return '$method  |  Faltan datos';
    return '$method  |  K ${r.stiffness.toStringAsFixed(0)} N/m  |  '
        'Meff ${(r.effectiveMassKg * 1000).toStringAsFixed(0)} g  |  '
        'Puntuación ${r.score.toStringAsFixed(1)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Movilidad de monopolo'),
        centerTitle: true,
      ),
      body: _buildBody(),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: _createNew,
                  icon: const Icon(Icons.add),
                  label: const Text('Nueva medida'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _import,
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  label: const Text('Importar'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.speaker_outlined,
                  size: 72, color: Colors.grey.shade400),
              const SizedBox(height: 16),
              Text(
                'No tienes medidas de monopolo todavía',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Crea una medida por guitarra o por fase de construcción.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: _items.length,
        itemBuilder: (context, index) {
          final item = _items[index];
          return ListTile(
            leading: const Icon(Icons.speaker_outlined),
            title: Text(item.name),
            subtitle: Text(
              item.note.isEmpty
                  ? _subtitle(item)
                  : '${_subtitle(item)}\n${item.note.split('\n').first}',
            ),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => MonopoleScreen(item: item)),
              );
              _load();
            },
            trailing: PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'share') _share(item);
                if (value == 'rename') _rename(item);
                if (value == 'note') _editNote(item);
                if (value == 'delete') _delete(item);
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'share', child: Text('Compartir')),
                PopupMenuItem(value: 'rename', child: Text('Renombrar')),
                PopupMenuItem(value: 'note', child: Text('Editar nota')),
                PopupMenuItem(value: 'delete', child: Text('Borrar')),
              ],
            ),
          );
        },
      ),
    );
  }
}
