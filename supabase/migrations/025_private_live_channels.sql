-- Avisos en vivo solo para el equipo (plan 2027, B.7).
-- Ejecutar en Supabase SQL Editor después de 024 y antes de publicar la
-- versión de la app que usa canales privados: sin esto, esa versión no
-- recibe avisos en vivo (sigue sincronizando cada minuto).
--
-- · Canal de un proyecto (iris-proj-<id>): su dueño y las personas invitadas.
-- · Canal del espacio propio (iris-ws-<id>): solo su dueño.
-- · Hace falta acceso a IRIS en activo.
-- · A quien se le quita el acceso, la nube deja de darle paso cuando caduca
--   su sesión (una hora como mucho). La app sale antes por su cuenta.
--
-- Cuando todos los equipos estén al día, en Realtime › Settings se apaga
-- «Allow public access»: ya nadie podrá abrir canales sin permiso.
--
-- No toca datos y se puede ejecutar más de una vez.

CREATE OR REPLACE FUNCTION public.iris_can_use_channel(p_topic text)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  parts text[] := regexp_match(p_topic,
    '^iris-(ws|proj)-([0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})$');
  target uuid;
BEGIN
  IF parts IS NULL OR auth.uid() IS NULL OR NOT public.app_access_active() THEN
    RETURN false;
  END IF;
  target := parts[2]::uuid;
  IF parts[1] = 'ws' THEN
    RETURN EXISTS (SELECT 1 FROM workspaces
                   WHERE id = target AND owner_id = auth.uid());
  END IF;
  RETURN target IN (SELECT public.owned_workspace_project_ids())
      OR EXISTS (SELECT 1 FROM project_members
                 WHERE project_id = target AND user_id = auth.uid());
END;
$$;

REVOKE ALL ON FUNCTION public.iris_can_use_channel(text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_can_use_channel(text) TO authenticated;

-- La tabla ya viene con las reglas por fila activadas (no se puede ni hace
-- falta activarlas aquí). Leer es escuchar; insertar es enviar.
DROP POLICY IF EXISTS iris_live_receive ON realtime.messages;
CREATE POLICY iris_live_receive ON realtime.messages
  FOR SELECT TO authenticated
  USING (realtime.messages.extension IN ('broadcast', 'presence')
         AND (SELECT public.iris_can_use_channel((SELECT realtime.topic()))));

DROP POLICY IF EXISTS iris_live_send ON realtime.messages;
CREATE POLICY iris_live_send ON realtime.messages
  FOR INSERT TO authenticated
  WITH CHECK (realtime.messages.extension IN ('broadcast', 'presence')
              AND (SELECT public.iris_can_use_channel((SELECT realtime.topic()))));

-- ─── Comprobar ─────────────────────────────────────────────────────────────
-- Debe devolver 2 en reglas y true en cerrada. En otras_reglas, 0: si sale
-- más, hay reglas anteriores que podrían dejar pasar a otras personas.
SELECT
  (SELECT count(*) FROM pg_policies
   WHERE schemaname = 'realtime' AND tablename = 'messages'
     AND policyname IN ('iris_live_receive', 'iris_live_send')) AS reglas,
  (SELECT relrowsecurity FROM pg_class
   WHERE oid = 'realtime.messages'::regclass) AS cerrada,
  (SELECT count(*) FROM pg_policies
   WHERE schemaname = 'realtime' AND tablename = 'messages'
     AND policyname NOT IN ('iris_live_receive', 'iris_live_send'))
    AS otras_reglas;
