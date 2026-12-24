import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'monopole_storage.dart';
import 'safe_file.dart';
import 'wood_model.dart';

/// Guarda las fichas de madera en `woods.json`, separado de las fichas
/// de instrumento (`instruments.json`), que no se tocan.
class WoodStorage {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/woods.json');
  }

  static Future<List<WoodModel>> load() async {
    try {
      final file = await _file();
      final content = await SafeFile.read(file);
      if (content == null) return [];
      return WoodModel.listFromJson(content);
    } catch (_) {
      await SafeFile.keepDamaged(await _file());
      return [];
    }
  }

  static Future<void> save(List<WoodModel> woods) async {
    final file = await _file();
    await SafeFile.write(file, WoodModel.listToJson(woods));
  }

  static Future<void> add(WoodModel wood) async {
    final list = await load();
    list.add(wood);
    await save(list);
  }

  static Future<void> update(WoodModel wood) async {
    final list = await load();
    final idx = list.indexWhere((w) => w.id == wood.id);
    if (idx >= 0) {
      list[idx] = wood;
    } else {
      list.add(wood);
    }
    await save(list);
  }

  /// Guarda solo la nota de una ficha, sin tocar sus otros datos.
  static Future<void> updateNote(String id, String note) async {
    final list = await load();
    for (final w in list) {
      if (w.id == id) w.note = note;
    }
    await save(list);
  }

  static Future<void> delete(String id) async {
    final list = await load();
    final files = [
      for (final w in list)
        if (w.id == id)
          for (final t in w.taps.values) t.fileName,
    ];
    list.removeWhere((w) => w.id == id);
    await save(list);
    await deleteUnusedTaps(files);
  }

  /// Archivo de una grabacion de golpes guardada.
  static Future<File> tapFile(String fileName) async {
    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/wood_taps');
    if (!await folder.exists()) await folder.create(recursive: true);
    return File('${folder.path}/$fileName');
  }

  /// Borra las grabaciones de [fileNames] que ya no use ninguna ficha (de
  /// madera o de monopolo). Una grabacion puede estar en varias, si se
  /// guardo con otro nombre.
  static Future<void> deleteUnusedTaps(Iterable<String> fileNames) async {
    if (fileNames.isEmpty) return;
    final used = {
      for (final w in await load())
        for (final t in w.taps.values) t.fileName,
      for (final m in await MonopoleStorage.load())
        for (final t in m.taps.values) t.fileName,
    };
    for (final name in fileNames) {
      if (used.contains(name)) continue;
      try {
        final file = await tapFile(name);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  static String generateId() =>
      DateTime.now().millisecondsSinceEpoch.toString();
}
