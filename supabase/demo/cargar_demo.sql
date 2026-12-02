-- =============================================================================================
-- Datos de demostración para la defensa de la tesis (septiembre a diciembre de 2026)
-- =============================================================================================
-- Flujo completo: compra de grano a productores → pesajes → orden de ensilado → lote → stock por sede
-- → transferencias entre sedes → pedidos y notas de venta → despachos (fletes) → cobros → reportes.
--
-- Reglas:
--   * NO modifica ni borra registros existentes. Solo inserta registros nuevos.
--   * Todo lo que inserta queda anotado en app.registros_demo (tabla + id) y lleva la marca «DEMO-»
--     en sus códigos (NIT/CI de clientes y proveedores, código de lote, N.º de factura).
--   * Notas de venta, recibos y guías usan números desde 90001: no consumen la numeración real.
--   * Los lotes de demostración solo se venden y transfieren entre ellos: el stock real no cambia.
--   * Se quita con supabase/demo/quitar_demo.sql (la bitácora es inalterable y conserva el rastro).
--
-- Uso (con respaldo previo):  psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f supabase/demo/cargar_demo.sql
-- Requiere la migración 20261202120000_registros_demostracion.sql.
-- =============================================================================================
begin;

create temp table _n (k text primary key, v int not null default 0);

create function pg_temp.reg(p_tabla text, p_id uuid) returns uuid language sql as $$
  insert into app.registros_demo (tabla, id) values (p_tabla, p_id) on conflict do nothing returning id;
$$;

create function pg_temp.sig(p_k text) returns int language sql as $$
  insert into _n (k, v) values (p_k, 1) on conflict (k) do update set v = _n.v + 1 returning v;
$$;

-- Existencia de un lote de demostración en una sede (alta o ajuste de la fila de ese lote)
create function pg_temp.ex(p_sede uuid, p_lote uuid, p_disp numeric, p_res numeric, p_tran numeric)
returns void language plpgsql as $$
declare v_prod uuid; v_id uuid;
begin
  select producto_id into v_prod from public.lotes where id = p_lote;
  select id into v_id from public.existencias where sede_id = p_sede and lote_id = p_lote;
  if v_id is null then
    insert into public.existencias (sede_id, producto_id, lote_id, disponible, reservado, en_transito)
    values (p_sede, v_prod, p_lote, p_disp, p_res, p_tran) returning id into v_id;
    perform pg_temp.reg('existencias', v_id);
  else
    update public.existencias set disponible = disponible + p_disp, reservado = reservado + p_res,
           en_transito = en_transito + p_tran where id = v_id;
  end if;
end $$;

create function pg_temp.mov(p_tipo text, p_sede uuid, p_lote uuid, p_cant numeric, p_doc text, p_doc_id uuid,
  p_usuario uuid, p_fecha timestamptz) returns void language plpgsql as $$
declare v_id uuid;
begin
  insert into public.movimientos_inventario (tipo, sede_id, producto_id, lote_id, cantidad, documento_tipo, documento_id,
    registrado_por, fecha_registro)
  select p_tipo, p_sede, l.producto_id, p_lote, p_cant, p_doc, p_doc_id, p_usuario, p_fecha from public.lotes l where l.id = p_lote
  returning id into v_id;
  perform pg_temp.reg('movimientos_inventario', v_id);
end $$;

-- Orden de ensilado con 3 pesajes, cierre y lote nuevo. p_prov nulo = grano propio.
create function pg_temp.orden(p_sede uuid, p_op uuid, p_grano smallint, p_sellado date, p_kg numeric, p_humedad numeric,
  p_rollos int, p_prov uuid) returns uuid language plpgsql as $$
declare
  v_o uuid; v_l uuid; v_p uuid; i int; v_aj numeric; v_ts timestamptz; v_prod uuid; v_dias int; v_sigla text;
  v_placas text[] := array['2847-LTR', '3192-KHP', '4410-GDN', '1975-BXS', '3368-PRT', '2504-MZC'];
begin
  insert into public.ordenes_ensilado (sede_id, grano_id, fecha_apertura, estado, registrado_por, fecha_registro)
  values (p_sede, p_grano, (p_sellado - 2) + time '07:30', 'abierta', p_op, (p_sellado - 2) + time '07:30')
  returning id into v_o;
  perform pg_temp.reg('ordenes_ensilado', v_o);
  for i in 1 .. 3 loop
    v_ts := (p_sellado - 2 + (i - 1) / 2) + make_time(8 + i * 2, 10 * i, 0);
    insert into public.pesajes (sede_id, origen, proveedor_id, grano_id, placa, peso_bruto, tara, humedad, impurezas,
      peso_ajustado, orden_id, estado, fecha_dispositivo, registrado_por, fecha_registro)
    values (p_sede, case when p_prov is null then 'propio' else 'productor' end, p_prov, p_grano,
      v_placas[1 + (extract(day from p_sellado)::int + i) % 6], 14500 + round(p_kg / 3), 14500,
      p_humedad + (i - 2) * 0.5, 1.2, 0, v_o, 'confirmado', v_ts, p_op, v_ts + interval '4 minutes')
    returning id into v_p;
    perform pg_temp.reg('pesajes', v_p);
  end loop;
  select sum(peso_ajustado) into v_aj from public.pesajes where orden_id = v_o;
  select id into v_prod from public.productos where tipo = 'rollo' and grano_id = p_grano and activo order by sku limit 1;
  select dias_fermentacion, upper(left(translate(nombre, 'áéíóúÁÉÍÓÚ', 'aeiouAEIOU'), 3)) into v_dias, v_sigla
    from public.granos where id = p_grano;
  insert into public.lotes (codigo, orden_id, producto_id, sede_id, fecha_sellado, rollos_producidos, peso_promedio_rollo, estado)
  values ('DEMO-L-' || v_sigla || '-' || to_char(p_sellado, 'YYMMDD') || '-' || lpad(pg_temp.sig('lote')::text, 2, '0'),
    v_o, v_prod, p_sede, p_sellado, p_rollos, round(v_aj / p_rollos, 2),
    case when p_sellado + v_dias <= current_date then 'apto' else 'fermentacion' end)
  returning id into v_l;
  perform pg_temp.reg('lotes', v_l);
  update public.ordenes_ensilado set estado = 'cerrada', fecha_cierre = p_sellado + time '17:00', rollos_obtenidos = p_rollos
   where id = v_o;
  perform pg_temp.ex(p_sede, v_l, p_rollos, 0, 0);
  perform pg_temp.mov('ingreso', p_sede, v_l, p_rollos, 'lotes', v_l, p_op, p_sellado + time '17:00');
  return v_l;
end $$;

-- Compra del grano de una orden (pesajes de productor). p_pagado: monto pagado (0 = todo pendiente).
create function pg_temp.compra(p_lote uuid, p_prov uuid, p_precio numeric, p_fecha date, p_pagado numeric, p_metodo text)
returns void language plpgsql as $$
declare v_c uuid; v_total numeric; v_id uuid; r record;
begin
  select round(sum(round(p.peso_ajustado / 1000.0, 2) * p_precio), 2) into v_total
    from public.pesajes p join public.lotes l on l.orden_id = p.orden_id where l.id = p_lote;
  insert into public.compras (proveedor_id, fecha, total, saldo, estado, registrado_por, fecha_registro, aprobado_por)
  values (p_prov, p_fecha, v_total, v_total - least(p_pagado, v_total),
    case when p_pagado >= v_total then 'pagada' else 'aprobada' end,
    'a1000000-0000-4000-8000-000000000002', p_fecha + time '09:30', 'a1000000-0000-4000-8000-000000000004')
  returning id into v_c;
  perform pg_temp.reg('compras', v_c);
  for r in select p.id, round(p.peso_ajustado / 1000.0, 2) t from public.pesajes p join public.lotes l on l.orden_id = p.orden_id
            where l.id = p_lote loop
    insert into public.compra_detalle (compra_id, pesaje_id, cantidad, precio_unitario) values (v_c, r.id, r.t, p_precio)
    returning id into v_id;
    perform pg_temp.reg('compra_detalle', v_id);
  end loop;
  if p_pagado > 0 then
    insert into public.pagos (compra_id, monto, metodo, registrado_por, fecha_registro)
    values (v_c, least(p_pagado, v_total), p_metodo, 'a1000000-0000-4000-8000-000000000003', p_fecha + 6 + time '10:00')
    returning id into v_id;
    perform pg_temp.reg('pagos', v_id);
  end if;
end $$;

-- Pedido de un lote. p_final: cotizacion | pedido (reserva) | vendido (reserva + nota emitida) | cancelado.
-- Devuelve el id de la nota de venta (o nulo).
create function pg_temp.venta(p_cliente uuid, p_unidad text, p_lote uuid, p_cant numeric, p_condicion text,
  p_fecha timestamptz, p_final text) returns uuid language plpgsql as $$
declare v_p uuid; v_n uuid; v_rollos int; v_precio numeric; v_sede uuid; v_prom numeric; v_num int;
begin
  select l.sede_id, l.peso_promedio_rollo, case when p_unidad = 'tonelada' then pr.precio_tonelada else pr.precio_rollo end
    into v_sede, v_prom, v_precio from public.lotes l join public.productos pr on pr.id = l.producto_id where l.id = p_lote;
  v_rollos := case when p_unidad = 'tonelada' then ceil(p_cant * 1000.0 / v_prom)::int else p_cant::int end;
  insert into public.pedidos (cliente_id, unidad_venta, estado, registrado_por, fecha_registro)
  values (p_cliente, p_unidad, case when p_final = 'vendido' then 'vendido' else p_final end,
    'a1000000-0000-4000-8000-000000000002', p_fecha - interval '2 hours')
  returning id into v_p;
  perform pg_temp.reg('pedidos', v_p);
  insert into public.pedido_detalle (pedido_id, lote_id, cantidad, rollos_equivalentes, precio_unitario)
  values (v_p, p_lote, p_cant, v_rollos, v_precio);
  if p_final in ('pedido', 'vendido') then
    perform pg_temp.ex(v_sede, p_lote, -v_rollos, v_rollos, 0);
    perform pg_temp.mov('reserva', v_sede, p_lote, v_rollos, 'pedidos', v_p, 'a1000000-0000-4000-8000-000000000002',
      p_fecha - interval '2 hours');
  end if;
  if p_final = 'vendido' then
    v_num := pg_temp.sig('nota');
    insert into public.notas_venta (numero, pedido_id, condicion_pago, descuento, total, saldo, nro_factura, estado,
      registrado_por, fecha_registro)
    values (90000 + v_num, v_p, p_condicion, 0, round(p_cant * v_precio, 2), round(p_cant * v_precio, 2),
      'DEMO-F-' || lpad(v_num::text, 4, '0'), 'emitida',
      'a1000000-0000-4000-8000-000000000002', p_fecha)
    returning id into v_n;
    perform pg_temp.reg('notas_venta', v_n);
  end if;
  return v_n;
end $$;

create function pg_temp.cobro(p_nota uuid, p_monto numeric, p_metodo text, p_fecha timestamptz) returns void
language plpgsql as $$
declare v_id uuid; v_m numeric;
begin
  select least(coalesce(p_monto, saldo), saldo) into v_m from public.notas_venta where id = p_nota;
  insert into public.cobros (recibo, nota_venta_id, monto, metodo, estado, registrado_por, fecha_registro)
  values (90000 + pg_temp.sig('recibo'), p_nota, v_m, p_metodo, 'vigente', 'a1000000-0000-4000-8000-000000000003', p_fecha)
  returning id into v_id;
  perform pg_temp.reg('cobros', v_id);
  update public.notas_venta set saldo = saldo - v_m where id = p_nota;
end $$;

-- Despacho (flete) de todos los rollos de la nota, con peso por rollo, placa, chofer y quién recibe.
create function pg_temp.despacho(p_nota uuid, p_op uuid, p_fecha timestamptz, p_placa text, p_receptor text)
returns void language plpgsql as $$
declare d record; v_id uuid; v_vendido numeric; i int; v_peso numeric := 0; v_r numeric;
begin
  for d in select pd.*, p.unidad_venta, l.sede_id, l.peso_promedio_rollo, l.rollos_producidos
             from public.notas_venta n join public.pedidos p on p.id = n.pedido_id
             join public.pedido_detalle pd on pd.pedido_id = p.id join public.lotes l on l.id = pd.lote_id
            where n.id = p_nota loop
    v_vendido := case when d.unidad_venta = 'tonelada' then round(d.cantidad * 1000.0, 2)
                      else round(d.rollos_equivalentes * d.peso_promedio_rollo, 2) end;
    insert into public.despachos (nota_venta_id, sede_id, lote_id, cantidad, peso_vendido, tolerancia_pct, peso_despachado,
      placa, receptor, registrado_por, fecha_registro)
    values (p_nota, d.sede_id, d.lote_id, d.rollos_equivalentes, v_vendido, 5, 0, p_placa, p_receptor, p_op, p_fecha)
    returning id into v_id;
    perform pg_temp.reg('despachos', v_id);
    for i in 1 .. d.rollos_equivalentes loop
      v_r := round(d.peso_promedio_rollo + ((i % 5) - 2) * 6, 2);
      insert into public.despacho_rollos (despacho_id, numero_rollo, peso) values (v_id, i, v_r);
      v_peso := v_peso + v_r;
    end loop;
    update public.despachos set peso_despachado = v_peso where id = v_id;
    perform pg_temp.ex(d.sede_id, d.lote_id, 0, -d.rollos_equivalentes, 0);
    perform pg_temp.mov('salida', d.sede_id, d.lote_id, -d.rollos_equivalentes, 'despachos', v_id, p_op, p_fecha);
  end loop;
end $$;

-- Guía de transferencia entre sedes. p_recibidos nulo = sigue en tránsito.
create function pg_temp.guia(p_lote uuid, p_destino uuid, p_cant int, p_emision timestamptz, p_recibidos int,
  p_recepcion timestamptz) returns uuid language plpgsql as $$
declare v_g uuid; v_origen uuid; v_emisor uuid; v_receptor uuid;
begin
  select sede_id into v_origen from public.lotes where id = p_lote;
  select id into v_emisor from public.usuarios where sede_id = v_origen and rol_id = (select id from public.roles where codigo = 'operador_centro') limit 1;
  select id into v_receptor from public.usuarios where sede_id = p_destino and rol_id = (select id from public.roles where codigo = 'operador_centro') limit 1;
  insert into public.guias_transferencia (numero, sede_origen, sede_destino, estado, emitido_por, recibido_por, fecha_emision, fecha_recepcion)
  values (90000 + pg_temp.sig('guia'), v_origen, p_destino, case when p_recibidos is null then 'en_transito' else 'recibida' end,
    v_emisor, case when p_recibidos is not null then v_receptor end, p_emision, p_recepcion)
  returning id into v_g;
  perform pg_temp.reg('guias_transferencia', v_g);
  insert into public.guia_detalle (guia_id, lote_id, cantidad_enviada, cantidad_recibida) values (v_g, p_lote, p_cant, p_recibidos);
  perform pg_temp.ex(v_origen, p_lote, -p_cant, 0, p_cant);
  perform pg_temp.mov('envio', v_origen, p_lote, -p_cant, 'guias_transferencia', v_g, v_emisor, p_emision);
  if p_recibidos is not null then
    perform pg_temp.ex(v_origen, p_lote, 0, 0, -p_cant);
    perform pg_temp.ex(p_destino, p_lote, p_recibidos, 0, 0);
    perform pg_temp.mov('recepcion', p_destino, p_lote, p_recibidos, 'guias_transferencia', v_g, v_receptor, p_recepcion);
  end if;
  return v_g;
end $$;

-- Merma: solicitud del operador; si p_aprobada, el gerente la aprueba y se descuenta el stock.
create function pg_temp.merma(p_lote uuid, p_sede uuid, p_cant int, p_causa text, p_desc text, p_fecha timestamptz,
  p_aprobada boolean) returns void language plpgsql as $$
declare v_s uuid; v_m uuid; v_op uuid; v_codigo text;
begin
  select codigo into v_codigo from public.lotes where id = p_lote;
  select id into v_op from public.usuarios where sede_id = p_sede and rol_id = (select id from public.roles where codigo = 'operador_centro') limit 1;
  insert into public.solicitudes_aprobacion (tipo, entidad, entidad_id, datos_propuestos, motivo, registrado_por, fecha_registro,
    estado, aprobado_por, fecha_decision)
  values ('merma', 'lotes', p_lote,
    jsonb_build_object('lote_id', p_lote, 'codigo', v_codigo, 'sede_id', p_sede, 'cantidad', p_cant, 'causa', p_causa, 'descripcion', p_desc),
    p_desc, v_op, p_fecha, case when p_aprobada then 'aprobada' else 'pendiente' end,
    case when p_aprobada then 'a1000000-0000-4000-8000-000000000004'::uuid end,
    case when p_aprobada then p_fecha + interval '20 hours' end)
  returning id into v_s;
  perform pg_temp.reg('solicitudes_aprobacion', v_s);
  if p_aprobada then
    insert into public.mermas (lote_id, sede_id, cantidad, causa, descripcion, solicitud_id)
    values (p_lote, p_sede, p_cant, p_causa, p_desc, v_s) returning id into v_m;
    perform pg_temp.reg('mermas', v_m);
  end if;
  -- La merma de traslado no descuenta: esos rollos ya salieron con la guía.
  if p_aprobada and p_causa <> 'traslado' then
    perform pg_temp.ex(p_sede, p_lote, -p_cant, 0, 0);
    perform pg_temp.mov('merma', p_sede, p_lote, -p_cant, 'solicitud', v_s, 'a1000000-0000-4000-8000-000000000004',
      p_fecha + interval '20 hours');
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Escenario
-- ---------------------------------------------------------------------------------------------
do $$
declare
  sr uuid := '22222222-2222-2222-2222-222222222222';  -- Centro de Acopio San Ramón
  sj uuid := '33333333-3333-3333-3333-333333333333';  -- Centro de Acopio San Julián
  rv uuid := '44444444-4444-4444-4444-444444444444';  -- Centro de Acopio San Rafael de Velasco
  op_sr uuid := 'a1000000-0000-4000-8000-000000000021';
  op_sj uuid := 'a1000000-0000-4000-8000-000000000022';
  op_rv uuid := 'a1000000-0000-4000-8000-000000000023';
  c uuid[] := '{}'; p uuid[] := '{}'; l uuid[] := '{}'; n uuid[] := array_fill(null::uuid, array[30]);
  v_id uuid; r record;
begin
  if exists (select 1 from app.registros_demo) then
    raise notice 'Demostración: ya está cargada. Para volver a cargarla, primero ejecute quitar_demo.sql.';
    return;
  end if;
  if exists (select 1 from public.clientes where nit_ci like 'DEMO-%')
     or exists (select 1 from public.lotes where codigo like 'DEMO-%') then
    raise exception 'Hay registros DEMO- sin anotar en app.registros_demo: revise antes de cargar.';
  end if;

  -- Clientes (ficticios): 10 mayoristas (por tonelada) y 10 minoristas (por rollo)
  for r in select * from (values
      ('DEMO-1020304011', 'Lechería San Juan de Warnes S.R.L.', 'mayorista', '+591 71234510', 60000),
      ('DEMO-1020304012', 'Agropecuaria El Carmen (Montero)', 'mayorista', '+591 72234511', 80000),
      ('DEMO-1020304013', 'Hacienda Los Tajibos (Cotoca)', 'mayorista', '+591 73234512', 50000),
      ('DEMO-1020304014', 'Cabaña Ganadera La Esperanza (Okinawa Uno)', 'mayorista', '+591 74234513', 70000),
      ('DEMO-1020304015', 'Tambo Las Palmas (Portachuelo)', 'mayorista', '+591 75234514', 40000),
      ('DEMO-1020304016', 'Ganadera Río Grande S.R.L. (Pailón)', 'mayorista', '+591 76234515', 90000),
      ('DEMO-1020304017', 'Asociación de Lecheros de Warnes', 'mayorista', '+591 77234516', 60000),
      ('DEMO-1020304018', 'Estancia Santa Rosa del Sara', 'mayorista', '+591 78234517', 45000),
      ('DEMO-1020304019', 'Cooperativa Agropecuaria Mineros', 'mayorista', '+591 79234518', 75000),
      ('DEMO-1020304020', 'Engorde El Torno S.R.L.', 'mayorista', '+591 70234519', 55000),
      ('DEMO-4567801', 'Granja Doña Rosa (Cotoca)', 'minorista', '+591 71456780', 8000),
      ('DEMO-4567802', 'Tambo Familiar Vaca Díez (Warnes)', 'minorista', '+591 72456781', 6000),
      ('DEMO-4567803', 'Granja San Pedro (Montero)', 'minorista', '+591 73456782', 5000),
      ('DEMO-4567804', 'Establo La Guardia', 'minorista', '+591 74456783', 6000),
      ('DEMO-4567805', 'Lechería Familiar Saavedra', 'minorista', '+591 75456784', 4000),
      ('DEMO-4567806', 'Rancho El Mojón (Portachuelo)', 'minorista', '+591 76456785', 5000),
      ('DEMO-4567807', 'Granja Los Mangales (Cotoca)', 'minorista', '+591 77456786', 3000),
      ('DEMO-4567808', 'Estancia Puerto Pailas', 'minorista', '+591 78456787', 6000),
      ('DEMO-4567809', 'Tambo Las Lomas (Buena Vista)', 'minorista', '+591 79456788', 4000),
      ('DEMO-4567810', 'Granja Mi Chaco (Yapacaní)', 'minorista', '+591 70456789', 3000)) t(nit, nombre, tipo, tel, lim) loop
    insert into public.clientes (nit_ci, razon_social, tipo, telefono, limite_credito)
    values (r.nit, r.nombre, r.tipo, r.tel, r.lim) returning id into v_id;
    perform pg_temp.reg('clientes', v_id);
    c := c || v_id;
  end loop;

  -- Proveedores (ficticios): productores de grano e insumos
  for r in select * from (values
      ('DEMO-3344556017', 'Ernesto Rivero Áñez (Cuatro Cañadas)', 'productor', '+591 71122330'),
      ('DEMO-3344556018', 'Agrícola Los Troncos S.R.L.', 'productor', '+591 72122331'),
      ('DEMO-3344556019', 'Asociación de Productores de San Julián', 'productor', '+591 73122332'),
      ('DEMO-3344556020', 'Granos del Norte S.R.L. (Montero)', 'productor', '+591 74122333'),
      ('DEMO-3344556021', 'Plásticos Agrícolas del Oriente S.R.L.', 'insumos', '+591 75122334'),
      ('DEMO-3344556022', 'Agroinsumos Warnes', 'insumos', '+591 76122335')) t(nit, nombre, tipo, tel) loop
    insert into public.proveedores (nit_ci, razon_social, tipo, telefono, estado)
    values (r.nit, r.nombre, r.tipo, r.tel, 'activo') returning id into v_id;
    perform pg_temp.reg('proveedores', v_id);
    p := p || v_id;
  end loop;

  -- Producción (siembra/compra → cosecha → pesaje → ensilado → lote)
  l := l || pg_temp.orden(sr, op_sr, 1::smallint, '2026-09-04', 72000, 15, 85, p[1]);   -- l[1]  maíz  San Ramón
  l := l || pg_temp.orden(sr, op_sr, 2::smallint, '2026-09-26', 64000, 16, 78, p[2]);   -- l[2]  sorgo San Ramón
  l := l || pg_temp.orden(sr, op_sr, 1::smallint, '2026-10-22', 70000, 14, 83, p[1]);   -- l[3]  maíz  San Ramón
  l := l || pg_temp.orden(sr, op_sr, 1::smallint, '2026-11-24', 60000, 15, 71, p[2]);   -- l[4]  maíz  San Ramón (fermentando)
  l := l || pg_temp.orden(sj, op_sj, 1::smallint, '2026-09-12', 80000, 15, 94, p[3]);   -- l[5]  maíz  San Julián
  l := l || pg_temp.orden(sj, op_sj, 3::smallint, '2026-10-08', 52000, 14, 60, p[3]);   -- l[6]  soya  San Julián
  l := l || pg_temp.orden(sj, op_sj, 2::smallint, '2026-11-05', 66000, 16, 80, p[3]);   -- l[7]  sorgo San Julián
  l := l || pg_temp.orden(sj, op_sj, 1::smallint, '2026-11-28', 58000, 15, 68, p[4]);   -- l[8]  maíz  San Julián (fermentando)
  l := l || pg_temp.orden(rv, op_rv, 1::smallint, '2026-09-18', 48000, 15, 56, p[4]);   -- l[9]  maíz  San Rafael
  l := l || pg_temp.orden(rv, op_rv, 2::smallint, '2026-10-15', 42000, 16, 50, p[4]);   -- l[10] sorgo San Rafael

  -- Compras del grano a los productores (una con saldo y otra sin pagar)
  perform pg_temp.compra(l[1], p[1], 950, '2026-09-05', 999999, 'transferencia');
  perform pg_temp.compra(l[2], p[2], 900, '2026-09-27', 999999, 'transferencia');
  perform pg_temp.compra(l[3], p[1], 950, '2026-10-23', 999999, 'qr');
  perform pg_temp.compra(l[4], p[2], 960, '2026-11-25', 30000, 'transferencia');
  perform pg_temp.compra(l[5], p[3], 950, '2026-09-13', 999999, 'transferencia');
  perform pg_temp.compra(l[6], p[3], 1650, '2026-10-09', 999999, 'transferencia');
  perform pg_temp.compra(l[7], p[3], 900, '2026-11-06', 999999, 'qr');
  perform pg_temp.compra(l[8], p[4], 960, '2026-11-29', 0, 'transferencia');
  perform pg_temp.compra(l[9], p[4], 950, '2026-09-19', 999999, 'efectivo');
  perform pg_temp.compra(l[10], p[4], 900, '2026-10-16', 999999, 'transferencia');

  -- Revisiones de fermentación de los lotes recientes
  for r in select * from (values (4, op_sr, timestamptz '2026-11-30 10:00-04', 'Film íntegro, sin olor anormal'),
                                 (8, op_sj, timestamptz '2026-12-01 09:30-04', 'Film íntegro; temperatura normal'),
                                 (7, op_sj, timestamptz '2026-11-18 11:00-04', 'Film íntegro, buena compactación')) t(i, op, f, obs) loop
    insert into public.revisiones_fermentacion (lote_id, estado_film, observacion, registrado_por, fecha_registro)
    values (l[r.i], 'integro', r.obs, r.op, r.f) returning id into v_id;
    perform pg_temp.reg('revisiones_fermentacion', v_id);
  end loop;

  -- Transferencias entre sedes
  perform pg_temp.guia(l[1], rv, 15, '2026-11-08 08:00-04', 14, '2026-11-10 16:30-04');  -- llegó con 1 rollo menos
  perform pg_temp.merma(l[1], sr, 1, 'traslado', 'Diferencia en la guía N.º 90001: enviados 15, recibidos 14 (film roto en el camino).',
    '2026-11-10 16:30-04', true);
  perform pg_temp.guia(l[2], sj, 10, '2026-11-15 07:30-04', 10, '2026-11-16 11:00-04');
  perform pg_temp.guia(l[5], sr, 20, current_date - 1 + time '08:00', null, null);      -- en tránsito

  -- Mermas: una aprobada y otra pendiente en la bandeja del gerente
  perform pg_temp.merma(l[6], sj, 2, 'film_roto', 'Film roto por granizo en la playa de acopio', '2026-11-10 09:00-04', true);
  perform pg_temp.merma(l[2], sr, 1, 'manipuleo', 'Rollo perforado por la pala cargadora', current_date - 1 + time '15:20', false);

  -- Ventas, despachos (fletes) y cobros
  n[1] := pg_temp.venta(c[1], 'tonelada', l[1], 20, 'contado', '2026-09-28 10:00-04', 'vendido');
  perform pg_temp.cobro(n[1], null, 'transferencia', '2026-09-28 15:00-04');
  perform pg_temp.despacho(n[1], op_sr, '2026-09-29 08:30-04', '2847-LTR', 'Recibe: Rubén Justiniano · chofer: Marcelo Suárez');

  n[2] := pg_temp.venta(c[11], 'rollo', l[1], 12, 'contado', '2026-10-02 11:00-04', 'vendido');
  perform pg_temp.cobro(n[2], null, 'efectivo', '2026-10-02 11:30-04');
  perform pg_temp.despacho(n[2], op_sr, '2026-10-03 09:00-04', '3192-KHP', 'Recibe: Rosa Céspedes · chofer: Jorge Añez');

  n[3] := pg_temp.venta(c[2], 'tonelada', l[5], 25, 'credito', '2026-10-06 09:30-04', 'vendido');
  perform pg_temp.despacho(n[3], op_sj, '2026-10-07 07:45-04', '4410-GDN', 'Recibe: Ing. Carlos Méndez · chofer: Wilson Peña');
  perform pg_temp.cobro(n[3], 6000, 'transferencia', '2026-10-20 10:00-04');            -- saldo atrasado

  n[4] := pg_temp.venta(c[12], 'rollo', l[5], 8, 'contado', '2026-10-09 10:00-04', 'vendido');
  perform pg_temp.cobro(n[4], null, 'qr', '2026-10-09 10:20-04');
  perform pg_temp.despacho(n[4], op_sj, '2026-10-10 08:00-04', '1975-BXS', 'Recibe: Mario Vaca Díez · chofer: Mario Vaca Díez');

  n[5] := pg_temp.venta(c[3], 'tonelada', l[2], 18, 'credito', '2026-10-20 10:30-04', 'vendido');
  perform pg_temp.despacho(n[5], op_sr, '2026-10-21 08:00-04', '3368-PRT', 'Recibe: Luis Fernando Roca · chofer: Hugo Paz');
  perform pg_temp.cobro(n[5], null, 'transferencia', '2026-11-10 09:00-04');

  n[6] := pg_temp.venta(c[4], 'tonelada', l[9], 22, 'contado', '2026-10-16 09:00-04', 'vendido');
  perform pg_temp.cobro(n[6], null, 'transferencia', '2026-10-16 16:00-04');
  perform pg_temp.despacho(n[6], op_rv, '2026-10-17 07:30-04', '2504-MZC', 'Recibe: Kenji Higa · chofer: Ramiro Chávez');

  n[7] := pg_temp.venta(c[13], 'rollo', l[9], 10, 'credito', '2026-10-21 11:00-04', 'vendido');
  perform pg_temp.despacho(n[7], op_rv, '2026-10-22 08:30-04', '2504-MZC', 'Recibe: Pedro Arteaga · chofer: Ramiro Chávez');
  -- sin cobro: crédito vencido

  n[8] := pg_temp.venta(c[5], 'tonelada', l[6], 15, 'contado', '2026-10-29 10:00-04', 'vendido');
  perform pg_temp.cobro(n[8], null, 'qr', '2026-10-29 12:00-04');
  perform pg_temp.despacho(n[8], op_sj, '2026-10-30 08:00-04', '4410-GDN', 'Recibe: Gabriel Saucedo · chofer: Wilson Peña');

  n[9] := pg_temp.venta(c[14], 'rollo', l[2], 6, 'contado', '2026-11-03 09:00-04', 'vendido');
  perform pg_temp.cobro(n[9], null, 'efectivo', '2026-11-03 09:15-04');
  perform pg_temp.despacho(n[9], op_sr, '2026-11-03 14:00-04', '3192-KHP', 'Recibe: Ana Lucía Salvatierra · chofer: Jorge Añez');

  n[10] := pg_temp.venta(c[6], 'tonelada', l[10], 20, 'credito', '2026-11-06 10:00-04', 'vendido');
  perform pg_temp.despacho(n[10], op_rv, '2026-11-07 07:00-04', '2504-MZC', 'Recibe: Óscar Montaño · chofer: Ramiro Chávez');
  perform pg_temp.cobro(n[10], 4000, 'transferencia', '2026-11-25 10:00-04');

  n[11] := pg_temp.venta(c[15], 'rollo', l[10], 9, 'contado', '2026-11-08 11:00-04', 'vendido');
  perform pg_temp.cobro(n[11], null, 'efectivo', '2026-11-08 11:20-04');
  perform pg_temp.despacho(n[11], op_rv, '2026-11-09 08:00-04', '2504-MZC', 'Recibe: Julia Saavedra · chofer: Ramiro Chávez');

  n[12] := pg_temp.venta(c[7], 'tonelada', l[3], 20, 'contado', '2026-11-12 09:30-04', 'vendido');
  perform pg_temp.cobro(n[12], null, 'transferencia', '2026-11-12 15:00-04');
  perform pg_temp.despacho(n[12], op_sr, '2026-11-13 07:30-04', '2847-LTR', 'Recibe: Edwin Rojas · chofer: Marcelo Suárez');

  perform pg_temp.venta(c[16], 'rollo', l[6], 5, 'contado', '2026-11-14 10:00-04', 'cancelado');   -- anulado por el cliente

  n[14] := pg_temp.venta(c[8], 'tonelada', l[5], 15, 'credito', '2026-11-18 10:00-04', 'vendido');
  perform pg_temp.despacho(n[14], op_sj, '2026-11-19 08:00-04', '4410-GDN', 'Recibe: Mirtha Gutiérrez · chofer: Wilson Peña');
  perform pg_temp.cobro(n[14], null, 'transferencia', '2026-11-28 10:00-04');

  n[15] := pg_temp.venta(c[17], 'rollo', l[3], 10, 'credito', '2026-11-20 11:00-04', 'vendido');
  perform pg_temp.despacho(n[15], op_sr, '2026-11-21 08:30-04', '3192-KHP', 'Recibe: Teresa Ribera · chofer: Jorge Añez');

  n[16] := pg_temp.venta(c[9], 'tonelada', l[7], 18, 'contado', '2026-11-27 09:00-04', 'vendido');
  perform pg_temp.cobro(n[16], null, 'transferencia', '2026-11-27 14:00-04');
  perform pg_temp.despacho(n[16], op_sj, '2026-11-28 07:30-04', '4410-GDN', 'Recibe: Ing. Daniel Hurtado · chofer: Wilson Peña');

  n[17] := pg_temp.venta(c[18], 'rollo', l[9], 8, 'contado', '2026-11-25 10:00-04', 'vendido');
  perform pg_temp.cobro(n[17], null, 'qr', '2026-11-25 10:10-04');
  perform pg_temp.despacho(n[17], op_rv, '2026-11-26 08:00-04', '2504-MZC', 'Recibe: Fernando Aguilera · chofer: Ramiro Chávez');

  n[18] := pg_temp.venta(c[10], 'tonelada', l[7], 12, 'credito', '2026-11-28 10:00-04', 'vendido');   -- por entregar
  n[19] := pg_temp.venta(c[19], 'rollo', l[3], 15, 'contado', '2026-11-29 09:00-04', 'vendido');      -- cobrado, por entregar
  perform pg_temp.cobro(n[19], null, 'qr', '2026-11-29 09:20-04');

  n[24] := pg_temp.venta(c[4], 'tonelada', l[1], 15, 'contado', '2026-11-15 09:00-04', 'vendido');
  perform pg_temp.cobro(n[24], null, 'transferencia', '2026-11-15 12:00-04');
  perform pg_temp.despacho(n[24], op_sr, '2026-11-16 07:30-04', '2847-LTR', 'Recibe: Kenji Higa · chofer: Marcelo Suárez');

  perform pg_temp.venta(c[1], 'tonelada', l[3], 10, 'credito', current_date - 1 + time '10:00', 'pedido');     -- pedido pendiente
  perform pg_temp.venta(c[12], 'rollo', l[10], 4, 'contado', current_date + time '08:30', 'pedido');           -- pedido de hoy
  perform pg_temp.venta(c[20], 'rollo', l[6], 6, 'contado', current_date + time '09:00', 'cotizacion');        -- cotización
  perform pg_temp.venta(c[2], 'tonelada', l[2], 10, 'contado', '2026-11-30 10:00-04', 'cancelado');            -- anulado

  -- Lotes agotados (si alguno quedó en cero)
  update public.lotes lo set estado = 'agotado'
   where lo.id = any(l) and not exists (select 1 from public.existencias e where e.lote_id = lo.id
                                          and (e.disponible + e.reservado + e.en_transito) > 0);

  raise notice 'Demostración cargada: % registros anotados.', (select count(*) from app.registros_demo);
end $$;

commit;
