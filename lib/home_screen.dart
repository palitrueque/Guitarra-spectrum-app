import 'package:flutter/material.dart';

import 'brace_icon.dart';
import 'library_screen.dart';
import 'wood_model.dart';
import 'woods_list_screen.dart';

/// Pantalla de inicio: los tres tipos de analisis de la app.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Guitarra Spectrum'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _HomeButton(
                  icon: Icons.graphic_eq,
                  title: 'Analizar guitarra',
                  subtitle: 'Grabaciones, espectro, waterfall, comparación',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const LibraryScreen()),
                  ),
                ),
                const SizedBox(height: 16),
                _HomeButton(
                  icon: Icons.crop_portrait,
                  title: 'Analizar tabla para tapa',
                  subtitle: 'Densidad, rigidez y grosor recomendado',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          const WoodsListScreen(kind: WoodKind.plate),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _HomeButton(
                  iconBuilder: (color) => BraceIcon(size: 40, color: color),
                  title: 'Analizar tablilla para varetaje',
                  subtitle: 'Rigidez, velocidad del sonido y EI',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          const WoodsListScreen(kind: WoodKind.brace),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeButton extends StatelessWidget {
  final IconData? icon;
  final Widget Function(Color color)? iconBuilder; // para iconos propios
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _HomeButton({
    this.icon,
    this.iconBuilder,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Row(
            children: [
              iconBuilder?.call(scheme.primary) ??
                  Icon(icon, size: 40, color: scheme.primary),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}
