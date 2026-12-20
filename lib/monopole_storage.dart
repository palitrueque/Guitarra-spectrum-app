import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'monopole_model.dart';

/// Guarda las fichas de movilidad de monopolo en `monopoles.json`.
class MonopoleStorage {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/monopoles.json');
  }

  static Future<List<MonopoleModel>> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return [];
      final content = await file.readAsString();
      if (content.trim().isEmpty) return [];
      return MonopoleModel.listFromJson(content);
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<MonopoleModel> items) async {
    final file = await _file();
    await file.writeAsString(MonopoleModel.listToJson(items));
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

  static Future<void> delete(String id) async {
    final list = await load();
    list.removeWhere((m) => m.id == id);
    await save(list);
  }

  static String generateId() =>
      DateTime.now().millisecondsSinceEpoch.toString();
}
