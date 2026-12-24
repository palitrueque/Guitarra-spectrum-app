import 'package:flutter/material.dart';

enum _Exit { save, discard, stay }

/// Avisa al salir de una ficha con cambios sin guardar.
class UnsavedChangesGuard extends StatelessWidget {
  final bool hasChanges;
  final Future<void> Function() onSave;
  final Widget child;

  const UnsavedChangesGuard({
    super.key,
    required this.hasChanges,
    required this.onSave,
    required this.child,
  });

  Future<void> _confirm(BuildContext context) async {
    final navigator = Navigator.of(context);
    final choice = await showDialog<_Exit>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tienes cambios sin guardar'),
        content: const Text('Si sales sin guardar, se perderán.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Exit.stay),
            child: const Text('Seguir editando'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Exit.discard),
            child: const Text('Salir sin guardar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_Exit.save),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (choice == null || choice == _Exit.stay) return;
    if (choice == _Exit.save) await onSave();
    if (navigator.mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !hasChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirm(context);
      },
      child: child,
    );
  }
}
