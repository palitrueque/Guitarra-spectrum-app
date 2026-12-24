import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'wood_model.dart';

/// Fecha y nota de una grabacion de golpes, para mostrarlas en la ficha.
class TapRecordInfo extends StatelessWidget {
  final TapRecord record;

  const TapRecordInfo({super.key, required this.record});

  static String formatDate(DateTime date) =>
      DateFormat('dd/MM/yyyy HH:mm').format(date);

  @override
  Widget build(BuildContext context) {
    final date = record.date;
    final lines = [
      if (date != null) 'Grabado el ${formatDate(date)}',
      if (record.note.isNotEmpty) 'Nota: ${record.note}',
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        lines.join('\n'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
