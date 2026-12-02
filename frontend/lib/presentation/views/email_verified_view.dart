import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/nerilum_theme.dart';
import '../widgets/brand_backdrop.dart';

/// Pantalla de éxito tras confirmar el registro en móvil.
///
/// El enlace de confirmación (token_hash + type=signup) aterriza en el deep
/// link de la app; el gate la muestra antes de entrar al portal. La sesión
/// ya existe: el botón continúa a la app o el usuario cierra la app y
/// vuelve cuando quiera (sesión persistida).
class EmailVerifiedView extends StatelessWidget {
  const EmailVerifiedView({super.key});

  @override
  Widget build(BuildContext context) {
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    return Scaffold(
      body: BrandBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: BrandMark(size: 60)),
                    const SizedBox(height: 24),
                    const Icon(
                      Icons.verified_outlined,
                      color: NerilumColors.mint,
                      size: 56,
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Correo verificado',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      email.isEmpty
                          ? 'Tu cuenta ya está activa y lista para usar.'
                          : 'Tu cuenta $email ya está activa y lista para usar.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: NerilumPalette.of(context).textSecondary,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 28),
                    ElevatedButton(
                      onPressed: () => Navigator.of(context)
                          .pushNamedAndRemoveUntil('/app', (_) => false),
                      child: const Text('Continuar a la app'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
