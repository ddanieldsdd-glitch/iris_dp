/// Acceso a la app por cuenta (migración 016): quién entra, mantenimiento,
/// versión mínima y cupo de espacio.
library;

enum AccessStatus {
  pending,
  active,
  suspended,

  /// El plan tenía fecha y ya pasó (020).
  expired;

  static AccessStatus parse(Object? raw) => switch (raw) {
    'active' => AccessStatus.active,
    'suspended' => AccessStatus.suspended,
    'expired' => AccessStatus.expired,
    _ => AccessStatus.pending,
  };
}

/// Respuesta de `iris_access_check()` y cuándo se obtuvo en este equipo.
class AccessCheck {
  const AccessCheck({
    required this.userId,
    required this.status,
    required this.isAdmin,
    required this.checkedAt,
    this.message,
    this.maintenance = false,
    this.maintenanceMessage,
    this.minBuild = 0,
    this.storageLimitBytes,
    this.usedBytes,
    this.plan,
    this.planExpiresAt,
    this.viewOnly = false,
    this.reopenAt,
    this.offlineGrace = kAccessOfflineGrace,
  });

  final String userId;
  final AccessStatus status;
  final bool isAdmin;

  /// Hora de este equipo al recibir la respuesta.
  final DateTime checkedAt;

  /// Mensaje del administrador para esta cuenta.
  final String? message;
  final bool maintenance;
  final String? maintenanceMessage;
  final int minBuild;
  final int? storageLimitBytes;
  final int? usedBytes;

  /// tester, trial, pro o team (020). Nulo en una nube sin la 020.
  final String? plan;

  /// Hasta cuándo dura el plan. Nulo: no caduca.
  final DateTime? planExpiresAt;

  /// De los proyectos de otros solo consulta, de momento (026).
  final bool viewOnly;

  /// Cuándo se levanta el cierre o la consulta. Nulo: cuando se abra a mano.
  final DateTime? reopenAt;

  /// Cuánto vale esta comprobación sin conexión.
  final Duration offlineGrace;

  bool get overQuota {
    final limit = storageLimitBytes;
    final used = usedBytes;
    return limit != null && used != null && used >= limit;
  }

  factory AccessCheck.fromServer(
    Map<String, dynamic> json, {
    required String userId,
    required DateTime checkedAt,
  }) {
    int? asInt(Object? v) => switch (v) {
      int i => i,
      num n => n.toInt(),
      String s => int.tryParse(s),
      _ => null,
    };
    String? text(Object? v) {
      final s = (v as String?)?.trim();
      return s == null || s.isEmpty ? null : s;
    }

    return AccessCheck(
      userId: userId,
      status: AccessStatus.parse(json['status']),
      isAdmin: json['role'] == 'admin',
      checkedAt: checkedAt,
      message: text(json['message']),
      maintenance: json['maintenance'] == true,
      maintenanceMessage: text(json['maintenance_message']),
      minBuild: asInt(json['min_build']) ?? 0,
      storageLimitBytes: asInt(json['storage_limit_bytes']),
      usedBytes: asInt(json['used_bytes']),
      plan: text(json['plan']),
      planExpiresAt: DateTime.tryParse(
        json['plan_expires_at'] as String? ?? '',
      ),
      viewOnly: json['view_only'] == true,
      reopenAt: DateTime.tryParse(json['reopen_at'] as String? ?? ''),
      offlineGrace: switch (asInt(json['offline_hours'])) {
        final h? when h > 0 => Duration(hours: h),
        _ => kAccessOfflineGrace,
      },
    );
  }

  Map<String, dynamic> toJson() => {
    'user_id': userId,
    'status': status.name,
    'role': isAdmin ? 'admin' : 'guest',
    'checked_at': checkedAt.toIso8601String(),
    'message': message,
    'maintenance': maintenance,
    'maintenance_message': maintenanceMessage,
    'min_build': minBuild,
    'storage_limit_bytes': storageLimitBytes,
    'used_bytes': usedBytes,
    'plan': plan,
    'plan_expires_at': planExpiresAt?.toIso8601String(),
    'view_only': viewOnly,
    'reopen_at': reopenAt?.toIso8601String(),
    'offline_hours': offlineGrace.inHours,
  };

  static AccessCheck? fromCache(Map<String, dynamic> json) {
    final userId = json['user_id'] as String?;
    final checkedAt = DateTime.tryParse(json['checked_at'] as String? ?? '');
    if (userId == null || checkedAt == null) return null;
    return AccessCheck.fromServer(json, userId: userId, checkedAt: checkedAt);
  }
}

/// Lo que decide la puerta de acceso.
enum AccessVerdict {
  /// Entra.
  open,

  /// Hace falta iniciar sesión (o volver a la nube de IRIS).
  needsSignIn,

  /// Cuenta nueva sin aprobar.
  pending,

  /// El administrador cerró el acceso.
  suspended,

  /// Terminó el periodo del plan.
  expired,

  /// La app está en mantenimiento.
  maintenance,

  /// Esta versión es más antigua que la mínima.
  outdated,

  /// Sin conexión demasiado tiempo (o sin ninguna comprobación).
  offlineExpired,
}

/// Lo que vale la última comprobación buena sin conexión, si la nube no dice
/// otra cosa (026: 24 horas para best boy y eléctricos).
const kAccessOfflineGrace = Duration(days: 7);

/// Decide si se entra. [fresh] es si [last] acaba de llegar del servidor.
/// El administrador entra siempre que su cuenta esté activa. [updatesItself]
/// es falso en iPad y iPhone, que instala un Mac: exigirles la versión dejaría
/// fuera a quien no puede ponérsela.
AccessVerdict decideAccess({
  required AccessCheck? last,
  required bool fresh,
  required int localBuild,
  required DateTime now,
  bool updatesItself = true,
}) {
  if (last == null) return AccessVerdict.offlineExpired;
  switch (last.status) {
    case AccessStatus.pending:
      return AccessVerdict.pending;
    case AccessStatus.suspended:
      return AccessVerdict.suspended;
    case AccessStatus.expired:
      return AccessVerdict.expired;
    case AccessStatus.active:
      break;
  }
  if (last.isAdmin) return AccessVerdict.open;
  if (last.maintenance) return AccessVerdict.maintenance;
  if (updatesItself && last.minBuild > localBuild) {
    return AccessVerdict.outdated;
  }
  if (!fresh) {
    final age = now.difference(last.checkedAt);
    // Un reloj que va hacia atrás no alarga el margen.
    if (age.isNegative || age > last.offlineGrace)
      return AccessVerdict.offlineExpired;
  }
  return AccessVerdict.open;
}
