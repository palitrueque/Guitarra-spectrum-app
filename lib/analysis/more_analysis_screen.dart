import 'package:flutter/material.dart';

import '../monopole_list_screen.dart';
import '../monopole_model.dart';
import '../monopole_screen.dart';
import '../monopole_storage.dart';
import 'body_modes.dart';
import 'fft_processor.dart';
import 'octave_bands_screen.dart';
import 'pcolor_screen.dart';
import 'q_factor_screen.dart';
import 'waterfall_screen.dart';
import 'wav_reader.dart';

/// Menu de opciones de analisis adicionales: bandas de octava, Q-factor,
/// waterfall y mapa de calor. Separado de la pantalla principal del
/// espectro para no robarle espacio vertical al grafico principal.
class MoreAnalysisScreen extends StatelessWidget {
  final SpectrumResult fullSpectrum;
  final WavData wav;
  final String? recordingPath; // grabacion analizada (para el monopolo)
  final double? selectedFrequency; // pico seleccionado en el espectro
  final double? topFrequency; // pico marcado como tapa
  final Map<BodyMode, double> modeFrequencies; // aire, tapa y fondo

  const MoreAnalysisScreen({
    super.key,
    required this.fullSpectrum,
    required this.wav,
    this.recordingPath,
    this.selectedFrequency,
    this.topFrequency,
    this.modeFrequencies = const {},
  });

  /// Movilidad de monopolo unida a la grabacion: si ya tiene medida la
  /// abre; si no, ofrece crearla con la frecuencia de la tapa o, si no hay
  /// ninguna marcada, con la del pico seleccionado.
  Future<void> _openMonopole(BuildContext context) async {
    final path = recordingPath;
    if (path == null) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const MonopoleListScreen()),
      );
      return;
    }

    final existing = await MonopoleStorage.findByRecording(path);
    if (!context.mounted) return;
    if (existing != null) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => MonopoleScreen(item: existing)),
      );
      return;
    }

    final f = topFrequency ?? selectedFrequency;
    if (f == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona antes el pico del monopolo en el espectro'),
        ),
      );
      return;
    }

    final fText = f.toStringAsFixed(1);
    final method = await showModalBottomSheet<MonopoleMethod>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  topFrequency != null
                      ? 'Usar la tapa de esta grabación: $fText Hz'
                      : 'Usar el pico tocado: $fText Hz',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  'Para el monopolo, la grabación debe hacerse con la boca '
                  'tapada y las cuerdas apagadas. Si el pico no es el correcto, '
                  'vuelve al espectro y márcalo como tapa.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.scale_outlined),
                title: const Text('Dinámico: añadir masa y grabar de nuevo'),
                subtitle: Text('f0 = $fText Hz'),
                onTap: () =>
                    Navigator.of(context).pop(MonopoleMethod.massLoading),
              ),
              ListTile(
                leading: const Icon(Icons.straighten),
                title: const Text('Estático (Gore): masa y deflexión'),
                subtitle: Text('fu = $fText Hz'),
                onTap: () => Navigator.of(context).pop(MonopoleMethod.goreJig),
              ),
            ],
          ),
        ),
      ),
    );
    if (method == null || !context.mounted) return;

    final fileName = path.split(RegExp(r'[\\/]')).last;
    final name = fileName.toLowerCase().endsWith('.wav')
        ? fileName.substring(0, fileName.length - 4)
        : fileName;
    final value = double.parse(fText);
    final item = MonopoleModel(
      id: MonopoleStorage.generateId(),
      name: name,
      recordingPath: path,
      method: method,
      f0: method == MonopoleMethod.massLoading ? value : null,
      fu: method == MonopoleMethod.goreJig ? value : null,
    );
    await MonopoleStorage.add(item);
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => MonopoleScreen(item: item)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mas analisis'),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _OptionCard(
            icon: Icons.speaker_outlined,
            title: 'Movilidad de monopolo',
            subtitle: 'Rigidez de la tapa, masa efectiva y puntuación '
                '(métodos dinámico y estático)',
            onTap: () => _openMonopole(context),
          ),
          const SizedBox(height: 12),
          _OptionCard(
            icon: Icons.bar_chart,
            title: 'Bandas de tercios de octava',
            subtitle: 'Nivel medio (dB) en cada banda de frecuencia',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => OctaveBandsScreen(fullSpectrum: fullSpectrum),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _OptionCard(
            icon: Icons.show_chart,
            title: 'Picos de resonancia (Q-factor)',
            subtitle: 'Tabla de frecuencias de resonancia y su factor Q',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => QFactorScreen(fullSpectrum: fullSpectrum, wav: wav),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _OptionCard(
            icon: Icons.waves,
            title: 'Waterfall',
            subtitle: 'Evolucion del espectro en el tiempo (vista 3D)',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => WaterfallScreen(
                  wav: wav,
                  modeFrequencies: modeFrequencies,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _OptionCard(
            icon: Icons.grid_on,
            title: 'Mapa de calor tiempo-frecuencia',
            subtitle: 'Evolucion del espectro en el tiempo (vista 2D)',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PcolorScreen(wav: wav),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OptionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _OptionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
