import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'wood_model.dart';

/// Fecha de una grabacion de golpes, para mostrarla en la ficha.
class TapRecordInfo extends StatelessWidget {
  final TapRecord record;

  const TapRecordInfo({super.key, required this.record});

  @override
  Widget build(BuildContext context) {
    final date = record.date;
    if (date == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        'Grabado el ${DateFormat('dd/MM/yyyy HH:mm').format(date)}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}
