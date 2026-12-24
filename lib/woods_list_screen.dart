import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'brace_icon.dart';
import 'sheet_note.dart';
import 'wood_model.dart';
import 'wood_screen.dart';
import 'wood_storage.dart';

/// Lista de fichas de un tipo: tablas para tapa o tablillas para varetaje.
class WoodsListScreen extends StatefulWidget {
  final WoodKind kind;

  const WoodsListScreen({super.key, required this.kind});

  @override
  State<WoodsListScreen> createState() => _WoodsListScreenState();
}

class _WoodsListScreenState extends State<WoodsListScreen> {
  List<WoodModel> _woods = [];
  bool _isLoading = true;

  bool get _isBrace => widget.kind == WoodKind.brace;
  String get _title => _isBrace ? 'Tablillas para varetaje' : 'Tablas para tapa';
  String get _itemName => _isBrace ? 'tablilla' : 'tabla';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final all = await WoodStorage.load();
    if (!mounted) return;
    setState(() {
      _woods = all.where((w) => w.kind == widget.kind).toList();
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
      title: _isBrace ? 'Nueva tablilla' : 'Nueva tabla',
      nameHint: _isBrace ? 'Ej: Tablilla abeto 3' : 'Ej: Tapa abeto 12',
    );
    if (created == null || created.name.isEmpty) return;

    final wood = WoodModel(
      id: WoodStorage.generateId(),
      name: created.name,
      note: created.note,
      kind: widget.kind,
    );
    await WoodStorage.add(wood);
    if (!mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => WoodScreen(wood: wood)),
    );
    _load();
  }

  Future<void> _editNote(WoodModel wood) async {
    final note = await askNote(
      context,
      title: 'Nota: ${wood.name}',
      note: wood.note,
    );
    if (note == null) return;
    wood.note = note;
    await WoodStorage.update(wood);
    _load();
  }

  Future<void> _rename(WoodModel wood) async {
    final name = await _askForName(
      title: 'Renombrar $_itemName',
      initialValue: wood.name,
    );
    if (name == null || name.trim().isEmpty || name.trim() == wood.name) {
      return;
    }
    wood.name = name.trim();
    await WoodStorage.update(wood);
    _load();
  }

  /// Comparte la ficha como archivo .json (para importarla en otro
  /// telefono) con un resumen de los resultados en el texto.
  Future<void> _share(WoodModel wood) async {
    final dir = await getTemporaryDirectory();
    final safeName = wood.name.replaceAll(RegExp(r'[^\w\- ]'), '_').trim();
    final file = File(
        '${dir.path}/${safeName.isEmpty ? 'ficha' : safeName}.json');
    await file.writeAsString(
      // Sin las grabaciones de los golpes: se quedan en este telefono.
      const JsonEncoder.withIndent('  ')
          .convert(wood.toJson()..remove('taps')),
    );
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: _summary(wood),
      ),
    );
  }

  String _summary(WoodModel wood) {
    final r = wood.result;
    final lines = <String>[
      '${_isBrace ? 'Tablilla' : 'Tabla'}: ${wood.name}',
      if (wood.species.isNotEmpty) 'Especie: ${wood.species}',
      if (wood.note.isNotEmpty) 'Nota: ${wood.note}',
    ];
    if (r != null) {
      lines.add('Densidad: ${r.density.toStringAsFixed(1)} kg/m³');
      if (r.eL != null) {
        lines.add('EL: ${(r.eL! / 1e9).toStringAsFixed(2)} GPa');
      }
      if (r.eC != null) {
        lines.add('EC: ${(r.eC! / 1e9).toStringAsFixed(2)} GPa');
      }
      if (r.gLC != null) {
        lines.add('GLC: ${(r.gLC! / 1e9).toStringAsFixed(2)} GPa');
      }
      if (r.speedL != null) {
        lines.add('Velocidad cL: ${r.speedL!.toStringAsFixed(0)} m/s');
      }
      if (r.radiationRatio != null) {
        lines.add(
            'Indice de radiacion R: ${r.radiationRatio!.toStringAsFixed(1)}');
      }
      if (_isBrace && r.bendingStiffness != null) {
        lines.add(
            'Rigidez EI: ${r.bendingStiffness!.toStringAsFixed(2)} N·m²');
      }
      if (r.targetThicknessMm != null) {
        lines.add(
            'Grosor recomendado: ${r.targetThicknessMm!.toStringAsFixed(2)} mm');
      }
    }
    return lines.join('\n');
  }

  /// Importa una ficha .json compartida antes. Se anade como ficha nueva
  /// (no sobrescribe ninguna) y en la lista del tipo que indique el archivo.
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
      final content = await File(path).readAsString();
      final decoded = jsonDecode(content);
      final items = decoded is List ? decoded : [decoded];
      int count = 0;
      int otherKind = 0;
      for (final item in items) {
        final json = Map<String, dynamic>.from(item as Map);
        json['id'] = '${WoodStorage.generateId()}_$count';
        json.remove('taps');
        final wood = WoodModel.fromJson(json);
        await WoodStorage.add(wood);
        count++;
        if (wood.kind != widget.kind) otherKind++;
      }
      message = count == 1 ? 'Ficha importada' : '$count fichas importadas';
      if (otherKind > 0) {
        message += otherKind == count
            ? ' (es de otro tipo: la encontrarás en '
                '${_isBrace ? 'Tablas para tapa' : 'Tablillas para varetaje'})'
            : ' ($otherKind de otro tipo)';
      }
    } catch (e) {
      message = 'No se pudo importar: el archivo no es una ficha válida';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
    _load();
  }

  Future<void> _delete(WoodModel wood) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Borrar $_itemName'),
        content: Text('¿Seguro que quieres borrar "${wood.name}"?'),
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
      await WoodStorage.delete(wood.id);
      _load();
    }
  }

  String _subtitle(WoodModel wood) {
    final r = wood.result;
    final parts = <String>[];
    if (wood.species.isNotEmpty) parts.add(wood.species);
    if (r == null) {
      parts.add('Faltan datos');
    } else {
      parts.add('${r.density.toStringAsFixed(0)} kg/m³');
      if (r.eLOverEC != null) {
        parts.add('EL/EC ${r.eLOverEC!.toStringAsFixed(1)}');
      }
      if (r.radiationRatio != null) {
        parts.add('R ${r.radiationRatio!.toStringAsFixed(1)}');
      }
      if (r.targetThicknessMm != null) {
        parts.add('${r.targetThicknessMm!.toStringAsFixed(2)} mm');
      }
    }
    return parts.join('  |  ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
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
                  label: Text(_isBrace ? 'Nueva tablilla' : 'Nueva tabla'),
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

    if (_woods.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _isBrace
                  ? BraceIcon(size: 72, color: Colors.grey.shade400)
                  : Icon(Icons.crop_portrait,
                      size: 72, color: Colors.grey.shade400),
              const SizedBox(height: 16),
              Text(
                _isBrace
                    ? 'No tienes tablillas todavía'
                    : 'No tienes tablas todavía',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                _isBrace
                    ? 'Crea una ficha por cada tablilla: medidas, peso y '
                        'golpe longitudinal.'
                    : 'Crea una ficha por cada tabla: medidas, peso y golpes '
                        'longitudinal, transversal y de torsión.',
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
        itemCount: _woods.length,
        itemBuilder: (context, index) {
          final wood = _woods[index];
          return ListTile(
            leading: _isBrace
                ? const BraceIcon()
                : const Icon(Icons.crop_portrait),
            title: Text(wood.name),
            subtitle: Text(
              wood.note.isEmpty
                  ? _subtitle(wood)
                  : '${_subtitle(wood)}\n${wood.note.split('\n').first}',
            ),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => WoodScreen(wood: wood)),
              );
              _load();
            },
            trailing: PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'share') _share(wood);
                if (value == 'rename') _rename(wood);
                if (value == 'note') _editNote(wood);
                if (value == 'delete') _delete(wood);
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
