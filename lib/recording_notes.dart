import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'safe_file.dart';

/// Notas de texto de las grabaciones, guardadas aparte en
/// `recording_notes.json` (nombre del .wav -> nota). Los .wav no se tocan.
class RecordingNotes {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/recording_notes.json');
  }

  /// Nombre del archivo, sin la carpeta: en iOS la ruta de la app puede
  /// cambiar al actualizarla, y con la ruta completa se perderia la nota.
  static String keyOf(String recordingPath) =>
      recordingPath.split(RegExp(r'[\\/]')).last;

  /// Todas las notas, por nombre de archivo (ver [keyOf]).
  static Future<Map<String, String>> loadAll() async {
    try {
      final file = await _file();
      final content = await SafeFile.read(file);
      if (content == null) return {};
      final map = jsonDecode(content) as Map<String, dynamic>;
      // Las versiones anteriores guardaban la ruta completa: esas notas se
      // conservan, pasadas a su nombre de archivo.
      final notes = <String, String>{};
      for (final e in map.entries) {
        final key = keyOf(e.key);
        if (key != e.key) notes[key] = e.value as String;
      }
      for (final e in map.entries) {
        if (keyOf(e.key) == e.key) notes[e.key] = e.value as String;
      }
      return notes;
    } catch (_) {
      await SafeFile.keepDamaged(await _file());
      return {};
    }
  }

  static Future<void> _saveAll(Map<String, String> notes) async {
    final file = await _file();
    await SafeFile.write(file, jsonEncode(notes));
  }

  static Future<String?> get(String recordingPath) async {
    final notes = await loadAll();
    return notes[keyOf(recordingPath)];
  }

  /// Guarda la nota; si esta vacia, la borra.
  static Future<void> set(String recordingPath, String? note) async {
    final notes = await loadAll();
    final text = note?.trim() ?? '';
    if (text.isEmpty) {
      notes.remove(keyOf(recordingPath));
    } else {
      notes[keyOf(recordingPath)] = text;
    }
    await _saveAll(notes);
  }

  /// Al renombrar una grabacion, la nota la sigue.
  static Future<void> relink(String oldPath, String newPath) async {
    final notes = await loadAll();
    final note = notes.remove(keyOf(oldPath));
    if (note == null) return;
    notes[keyOf(newPath)] = note;
    await _saveAll(notes);
  }

  static Future<void> delete(String recordingPath) async {
    final notes = await loadAll();
    if (notes.remove(keyOf(recordingPath)) != null) await _saveAll(notes);
  }
}
