import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'monopole_model.dart';
import 'recording_notes.dart';
import 'safe_file.dart';
import 'wood_storage.dart';

/// Guarda las fichas de movilidad de monopolo en `monopoles.json`.
class MonopoleStorage {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/monopoles.json');
  }

  static Future<List<MonopoleModel>> load() async {
    try {
      final file = await _file();
      final content = await SafeFile.read(file);
      if (content == null) return [];
      return MonopoleModel.listFromJson(content);
    } catch (_) {
      await SafeFile.keepDamaged(await _file());
      return [];
    }
  }

  static Future<void> save(List<MonopoleModel> items) async {
    final file = await _file();
    await SafeFile.write(file, MonopoleModel.listToJson(items));
  }

  static Future<void> add(MonopoleModel item) async {
    final list = await load();
    list.add(item);
    await save(list);
  }

  static Future<void> update(MonopoleModel item) async {
    final list = await load();
    final idx = list.indexWhere((m) => m.id == item.id);
    if (idx >= 0) {
      list[idx] = item;
    } else {
      list.add(item);
    }
    await save(list);
  }

  /// Guarda solo la nota de una ficha, sin tocar sus otros datos.
  static Future<void> updateNote(String id, String note) async {
    final list = await load();
    for (final m in list) {
      if (m.id == id) m.note = note;
    }
    await save(list);
  }

  static Future<void> delete(String id) async {
    final list = await load();
    final files = _tapFiles(list.where((m) => m.id == id));
    list.removeWhere((m) => m.id == id);
    await save(list);
    await WoodStorage.deleteUnusedTaps(files);
  }

  /// Compara solo el nombre del archivo: en iOS la carpeta de la app puede
  /// cambiar de ruta al actualizarla.
  static bool _isFor(MonopoleModel m, String recordingPath) =>
      m.recordingPath != null &&
      RecordingNotes.keyOf(m.recordingPath!) ==
          RecordingNotes.keyOf(recordingPath);

  /// Medida unida a una grabacion (null si no tiene).
  static Future<MonopoleModel?> findByRecording(String recordingPath) async {
    final list = await load();
    for (final m in list) {
      if (_isFor(m, recordingPath)) return m;
    }
    return null;
  }

  /// Al renombrar una grabacion, mantiene el vinculo con su medida.
  static Future<void> relinkRecording(String oldPath, String newPath) async {
    final list = await load();
    bool changed = false;
    for (final m in list) {
      if (_isFor(m, oldPath)) {
        m.recordingPath = newPath;
        changed = true;
      }
    }
    if (changed) await save(list);
  }

  /// Al borrar una grabacion, borra tambien su medida de monopolo.
  static Future<void> deleteByRecording(String recordingPath) async {
    final list = await load();
    final before = list.length;
    final files =
        _tapFiles(list.where((m) => _isFor(m, recordingPath)));
    list.removeWhere((m) => _isFor(m, recordingPath));
    if (list.length != before) {
      await save(list);
      await WoodStorage.deleteUnusedTaps(files);
    }
  }

  /// Grabaciones de golpes de unas fichas.
  static List<String> _tapFiles(Iterable<MonopoleModel> items) => [
        for (final m in items)
          for (final t in m.taps.values) t.fileName,
      ];

  static String generateId() =>
      DateTime.now().millisecondsSinceEpoch.toString();
}
