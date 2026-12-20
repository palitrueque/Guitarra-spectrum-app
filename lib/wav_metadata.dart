import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Datos de la app (nota, medida de monopolo...) guardados DENTRO de un
/// .wav, en un bloque ("chunk") propio llamado 'gsap'. Los reproductores,
/// MATLAB, Audacity y el lector de la app ignoran los bloques que no
/// conocen, asi que el archivo se sigue abriendo igual en todas partes.
class WavMetadata {
  static const String chunkId = 'gsap';

  /// Lee los datos de la app de un .wav. Null si no tiene.
  static Future<Map<String, dynamic>?> read(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      for (final c in _chunks(bytes)) {
        if (c.id == chunkId) {
          final json = utf8.decode(bytes.sublist(c.start, c.start + c.size));
          return jsonDecode(json) as Map<String, dynamic>;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Crea en [destPath] una copia del .wav [srcPath] con los datos [meta]
  /// dentro (sustituye un bloque 'gsap' anterior si lo hubiera).
  static Future<File> writeCopy(
    String srcPath,
    String destPath,
    Map<String, dynamic> meta,
  ) async {
    final bytes = await File(srcPath).readAsBytes();
    final out = BytesBuilder();
    out.add(bytes.sublist(0, 12)); // 'RIFF' + tamaño (se corrige) + 'WAVE'

    for (final c in _chunks(bytes)) {
      if (c.id == chunkId) continue;
      final end = c.start + c.size;
      out.add(bytes.sublist(c.start - 8, end));
      if (c.size.isOdd) out.addByte(0);
    }

    final payload = utf8.encode(jsonEncode(meta));
    final header = ByteData(8);
    for (int i = 0; i < 4; i++) {
      header.setUint8(i, chunkId.codeUnitAt(i));
    }
    header.setUint32(4, payload.length, Endian.little);
    out.add(header.buffer.asUint8List());
    out.add(payload);
    if (payload.length.isOdd) out.addByte(0);

    final result = out.toBytes();
    ByteData.sublistView(result)
        .setUint32(4, result.length - 8, Endian.little);
    return File(destPath).writeAsBytes(result);
  }

  static List<_Chunk> _chunks(Uint8List bytes) {
    final list = <_Chunk>[];
    if (bytes.length < 12) return list;
    final data = ByteData.sublistView(bytes);
    int offset = 12;
    while (offset + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes, offset, offset + 4);
      int size = data.getUint32(offset + 4, Endian.little);
      final start = offset + 8;
      // Si la cabecera dice mas de lo que hay, nos quedamos con lo que hay
      if (start + size > bytes.length) size = bytes.length - start;
      list.add(_Chunk(id, start, size));
      offset = start + size + (size % 2);
    }
    return list;
  }
}

class _Chunk {
  final String id;
  final int start; // inicio de los datos del bloque
  final int size;

  _Chunk(this.id, this.start, this.size);
}
