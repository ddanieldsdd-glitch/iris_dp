-- Interruptor de acceso por persona (plan 2027, B.1 y B.2).
-- Ejecutar en Supabase SQL Editor después de 025.
--
-- · Tres estados: abierto, solo consulta y cerrado, con mensaje y, si se
--   quiere, la hora a la que se abre solo.
-- · Solo consulta: ve los proyectos a los que le han invitado, pero no los
--   cambia ni marca material. En los suyos no cambia nada.
-- · Cerrado con hora: al llegar, la nube vuelve a dejar pasar sin que nadie
--   tenga que hacer nada.
-- · Lo que alguien marcó y aún no había subido no se pierde por un cierre:
--   la nube contesta «en pausa» y su aparato lo guarda para después.
-- · Sin conexión, best boy y eléctricos tienen 24 horas (los demás, 7 días).
-- · Se guarda con qué versión entra cada uno y cuándo fue la última vez.
--
-- No borra datos y se puede ejecutar más de una vez. Las apps sin actualizar
-- siguen funcionando: «cerrado» lo entienden, y en «solo consulta» la nube
-- rechaza sus cambios.

ALTER TABLE public.app_access
  ADD COLUMN IF NOT EXISTS view_only BOOLEAN NOT NULL DEFAULT false;
-- Cuándo se levanta el cierre o la consulta. Nulo: cuando se abra a mano.
ALTER TABLE public.app_access
  ADD COLUMN IF NOT EXISTS reopen_at TIMESTAMPTZ;
ALTER TABLE public.app_access
  ADD COLUMN IF NOT EXISTS last_seen_at TIMESTAMPTZ;
ALTER TABLE public.app_access
  ADD COLUMN IF NOT EXISTS app_version TEXT;
ALTER TABLE public.app_access
  ADD COLUMN IF NOT EXISTS app_platform TEXT;

-- ─── Cómo está ahora una cuenta ────────────────────────────────────────────

-- El estado contando la hora de reapertura.
CREATE OR REPLACE FUNCTION public.iris_status_now(st text, reopen timestamptz)
RETURNS text
LANGUAGE sql STABLE SET search_path = public
AS $$
  SELECT CASE WHEN st = 'suspended' AND reopen <= now() THEN 'active' ELSE st END;
$$;

CREATE OR REPLACE FUNCTION public.app_access_active()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.app_access a
    WHERE a.user_id = auth.uid()
      AND public.iris_status_now(a.status, a.reopen_at) = 'active'
      AND (a.role = 'admin' OR a.plan_expires_at IS NULL
           OR a.plan_expires_at > now())
      AND (a.role = 'admin'
           OR NOT COALESCE((SELECT maintenance FROM public.app_state WHERE id = 1), false))
  );
$$;

-- Esta cuenta está ahora en solo consulta.
CREATE OR REPLACE FUNCTION public.app_access_view_only()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.app_access a
    WHERE a.user_id = auth.uid() AND a.role <> 'admin' AND a.view_only
      AND (a.reopen_at IS NULL OR a.reopen_at > now())
  );
$$;

REVOKE ALL ON FUNCTION public.app_access_view_only() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.app_access_view_only() TO authenticated;

-- Proyectos de otros que esta cuenta puede cambiar: en solo consulta, ninguno.
CREATE OR REPLACE FUNCTION public.editable_project_ids()
RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT project_id FROM project_members
  WHERE user_id = auth.uid() AND can_edit = true
    AND NOT public.app_access_view_only();
$$;

GRANT EXECUTE ON FUNCTION public.editable_project_ids() TO authenticated;

-- Quién marca material (024). Si marca de costumbre pero ahora está en pausa,
-- lo dice con otro error: así su aparato guarda lo pendiente en vez de
-- darlo por perdido.
CREATE OR REPLACE FUNCTION public.iris_can_mark_material(p uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  mine boolean := p IN (SELECT public.owned_workspace_project_ids());
BEGIN
  IF NOT mine AND NOT EXISTS (
    SELECT 1 FROM project_members m
    WHERE m.project_id = p AND m.user_id = auth.uid()
      AND m.role IN ('gaffer', 'best_boy', 'electrician')) THEN
    RETURN false;
  END IF;
  IF NOT public.app_access_active()
     OR (NOT mine AND public.app_access_view_only()) THEN
    RAISE EXCEPTION 'IRIS_ACCESS_PAUSED';
  END IF;
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.iris_can_mark_material(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_can_mark_material(uuid) TO authenticated;

-- ─── Lo que pregunta la app ────────────────────────────────────────────────

-- Lo mismo que en 020, más la consulta, la hora de vuelta y las horas que
-- vale la última comprobación sin conexión.
CREATE OR REPLACE FUNCTION public.iris_access_check()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  a app_access%ROWTYPE;
  s app_state%ROWTYPE;
  ws uuid;
  used bigint;
  st text;
  viewing boolean := public.app_access_view_only();
  hours int := 168;
BEGIN
  SELECT * INTO a FROM app_access WHERE user_id = auth.uid();
  SELECT * INTO s FROM app_state WHERE id = 1;
  IF a.storage_limit_bytes IS NOT NULL THEN
    SELECT w.id INTO ws FROM workspaces w
    WHERE w.owner_id = auth.uid() ORDER BY w.created_at LIMIT 1;
    IF ws IS NOT NULL THEN
      SELECT u.content_bytes + u.history_bytes + u.media_bytes INTO used
      FROM public.workspace_usage_bytes(ws) u;
    END IF;
  END IF;
  st := public.iris_status_now(COALESCE(a.status, 'pending'), a.reopen_at);
  IF st = 'active' AND a.role <> 'admin' AND a.plan_expires_at IS NOT NULL
     AND a.plan_expires_at <= now() THEN
    st := 'expired';
  END IF;
  -- Solo quien usa IRIS únicamente como best boy o eléctrico: a quien tiene
  -- proyectos propios u otro puesto no se le recorta.
  IF a.role IS DISTINCT FROM 'admin'
     AND EXISTS (SELECT 1 FROM project_members m WHERE m.user_id = auth.uid())
     AND NOT EXISTS (
       SELECT 1 FROM project_members m WHERE m.user_id = auth.uid()
         AND m.role NOT IN ('best_boy', 'electrician'))
     AND NOT EXISTS (
       SELECT 1 FROM cloud_projects p JOIN workspaces w ON w.id = p.workspace_id
       WHERE w.owner_id = auth.uid()) THEN
    hours := 24;
  END IF;
  RETURN jsonb_build_object(
    'status', st,
    'role', COALESCE(a.role, 'guest'),
    -- Un mensaje de un cierre que ya se levantó no se enseña.
    'message', CASE WHEN a.reopen_at <= now() THEN NULL ELSE a.message END,
    'view_only', viewing,
    'reopen_at', CASE WHEN st = 'suspended' OR viewing THEN a.reopen_at END,
    'offline_hours', hours,
    'plan', COALESCE(a.plan, 'tester'),
    'plan_expires_at', a.plan_expires_at,
    'storage_limit_bytes', a.storage_limit_bytes,
    'used_bytes', used,
    'maintenance', COALESCE(s.maintenance, false),
    'maintenance_message', s.message,
    'min_build', COALESCE(s.min_build, 0),
    'server_time', now()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.iris_access_check() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_access_check() TO authenticated;

-- Con qué versión entra y cuándo. Como mucho una escritura cada 5 minutos.
CREATE OR REPLACE FUNCTION public.iris_app_seen(p_version text, p_platform text)
RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = public
AS $$
  UPDATE app_access SET
    last_seen_at = now(),
    app_version = left(p_version, 40),
    app_platform = left(p_platform, 20)
  WHERE user_id = auth.uid()
    AND (last_seen_at IS NULL OR last_seen_at < now() - interval '5 minutes'
         OR app_version IS DISTINCT FROM left(p_version, 40)
         OR app_platform IS DISTINCT FROM left(p_platform, 20));
$$;

REVOKE ALL ON FUNCTION public.iris_app_seen(text, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_app_seen(text, text) TO authenticated;

-- ─── El interruptor del administrador ──────────────────────────────────────

CREATE OR REPLACE FUNCTION public.iris_admin_set_gate(
  p_user uuid,
  p_mode text,
  p_message text DEFAULT NULL,
  p_reopen_at timestamptz DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Solo el administrador';
  END IF;
  IF p_mode IS NULL OR p_mode NOT IN ('open', 'view', 'closed') THEN
    RAISE EXCEPTION 'IRIS_ACCESS_MODE';
  END IF;
  IF p_mode <> 'open' AND p_reopen_at <= now() THEN
    RAISE EXCEPTION 'IRIS_ACCESS_PAST';
  END IF;
  IF EXISTS (SELECT 1 FROM app_access WHERE user_id = p_user AND role = 'admin') THEN
    RAISE EXCEPTION 'Al administrador no se le cierra el acceso';
  END IF;
  UPDATE app_access SET
    status = CASE p_mode WHEN 'closed' THEN 'suspended' ELSE 'active' END,
    view_only = p_mode = 'view',
    message = CASE p_mode WHEN 'open' THEN NULL
              ELSE left(NULLIF(trim(p_message), ''), 500) END,
    reopen_at = CASE p_mode WHEN 'open' THEN NULL ELSE p_reopen_at END
  WHERE user_id = p_user;
  IF NOT FOUND THEN RAISE EXCEPTION 'Cuenta no encontrada'; END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.iris_admin_set_gate(uuid, text, text, timestamptz) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_admin_set_gate(uuid, text, text, timestamptz) TO authenticated;

-- La de siempre (016), para las apps sin actualizar: cambiar el estado quita
-- también la hora de vuelta y la consulta.
CREATE OR REPLACE FUNCTION public.iris_admin_set_access(
  p_user uuid,
  p_status text DEFAULT NULL,
  p_message text DEFAULT NULL,
  p_limit bigint DEFAULT NULL,
  p_clear_limit boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Solo el administrador';
  END IF;
  IF p_user = auth.uid() AND p_status IS NOT NULL AND p_status <> 'active' THEN
    RAISE EXCEPTION 'El administrador no puede cerrarse el acceso a sí mismo';
  END IF;
  UPDATE app_access SET
    status = COALESCE(p_status, status),
    view_only = CASE WHEN p_status IS NULL THEN view_only ELSE false END,
    reopen_at = CASE WHEN p_status IS NULL THEN reopen_at ELSE NULL END,
    message = CASE WHEN p_message IS NULL THEN message
                   ELSE NULLIF(trim(p_message), '') END,
    storage_limit_bytes = CASE WHEN p_clear_limit THEN NULL
                               ELSE COALESCE(p_limit, storage_limit_bytes) END
  WHERE user_id = p_user;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cuenta no encontrada';
  END IF;
END;
$$;

-- Con más datos por cuenta: hay que quitarla antes de volver a crearla.
DROP FUNCTION IF EXISTS public.iris_admin_accounts();
CREATE FUNCTION public.iris_admin_accounts()
RETURNS TABLE (
  user_id uuid,
  email text,
  display_name text,
  role text,
  status text,
  message text,
  storage_limit_bytes bigint,
  created_at timestamptz,
  last_sign_in_at timestamptz,
  workspace_id uuid,
  project_count bigint,
  content_bytes bigint,
  history_bytes bigint,
  media_bytes bigint,
  view_only boolean,
  reopen_at timestamptz,
  last_seen_at timestamptz,
  app_version text,
  app_platform text,
  project_roles text[]
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Solo el administrador';
  END IF;
  RETURN QUERY
  SELECT
    u.id, u.email::text, p.display_name, a.role,
    public.iris_status_now(a.status, a.reopen_at),
    CASE WHEN a.reopen_at <= now() THEN NULL ELSE a.message END,
    a.storage_limit_bytes, u.created_at, u.last_sign_in_at,
    w.id,
    (SELECT count(*) FROM cloud_projects cp WHERE cp.workspace_id = w.id),
    COALESCE(us.content_bytes, 0), COALESCE(us.history_bytes, 0),
    COALESCE(us.media_bytes, 0),
    a.view_only AND (a.reopen_at IS NULL OR a.reopen_at > now()),
    CASE WHEN a.reopen_at > now() THEN a.reopen_at END,
    a.last_seen_at, a.app_version, a.app_platform,
    ARRAY(SELECT DISTINCT m.role::text FROM project_members m
          WHERE m.user_id = u.id ORDER BY 1)
  FROM auth.users u
  JOIN app_access a ON a.user_id = u.id
  LEFT JOIN profiles p ON p.id = u.id
  LEFT JOIN LATERAL (
    SELECT ws.id FROM workspaces ws WHERE ws.owner_id = u.id
    ORDER BY ws.created_at LIMIT 1
  ) w ON true
  LEFT JOIN LATERAL public.workspace_usage_bytes(w.id) us ON w.id IS NOT NULL
  ORDER BY (a.role = 'admin') DESC, u.created_at;
END;
$$;

REVOKE ALL ON FUNCTION public.iris_admin_accounts() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_admin_accounts() TO authenticated;

-- Que la API vea ya las columnas y funciones nuevas.
NOTIFY pgrst, 'reload schema';

-- ─── Comprobar ─────────────────────────────────────────────────────────────
-- Debe devolver 5 en columnas y 4 en funciones.
SELECT
  (SELECT count(*) FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'app_access'
     AND column_name IN ('view_only', 'reopen_at', 'last_seen_at',
                         'app_version', 'app_platform')) AS columnas,
  (SELECT count(*) FROM pg_proc WHERE proname IN (
     'app_access_view_only', 'iris_app_seen', 'iris_admin_set_gate',
     'iris_admin_accounts')) AS funciones;
