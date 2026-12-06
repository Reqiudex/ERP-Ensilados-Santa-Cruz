import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/formato.dart';
import '../../../core/conexion/conexion.dart';
import '../../../core/supabase/api.dart';
import '../../../core/tema/tema.dart';
import '../../../core/widgets/componentes.dart';
import '../../operaciones_ensilado/data/cola_sincronizacion.dart';
import '../../seguridad_accesos/domain/roles_y_permisos.dart';
import '../../seguridad_accesos/presentation/sesion.dart';
import '../data/repositorio_inventario_supabase.dart';
import '../domain/resumen_sedes.dart';
import 'guias_pagina.dart';
import 'transferencia_guiada.dart';

class FotoStock {
  const FotoStock(this.filas, this.hora, this.eventos);
  final List<Fila> filas;
  final DateTime hora;
  final int eventos;
}

/// Stock por sede en tiempo real con respaldo local sin conexión en SQLite.
final stockEnVivoProvider = StreamProvider.autoDispose<FotoStock>((ref) async* {
  final repo = ref.watch(repositorioInventarioProvider);
  final enLinea = ref.watch(enLineaProvider);
  if (!enLinea) {
    // Sin señal se observa la copia local del teléfono.
    yield FotoStock(filasDeCopia(ref.watch(datosOperadorProvider.select((m) => m['existencias']))), DateTime.now(), 0);
    return;
  }
  // Con señal la copia solo se escribe (observarla aquí reiniciaba el flujo en vivo sin fin).
  List<Fila> locales() {
    try {
      return filasDeCopia(ref.read(datosOperadorProvider)['existencias']);
    } catch (_) {
      return const <Fila>[];
    }
  }

  void guardar(List<Fila> l) {
    try {
      ref.read(datosOperadorProvider.notifier).guardarClave('existencias', l);
    } catch (_) {}
  }

  var eventos = 0;
  try {
    final inicial = await repo.existencias();
    guardar(inicial);
    yield FotoStock(inicial, DateTime.now(), eventos);
  } catch (_) {
    yield FotoStock(locales(), DateTime.now(), eventos);
    return;
  }

  try {
    await for (final _ in repo.existenciasEnVivo()) {
      eventos++;
      try {
        final act = await repo.existencias();
        guardar(act);
        yield FotoStock(act, DateTime.now(), eventos);
      } catch (_) {}
    }
  } catch (_) {}
});

/// Despachos recientes para contar los del día por sede (si el rol no los ve, la tarjeta muestra 0).
final despachosRecientesProvider = FutureProvider.autoDispose<List<Fila>>((ref) async {
  try {
    return await ref.watch(repositorioInventarioProvider).despachosRecientes();
  } catch (_) {
    return const <Fila>[];
  }
});

/// RF-12 Gestión multisede: resumen por sede arriba, selector de sede siempre visible,
/// transferencias guiadas e historial.
class MultisedePagina extends ConsumerStatefulWidget {
  const MultisedePagina({super.key});

  @override
  ConsumerState<MultisedePagina> createState() => _MultisedePaginaState();
}

class _MultisedePaginaState extends ConsumerState<MultisedePagina> {
  /// null = todas las sedes.
  String? _sede;

  @override
  Widget build(BuildContext context) {
    final perfil = ref.watch(perfilProvider)!;
    final operador = perfil.rol == Rol.operadorCentro;
    final puedeTransferir = Accion.emitirGuia.permitida(perfil.rol);
    final sedeVista = operador ? perfil.sedeId : _sede;
    final v = ref.watch(stockEnVivoProvider);
    final sedes = ref.watch(sedesInventarioProvider).value ?? sedesPredeterminadas;
    final guias = ref.watch(guiasProvider).value ?? const <Fila>[];
    final despachos = ref.watch(despachosRecientesProvider).value ?? const <Fila>[];
    return Pagina(
      etiquetaRf: 'Inventario y Logística · RF-12',
      titulo: 'Stock por sede',
      subtitulo: 'Cuántos rollos hay en cada centro de acopio, qué está en camino entre centros y qué necesita atención.',
      acciones: [
        if (puedeTransferir)
          FilledButton.icon(
            onPressed: () => transferenciaGuiada(context, ref),
            icon: const Icon(Icons.swap_horiz),
            label: const Text('Transferir rollos'),
          ),
      ],
      alRefrescar: () async {
        ref.invalidate(stockEnVivoProvider);
        ref.invalidate(guiasProvider);
        ref.invalidate(despachosRecientesProvider);
      },
      hijos: [
        Asincrono(v, alReintentar: () => ref.invalidate(stockEnVivoProvider), datos: (foto) {
          final resumen = resumirSedes(sedes: sedes, existencias: foto.filas, guias: guias, despachos: despachos)
              .where((r) => !operador || r.sedeId == perfil.sedeId)
              .toList();
          final elegida = resumen.where((r) => r.sedeId == sedeVista).firstOrNull;
          final filas = foto.filas.where((f) => sedeVista == null || f['sede_id'] == sedeVista).toList();
          final guiasSede = guias
              .where((g) => sedeVista == null || g['sede_origen'] == sedeVista || g['sede_destino'] == sedeVista)
              .toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _BarraSede(
              resumen: resumen,
              elegida: sedeVista,
              fija: operador,
              hora: foto.hora,
              alElegir: (id) => setState(() => _sede = id),
            ),
            const SizedBox(height: 12),
            if (resumen.isEmpty)
              const MensajeVacio(
                titulo: 'Todavía no hay centros con stock',
                icono: Icons.warehouse_outlined,
                detalle: 'El stock aparece cuando un operador cierra una orden de ensilado: el lote nuevo entra a su centro.',
              )
            else
              Wrap(spacing: 12, runSpacing: 12, children: [
                for (final r in resumen)
                  _TarjetaSede(
                    r,
                    elegida: r.sedeId == sedeVista,
                    alTocar: operador ? null : () => setState(() => _sede = _sede == r.sedeId ? null : r.sedeId),
                  ),
              ]),
            const SizedBox(height: 20),
            Seccion(
              titulo: elegida == null ? 'Stock de todas las sedes por producto' : 'Stock de ${elegida.nombreCorto} por producto',
              icono: Icons.inventory_2_outlined,
              hijo: _PorProducto(filas.where((f) => f['tipo'] == 'rollo').toList()),
            ),
            const SizedBox(height: 12),
            Seccion(
              titulo: 'Transferencias entre sedes',
              icono: Icons.swap_horiz,
              accion: TextButton(onPressed: () => context.go('/inventario/guias'), child: const Text('Ver todas las guías')),
              hijo: _Historial(guiasSede, sedeVista: sedeVista, puedeTransferir: puedeTransferir,
                  alTransferir: () => transferenciaGuiada(context, ref)),
            ),
            const SizedBox(height: 12),
            TablaDatos(
              titulo: 'Detalle por lote e insumo${elegida == null ? '' : ' · ${elegida.nombreCorto}'}',
              filas: filas,
              columnas: [
                Columna('Sede', (f) => nombreCortoSede('${f['sede']}')),
                Columna('Producto', (f) => '${f['producto']}'),
                Columna('Lote', (f) => '${f['lote'] ?? '—'}'),
                Columna('Estado', (f) => etiqueta(f['estado_lote'] ?? 'insumo'),
                    celda: (f) => f['estado_lote'] == null ? const Text('Insumo') : Estado(f['estado_lote'])),
                Columna('Disponible', (f) => entero(f['disponible']), numerica: true),
                Columna('Reservado', (f) => entero(f['reservado']), numerica: true),
                Columna('En camino', (f) => entero(f['en_transito']), numerica: true),
              ],
            ),
          ]);
        }),
      ],
    );
  }
}

/// Selector de sede siempre visible: indica en qué sede está y permite cambiarla.
class _BarraSede extends StatelessWidget {
  const _BarraSede({required this.resumen, required this.elegida, required this.fija, required this.hora, required this.alElegir});
  final List<ResumenSede> resumen;
  final String? elegida;
  final bool fija;
  final DateTime hora;
  final ValueChanged<String?> alElegir;

  @override
  Widget build(BuildContext context) {
    final nombre = resumen.where((r) => r.sedeId == elegida).firstOrNull?.nombreCorto;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.place, color: context.paleta.primario),
            const SizedBox(width: 6),
            Text('Está viendo: ', style: TextStyle(color: context.paleta.textoSuave)),
            Text(nombre ?? 'Todas las sedes', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ]),
          if (fija)
            Text('(su centro de acopio)', style: TextStyle(color: context.paleta.textoSuave))
          else
            Wrap(spacing: 6, runSpacing: 6, children: [
              ChoiceChip(label: const Text('Todas'), selected: elegida == null, onSelected: (_) => alElegir(null)),
              for (final r in resumen)
                ChoiceChip(
                  label: Text(r.nombreCorto),
                  avatar: r.alertas.isEmpty ? null : Icon(Icons.warning_amber_rounded, size: 16, color: context.paleta.alerta),
                  selected: elegida == r.sedeId,
                  onSelected: (_) => alElegir(r.sedeId),
                ),
            ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.wifi_tethering, color: context.paleta.exito, size: 16),
            const SizedBox(width: 4),
            Text('En vivo · ${fechaHora(hora.toIso8601String())}', style: TextStyle(color: context.paleta.textoSuave, fontSize: 12)),
          ]),
        ]),
      ),
    );
  }
}

/// Tarjeta de resumen de una sede: stock, movimiento del día y alertas.
class _TarjetaSede extends StatelessWidget {
  const _TarjetaSede(this.r, {required this.elegida, this.alTocar});
  final ResumenSede r;
  final bool elegida;
  final VoidCallback? alTocar;

  @override
  Widget build(BuildContext context) {
    final alertas = r.alertas;
    return SizedBox(
      width: esAncho(context) ? 340 : double.infinity,
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: elegida ? context.paleta.primario : context.paleta.borde, width: elegida ? 2 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: alTocar,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(r.nombreCorto, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17))),
                if (alertas.isEmpty)
                  Icon(Icons.check_circle, color: context.paleta.exito, size: 20)
                else
                  Icon(Icons.warning_amber_rounded, color: context.paleta.alerta, size: 20),
              ]),
              const SizedBox(height: 8),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(entero(r.aptos),
                    style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: r.stockBajo ? context.paleta.alerta : context.paleta.primario)),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('rollos listos para vender · ${dec2(r.toneladas)} t', style: TextStyle(color: context.paleta.textoSuave)),
                ),
              ]),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                _Dato('Fermentando', entero(r.fermentando), context.paleta.alerta, 'Rollos que aún no cumplen los 21 días'),
                _Dato('Para pedidos', entero(r.reservado), context.paleta.info, 'Rollos reservados para pedidos y notas de venta'),
                _Dato('Despachos hoy', '${r.despachosHoy}', context.paleta.primario, '${entero(r.rollosDespachadosHoy)} rollos salieron hoy'),
                _Dato('En camino', entero(r.enTransito), context.paleta.ambarOscuro, 'Rollos enviados a otra sede que aún no llegan'),
              ]),
              if (alertas.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final a in alertas)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(children: [
                      Icon(Icons.circle, size: 7, color: context.paleta.alerta),
                      const SizedBox(width: 6),
                      Expanded(child: Text(a, style: TextStyle(color: context.paleta.alerta, fontWeight: FontWeight.w600))),
                    ]),
                  ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _Dato extends StatelessWidget {
  const _Dato(this.t, this.v, this.c, this.ayuda);
  final String t;
  final String v;
  final Color c;
  final String ayuda;
  @override
  Widget build(BuildContext context) => Tooltip(
        message: ayuda,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: c.withValues(alpha: .1), borderRadius: BorderRadius.circular(8)),
          child: Text('$t: $v', style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 12)),
        ),
      );
}

/// Rollos por producto de la sede elegida.
class _PorProducto extends StatelessWidget {
  const _PorProducto(this.rollos);
  final List<Fila> rollos;

  @override
  Widget build(BuildContext context) {
    if (rollos.isEmpty) {
      return const MensajeVacio(
        titulo: 'Sin rollos en esta sede',
        icono: Icons.inventory_2_outlined,
        detalle: 'Llegan con una orden de ensilado cerrada o con una guía de transferencia recibida.',
      );
    }
    double suma(Iterable<Fila> l, String c, [String? estado]) =>
        l.where((f) => estado == null || f['estado_lote'] == estado).fold(0, (a, f) => a + aNumero(f[c]));
    final productos = <String>{for (final f in rollos) '${f['producto']}'}.toList()..sort();
    return Column(children: [
      for (final p in productos)
        Builder(builder: (_) {
          final l = rollos.where((f) => f['producto'] == p);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(backgroundColor: context.paleta.primarioClaro, child: Icon(Icons.grass, color: context.paleta.primario)),
            title: Text(p, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${entero(suma(l, 'disponible', 'apto'))} listos · ${entero(suma(l, 'disponible', 'fermentacion'))} fermentando · '
                '${entero(suma(l, 'reservado'))} para pedidos · ${entero(suma(l, 'en_transito'))} en camino'),
          );
        }),
    ]);
  }
}

/// Historial de transferencias de la sede elegida (las más recientes primero).
class _Historial extends StatelessWidget {
  const _Historial(this.guias, {required this.sedeVista, required this.puedeTransferir, required this.alTransferir});
  final List<Fila> guias;
  final String? sedeVista;
  final bool puedeTransferir;
  final VoidCallback alTransferir;

  @override
  Widget build(BuildContext context) {
    if (guias.isEmpty) {
      return MensajeVacio(
        titulo: 'Sin transferencias todavía',
        icono: Icons.swap_horiz,
        detalle: 'Una transferencia mueve rollos de un centro a otro con una guía. '
            '${puedeTransferir ? 'Use «Transferir rollos» para emitir la primera.' : 'La emite el operador del centro de origen.'}',
        accion: puedeTransferir ? FilledButton(onPressed: alTransferir, child: const Text('Transferir rollos')) : null,
      );
    }
    String nombre(Object? s) => nombreCortoSede('${(s as Map?)?['nombre'] ?? '—'}');
    int rollos(Fila g, String c) => ((g['guia_detalle'] as List?) ?? const []).fold(0, (a, d) => a + ((d[c] as num?)?.toInt() ?? 0));
    final ordenadas = [...guias]..sort((a, b) => '${b['fecha_emision']}'.compareTo('${a['fecha_emision']}'));
    return Column(children: [
      for (final g in ordenadas.take(8))
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(g['estado'] == 'en_transito' ? Icons.local_shipping : Icons.task_alt,
              color: g['estado'] == 'en_transito' ? context.paleta.ambarOscuro : context.paleta.exito),
          title: Text('${nombre(g['origen'])} → ${nombre(g['destino'])} · ${rollos(g, 'cantidad_enviada')} rollos'),
          subtitle: Text('Guía N.º ${g['numero']} · ${fechaHora(g['fecha_emision'])}'
              '${g['estado'] == 'recibida' ? ' · llegaron ${rollos(g, 'cantidad_recibida')}' : ''}'),
          trailing: Estado(g['estado']),
        ),
    ]);
  }
}
