-- =============================================================================
-- Migración: Revocación inmediata y automática de sesiones (RF-01, RF-04)
-- Garantiza que cualquier sesión cerrada o cuenta suspendida pierda acceso
-- de forma inmediata en la base de datos y transmita cambios por Realtime.
-- =============================================================================

-- 1. Publicar cambios de la tabla usuarios en Supabase Realtime para expulsión reactiva
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'usuarios'
  ) then
    alter publication supabase_realtime add table public.usuarios;
  end if;
end $$;

-- 2. mi_perfil() debe devolver NULL si la sesión no está vigente o el usuario fue suspendido
create or replace function public.mi_perfil() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case
    when app.rol() is not null then app.perfil((select auth.uid()))
    else null
  end
$$;
revoke all on function public.mi_perfil() from public, anon;
grant execute on function public.mi_perfil() to authenticated;

-- 3. sesion_vigente() valida token y estado de sesión/rol en auth.sessions
create or replace function public.sesion_vigente() returns boolean
language sql stable security definer set search_path = '' as $$
  select (select auth.uid()) is not null and app.rol() is not null
$$;
revoke all on function public.sesion_vigente() from public, anon;
grant execute on function public.sesion_vigente() to authenticated;

-- 4. cerrar_sesion: elimina la sesión en auth.sessions y genera bitácora
create or replace function public.cerrar_sesion(p_sesion uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_usuario uuid;
begin
  if not app.es('admin_sistema', 'gerente_general') then
    return app.denegar('sesiones', 'Solo el administrador cierra sesiones.');
  end if;
  select user_id into v_usuario from auth.sessions where id = p_sesion;
  if v_usuario is null or app.oculto(v_usuario) then
    raise exception 'La sesión no existe o ya fue cerrada.';
  end if;
  if p_sesion::text = coalesce((select auth.jwt()) ->> 'session_id', '') then
    raise exception 'No puede cerrar su propia sesión desde aquí; use «Salir».';
  end if;
  delete from auth.sessions where id = p_sesion;
  perform app.evento('cierre_sesiones', 'sesiones', v_usuario, jsonb_build_object('sesiones', 1, 'sesion', p_sesion));
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.cerrar_sesion(uuid) from public, anon;
grant execute on function public.cerrar_sesion(uuid) to authenticated;
