import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import 'analysis/analysis_screen.dart';
import 'compare_screen.dart';
import 'monopole_model.dart';
import 'monopole_storage.dart';
import 'recording_modes.dart';
import 'recording_notes.dart';
import 'wav_metadata.dart';
import 'package:path_provider/path_provider.dart';
import 'recorder_screen.dart';
import 'recording_storage.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<RecordingInfo> _recordings = [];
  Map<String, String> _notes = {}; // por nombre de archivo
  bool _isLoading = true;
  bool _isComparing = false;
  final Set<String> _selectedPaths = {};
  static const int _maxCompare = 5;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final recordings = await RecordingStorage.listRecordings();
    final notes = await RecordingNotes.loadAll();
    if (!mounted) return;
    setState(() {
      _recordings = recordings;
      _notes = notes;
      _isLoading = false;
    });
  }

  Future<void> _openRecorder() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const RecorderScreen()),
    );
    if (saved == true) {
      _load();
    }
  }

  Future<void> _importFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['wav'],
    );
    if (result == null || result.files.isEmpty) return;

    final pickedPath = result.files.single.path;
    if (pickedPath == null) return;

    final suggestedName = result.files.single.name.replaceAll('.wav', '');
    if (!mounted) return;

    final name = await _askForName(
      title: 'Importar grabacion',
      initialValue: suggestedName,
    );
    if (name == null) return;

    final imported = await RecordingStorage.importFile(pickedPath, name);

    // Si el .wav lleva datos de la app (nota, monopolo), se recuperan.
    final meta = await WavMetadata.read(imported.path);
    final restored = <String>[];
    if (meta != null) {
      final note = meta['note'] as String?;
      if (note != null && note.trim().isNotEmpty) {
        await RecordingNotes.set(imported.path, note);
        restored.add('nota');
      }
      final modes = RecordingModes.fromJson(meta['modes']);
      if (modes != null) {
        await RecordingModes.set(imported.path, modes);
        restored.add('marcas de aire, tapa y fondo');
      }
      final mono = meta['monopole'];
      if (mono is Map) {
        final json = Map<String, dynamic>.from(mono);
        json['id'] = MonopoleStorage.generateId();
        json['recordingPath'] = imported.path;
        json['name'] = name;
        json.remove('taps');
        await MonopoleStorage.add(MonopoleModel.fromJson(json));
        restored.add('medida de monopolo');
      }
    }
    if (restored.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Importada con ${restored.join(', ')}')),
      );
    }
    _load();
  }

  String? _noteOf(RecordingInfo info) =>
      _notes[RecordingNotes.keyOf(info.file.path)];

  Future<void> _editNote(RecordingInfo info) async {
    final controller = TextEditingController(text: _noteOf(info));
    final note = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Nota: ${info.name}'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: 'Ej: quitado 1 mm a la vareta 3',
            border: OutlineInputBorder(),
          ),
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
    if (note == null) return;
    await RecordingNotes.set(info.file.path, note);
    _load();
  }

  Future<String?> _askForName({
    required String title,
    required String initialValue,
  }) async {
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

  Future<void> _rename(RecordingInfo info) async {
    final newName = await _askForName(
      title: 'Renombrar grabacion',
      initialValue: info.name,
    );
    if (newName == null || newName.trim() == info.name) return;
    final renamed = await RecordingStorage.renameRecording(info.file, newName);
    await MonopoleStorage.relinkRecording(info.file.path, renamed.path);
    await RecordingNotes.relink(info.file.path, renamed.path);
    await RecordingModes.relink(info.file.path, renamed.path);
    _load();
  }

  Future<void> _share(RecordingInfo info) async {
    // Si la grabacion tiene nota, marcas o medida de monopolo, se comparte una
    // copia del .wav con esos datos dentro (se sigue abriendo igual).
    final note = _noteOf(info);
    final mono = await MonopoleStorage.findByRecording(info.file.path);
    final modes = await RecordingModes.get(info.file.path);
    String sharePath = info.file.path;
    if ((note != null && note.isNotEmpty) || mono != null || modes != null) {
      final meta = <String, dynamic>{'version': 1};
      if (note != null && note.isNotEmpty) meta['note'] = note;
      if (modes != null) meta['modes'] = RecordingModes.toJson(modes);
      if (mono != null) {
        final json = mono.toJson()
          ..remove('id')
          ..remove('recordingPath')
          ..remove('taps');
        meta['monopole'] = json;
      }
      final dir = await getTemporaryDirectory();
      final fileName = info.file.path.split(RegExp(r'[\\/]')).last;
      final copy = await WavMetadata.writeCopy(
          info.file.path, '${dir.path}/$fileName', meta);
      sharePath = copy.path;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(sharePath)],
        text: note == null || note.isEmpty
            ? 'Grabacion: ${info.name}'
            : 'Grabacion: ${info.name}\nNota: $note',
      ),
    );
  }

  void _toggleCompareMode() {
    setState(() {
      _isComparing = !_isComparing;
      _selectedPaths.clear();
    });
  }

  void _toggleSelected(RecordingInfo info) {
    setState(() {
      final path = info.file.path;
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
      } else {
        if (_selectedPaths.length >= _maxCompare) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Maximo $_maxCompare grabaciones a la vez')),
          );
          return;
        }
        _selectedPaths.add(path);
      }
    });
  }

  void _openCompare() {
    final selected = _recordings
        .where((r) => _selectedPaths.contains(r.file.path))
        .toList();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CompareScreen(
          wavPaths: selected.map((r) => r.file.path).toList(),
          names: selected.map((r) => r.name).toList(),
        ),
      ),
    );
  }

  Future<void> _delete(RecordingInfo info) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Borrar grabacion'),
        content: Text('¿Seguro que quieres borrar "${info.name}"?'),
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
      await RecordingStorage.deleteRecording(info.file);
      await MonopoleStorage.deleteByRecording(info.file.path);
      await RecordingNotes.delete(info.file.path);
      await RecordingModes.delete(info.file.path);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isComparing
            ? 'Selecciona hasta $_maxCompare (${_selectedPaths.length})'
            : 'Analizar guitarra'),
        centerTitle: true,
      ),
      body: _buildBody(),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: _isComparing ? _buildComparingBar() : _buildNormalBar(),
        ),
      ),
    );
  }

  Widget _buildNormalBar() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Boton Grabar centrado, mitad de ancho
        Center(
          child: SizedBox(
            width: MediaQuery.of(context).size.width * 0.5,
            child: FilledButton.icon(
              onPressed: _openRecorder,
              icon: const Icon(Icons.fiber_manual_record),
              label: const Text('Grabar'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        // Fila de botones secundarios
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _toggleCompareMode,
                icon: const Icon(Icons.compare_arrows, size: 18),
                label: const Text('Comparar'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _importFile,
                icon: const Icon(Icons.file_upload_outlined, size: 18),
                label: const Text('Importar'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildComparingBar() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _toggleCompareMode,
            icon: const Icon(Icons.close),
            label: const Text('Cancelar'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.icon(
            onPressed: _selectedPaths.length >= 2 ? _openCompare : null,
            icon: const Icon(Icons.bar_chart),
            label: Text('Comparar (${_selectedPaths.length})'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_recordings.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.library_music_outlined,
                  size: 72, color: Colors.grey.shade400),
              const SizedBox(height: 16),
              Text(
                'Aun no tienes grabaciones',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Pulsa "Grabar" para crear tu primera grabacion, '
                'o importa un archivo .wav existente.',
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
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: _recordings.length,
        itemBuilder: (context, index) {
          final info = _recordings[index];
          final isSelected = _selectedPaths.contains(info.file.path);
          return ListTile(
            leading: _isComparing
                ? Checkbox(
                    value: isSelected,
                    onChanged: (_) => _toggleSelected(info),
                  )
                : const Icon(Icons.audiotrack),
            title: Text(info.name),
            subtitle: Text(
              '${DateFormat('dd/MM/yyyy HH:mm').format(info.modified)}  '
              '|  ${(info.sizeBytes / 1024).toStringAsFixed(1)} KB'
              '${_noteOf(info) != null ? '\n${_noteOf(info)!.split('\n').first}' : ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: _isComparing
                ? () => _toggleSelected(info)
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            AnalysisScreen(wavFilePath: info.file.path),
                      ),
                    );
                  },
            trailing: _isComparing
                ? null
                : PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'share') _share(info);
                      if (value == 'rename') _rename(info);
                      if (value == 'note') _editNote(info);
                      if (value == 'delete') _delete(info);
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                          value: 'share', child: Text('Compartir')),
                      const PopupMenuItem(
                          value: 'rename', child: Text('Renombrar')),
                      const PopupMenuItem(
                          value: 'note', child: Text('Editar nota')),
                      const PopupMenuItem(
                          value: 'delete', child: Text('Borrar')),
                    ],
                  ),
          );
        },
      ),
    );
  }
}
