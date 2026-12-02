-- Marca de los datos de demostración.
-- Cada registro que carga supabase/demo/cargar_demo.sql queda anotado aquí (tabla + id).
-- supabase/demo/quitar_demo.sql borra solo lo anotado: los datos reales no se tocan.
create table if not exists app.registros_demo (
  tabla text not null,
  id uuid not null,
  creado timestamptz not null default now(),
  primary key (tabla, id)
);

comment on table app.registros_demo is
  'Registros de demostración (defensa de la tesis). Se quitan con supabase/demo/quitar_demo.sql.';

revoke all on app.registros_demo from public, anon, authenticated;
