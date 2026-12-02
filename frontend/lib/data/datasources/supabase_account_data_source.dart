import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/account.dart';

class SupabaseAccountDataSource {
  const SupabaseAccountDataSource(
    this.client,
    this.redirect, {
    this.webBridgeRedirect = 'https://nerilum-tcsm-frontend.vercel.app/auth-bridge',
  });
  final SupabaseClient client;

  /// Deep link de la app: `app.nerilum://auth-callback`.
  final String redirect;

  /// Página puente del portal web: los correos de la app móvil enlazan aquí
  /// porque Gmail y la mayoría de clientes bloquean los esquemas
  /// personalizados (app.nerilum://) dentro de un correo. La página puente
  /// entrega el token a la aplicación con un botón.
  final String webBridgeRedirect;

  Account? mapUser(User? user) => user == null
      ? null
      : Account(
          id: user.id,
          name:
              user.userMetadata?['display_name'] as String? ??
              (user.email?.split('@').first ?? 'Usuario'),
          email: user.email ?? '',
        );

  Future<Account?> profile() async {
    final user = client.auth.currentUser;
    if (user == null) return null;
    try {
      final row = await client
          .from('profiles')
          .select('display_name')
          .eq('id', user.id)
          .maybeSingle();
      // Un cambio de cuenta durante la petición no puede devolver el perfil ajeno.
      if (client.auth.currentUser?.id != user.id) {
        return mapUser(client.auth.currentUser);
      }
      return Account(
        id: user.id,
        name: row?['display_name'] as String? ?? mapUser(user)!.name,
        email: user.email ?? '',
      );
    } catch (_) {
      // La sesión local permite abrir la app cuando profiles no responde.
      return mapUser(client.auth.currentUser);
    }
  }

  Future<Account?> login(String email, String password) async {
    await client.auth.signInWithPassword(email: email, password: password);
    return profile();
  }

  Future<bool> register(String email, String password, String name) async {
    await client.auth.signUp(
      email: email,
      password: password,
      data: {'display_name': name},
      emailRedirectTo: webBridgeRedirect,
    );
    // Confirm Email debe estar activado en Supabase. No aceptar sesión inmediata.
    if (client.auth.currentSession != null) await client.auth.signOut();
    return true;
  }

  Future<void> resend(String email) => client.auth.resend(
    type: OtpType.signup,
    email: email,
    emailRedirectTo: webBridgeRedirect,
  );

  /// Solicita el correo de recuperación. El enlace aterriza en el deep link
  /// de la app (app.nerilum://auth-callback).
  Future<void> resetPassword(String email, String redirectTo) =>
      client.auth.resetPasswordForEmail(email, redirectTo: redirectTo);

  /// Define una nueva contraseña para la sesión actual (flujo de recuperación).
  Future<void> updatePassword(String newPassword) =>
      client.auth.updateUser(UserAttributes(password: newPassword));

  Stream<Account?> get sessionChanges => client.auth.onAuthStateChange.map(
    (event) => event.event == AuthChangeEvent.signedOut
        ? null
        : mapUser(event.session?.user ?? client.auth.currentUser),
  );
}
