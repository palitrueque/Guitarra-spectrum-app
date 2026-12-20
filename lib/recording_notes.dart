import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Notas de texto de las grabaciones, guardadas aparte en
/// `recording_notes.json` (ruta del .wav -> nota). Los .wav no se tocan.
class RecordingNotes {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/recording_notes.json');
  }

  static Future<Map<String, String>> loadAll() async {
    try {
      final file = await _file();
      if (!await file.exists()) return {};
      final content = await file.readAsString();
      if (content.trim().isEmpty) return {};
      final map = jsonDecode(content) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, v as String));
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveAll(Map<String, String> notes) async {
    final file = await _file();
    await file.writeAsString(jsonEncode(notes));
  }

  static Future<String?> get(String recordingPath) async {
    final notes = await loadAll();
    return notes[recordingPath];
  }

  /// Guarda la nota; si esta vacia, la borra.
  static Future<void> set(String recordingPath, String? note) async {
    final notes = await loadAll();
    final text = note?.trim() ?? '';
    if (text.isEmpty) {
      notes.remove(recordingPath);
    } else {
      notes[recordingPath] = text;
    }
    await _saveAll(notes);
  }

  /// Al renombrar una grabacion, la nota la sigue.
  static Future<void> relink(String oldPath, String newPath) async {
    final notes = await loadAll();
    final note = notes.remove(oldPath);
    if (note == null) return;
    notes[newPath] = note;
    await _saveAll(notes);
  }

  static Future<void> delete(String recordingPath) async {
    final notes = await loadAll();
    if (notes.remove(recordingPath) != null) await _saveAll(notes);
  }
}
