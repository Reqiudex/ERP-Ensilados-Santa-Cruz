# Recorrido de demostración (defensa de la tesis)

Duración sugerida: 15 a 20 minutos. Datos: septiembre a diciembre de 2026, 3 centros de acopio (San Ramón, San Julián
y San Rafael de Velasco), 20 clientes, 6 proveedores, 10 lotes y 24 pedidos.

## Datos de demostración

- Se cargan y se quitan desde GitHub → Actions → **Datos de demostración (cargar o quitar)** (escribir `DEMO` para
  confirmar). Antes de tocar la base, el flujo deja un respaldo cifrado.
- Sin GitHub: `psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f supabase/demo/cargar_demo.sql` (o `quitar_demo.sql`).
- Cómo reconocerlos:
  - el NIT/CI de clientes y proveedores, los códigos de lote y las facturas empiezan con `DEMO-`;
  - las notas de venta, los recibos y las guías van desde el N.º 90001;
  - cada registro queda anotado en `app.registros_demo`.
- Quitar la demostración borra solo lo anotado. Los datos reales no se tocan. La bitácora conserva el rastro porque es
  inalterable.
- **No** uses «Reiniciar datos de demostración» (`reiniciar-demo.yml`) en una base con datos reales: borra todas las
  operaciones.

## Orden de pantallas

| # | Cuenta | Pantalla | Qué mostrar |
|---|---|---|---|
| 1 | gerencia@ensilados.demo | Inicio | Tablero: ventas del mes, stock, alertas y solicitudes pendientes. |
| 2 | sanramon@ensilados.demo | Recepción y Báscula | Pesajes del maíz comprado a productores: bruto, tara, humedad y peso ajustado. |
| 3 | sanramon@ensilados.demo | Orden de Producción / Ensilado | Orden cerrada → lote `DEMO-L-MAI-261022-03` con 83 rollos. |
| 4 | sanramon@ensilados.demo | Control de Fermentación | Lote `DEMO-L-MAI-261124-04` todavía fermentando (21 días); revisión de film. |
| 5 | gerencia@ensilados.demo | Gestión Multisede | Tarjetas por sede con alertas (p. ej. **poco stock de soya** en San Rafael) y la guía en camino a San Ramón. Elegir cada sede en el selector y probar «Transferir rollos». |
| 6 | sanjulian@ensilados.demo | Guías de transferencia | Guía N.º 90003 en tránsito hacia San Ramón; la N.º 90001 llegó con 1 rollo menos (merma de traslado). |
| 7 | sanramon@ensilados.demo | Guías de transferencia | Confirmar la recepción de la guía N.º 90003 (en vivo). |
| 8 | ventas@ensilados.demo | Cotización y Pedidos | Una cotización, dos pedidos con reserva, uno de hoy y dos anulados. |
| 9 | ventas@ensilados.demo | Facturación y Ventas | Notas al contado y a crédito; N.º 90017 (San Julián) y N.º 90018 (San Ramón, ya cobrada) vendidas y aún sin entregar. |
| 10 | sanjulian@ensilados.demo | Control de Despachos | Despachar la nota N.º 90017 (placa, chofer, peso por rollo). |
| 11 | caja@ensilados.demo | Facturación y Ventas → cobros | Saldo atrasado de Agropecuaria El Carmen (crédito de octubre); registrar un cobro. |
| 12 | caja@ensilados.demo | Compras | Compra a Granos del Norte sin pagar y otra con saldo; registrar un pago. |
| 13 | gerencia@ensilados.demo | Bandeja de aprobaciones | Merma pendiente (rollo perforado por la pala cargadora): aprobar o rechazar con motivo. |
| 14 | gerencia@ensilados.demo | Reportes | Rendimiento por lote, existencias y rotación por sede, ventas por producto y mermas. |
| 15 | admin@ensilados.demo | Bitácora | Rastro inalterable de todo lo anterior, con usuario y fecha. |

## Historia que cuentan los datos

1. **Compra y cosecha.** Cuatro productores entregan maíz, sorgo y soya. Cada camión pasa por la báscula (3 pesajes por
   orden). Las compras de grano se pagan por transferencia o QR. Una compra queda con saldo y otra sin pagar.
2. **Ensilado.** Diez órdenes cierran en diez lotes. Los dos lotes de fines de noviembre siguen en fermentación.
3. **Inventario por sede.** Hay tres guías:
   - San Ramón → San Rafael: llegó con 1 rollo menos, que quedó como merma de traslado;
   - San Ramón → San Julián: recibida completa;
   - San Julián → San Ramón: en camino.
4. **Ventas.** Mayoristas compran por tonelada y minoristas por rollo. Hay pedidos en todos los estados:
   - cotización;
   - pedido con reserva;
   - vendido por entregar;
   - entregado;
   - cobrado;
   - anulado.
5. **Fletes.** Cada despacho registra:
   - placa del camión;
   - chofer y quién recibe;
   - peso de cada rollo, con una tolerancia del 5 %.
6. **Cobros.** Hay notas cobradas al contado y créditos con cobros parciales. Dos créditos de octubre están atrasados.
7. **Alertas.** San Rafael de Velasco tiene poco stock de soya. Hay una merma pendiente y una guía en tránsito.
