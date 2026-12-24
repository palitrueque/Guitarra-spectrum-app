import 'package:flutter/material.dart';

/// Nombre y nota de una ficha nueva.
class NameAndNote {
  final String name;
  final String note;

  const NameAndNote(this.name, this.note);
}

const String _noteHint = 'Ej: recién cepillada, 55 % de humedad';

/// Pide nombre y nota (opcional) para una ficha nueva. Null si se cancela.
Future<NameAndNote?> askNameAndNote(
  BuildContext context, {
  required String title,
  String? nameHint,
}) {
  final nameCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  return showDialog<NameAndNote>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Nombre',
                hintText: nameHint,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: noteCtrl,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Nota (opcional)',
                hintText: _noteHint,
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            NameAndNote(nameCtrl.text.trim(), noteCtrl.text.trim()),
          ),
          child: const Text('Guardar'),
        ),
      ],
    ),
  );
}

/// Edita una nota. Null si se cancela; vacia si se ha borrado.
Future<String?> askNote(
  BuildContext context, {
  required String title,
  required String note,
  String confirmLabel = 'Guardar',
}) {
  final controller = TextEditingController(text: note);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          hintText: _noteHint,
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text.trim()),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
}

/// Nota dentro de la tarjeta de resultados de una ficha. Se toca para
/// escribirla o cambiarla.
class SheetNote extends StatelessWidget {
  final String note;
  final ValueChanged<String> onChanged;

  const SheetNote({super.key, required this.note, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () async {
        final edited = await askNote(
          context,
          title: 'Nota',
          note: note,
          confirmLabel: 'Aceptar',
        );
        if (edited != null && edited != note) onChanged(edited);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.sticky_note_2_outlined, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                note.isEmpty ? 'Añadir nota' : note,
                style: note.isEmpty
                    ? TextStyle(color: color)
                    : const TextStyle(fontStyle: FontStyle.italic),
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.edit_outlined, size: 18, color: color),
          ],
        ),
      ),
    );
  }
}
