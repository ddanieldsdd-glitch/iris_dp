-- Marcar material y avisar de problemas (plan 2027, B.5).
-- Ejecutar en Supabase SQL Editor después de 023.
--
-- · Por jornada y por unidades: cuántas están cargadas, montadas, probadas y
--   recogidas; y los problemas, con nota y foto.
-- · Va aparte del proyecto: el best boy y los eléctricos marcan aunque solo
--   puedan ver el proyecto. También marcan el dueño y el gaffer.
-- · Lo ve todo el equipo. Se escribe solo con iris_material_push(), siempre
--   a nombre de quien llama; sin acceso a IRIS o fuera del equipo, no.
-- · Si dos marcan lo mismo, vale lo último.
--
-- No toca lo que ya hay y se puede ejecutar más de una vez.

CREATE TABLE IF NOT EXISTS public.material_marks (
  project_id UUID NOT NULL REFERENCES public.cloud_projects(id) ON DELETE CASCADE,
  -- uid de la jornada; vacío si el proyecto aún no tiene jornadas.
  day_uid TEXT NOT NULL CHECK (char_length(day_uid) <= 80),
  item_key TEXT NOT NULL CHECK (char_length(item_key) BETWEEN 1 AND 200),
  step TEXT NOT NULL CHECK (step IN ('loaded', 'rigged', 'tested', 'returned')),
  count INT NOT NULL CHECK (count BETWEEN 0 AND 9999),
  item_name TEXT NOT NULL CHECK (char_length(item_name) <= 200),
  marked_at TIMESTAMPTZ NOT NULL,
  user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  PRIMARY KEY (project_id, day_uid, item_key, step)
);

CREATE TABLE IF NOT EXISTS public.material_issues (
  id UUID PRIMARY KEY,
  project_id UUID NOT NULL REFERENCES public.cloud_projects(id) ON DELETE CASCADE,
  day_uid TEXT NOT NULL CHECK (char_length(day_uid) <= 80),
  item_key TEXT NOT NULL CHECK (char_length(item_key) BETWEEN 1 AND 200),
  item_name TEXT NOT NULL CHECK (char_length(item_name) <= 200),
  note TEXT NOT NULL CHECK (char_length(note) <= 1000),
  photo_url TEXT CHECK (
    char_length(photo_url) <= 500
    AND photo_url LIKE 'https://res.cloudinary.com/%'),
  created_at TIMESTAMPTZ NOT NULL,
  created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  resolved_at TIMESTAMPTZ,
  resolved_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  changed_at TIMESTAMPTZ NOT NULL
);

CREATE INDEX IF NOT EXISTS material_issues_project_idx
  ON public.material_issues (project_id, created_at DESC);

-- Sin políticas: nadie lee ni escribe las tablas directamente, solo por las
-- funciones de abajo.
ALTER TABLE public.material_marks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.material_issues ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.material_marks, public.material_issues
  FROM public, anon, authenticated;

-- Quién marca: el dueño, el gaffer, el best boy y los eléctricos.
CREATE OR REPLACE FUNCTION public.iris_can_mark_material(p uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT public.app_access_active() AND (
    p IN (SELECT public.owned_workspace_project_ids())
    OR EXISTS (
      SELECT 1 FROM project_members m
      WHERE m.project_id = p AND m.user_id = auth.uid()
        AND m.role IN ('gaffer', 'best_boy', 'electrician')));
$$;

REVOKE ALL ON FUNCTION public.iris_can_mark_material(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_can_mark_material(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.iris_material_push(
  p_project uuid,
  p_marks jsonb DEFAULT '[]',
  p_issues jsonb DEFAULT '[]'
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  me uuid := auth.uid();
BEGIN
  IF me IS NULL OR NOT public.iris_can_mark_material(p_project) THEN
    RAISE EXCEPTION 'IRIS_MATERIAL_FORBIDDEN';
  END IF;
  IF jsonb_array_length(p_marks) > 500 OR jsonb_array_length(p_issues) > 100 THEN
    RAISE EXCEPTION 'IRIS_MATERIAL_TOO_MANY';
  END IF;

  -- Un reloj adelantado no deja una marca «del futuro» que nadie pueda
  -- cambiar: la hora es, como mucho, la de la nube.
  INSERT INTO material_marks AS t
    (project_id, day_uid, item_key, step, count, item_name, marked_at, user_id)
  SELECT DISTINCT ON (x.day_uid, x.item_key, x.step)
         p_project, x.day_uid, x.item_key, x.step, x.count, x.item_name,
         LEAST(x.marked_at, now()), me
  FROM jsonb_to_recordset(p_marks) AS x(
    day_uid text, item_key text, step text, count int, item_name text,
    marked_at timestamptz)
  ORDER BY x.day_uid, x.item_key, x.step, x.marked_at DESC
  ON CONFLICT (project_id, day_uid, item_key, step) DO UPDATE
    SET count = EXCLUDED.count, item_name = EXCLUDED.item_name,
        marked_at = EXCLUDED.marked_at, user_id = EXCLUDED.user_id
    WHERE EXCLUDED.marked_at >= t.marked_at;

  -- La nota y la foto solo las cambia quien avisó; resolverlo, cualquiera
  -- que pueda marcar.
  INSERT INTO material_issues AS t
    (id, project_id, day_uid, item_key, item_name, note, photo_url,
     created_at, created_by, resolved_at, resolved_by, changed_at)
  SELECT DISTINCT ON (x.id)
         x.id, p_project, x.day_uid, x.item_key, x.item_name, x.note,
         x.photo_url, LEAST(x.created_at, now()), me,
         -- LEAST se salta los nulos: sin esto, saldría ya resuelto.
         CASE WHEN x.resolved_at IS NULL THEN NULL
              ELSE LEAST(x.resolved_at, now()) END,
         CASE WHEN x.resolved_at IS NULL THEN NULL ELSE me END,
         LEAST(x.changed_at, now())
  FROM jsonb_to_recordset(p_issues) AS x(
    id uuid, day_uid text, item_key text, item_name text, note text,
    photo_url text, created_at timestamptz, resolved_at timestamptz,
    changed_at timestamptz)
  ORDER BY x.id, x.changed_at DESC
  ON CONFLICT (id) DO UPDATE
    SET note = CASE WHEN t.created_by = me THEN EXCLUDED.note ELSE t.note END,
        photo_url = CASE WHEN t.created_by = me
          THEN COALESCE(EXCLUDED.photo_url, t.photo_url) ELSE t.photo_url END,
        resolved_by = CASE
          WHEN EXCLUDED.resolved_at IS NULL THEN NULL
          WHEN t.resolved_at IS NOT NULL THEN t.resolved_by
          ELSE me END,
        resolved_at = CASE
          WHEN EXCLUDED.resolved_at IS NULL THEN NULL
          ELSE COALESCE(t.resolved_at, EXCLUDED.resolved_at) END,
        changed_at = EXCLUDED.changed_at
    WHERE t.project_id = p_project AND EXCLUDED.changed_at >= t.changed_at;
END;
$$;

REVOKE ALL ON FUNCTION public.iris_material_push(uuid, jsonb, jsonb) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_material_push(uuid, jsonb, jsonb) TO authenticated;

-- Todo lo marcado de un proyecto, con el nombre de quien lo hizo.
CREATE OR REPLACE FUNCTION public.iris_material_pull(p_project uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT public.app_access_active()
     OR NOT public.iris_can_see_project(p_project) THEN
    RAISE EXCEPTION 'IRIS_MATERIAL_FORBIDDEN';
  END IF;
  RETURN jsonb_build_object(
    'marks', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'day_uid', k.day_uid, 'item_key', k.item_key, 'step', k.step,
        'count', k.count, 'item_name', k.item_name, 'marked_at', k.marked_at,
        'name', p.display_name, 'mine', k.user_id = auth.uid()))
      FROM material_marks k LEFT JOIN profiles p ON p.id = k.user_id
      WHERE k.project_id = p_project), '[]'::jsonb),
    'issues', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', i.id, 'day_uid', i.day_uid, 'item_key', i.item_key,
        'item_name', i.item_name, 'note', i.note, 'photo_url', i.photo_url,
        'created_at', i.created_at, 'changed_at', i.changed_at,
        'resolved_at', i.resolved_at,
        'name', p.display_name, 'mine', i.created_by = auth.uid(),
        'resolved_name', r.display_name))
      FROM material_issues i
      LEFT JOIN profiles p ON p.id = i.created_by
      LEFT JOIN profiles r ON r.id = i.resolved_by
      WHERE i.project_id = p_project), '[]'::jsonb));
END;
$$;

REVOKE ALL ON FUNCTION public.iris_material_pull(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_material_pull(uuid) TO authenticated;

-- Que la API vea ya las funciones nuevas.
NOTIFY pgrst, 'reload schema';

-- ─── Comprobar ─────────────────────────────────────────────────────────────
-- Debe devolver 2 en tablas y 3 en funciones.
SELECT
  (SELECT count(*) FROM information_schema.tables
   WHERE table_schema = 'public'
     AND table_name IN ('material_marks', 'material_issues')) AS tablas,
  (SELECT count(*) FROM pg_proc WHERE proname IN (
     'iris_can_mark_material', 'iris_material_push', 'iris_material_pull'))
    AS funciones;
