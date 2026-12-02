import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/app_scope.dart';
import '../../core/theme/nerilum_theme.dart';
import '../../core/utils/recovery_session.dart';
import '../../data/repositories/supabase_account_repository.dart';
import '../widgets/brand_backdrop.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_animation.isAnimating || _animation.isCompleted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) => _goToWelcome());
    } else {
      _animation.forward().then((_) => _goToWelcome());
    }
  }

  void _goToWelcome() {
    if (!mounted) return;
    // Si el navigator ya navegó fuera de esta pantalla (por ejemplo,
    // _authSubscription procesó un passwordRecovery y ya está en
    // /reset-password), no intentar navegar de nuevo.
    final currentRoute = ModalRoute.of(context);
    if (currentRoute == null || !currentRoute.isCurrent) return;

    final repo = AppScope.of(context).accountRepository;
    final session = repo.currentAccount;
    if (session != null) {
      // Si la sesión activa es de recuperación de contraseña, ir directamente
      // a la pantalla de nueva contraseña en lugar de entrar a la app.
      final supabaseSession = repo is SupabaseAccountRepository
          ? Supabase.instance.client.auth.currentSession
          : null;
      if (supabaseSession != null && isRecoverySession(supabaseSession)) {
        Navigator.of(context).pushReplacementNamed('/reset-password');
        return;
      }
      Navigator.of(context).pushReplacementNamed('/app');
    } else {
      Navigator.of(context).pushReplacementNamed('/welcome');
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: BrandBackdrop(
        child: SafeArea(
          child: Center(
            child: AnimatedBuilder(
              animation: _animation,
              builder: (context, _) {
                final progress = _animation.value;
                final appear = (progress / 0.1).clamp(0.0, 1.0);
                final reveal = ((progress - 0.1) / 0.35).clamp(0.0, 1.0);
                final exit = (1 - (progress - 0.82) / 0.18).clamp(0.0, 1.0);
                return Opacity(
                  opacity: appear * exit,
                  child: Semantics(
                    label: 'Nerilum',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Transform.scale(
                          scale: 0.96 + 0.04 * appear,
                          child: Image.asset(
                            'assets/nerilum-mark-512.png',
                            width: 112,
                            height: 112,
                            color:
                                Theme.of(context).brightness == Brightness.light
                                ? NerilumPalette.of(context).mint
                                : null,
                            colorBlendMode: BlendMode.srcIn,
                            excludeFromSemantics: true,
                          ),
                        ),
                        ClipRect(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: reveal,
                            child: const Padding(
                              padding: EdgeInsets.only(left: 12),
                              child: Text(
                                'NERILUM',
                                style: TextStyle(
                                  fontSize: 24,
                                  letterSpacing: 4,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
