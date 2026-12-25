-- Permiso por persona dentro de un proyecto (plan 2027, I.4a).
-- Ejecutar en Supabase SQL Editor después de 022.
--
-- · Cada puesto sigue teniendo su permiso habitual (022). Ahora el dueño
--   puede cambiárselo a una persona: access = 'edit' (puede editar) o
--   'view' (solo ve). Vacío: lo habitual de su puesto.
-- · Se elige también al invitar, y vale al entrar.
-- · Cambiar a alguien de puesto vuelve a lo habitual del puesto nuevo.
-- · Si se cambia el puesto de alguien invitado por correo que aún no ha
--   entrado, entra con el puesto nuevo (antes entraba con el primero).
-- · Se guarda cuándo se conectó cada uno por última vez.
--
-- No borra datos y se puede ejecutar más de una vez.

ALTER TABLE public.project_members
  ADD COLUMN IF NOT EXISTS access TEXT CHECK (access IN ('edit', 'view'));
ALTER TABLE public.project_members
  ADD COLUMN IF NOT EXISTS last_seen_at TIMESTAMPTZ;
ALTER TABLE public.project_invitations
  ADD COLUMN IF NOT EXISTS access TEXT CHECK (access IN ('edit', 'view'));
ALTER TABLE public.app_invites
  ADD COLUMN IF NOT EXISTS project_access TEXT
  CHECK (project_access IN ('edit', 'view'));

-- ─── Quién edita ───────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.iris_members_can_edit_from_role()
RETURNS trigger
LANGUAGE plpgsql SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.role IS DISTINCT FROM OLD.role
     AND NEW.access IS NOT DISTINCT FROM OLD.access THEN
    NEW.access := NULL;
  END IF;
  NEW.can_edit := CASE NEW.access
    WHEN 'edit' THEN true
    WHEN 'view' THEN false
    ELSE public.iris_role_can_edit(NEW.role)
  END;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS project_members_can_edit ON public.project_members;
CREATE TRIGGER project_members_can_edit
  BEFORE INSERT OR UPDATE OF role, can_edit, access ON public.project_members
  FOR EACH ROW EXECUTE FUNCTION public.iris_members_can_edit_from_role();

CREATE OR REPLACE FUNCTION public.iris_invitation_access_from_role()
RETURNS trigger
LANGUAGE plpgsql SET search_path = public
AS $$
BEGIN
  IF NEW.role IS DISTINCT FROM OLD.role
     AND NEW.access IS NOT DISTINCT FROM OLD.access THEN
    NEW.access := NULL;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS project_invitations_access ON public.project_invitations;
CREATE TRIGGER project_invitations_access
  BEFORE UPDATE OF role, access ON public.project_invitations
  FOR EACH ROW EXECUTE FUNCTION public.iris_invitation_access_from_role();

-- ─── Entrar en el equipo ───────────────────────────────────────────────────

-- Solo la usan las dos funciones de abajo: nadie puede llamarla.
CREATE OR REPLACE FUNCTION public.iris_add_member(
  p_project uuid, p_user uuid, p_role text, p_access text
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  INSERT INTO project_members (project_id, user_id, role, access, can_edit)
  VALUES (p_project, p_user, p_role, p_access, false)
  ON CONFLICT (project_id, user_id) DO UPDATE SET role = EXCLUDED.role;
  UPDATE project_members SET access = p_access
  WHERE project_id = p_project AND user_id = p_user;
END;
$$;

REVOKE ALL ON FUNCTION public.iris_add_member(uuid, uuid, text, text)
  FROM public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.iris_accept_invitations()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  me uuid := auth.uid();
  my_email text := lower(public.current_user_email());
  inv record;
  accepted integer := 0;
BEGIN
  IF me IS NULL OR my_email IS NULL OR NOT public.app_access_active() THEN
    RETURN 0;
  END IF;
  FOR inv IN
    SELECT id, project_id, role, access FROM project_invitations
    WHERE lower(email) = my_email AND accepted_at IS NULL
  LOOP
    PERFORM public.iris_add_member(inv.project_id, me, inv.role, inv.access);
    UPDATE project_invitations SET accepted_at = now() WHERE id = inv.id;
    accepted := accepted + 1;
  END LOOP;
  RETURN accepted;
END;
$$;

REVOKE ALL ON FUNCTION public.iris_accept_invitations() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_accept_invitations() TO authenticated;

-- La versión anterior tenía un dato menos: si quedaran las dos, la nube no
-- sabría a cuál llamar. Las apps sin actualizar siguen valiendo con esta.
DROP FUNCTION IF EXISTS public.iris_create_invite(uuid, text, text, int, int, int, text);

CREATE OR REPLACE FUNCTION public.iris_create_invite(
  p_project uuid DEFAULT NULL,
  p_role text DEFAULT NULL,
  p_email text DEFAULT NULL,
  p_max_uses int DEFAULT 1,
  p_valid_days int DEFAULT 30,
  p_plan_days int DEFAULT NULL,
  p_note text DEFAULT NULL,
  p_access text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  me uuid := auth.uid();
  admin boolean := public.is_app_admin();
  mail text := NULLIF(lower(trim(p_email)), '');
  inv app_invites%ROWTYPE;
BEGIN
  IF me IS NULL OR NOT public.app_access_active() THEN
    RAISE EXCEPTION 'IRIS_INVITE_FORBIDDEN';
  END IF;
  IF p_project IS NULL THEN
    -- Invitar a IRIS sin proyecto: solo el administrador.
    IF NOT admin THEN RAISE EXCEPTION 'IRIS_INVITE_FORBIDDEN'; END IF;
  ELSE
    IF p_project NOT IN (SELECT public.owned_workspace_project_ids()) THEN
      RAISE EXCEPTION 'IRIS_INVITE_FORBIDDEN';
    END IF;
    IF p_role IS NULL THEN RAISE EXCEPTION 'IRIS_INVITE_ROLE'; END IF;
  END IF;
  IF p_access IS NOT NULL
     AND (p_project IS NULL OR p_access NOT IN ('edit', 'view')) THEN
    RAISE EXCEPTION 'IRIS_INVITE_ACCESS';
  END IF;
  IF mail IS NOT NULL AND mail !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
    RAISE EXCEPTION 'IRIS_INVITE_EMAIL';
  END IF;

  INSERT INTO app_invites (
    code, created_by, email, project_id, project_role, grants_access,
    plan_days, max_uses, expires_at, note, project_access
  ) VALUES (
    public.iris_new_invite_code(), me, mail, p_project, p_role, admin,
    p_plan_days,
    CASE WHEN mail IS NOT NULL THEN 1
         ELSE LEAST(GREATEST(COALESCE(p_max_uses, 1), 1), 100) END,
    now() + make_interval(days => LEAST(GREATEST(COALESCE(p_valid_days, 30), 1), 365)),
    NULLIF(trim(p_note), ''), p_access
  ) RETURNING * INTO inv;

  -- Con correo y proyecto, también la invitación de siempre: quien ya usa
  -- IRIS con ese correo entra al proyecto en su próxima sincronización.
  IF mail IS NOT NULL AND p_project IS NOT NULL THEN
    INSERT INTO project_invitations (project_id, email, role, access, invited_by)
    VALUES (p_project, mail, p_role, p_access, me)
    ON CONFLICT (project_id, email)
      DO UPDATE SET role = EXCLUDED.role, accepted_at = NULL;
    -- Aparte: al cambiar el papel, el disparador vuelve a lo habitual.
    UPDATE project_invitations SET access = p_access
    WHERE project_id = p_project AND email = mail;
  END IF;

  RETURN jsonb_build_object(
    'id', inv.id, 'code', inv.code, 'grants_access', inv.grants_access,
    'expires_at', inv.expires_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.iris_create_invite(uuid, text, text, int, int, int, text, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_create_invite(uuid, text, text, int, int, int, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.iris_redeem_invite(p_code text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  me uuid := auth.uid();
  my_email text := lower(public.current_user_email());
  wanted text := NULLIF(public.iris_normalize_invite_code(p_code), '');
  inv app_invites%ROWTYPE;
  acc app_access%ROWTYPE;
  redeemed int := 0;
  granted boolean := false;
  projects uuid[] := '{}';
  pend project_invitations%ROWTYPE;
BEGIN
  IF me IS NULL OR my_email IS NULL THEN
    RAISE EXCEPTION 'IRIS_INVITE_SIGNIN';
  END IF;

  IF wanted IS NOT NULL THEN
    SELECT * INTO inv FROM app_invites WHERE code = wanted FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'IRIS_INVITE_UNKNOWN'; END IF;
    IF EXISTS (SELECT 1 FROM app_invite_redemptions
               WHERE invite_id = inv.id AND user_id = me) THEN
      RETURN jsonb_build_object('redeemed', 0, 'access', false,
                                'projects', '[]'::jsonb);
    END IF;
    IF inv.revoked_at IS NOT NULL THEN RAISE EXCEPTION 'IRIS_INVITE_REVOKED'; END IF;
    IF inv.expires_at <= now() THEN RAISE EXCEPTION 'IRIS_INVITE_EXPIRED'; END IF;
    IF inv.uses >= inv.max_uses THEN RAISE EXCEPTION 'IRIS_INVITE_USED'; END IF;
    IF inv.email IS NOT NULL AND lower(inv.email) <> my_email THEN
      RAISE EXCEPTION 'IRIS_INVITE_OTHER_EMAIL';
    END IF;
  END IF;

  FOR inv IN
    SELECT * FROM app_invites i
    WHERE (CASE WHEN wanted IS NOT NULL THEN i.code = wanted
                ELSE lower(i.email) = my_email END)
      AND i.revoked_at IS NULL AND i.expires_at > now()
      AND i.uses < i.max_uses
      AND (i.email IS NULL OR lower(i.email) = my_email)
      AND NOT EXISTS (SELECT 1 FROM app_invite_redemptions r
                      WHERE r.invite_id = i.id AND r.user_id = me)
    ORDER BY i.created_at
    FOR UPDATE
  LOOP
    IF inv.grants_access THEN
      INSERT INTO app_access (user_id, role, status)
      VALUES (me, 'guest', 'pending')
      ON CONFLICT (user_id) DO NOTHING;
      SELECT * INTO acc FROM app_access WHERE user_id = me;
      -- Una cuenta que el administrador cerró no se reabre con un enlace.
      IF acc.status = 'pending'
         OR (acc.status = 'active' AND acc.plan_expires_at IS NOT NULL) THEN
        UPDATE app_access SET
          status = 'active',
          plan = inv.plan,
          plan_expires_at = CASE WHEN inv.plan_days IS NULL THEN NULL
                                 ELSE now() + make_interval(days => inv.plan_days) END,
          invited_by = COALESCE(invited_by, inv.created_by),
          source = COALESCE(source, 'invite')
        WHERE user_id = me;
        granted := true;
      END IF;
    END IF;

    IF inv.project_id IS NOT NULL THEN
      -- Lo que se cambió en «Equipo» después de mandar la invitación vale
      -- más que lo que se eligió al crearla.
      pend := NULL;
      IF inv.email IS NOT NULL THEN
        SELECT * INTO pend FROM project_invitations
        WHERE project_id = inv.project_id AND lower(email) = my_email
          AND accepted_at IS NULL LIMIT 1;
      END IF;
      IF pend.id IS NOT NULL THEN
        PERFORM public.iris_add_member(inv.project_id, me, pend.role, pend.access);
      ELSE
        PERFORM public.iris_add_member(inv.project_id, me, inv.project_role, inv.project_access);
      END IF;
      UPDATE project_invitations SET accepted_at = now()
      WHERE project_id = inv.project_id AND lower(email) = my_email
        AND accepted_at IS NULL;
      projects := projects || inv.project_id;
    END IF;

    UPDATE app_invites SET uses = uses + 1 WHERE id = inv.id;
    INSERT INTO app_invite_redemptions (invite_id, user_id) VALUES (inv.id, me);
    redeemed := redeemed + 1;
  END LOOP;

  RETURN jsonb_build_object(
    'redeemed', redeemed, 'access', granted, 'projects', to_jsonb(projects)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.iris_redeem_invite(text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_redeem_invite(text) TO authenticated;

-- ─── Última conexión ───────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION public.iris_seen()
RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = public
AS $$
  UPDATE project_members SET last_seen_at = now()
  WHERE user_id = auth.uid()
    AND (last_seen_at IS NULL OR last_seen_at < now() - interval '5 minutes');
$$;

REVOKE ALL ON FUNCTION public.iris_seen() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.iris_seen() TO authenticated;

-- Que la API vea ya las columnas y funciones nuevas.
NOTIFY pgrst, 'reload schema';

-- ─── Comprobar ─────────────────────────────────────────────────────────────
-- Debe devolver 1 en funcion_invitar, 3 en columnas y 0 en descuadradas.
SELECT
  (SELECT count(*) FROM pg_proc WHERE proname = 'iris_create_invite')
    AS funcion_invitar,
  (SELECT count(*) FROM information_schema.columns
   WHERE table_schema = 'public'
     AND ((table_name IN ('project_members', 'project_invitations')
           AND column_name = 'access')
          OR (table_name = 'app_invites' AND column_name = 'project_access')))
    AS columnas,
  (SELECT count(*) FROM public.project_members
   WHERE can_edit IS DISTINCT FROM (CASE access WHEN 'edit' THEN true
     WHEN 'view' THEN false ELSE public.iris_role_can_edit(role) END))
    AS descuadradas;
