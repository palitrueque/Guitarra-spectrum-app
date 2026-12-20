import 'package:flutter/material.dart';

import 'wood_model.dart';
import 'wood_screen.dart';
import 'wood_storage.dart';

class WoodsListScreen extends StatefulWidget {
  const WoodsListScreen({super.key});

  @override
  State<WoodsListScreen> createState() => _WoodsListScreenState();
}

class _WoodsListScreenState extends State<WoodsListScreen> {
  List<WoodModel> _woods = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final woods = await WoodStorage.load();
    if (!mounted) return;
    setState(() {
      _woods = woods;
      _isLoading = false;
    });
  }

  Future<void> _createNew() async {
    final nameCtrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nueva ficha de madera'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nombre',
            hintText: 'Ej: Tapa abeto 12',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(nameCtrl.text),
            child: const Text('Crear'),
          ),
        ],
      ),
    );

    if (name == null || name.trim().isEmpty) return;

    final wood = WoodModel(id: WoodStorage.generateId(), name: name.trim());
    await WoodStorage.add(wood);
    if (!mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => WoodScreen(wood: wood)),
    );
    _load();
  }

  Future<void> _delete(WoodModel wood) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Borrar ficha'),
        content: Text('¿Seguro que quieres borrar "${wood.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Borrar'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await WoodStorage.delete(wood.id);
      _load();
    }
  }

  String _subtitle(WoodModel wood) {
    final r = wood.result;
    final parts = <String>[];
    if (wood.species.isNotEmpty) parts.add(wood.species);
    if (r == null) {
      parts.add('Faltan datos');
    } else {
      parts.add('${r.density.toStringAsFixed(0)} kg/m³');
      parts.add('EL/EC ${r.eLOverEC.toStringAsFixed(1)}');
      parts.add('R ${r.radiationRatio.toStringAsFixed(1)}');
      if (r.targetThicknessMm != null) {
        parts.add('${r.targetThicknessMm!.toStringAsFixed(2)} mm');
      }
    }
    return parts.join('  |  ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Fichas de madera'),
        centerTitle: true,
      ),
      body: _buildBody(),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createNew,
        icon: const Icon(Icons.add),
        label: const Text('Nueva ficha'),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_woods.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.forest_outlined,
                  size: 72, color: Colors.grey.shade400),
              const SizedBox(height: 16),
              Text(
                'No tienes fichas de madera todavia',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Crea una ficha por cada placa que analices: medidas, peso '
                'y golpes longitudinal, transversal y de torsion.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 80),
        itemCount: _woods.length,
        itemBuilder: (context, index) {
          final wood = _woods[index];
          return ListTile(
            leading: const Icon(Icons.forest),
            title: Text(wood.name),
            subtitle: Text(_subtitle(wood)),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => WoodScreen(wood: wood)),
              );
              _load();
            },
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.grey),
              onPressed: () => _delete(wood),
            ),
          );
        },
      ),
    );
  }
}
