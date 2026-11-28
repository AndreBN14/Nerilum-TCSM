import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

/// ¿La sesión actual proviene del enlace de recuperación de contraseña?
///
/// Supabase marca la sesión generada por ese enlace dentro del JWT: el claim
/// `amr` (métodos de autenticación) incluye una entrada `recovery`. La regla
/// oficial es la entrada con el timestamp más reciente. Compartida por el
/// portal web y la app móvil para evitar entrar a la app con una sesión
/// de recuperación.
bool isRecoverySession(Session session) {
  final parts = session.accessToken.split('.');
  if (parts.length < 2) return false;
  final dynamic payload;
  try {
    payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
  } catch (_) {
    return false;
  }
  final amr = payload['amr'];
  if (amr is! List || amr.isEmpty) return false;
  final entries = amr.whereType<Map>().toList()
    ..sort((a, b) => (b['timestamp'] ?? 0).compareTo(a['timestamp'] ?? 0));
  return entries.first['method'] == 'recovery';
}
