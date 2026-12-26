import 'package:shared_preferences/shared_preferences.dart';

class PosSessionStore {
  static const _userKey = 'pos_pro_session_user_id';
  static const _rolesKey = 'pos_pro_session_roles';

  static Future<String?> userId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_userKey);
  }

  static Future<void> signIn(String userId, {String roles = ''}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userKey, userId);
    await prefs.setString(_rolesKey, roles);
  }

  static Future<String> roles() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_rolesKey) ?? '';
  }

  static Future<void> signOut() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_userKey);
    await prefs.remove(_rolesKey);
  }
}
