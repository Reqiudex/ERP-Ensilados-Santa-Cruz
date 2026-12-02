-- =============================================================================================
-- Quita SOLO los datos de demostración que cargó supabase/demo/cargar_demo.sql.
-- =============================================================================================
-- Borra únicamente los registros anotados en app.registros_demo (y sus detalles: pedido_detalle,
-- guia_detalle y despacho_rollos de esos mismos documentos). Los datos reales no se tocan.
-- La bitácora es inalterable: conserva el rastro de la carga y del borrado.
--
-- Uso (con respaldo previo):  psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f supabase/demo/quitar_demo.sql
-- =============================================================================================
begin;
-- Permite borrar los pesajes de demostración solo dentro de esta transacción.
select set_config('app.via_aprobacion', 'si', true);

create temp table _d on commit drop as select tabla, id from app.registros_demo;

-- Control: ningún registro real depende de un registro de demostración.
do $$
declare v int;
begin
  select count(*) into v from public.pedidos p
   where p.cliente_id in (select id from _d where tabla = 'clientes') and p.id not in (select id from _d where tabla = 'pedidos');
  if v > 0 then raise exception 'Hay % pedidos reales de clientes de demostración: revise antes de quitar.', v; end if;
  select count(*) into v from public.pedido_detalle d
   where d.lote_id in (select id from _d where tabla = 'lotes') and d.pedido_id not in (select id from _d where tabla = 'pedidos');
  if v > 0 then raise exception 'Hay % pedidos reales con lotes de demostración: revise antes de quitar.', v; end if;
  select count(*) into v from public.movimientos_inventario m
   where m.lote_id in (select id from _d where tabla = 'lotes') and m.id not in (select id from _d where tabla = 'movimientos_inventario');
  if v > 0 then raise exception 'Hay % movimientos reales sobre lotes de demostración: revise antes de quitar.', v; end if;
  select count(*) into v from public.compras c
   where c.proveedor_id in (select id from _d where tabla = 'proveedores') and c.id not in (select id from _d where tabla = 'compras');
  if v > 0 then raise exception 'Hay % compras reales a proveedores de demostración: revise antes de quitar.', v; end if;
end $$;

delete from public.despacho_rollos where despacho_id in (select id from _d where tabla = 'despachos');
delete from public.despachos where id in (select id from _d where tabla = 'despachos');
delete from public.cobros where id in (select id from _d where tabla = 'cobros');
delete from public.notas_venta where id in (select id from _d where tabla = 'notas_venta');
delete from public.pedido_detalle where pedido_id in (select id from _d where tabla = 'pedidos');
delete from public.pedidos where id in (select id from _d where tabla = 'pedidos');
delete from public.pagos where id in (select id from _d where tabla = 'pagos');
delete from public.compra_detalle where id in (select id from _d where tabla = 'compra_detalle');
delete from public.compras where id in (select id from _d where tabla = 'compras');
delete from public.mermas where id in (select id from _d where tabla = 'mermas');
delete from public.solicitudes_aprobacion where id in (select id from _d where tabla = 'solicitudes_aprobacion');
delete from public.guia_detalle where guia_id in (select id from _d where tabla = 'guias_transferencia');
delete from public.guias_transferencia where id in (select id from _d where tabla = 'guias_transferencia');
delete from public.movimientos_inventario where id in (select id from _d where tabla = 'movimientos_inventario');
delete from public.existencias where id in (select id from _d where tabla = 'existencias');
delete from public.revisiones_fermentacion where id in (select id from _d where tabla = 'revisiones_fermentacion');
delete from public.lotes where id in (select id from _d where tabla = 'lotes');
delete from public.pesajes where id in (select id from _d where tabla = 'pesajes');
delete from public.ordenes_ensilado where id in (select id from _d where tabla = 'ordenes_ensilado');
delete from public.clientes where id in (select id from _d where tabla = 'clientes');
delete from public.proveedores where id in (select id from _d where tabla = 'proveedores');

delete from app.registros_demo where (tabla, id) in (select tabla, id from _d);

do $$ begin raise notice 'Demostración quitada: % registros.', (select count(*) from _d); end $$;
commit;
