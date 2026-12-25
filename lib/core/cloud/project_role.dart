/// Los puestos del equipo, por departamento, en el orden en que se enseñan.
enum ProjectDepartment {
  direction('Dirección'),
  camera('Cámara'),
  light('Luz'),
  other('Otros');

  const ProjectDepartment(this.label);

  final String label;
}

/// Qué hace una persona en un proyecto compartido (`project_members.role`,
/// migraciones 019 y 022). De partida editan todo salvo [viewer] y los
/// eléctricos ([bestBoy] y [electrician], LZ.3), que solo consultan; el dueño
/// puede cambiárselo a una persona (023). En la nube lo hace cumplir
/// `can_edit`.
enum ProjectRole {
  dp('dp', 'Dirección de fotografía', ProjectDepartment.camera),
  director('director', 'Dirección', ProjectDepartment.direction),
  gaffer('gaffer', 'Gaffer', ProjectDepartment.light),
  firstAc('first_ac', '1.º ayudante de cámara', ProjectDepartment.camera),
  cameraAssistant(
    'camera_assistant',
    'Auxiliar de cámara',
    ProjectDepartment.camera,
  ),
  firstAd('first_ad', '1.º ayudante de dirección', ProjectDepartment.direction),
  bestBoy('best_boy', 'Best boy', ProjectDepartment.light),
  electrician('electrician', 'Eléctrico', ProjectDepartment.light),
  viewer('viewer', 'Solo consulta', ProjectDepartment.other);

  const ProjectRole(this.code, this.label, this.department);

  /// Como se guarda en la nube.
  final String code;
  final String label;
  final ProjectDepartment department;

  /// Si edita de partida, sin que el dueño le haya cambiado nada.
  bool get canEdit => this != viewer && !isLightCrew;

  /// Eléctricos: si solo consultan, entran a la vista de luz (LZ.3).
  bool get isLightCrew => this == bestBoy || this == electrician;

  /// Qué puede hacer, dicho a quien invita.
  String summary({required bool canEdit}) {
    if (canEdit) return 'Ve el proyecto entero y puede cambiarlo todo.';
    if (isLightCrew) {
      return 'Solo ve la luz: jornadas, plantas, hojas de luz y material. '
          'Puede marcar el material y avisar de problemas.';
    }
    return 'Ve el proyecto entero, pero lo que cambie no llega a los demás.';
  }

  static const _edits = '+edit';
  static const _views = '+view';

  /// Lo que se guarda en el proyecto de este aparato: el papel y, solo si no
  /// es lo habitual, si edita («best_boy+edit», «gaffer+view»). [canEdit] es
  /// lo que dice la nube.
  static String? localCode(String? code, {bool? canEdit}) {
    final role = fromCode(code);
    if (code == null || canEdit == null) return code;
    // De un papel que esta versión no conoce solo importa si no edita.
    if (canEdit == (role?.canEdit ?? true)) return code;
    return '$code${canEdit ? _edits : _views}';
  }

  /// Con este código guardado solo se consulta. Sin papel (proyecto propio) o
  /// con uno que esta versión no conoce, no se limita nada.
  static bool isReadOnly(String? code) {
    if (code == null) return false;
    if (code.endsWith(_edits)) return false;
    if (code.endsWith(_views)) return true;
    return fromCode(code)?.canEdit == false;
  }

  /// Si marca el material de la jornada: el dueño (sin papel), el gaffer y su
  /// equipo, aunque solo vean el proyecto. Lo mismo dice la nube (024).
  static bool canMarkMaterial(String? code) =>
      code == null || fromCode(code)?.department == ProjectDepartment.light;

  static ProjectRole? fromCode(String? code) {
    final role = code?.split('+').first;
    for (final r in values) {
      if (r.code == role) return r;
    }
    return null;
  }

  /// Cómo se dice en los avisos: en minúscula y, sin papel, «propietario»
  /// (lo que no es de un invitado es de esta cuenta).
  static String shortLabel(String? code) {
    if (code == null) return 'propietario';
    final role = fromCode(code);
    if (role == null) return code;
    return role.label[0].toLowerCase() + role.label.substring(1);
  }
}

/// Permiso que el dueño da a una persona, distinto del de su puesto (023).
/// Nulo donde se guarda: lo habitual del puesto.
enum MemberAccess {
  edit,
  view;

  static MemberAccess? fromCode(String? code) =>
      values.where((a) => a.name == code).firstOrNull;

  /// Lo que hay que guardar para que alguien con [role] edite o no.
  static MemberAccess? forRole(ProjectRole role, {required bool canEdit}) =>
      canEdit == role.canEdit ? null : (canEdit ? edit : view);
}
