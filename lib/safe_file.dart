import 'dart:convert';
import 'dart:io';

/// Lectura y escritura segura de los archivos de datos (.json): notas,
/// marcas, fichas y medidas. Si la app se cierra a mitad de una escritura,
/// no se pierde nada:
/// - se escribe primero en un archivo aparte (.tmp), que sustituye al bueno
///   solo cuando esta completo;
/// - la version anterior queda siempre en una copia (.bak), que se usa si el
///   archivo principal falta o esta danado.
class SafeFile {
  // Escrituras pendientes de cada archivo: van de una en una.
  static final Map<String, Future<void>> _pending = {};

  /// Contenido del archivo o, si no se puede leer, de su copia. Null si no
  /// hay datos guardados.
  static Future<String?> read(File file) async {
    await _pending[file.path];
    final content = await _validJson(file);
    if (content != null) return content;

    final backup = await _validJson(File('${file.path}.bak'));
    if (backup != null) return backup;

    // Danado y sin copia: se aparta para no escribir encima.
    await keepDamaged(file);
    return null;
  }

  static Future<void> write(File file, String content) {
    final previous = _pending[file.path] ?? Future<void>.value();
    final current = previous.then((_) => _write(file, content));
    // El siguiente espera a este, aunque falle.
    final waiting = current.catchError((_) {});
    _pending[file.path] = waiting;
    waiting.whenComplete(() {
      if (identical(_pending[file.path], waiting)) _pending.remove(file.path);
    });
    return current;
  }

  static Future<void> _write(File file, String content) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(content, flush: true);

    // Copia de la version anterior, solo si esta sana: nunca se cambia una
    // copia buena por un archivo danado.
    final old = await _validJson(file);
    if (old != null) {
      final tempBackup = File('${file.path}.bak.tmp');
      await tempBackup.writeAsString(old, flush: true);
      await tempBackup.rename('${file.path}.bak');
    }
    await temp.rename(file.path);
  }

  /// Guarda aparte una copia de un archivo que no se entiende, por si se
  /// puede recuperar a mano.
  static Future<void> keepDamaged(File file) async {
    try {
      if (!await file.exists() || await file.length() == 0) return;
      final copy = File('${file.path}.danado');
      if (!await copy.exists()) await file.copy(copy.path);
    } catch (_) {}
  }

  /// Contenido si el archivo existe y es un JSON completo; si no, null.
  static Future<String?> _validJson(File file) async {
    try {
      if (!await file.exists()) return null;
      final content = await file.readAsString();
      if (content.trim().isEmpty) return null;
      jsonDecode(content);
      return content;
    } catch (_) {
      return null;
    }
  }
}
