// Resumen por sede del módulo multisede (RF-12): Dart puro, sin Flutter ni Supabase.

/// Debajo de esta cantidad de rollos aptos de un producto, el centro muestra la alerta «Poco stock».
const int umbralStockBajo = 50;

class ResumenSede {
  ResumenSede({required this.sedeId, required this.nombre});

  final String sedeId;
  final String nombre;
  double aptos = 0;
  double fermentando = 0;
  double reservado = 0;
  double enTransito = 0;
  double toneladas = 0;
  int guiasPorRecibir = 0;
  int guiasEnviadasEnCamino = 0;
  int despachosHoy = 0;
  double rollosDespachadosHoy = 0;
  int lotesObservados = 0;

  /// Rollos aptos por producto (nombre corto: Maíz, Sorgo, Soya).
  final Map<String, double> aptosPorProducto = {};

  /// Rollos que se pueden vender o transferir hoy (aptos).
  double get disponible => aptos;

  /// Nombre corto para botones y tarjetas: «San Ramón» en vez de «Centro de Acopio San Ramón».
  String get nombreCorto => nombreCortoSede(nombre);

  /// Productos del centro con menos de [umbralStockBajo] rollos aptos.
  List<String> get productosConPocoStock =>
      (aptosPorProducto.entries.where((e) => e.value < umbralStockBajo).map((e) => e.key).toList()..sort());

  bool get stockBajo => productosConPocoStock.isNotEmpty || (aptos == 0 && fermentando == 0);

  /// Alertas en español simple, de la más urgente a la menos urgente.
  List<String> get alertas => [
        if (aptos == 0 && fermentando == 0) 'Sin stock de rollos',
        if (!(aptos == 0 && fermentando == 0))
          for (final p in productosConPocoStock) 'Poco stock de $p: ${aptosPorProducto[p]!.round()} rollos listos',
        if (lotesObservados > 0) '$lotesObservados ${lotesObservados == 1 ? 'lote observado' : 'lotes observados'}',
        if (guiasPorRecibir > 0)
          '$guiasPorRecibir ${guiasPorRecibir == 1 ? 'guía por recibir' : 'guías por recibir'}',
      ];
}

/// «Rollo de Ensilaje de Maíz (850 kg prom)» → «Maíz».
String nombreCortoProducto(String nombre) => RegExp(r'Ensilaje de (\S+)').firstMatch(nombre)?.group(1) ?? nombre;

String nombreCortoSede(String nombre) =>
    nombre.replaceFirst('Centro de Acopio ', '').replaceFirst(' de Velasco', '').trim();

double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

bool _esHoy(Object? fecha, DateTime hoy) {
  final f = DateTime.tryParse('${fecha ?? ''}')?.toLocal();
  return f != null && f.year == hoy.year && f.month == hoy.month && f.day == hoy.day;
}

/// Arma una tarjeta por centro de acopio con stock, guías, despachos de hoy y alertas.
/// [existencias]: filas de reporte_existencias; [guias]: guías con sede_origen/sede_destino/estado;
/// [despachos]: despachos con sede_id, cantidad y fecha_registro.
List<ResumenSede> resumirSedes({
  required List<Map<String, dynamic>> sedes,
  required List<Map<String, dynamic>> existencias,
  List<Map<String, dynamic>> guias = const [],
  List<Map<String, dynamic>> despachos = const [],
  DateTime? hoy,
}) {
  final dia = hoy ?? DateTime.now();
  final porId = <String, ResumenSede>{
    for (final s in sedes.where((s) => s['tipo'] == null || s['tipo'] == 'centro_acopio'))
      '${s['id']}': ResumenSede(sedeId: '${s['id']}', nombre: '${s['nombre']}'),
  };
  ResumenSede? de(Object? id, [Object? nombre]) {
    final k = '${id ?? ''}';
    if (k.isEmpty) return null;
    if (!porId.containsKey(k) && nombre != null) porId[k] = ResumenSede(sedeId: k, nombre: '$nombre');
    return porId[k];
  }

  final observados = <String, Set<String>>{};
  for (final f in existencias.where((f) => f['tipo'] == 'rollo')) {
    final r = de(f['sede_id'], f['sede']);
    if (r == null) continue;
    final estado = f['estado_lote'];
    final producto = nombreCortoProducto('${f['producto'] ?? ''}');
    r.aptosPorProducto[producto] = (r.aptosPorProducto[producto] ?? 0) + (estado == 'apto' ? _num(f['disponible']) : 0);
    if (estado == 'apto') r.aptos += _num(f['disponible']);
    if (estado == 'fermentacion') r.fermentando += _num(f['disponible']);
    if (estado == 'observado') (observados[r.sedeId] ??= {}).add('${f['lote_id'] ?? f['lote']}');
    r.reservado += _num(f['reservado']);
    r.enTransito += _num(f['en_transito']);
    if (estado == 'apto') r.toneladas += _num(f['toneladas']);
  }
  observados.forEach((k, v) => porId[k]?.lotesObservados = v.length);

  for (final g in guias.where((g) => g['estado'] == 'en_transito')) {
    de(g['sede_destino'])?.guiasPorRecibir++;
    de(g['sede_origen'])?.guiasEnviadasEnCamino++;
  }
  for (final d in despachos.where((d) => _esHoy(d['fecha_registro'], dia))) {
    final r = de(d['sede_id']);
    if (r == null) continue;
    r.despachosHoy++;
    r.rollosDespachadosHoy += _num(d['cantidad']);
  }
  return porId.values.toList()..sort((a, b) => a.nombre.compareTo(b.nombre));
}

/// Valida un paso del asistente de transferencia. Devuelve el mensaje de error o null si está bien.
String? validarTransferencia({String? origen, String? destino, int? cantidad, double disponible = 0}) {
  if (origen == null || origen.isEmpty) return 'Su usuario no tiene un centro de origen asignado.';
  if (destino == null || destino.isEmpty) return 'Elija el centro que recibirá los rollos.';
  if (destino == origen) return 'El destino debe ser otro centro.';
  if (cantidad == null || cantidad <= 0) return 'Escriba cuántos rollos va a enviar.';
  if (cantidad > disponible) return 'Solo hay ${disponible.round()} rollos disponibles en ese lote.';
  return null;
}
