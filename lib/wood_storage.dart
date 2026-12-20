import 'dart:io';

import 'package:path_provider/path_provider.dart';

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
      if (!await file.exists()) return [];
      final content = await file.readAsString();
      if (content.trim().isEmpty) return [];
      return WoodModel.listFromJson(content);
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<WoodModel> woods) async {
    final file = await _file();
    await file.writeAsString(WoodModel.listToJson(woods));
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

  static Future<void> delete(String id) async {
    final list = await load();
    list.removeWhere((w) => w.id == id);
    await save(list);
  }

  static String generateId() =>
      DateTime.now().millisecondsSinceEpoch.toString();
}
