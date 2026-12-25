import 'package:shared_preferences/shared_preferences.dart';

/// Lo que queda por enseñar a quien acaba de entrar con una invitación
/// (plan 2027, B.6). Se guarda para que cerrar la app a medias no lo pierda.
abstract final class GuestWelcomeStore {
  static const _codeKey = 'iris_invite_code_pending';
  static String _projectsKey(String userId) => 'iris_guest_welcome_$userId';

  /// Los proyectos (su `cloudId`) a los que esta cuenta acaba de entrar.
  static Future<List<String>> projects(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_projectsKey(userId)) ?? const [];
  }

  static Future<void> add(String userId, List<String> projects) async {
    if (projects.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final known = prefs.getStringList(_projectsKey(userId)) ?? const [];
    await prefs.setStringList(
      _projectsKey(userId),
      {...known, ...projects}.toList(),
    );
  }

  static Future<void> clear(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_projectsKey(userId));
  }

  /// El código escrito mientras se confirma el correo.
  static Future<String?> pendingCode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_codeKey);
  }

  static Future<void> setPendingCode(String? code) async {
    final prefs = await SharedPreferences.getInstance();
    if (code == null) {
      await prefs.remove(_codeKey);
    } else {
      await prefs.setString(_codeKey, code);
    }
  }
}
