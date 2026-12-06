import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/formato.dart';
import '../../../core/conexion/conexion.dart';
import '../../../core/errores/errores.dart';
import '../../../core/supabase/api.dart';
import '../../../core/tema/tema.dart';
import '../../../core/widgets/componentes.dart';
import '../../operaciones_ensilado/data/cola_sincronizacion.dart';
import '../../seguridad_accesos/presentation/sesion.dart';
import '../data/repositorio_inventario_supabase.dart';
import '../domain/resumen_sedes.dart';
import 'guias_pagina.dart';
import 'stock_lotes_pagina.dart';

/// RF-14 Transferencia entre sedes como asistente: origen → destino → lotes y cantidad → confirmar.
/// Devuelve true si la guía quedó emitida (o guardada en el teléfono sin señal).
Future<bool> transferenciaGuiada(BuildContext context, WidgetRef ref, {String? destinoInicial}) async {
  final perfil = ref.read(perfilProvider)!;
  final todas = await ref.read(sedesInventarioProvider.future);
  final origen = todas.where((s) => s['id'] == perfil.sedeId).firstOrNull;
  final destinos = todas.where((s) => s['tipo'] == 'centro_acopio' && s['id'] != perfil.sedeId).toList();
  final lotes = (await ref.read(lotesProvider.future))
      .where((x) => _disponibleEn(x, perfil.sedeId) > 0)
      .toList();
  if (!context.mounted) return false;
  final items = await showDialog<_Envio>(
    context: context,
    builder: (_) => _Asistente(
      origen: origen,
      destinos: destinos,
      lotes: lotes,
      sedeOrigen: perfil.sedeId,
      destinoInicial: destinos.any((d) => d['id'] == destinoInicial) ? destinoInicial : null,
    ),
  );
  if (items == null || !context.mounted) return false;
  return _emitir(context, ref, items);
}

double _disponibleEn(Fila lote, String? sede) => ((lote['existencias'] as List?) ?? const [])
    .where((e) => e['sede_id'] == sede)
    .fold(0.0, (a, e) => a + aNumero(e['disponible']));

class _Envio {
  _Envio(this.destino, this.destinoNombre, this.items);
  final String destino;
  final String destinoNombre;
  final List<Fila> items;
}

Future<bool> _emitir(BuildContext context, WidgetRef ref, _Envio e) async {
  final listaItems = [
    for (final i in e.items) {'lote_id': i['lote_id'], 'cantidad': i['cantidad'], 'codigo': i['codigo']}
  ];
  Future<void> guardarEnTelefono() =>
      ref.read(colaProvider.notifier).registrar('emitir_guia', {'destino': e.destino, 'items': listaItems});
  if (!ref.read(enLineaProvider)) {
    await guardarEnTelefono();
    if (context.mounted) avisar(context, 'Sin señal: la transferencia quedó guardada en el teléfono y se enviará sola.');
    ref.invalidate(guiasProvider);
    return true;
  }
  final r = await ejecutar(context, () async {
    try {
      return await ref.read(repositorioInventarioProvider).emitirGuia(
          e.destino, [for (final i in e.items) {'lote_id': i['lote_id'], 'cantidad': i['cantidad']}]);
    } on ErrorNegocio catch (err) {
      if (err.codigo != 'red') rethrow;
      await guardarEnTelefono();
      return {'numero': 'PEND'};
    }
  });
  if (r == null) return false;
  if (context.mounted) {
    avisar(
        context,
        r['numero'] == 'PEND'
            ? 'Sin señal: la transferencia quedó guardada en el teléfono y se enviará sola.'
            : 'Guía N.º ${r['numero']} emitida. Los rollos van en camino a ${e.destinoNombre} hasta que confirmen la recepción.');
  }
  ref.invalidate(guiasProvider);
  ref.invalidate(lotesProvider);
  return true;
}

class _Asistente extends StatefulWidget {
  const _Asistente({required this.origen, required this.destinos, required this.lotes, required this.sedeOrigen, this.destinoInicial});
  final Fila? origen;
  final List<Fila> destinos;
  final List<Fila> lotes;
  final String? sedeOrigen;
  final String? destinoInicial;

  @override
  State<_Asistente> createState() => _AsistenteState();
}

class _AsistenteState extends State<_Asistente> {
  var _paso = 0;
  String? _destino;
  String? _lote;
  final _cantidad = TextEditingController();
  final _items = <Fila>[];
  String? _error;

  @override
  void initState() {
    super.initState();
    _destino = widget.destinoInicial;
  }

  @override
  void dispose() {
    _cantidad.dispose();
    super.dispose();
  }

  String _nombre(Fila? s) => s == null ? '—' : nombreCortoSede('${s['nombre']}');
  Fila? get _destinoFila => widget.destinos.where((d) => d['id'] == _destino).firstOrNull;
  int _yaAgregado(String lote) => _items.where((i) => i['lote_id'] == lote).fold(0, (a, i) => a + (i['cantidad'] as int));
  int get _totalRollos => _items.fold(0, (a, i) => a + (i['cantidad'] as int));

  void _agregar() {
    final lote = widget.lotes.where((l) => l['id'] == _lote).firstOrNull;
    final n = int.tryParse(_cantidad.text.trim());
    final disp = lote == null ? 0.0 : _disponibleEn(lote, widget.sedeOrigen) - _yaAgregado('${lote['id']}');
    final error = lote == null
        ? 'Elija un lote.'
        : validarTransferencia(origen: widget.sedeOrigen, destino: _destino, cantidad: n, disponible: disp);
    setState(() {
      _error = error;
      if (error != null) return;
      _items.add({'lote_id': lote!['id'], 'codigo': lote['codigo'], 'cantidad': n});
      _cantidad.clear();
      _lote = null;
    });
  }

  void _siguiente() {
    final error = switch (_paso) {
      0 => widget.sedeOrigen == null ? 'Su usuario no tiene un centro asignado.' : null,
      1 => _destino == null ? 'Elija el centro que recibirá los rollos.' : null,
      2 => _items.isEmpty ? 'Agregue al menos un lote con su cantidad (botón «Agregar»).' : null,
      _ => null,
    };
    setState(() {
      _error = error;
      if (error == null && _paso < 3) _paso++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pasos = <Step>[
      Step(
        title: const Text('Origen'),
        subtitle: Text(_nombre(widget.origen)),
        isActive: _paso >= 0,
        state: _paso > 0 ? StepState.complete : StepState.indexed,
        content: Align(
          alignment: Alignment.centerLeft,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.warehouse_outlined, color: context.paleta.primario),
              const SizedBox(width: 8),
              Text('${widget.origen?['nombre'] ?? 'Sin centro asignado'}', style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 6),
            Text('Los rollos salen de su centro: aquí solo aparecen los lotes con rollos disponibles en él.',
                style: TextStyle(color: context.paleta.textoSuave)),
          ]),
        ),
      ),
      Step(
        title: const Text('Destino'),
        subtitle: _destino == null ? null : Text(_nombre(_destinoFila)),
        isActive: _paso >= 1,
        state: _paso > 1 ? StepState.complete : StepState.indexed,
        content: Align(
          alignment: Alignment.centerLeft,
          child: widget.destinos.isEmpty
              ? const Text('No hay otros centros de acopio activos.')
              : Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final d in widget.destinos)
                    ChoiceChip(
                      avatar: const Icon(Icons.place_outlined, size: 18),
                      label: Text(_nombre(d)),
                      selected: _destino == d['id'],
                      onSelected: (_) => setState(() {
                        _destino = '${d['id']}';
                        _error = null;
                      }),
                    ),
                ]),
        ),
      ),
      Step(
        title: const Text('Lotes y cantidad'),
        subtitle: _items.isEmpty ? null : Text('$_totalRollos rollos'),
        isActive: _paso >= 2,
        state: _paso > 2 ? StepState.complete : StepState.indexed,
        content: widget.lotes.isEmpty
            ? const MensajeVacio(
                titulo: 'Su centro no tiene rollos disponibles',
                icono: Icons.inventory_2_outlined,
                detalle: 'Cuando se cierre una orden de ensilado o llegue una guía, los lotes aparecerán aquí para transferirlos.',
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    flex: 3,
                    child: Selector(
                      etiqueta: 'Lote',
                      validar: false,
                      opciones: widget.lotes,
                      valor: _lote,
                      texto: (x) => '${x['codigo']} · ${entero(_disponibleEn(x, widget.sedeOrigen) - _yaAgregado('${x['id']}'))} disponibles'
                          '${x['estado'] == 'fermentacion' ? ' (fermentando)' : ''}',
                      alCambiar: (v) => setState(() => _lote = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _cantidad,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Rollos'),
                      onSubmitted: (_) => _agregar(),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(onPressed: _agregar, icon: const Icon(Icons.add), label: const Text('Agregar')),
                ),
                for (final it in _items)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.inventory_2_outlined),
                    title: Text('${it['codigo']}'),
                    subtitle: Text('${it['cantidad']} rollos'),
                    trailing: IconButton(
                        tooltip: 'Quitar', icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _items.remove(it))),
                  ),
              ]),
      ),
      Step(
        title: const Text('Confirmar'),
        isActive: _paso >= 3,
        content: Align(
          alignment: Alignment.centerLeft,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Enviar $_totalRollos rollos de ${_nombre(widget.origen)} a ${_nombre(_destinoFila)}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 6),
            for (final it in _items) Text('• ${it['codigo']}: ${it['cantidad']} rollos'),
            const SizedBox(height: 10),
            Aviso('Los rollos quedan «en camino» y se descuentan de ${_nombre(widget.origen)}. '
                'Entran al stock de ${_nombre(_destinoFila)} cuando su operador confirme lo que llegó. '
                'Si llegan menos, la diferencia pasa sola al gerente como merma de traslado.'),
          ]),
        ),
      ),
    ];
    return AlertDialog(
      title: const Text('Transferir rollos a otra sede'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Stepper(
              physics: const NeverScrollableScrollPhysics(),
              currentStep: _paso,
              steps: pasos,
              onStepTapped: (i) => setState(() {
                if (i < _paso) _paso = i;
              }),
              controlsBuilder: (_, _) => const SizedBox.shrink(),
            ),
            if (_error != null) Aviso(_error!, tipo: 'error'),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        if (_paso > 0) TextButton(onPressed: () => setState(() => _paso--), child: const Text('Atrás')),
        if (_paso < 3) FilledButton(onPressed: _siguiente, child: const Text('Siguiente')),
        if (_paso == 3)
          FilledButton.icon(
            icon: const Icon(Icons.local_shipping_outlined),
            label: const Text('Confirmar y emitir guía'),
            onPressed: () => Navigator.pop(context, _Envio(_destino!, _nombre(_destinoFila), List.of(_items))),
          ),
      ],
    );
  }
}
