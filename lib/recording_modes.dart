import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'analysis/body_modes.dart';
import 'safe_file.dart';

/// Marcas de aire, tapa y fondo corregidas a mano, guardadas aparte en
/// `recording_modes.json` (nombre del .wav -> frecuencia de cada modo, en
/// Hz). Una grabacion que no esta aqui usa la propuesta automatica. Un modo
/// que falta en una grabacion guardada es que se le ha quitado la marca.
class RecordingModes {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/recording_modes.json');
  }

  // Solo el nombre: en iOS la carpeta de la app puede cambiar de ruta.
  static String _key(String recordingPath) =>
      recordingPath.split(RegExp(r'[\\/]')).last;

  static Future<Map<String, dynamic>> _loadAll() async {
    try {
      final file = await _file();
      final content = await SafeFile.read(file);
      if (content == null) return {};
      return jsonDecode(content) as Map<String, dynamic>;
    } catch (_) {
      await SafeFile.keepDamaged(await _file());
      return {};
    }
  }

  static Future<void> _saveAll(Map<String, dynamic> all) async {
    final file = await _file();
    await SafeFile.write(file, jsonEncode(all));
  }

  /// Null si no se ha corregido nada en esa grabacion.
  static Future<Map<BodyMode, double>?> get(String recordingPath) async {
    final all = await _loadAll();
    return fromJson(all[_key(recordingPath)]);
  }

  static Future<void> set(
    String recordingPath,
    Map<BodyMode, double> modes,
  ) async {
    final all = await _loadAll();
    all[_key(recordingPath)] = toJson(modes);
    await _saveAll(all);
  }

  /// Al renombrar una grabacion, sus marcas la siguen.
  static Future<void> relink(String oldPath, String newPath) async {
    final all = await _loadAll();
    final modes = all.remove(_key(oldPath));
    if (modes == null) return;
    all[_key(newPath)] = modes;
    await _saveAll(all);
  }

  static Future<void> delete(String recordingPath) async {
    final all = await _loadAll();
    if (all.remove(_key(recordingPath)) != null) await _saveAll(all);
  }

  static Map<String, dynamic> toJson(Map<BodyMode, double> modes) =>
      {for (final e in modes.entries) e.key.name: e.value};

  static Map<BodyMode, double>? fromJson(dynamic json) {
    if (json is! Map) return null;
    final result = <BodyMode, double>{};
    for (final mode in BodyMode.values) {
      final value = json[mode.name];
      if (value is num) result[mode] = value.toDouble();
    }
    return result;
  }
}
