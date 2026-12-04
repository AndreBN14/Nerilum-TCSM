/// URL raíz del portal para `redirectTo` de Supabase Auth.
///
/// Las plantillas de correo agregan `?token_hash=...&type=...` manualmente,
/// así que el redirect debe llegar sin query ni fragmento. Se usa el origen
/// (esquema, host y puerto) para no arrastrar rutas de callback.
String webAuthRedirect([Uri? base]) {
  final uri = base ?? Uri.base;
  return Uri.parse('${uri.origin}/').toString();
}
