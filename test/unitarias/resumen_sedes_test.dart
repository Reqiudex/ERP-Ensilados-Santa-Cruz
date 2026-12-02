// Módulo multisede (RF-12): resumen por sede, alertas y validación del asistente de transferencia.
import 'package:erp_ensilados_santa_cruz/features/inventario_multisede/domain/resumen_sedes.dart';
import 'package:test/test.dart';

void main() {
  const sr = '22222222-2222-2222-2222-222222222222';
  const sj = '33333333-3333-3333-3333-333333333333';
  const rv = '44444444-4444-4444-4444-444444444444';
  final sedes = [
    {'id': '11111111-1111-1111-1111-111111111111', 'nombre': 'Oficina Central Santa Cruz', 'tipo': 'oficina'},
    {'id': sr, 'nombre': 'Centro de Acopio San Ramón', 'tipo': 'centro_acopio'},
    {'id': sj, 'nombre': 'Centro de Acopio San Julián', 'tipo': 'centro_acopio'},
    {'id': rv, 'nombre': 'Centro de Acopio San Rafael de Velasco', 'tipo': 'centro_acopio'},
  ];
  final existencias = [
    {'sede_id': sr, 'sede': 'Centro de Acopio San Ramón', 'producto': 'Rollo de Ensilaje de Maíz (850 kg prom)', 'tipo': 'rollo', 'lote_id': 'a', 'estado_lote': 'apto', 'disponible': 80, 'reservado': 12, 'en_transito': 0, 'toneladas': 67.2},
    {'sede_id': sr, 'sede': 'Centro de Acopio San Ramón', 'producto': 'Rollo de Ensilaje de Maíz (850 kg prom)', 'tipo': 'rollo', 'lote_id': 'b', 'estado_lote': 'fermentacion', 'disponible': 71, 'reservado': 0, 'en_transito': 0, 'toneladas': 59.3},
    {'sede_id': sr, 'sede': 'Centro de Acopio San Ramón', 'tipo': 'insumo', 'lote_id': null, 'estado_lote': null, 'disponible': 40, 'reservado': 0, 'en_transito': 0},
    {'sede_id': sj, 'sede': 'Centro de Acopio San Julián', 'producto': 'Rollo de Ensilaje de Sorgo Forrajero (800 kg)', 'tipo': 'rollo', 'lote_id': 'c', 'estado_lote': 'apto', 'disponible': 60, 'reservado': 0, 'en_transito': 20, 'toneladas': 50},
    {'sede_id': sj, 'sede': 'Centro de Acopio San Julián', 'producto': 'Rollo de Ensilaje de Sorgo Forrajero (800 kg)', 'tipo': 'rollo', 'lote_id': 'd', 'estado_lote': 'observado', 'disponible': 5, 'reservado': 0, 'en_transito': 0},
    {'sede_id': rv, 'sede': 'Centro de Acopio San Rafael de Velasco', 'producto': 'Rollo de Ensilaje de Soya Proteico (820 kg)', 'tipo': 'rollo', 'lote_id': 'e', 'estado_lote': 'apto', 'disponible': 38, 'reservado': 4, 'en_transito': 0, 'toneladas': 32},
  ];
  final hoy = DateTime(2026, 12, 2, 15);

  test('RF-12 Una tarjeta por centro de acopio (sin la oficina), ordenadas por nombre', () {
    final r = resumirSedes(sedes: sedes, existencias: existencias, hoy: hoy);
    expect(r.map((s) => s.nombreCorto), ['San Julián', 'San Rafael', 'San Ramón']);
  });

  test('RF-12 Suma solo rollos: aptos, fermentando, reservados y en tránsito por sede', () {
    final sanRamon = resumirSedes(sedes: sedes, existencias: existencias, hoy: hoy).firstWhere((s) => s.sedeId == sr);
    expect(sanRamon.aptos, 80);
    expect(sanRamon.fermentando, 71);
    expect(sanRamon.reservado, 12);
    expect(sanRamon.toneladas, 67.2);
    final sanJulian = resumirSedes(sedes: sedes, existencias: existencias, hoy: hoy).firstWhere((s) => s.sedeId == sj);
    expect(sanJulian.enTransito, 20);
    expect(sanJulian.lotesObservados, 1);
  });

  test('RF-12 Alerta de poco stock por producto debajo de $umbralStockBajo rollos aptos', () {
    final r = resumirSedes(sedes: sedes, existencias: existencias, hoy: hoy);
    final sanRafael = r.firstWhere((s) => s.sedeId == rv);
    expect(sanRafael.stockBajo, isTrue);
    expect(sanRafael.alertas.first, 'Poco stock de Soya: 38 rollos listos');
    expect(r.firstWhere((s) => s.sedeId == sr).alertas, isEmpty);
    expect(nombreCortoProducto('Rollo de Ensilaje de Maíz (850 kg prom)'), 'Maíz');
  });

  test('RF-12 Centro sin rollos muestra «Sin stock de rollos»', () {
    final r = resumirSedes(sedes: sedes, existencias: const [], hoy: hoy);
    expect(r.every((s) => s.alertas.contains('Sin stock de rollos')), isTrue);
  });

  test('RF-14 Guías en tránsito: el destino tiene una guía por recibir y el origen una en camino', () {
    final r = resumirSedes(sedes: sedes, existencias: existencias, hoy: hoy, guias: [
      {'sede_origen': sj, 'sede_destino': sr, 'estado': 'en_transito'},
      {'sede_origen': sr, 'sede_destino': rv, 'estado': 'recibida'},
    ]);
    final sanRamon = r.firstWhere((s) => s.sedeId == sr);
    expect(sanRamon.guiasPorRecibir, 1);
    expect(sanRamon.alertas, contains('1 guía por recibir'));
    expect(r.firstWhere((s) => s.sedeId == sj).guiasEnviadasEnCamino, 1);
    expect(r.firstWhere((s) => s.sedeId == rv).guiasPorRecibir, 0);
  });

  test('RF-19 Despachos del día: cuenta solo los de hoy', () {
    final r = resumirSedes(sedes: sedes, existencias: existencias, hoy: hoy, despachos: [
      {'sede_id': sr, 'cantidad': 24, 'fecha_registro': '2026-12-02T12:30:00Z'},
      {'sede_id': sr, 'cantidad': 10, 'fecha_registro': '2026-11-30T12:30:00Z'},
    ]);
    final sanRamon = r.firstWhere((s) => s.sedeId == sr);
    expect(sanRamon.despachosHoy, 1);
    expect(sanRamon.rollosDespachadosHoy, 24);
  });

  test('RF-14 Asistente de transferencia: destino distinto y cantidad entre 1 y lo disponible', () {
    expect(validarTransferencia(origen: sr, destino: null, cantidad: 5, disponible: 10), 'Elija el centro que recibirá los rollos.');
    expect(validarTransferencia(origen: sr, destino: sr, cantidad: 5, disponible: 10), 'El destino debe ser otro centro.');
    expect(validarTransferencia(origen: sr, destino: sj, cantidad: 0, disponible: 10), 'Escriba cuántos rollos va a enviar.');
    expect(validarTransferencia(origen: sr, destino: sj, cantidad: 11, disponible: 10), 'Solo hay 10 rollos disponibles en ese lote.');
    expect(validarTransferencia(origen: sr, destino: sj, cantidad: 10, disponible: 10), isNull);
  });
}
