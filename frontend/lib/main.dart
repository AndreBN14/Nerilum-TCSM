import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:app_links/app_links.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app_dependencies.dart';
import 'app/auth_configuration.dart';
import 'app/api_configuration.dart';
import 'data/datasources/http_analysis_data_source.dart';
import 'data/datasources/http_account_events_data_source.dart';
import 'data/datasources/connectivity_data_source.dart';
import 'data/datasources/onnx_local_classifier.dart';
import 'data/repositories/http_analysis_repository.dart';
import 'data/datasources/supabase_account_data_source.dart';
import 'data/repositories/supabase_account_repository.dart';
import 'data/repositories/encrypted_pending_analysis_repository.dart';
import 'domain/repositories/analysis_repository.dart';
import 'app/app_scope.dart';
import 'domain/models/appearance.dart';
import 'domain/models/account.dart';
import 'core/utils/recovery_session.dart';
import 'presentation/views/auth_screen.dart';
import 'presentation/views/app_shell.dart';
import 'presentation/views/splash_screen.dart';
import 'presentation/views/welcome_screen.dart';
import 'presentation/views/reset_password_view.dart';
import 'presentation/views/email_verified_view.dart';
import 'core/theme/nerilum_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const config = AuthConfiguration();
  const apiConfig = ApiConfiguration();
  AppDependencies dependencies;
  HttpAccountEventsDataSource? pendingAccountEventsSource;
  try {
    config.validate();
    apiConfig.validate(authMode: config.mode);
    if (config.isSupabase) {
      await Supabase.initialize(url: config.url, publishableKey: config.key);
      final client = Supabase.instance.client;
      final analysisSource = apiConfig.enabled
          ? HttpAnalysisDataSource(
              baseUri: apiConfig.baseUri,
              accessToken: () async {
                try {
                  var session = client.auth.currentSession;
                  if (session != null && session.isExpired) {
                    session = (await client.auth.refreshSession()).session;
                  }
                  return session?.accessToken;
                } on AuthRetryableFetchException {
                  throw const AnalysisNetworkFailure(
                    'Sin conexión para verificar la sesión.',
                  );
                }
              },
            )
          : null;
      final pendingSource =
          analysisSource != null &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android
          ? EncryptedPendingAnalysisRepository()
          : null;
      // Clasificación local (offline) con el ONNX embebido: solo Android con
      // API configurada, como la cola de pendientes. Carga la tarjeta del
      // modelo (pequeña) y deja la sesión ONNX para el primer uso.
      final localClassifierSource =
          analysisSource != null &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android
          ? await loadLocalClassifierFromAssets()
          : null;
      final accountEventsSource = analysisSource != null && !kIsWeb
          ? HttpAccountEventsDataSource(
              baseUri: apiConfig.baseUri,
              accessToken: () async {
                try {
                  var session = client.auth.currentSession;
                  if (session != null && session.isExpired) {
                    session = (await client.auth.refreshSession()).session;
                  }
                  return session?.accessToken;
                } on AuthRetryableFetchException {
                  return null;
                }
              },
            )
          : null;
      dependencies = AppDependencies(
        accounts: SupabaseAccountRepository(
          SupabaseAccountDataSource(
            Supabase.instance.client,
            config.redirect,
            webBridgeRedirect: config.webBridgeRedirect,
          ),
        ),
        analysis: analysisSource == null
            ? const UnconfiguredAnalysisRepository()
            : HttpAnalysisRepository(analysisSource),
        usesRemoteAnalysis: analysisSource != null,
        pendingAnalyses: pendingSource,
        localClassifier: localClassifierSource,
        networkAvailability: pendingSource == null
            ? null
            : const ConnectivityDataSource().available,
        onDispose: () {
          analysisSource?.close();
          if (pendingSource != null) unawaited(pendingSource.close());
          unawaited(accountEventsSource?.dispose());
        },
      );
      // Inicia la escucha SSE solo si hay sesión activa al arrancar.
      if (accountEventsSource != null && client.auth.currentSession != null) {
        accountEventsSource.start();
      }
      // Guardamos la referencia para usarla en _NerilumAppState.
      pendingAccountEventsSource = accountEventsSource;
    } else {
      dependencies = AppDependencies();
    }
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'No se pudo inicializar la app. Revisa AUTH_MODE, '
              'SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY y API_BASE_URL.',
            ),
          ),
        ),
      ),
    );
    return;
  }
  await dependencies.restoreLocalState();
  runApp(
    NerilumApp(
      dependencies: dependencies,
      disposeDependencies: true,
      accountEventsSource: pendingAccountEventsSource,
    ),
  );
  if (dependencies.usesRemoteAnalysis &&
      dependencies.accountRepository.currentAccount != null) {
    unawaited(dependencies.mainViewModel.refreshHistory());
  }
}

class NerilumApp extends StatefulWidget {
  const NerilumApp({
    super.key,
    this.dependencies,
    this.initialLightMode = false,
    this.saveLightMode,
    this.disposeDependencies = false,
    this.accountEventsSource,
  });

  final AppDependencies? dependencies;
  final bool initialLightMode;
  final Future<void> Function(bool)? saveLightMode;
  final bool disposeDependencies;
  final HttpAccountEventsDataSource? accountEventsSource;

  @override
  State<NerilumApp> createState() => _NerilumAppState();
}

class _NerilumAppState extends State<NerilumApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Account?>? _sessionSubscription;
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<Uri>? _authLinkSubscription;
  StreamSubscription<bool>? _accountDeletedSubscription;
  // Bloquea la navegación de _sessionSubscription mientras se procesa
  // un deep link de recuperación de contraseña.
  bool _handlingRecoveryLink = false;
  bool _recoveryMode = false;

  void _replaceRoute(String route) {
    final navigator = _navigatorKey.currentState;
    if (navigator != null) {
      navigator.pushNamedAndRemoveUntil(route, (_) => false);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _navigatorKey.currentState?.pushNamedAndRemoveUntil(route, (_) => false);
    });
  }

  void _enterRecoveryMode({bool force = false}) {
    final wasRecovery = _recoveryMode;
    _recoveryMode = true;
    _handlingRecoveryLink = false;
    if (wasRecovery && !force) return;
    _replaceRoute('/reset-password');
  }

  @override
  void initState() {
    super.initState();
    var activeId = _dependencies.accountRepository.currentAccount?.id;
    if (_dependencies.sessionController.ownerId != activeId) {
      _dependencies.sessionController.restore(activeId);
    }
    if (_dependencies.accountRepository is SupabaseAccountRepository) {
      final auth =
          (_dependencies.accountRepository as SupabaseAccountRepository)
              .source
              .client
              .auth;
      _authSubscription = auth.onAuthStateChange.listen(
        (state) {
          if (!mounted) return;
          // initialSession: se emite al arrancar con sesión persistida.
          // Si esa sesión es de recovery (el usuario abrió el deep link y
          // el SDK la guardó), navegar a /reset-password.
          if (state.event == AuthChangeEvent.initialSession &&
              state.session != null &&
              isRecoverySession(state.session!)) {
            _dependencies.sessionController.markVerified(
              state.session!.user.id,
            );
            _enterRecoveryMode();
            return;
          }
          if ((state.event == AuthChangeEvent.signedIn ||
                  state.event == AuthChangeEvent.tokenRefreshed) &&
              state.session != null) {
            if (_handlingRecoveryLink) return;
            _dependencies.sessionController.markVerified(
              state.session!.user.id,
            );
          } else if (state.event == AuthChangeEvent.passwordRecovery &&
              state.session != null) {
            _dependencies.sessionController.markVerified(
              state.session!.user.id,
            );
            _enterRecoveryMode();
          } else if (state.event == AuthChangeEvent.signedOut) {
            _handlingRecoveryLink = false;
            _dependencies.sessionController.signOut();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (mounted) _dependencies.sessionController.markUnverified();
        },
      );
    }
    _sessionSubscription = _dependencies.accountRepository.sessionChanges
        .listen(
          (account) {
            if (!mounted) return;
            final session =
                _dependencies.accountRepository is SupabaseAccountRepository
                ? Supabase.instance.client.auth.currentSession
                : null;
            if (account != null && _recoveryMode) {
              _dependencies.sessionController.markVerified(account.id);
              activeId = account.id;
              return;
            }
            if (account != null &&
                session != null &&
                isRecoverySession(session)) {
              _dependencies.sessionController.markVerified(account.id);
              activeId = account.id;
              _enterRecoveryMode();
              return;
            }
            if (account?.id == activeId &&
                !(account == null && _recoveryMode)) {
              return;
            }
            activeId = account?.id;
            if (account == null) {
              _dependencies.sessionController.signOut();
            } else if (_dependencies.sessionController.ownerId != account.id) {
              _dependencies.sessionController.restore(account.id);
            }
            if (account != null) {
              // Si hay un deep link de recovery en proceso, no navegar:
              // _handleAuthDeepLink ya navegará a /reset-password al terminar.
              if (_handlingRecoveryLink) return;
              // Reconecta SSE con el nuevo token del usuario.
              widget.accountEventsSource?.start();
              // Sesión de recuperación: siempre verificar, ya sea que venga
              // de un deep link o restaurada desde localStorage al arrancar.
              _dependencies.mainViewModel.clearSessionState();
              _dependencies.mainViewModel.refreshHistory();
              _dependencies.mainViewModel.loadPending();
              _navigatorKey.currentState?.pushNamedAndRemoveUntil(
                '/app',
                (_) => false,
              );
            } else {
              final returnToLogin = _recoveryMode;
              _recoveryMode = false;
              _handlingRecoveryLink = false;
              _dependencies.mainViewModel.clearSessionState();
              _replaceRoute(returnToLogin ? '/login' : '/welcome');
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            // Errores de red durante refresh no son un evento signedOut.
            // Conservar la sesión y los datos del propietario hasta recibir
            // un signedOut explícito del SDK.
          },
        );
    // Enlaces de correo con token_hash (plantillas personalizadas con
    // {{ .RedirectTo }}): el SDK solo procesa code/access_token, así que
    // este flujo se maneja manualmente con verifyOTP.
    if (_dependencies.accountRepository is SupabaseAccountRepository) {
      final appLinks = AppLinks();
      // getInitialLink y uriLinkStream pueden entregar el mismo URI:
      // getInitialLink para cold start, uriLinkStream para warm start.
      // Se usa un Set para procesar cada token_hash una sola vez.
      final processedTokens = <String>{};

      Future<void> handleOnce(Uri uri) {
        final token = uri.queryParameters['token_hash'];
        if (token != null && !processedTokens.add(token)) return Future.value();
        return _handleAuthDeepLink(uri);
      }

      _authLinkSubscription = appLinks.uriLinkStream.listen(
        (uri) => unawaited(handleOnce(uri)),
      );
      unawaited(
        appLinks.getInitialLink().then((uri) {
          if (uri != null) return handleOnce(uri);
        }),
      );
    }

    // Suscripción SSE: el backend notifica account_deleted en tiempo real
    // cuando la cuenta es eliminada desde el portal web.
    if (widget.accountEventsSource != null) {
      _accountDeletedSubscription = widget.accountEventsSource!.deletedEvents
          .listen((_) {
            if (!mounted) return;
            // Cierra sesión localmente de forma limpia: limpia el estado,
            // navega a la bienvenida y muestra un aviso al usuario.
            _dependencies.sessionController.signOut();
            _dependencies.mainViewModel.clearSessionState();
            _navigatorKey.currentState?.pushNamedAndRemoveUntil(
              '/welcome',
              (_) => false,
            );
            ScaffoldMessenger.maybeOf(_navigatorKey.currentContext!)
              ?..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(
                  content: Text(
                    'Tu cuenta ha sido eliminada. '
                    'Se ha cerrado sesión automáticamente.',
                  ),
                  duration: Duration(seconds: 6),
                ),
              );
          });
    }
  }

  /// Procesa el enlace de correo con `token_hash` + `type`.
  ///
  /// No usa el verifier de PKCE, por lo que pedir otro tipo de correo no
  /// invalida este enlace. El éxito emite `passwordRecovery` (recuperación,
  /// el gate dirige a la nueva contraseña vía `amr`) o `signedIn`
  /// (registro, se muestra la pantalla de correo verificado); el fallo
  /// vuelve al login con un aviso.
  Future<void> _handleAuthDeepLink(Uri uri) async {
    if (!mounted) return;
    final tokenHash = uri.queryParameters['token_hash'];
    final type = uri.queryParameters['type'];
    if (tokenHash == null || type == null) return;
    final otpType = switch (type) {
      'recovery' => OtpType.recovery,
      'signup' => OtpType.signup,
      _ => null,
    };
    if (otpType == null) return;
    // Bloquear _sessionSubscription durante el proceso de recovery para evitar
    // que navegue a /app mientras verifyOTP está en curso.
    if (otpType == OtpType.recovery) {
      _handlingRecoveryLink = true;
      _recoveryMode = true;
    }
    // Capturado antes de los awaits para no cruzar contextos asíncronos.
    final messenger = _navigatorKey.currentContext != null
        ? ScaffoldMessenger.maybeOf(_navigatorKey.currentContext!)
        : null;
    try {
      await Supabase.instance.client.auth.verifyOTP(
        type: otpType,
        tokenHash: tokenHash,
      );
      if (!mounted) return;
      if (otpType == OtpType.recovery) {
        _handlingRecoveryLink = false;
        // verifyOTP con recovery puede emitir signedIn en lugar de
        // passwordRecovery según la versión del SDK. Navegar explícitamente
        // en lugar de depender del evento para garantizar el comportamiento.
        _enterRecoveryMode(force: true);
      } else if (otpType == OtpType.signup) {
        _replaceRoute('/email-verified');
      }
    } catch (_) {
      _handlingRecoveryLink = false;
      if (otpType == OtpType.recovery) _recoveryMode = false;
      if (!mounted) return;
      _replaceRoute('/login');
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'El enlace ya no es válido. Vuelve a solicitarlo '
              'e inténtalo de nuevo.',
            ),
          ),
        );
    }
  }

  late final AppDependencies _dependencies =
      widget.dependencies ??
      AppDependencies(
        initialAppearance: widget.initialLightMode
            ? AppAppearance.light
            : AppAppearance.dark,
        saveLightMode: widget.saveLightMode,
      );

  @override
  void dispose() {
    _sessionSubscription?.cancel();
    _authSubscription?.cancel();
    _authLinkSubscription?.cancel();
    _accountDeletedSubscription?.cancel();
    if (widget.dependencies == null || widget.disposeDependencies) {
      _dependencies.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      dependencies: _dependencies,
      child: AnimatedBuilder(
        animation: _dependencies.appearanceViewModel,
        builder: (context, child) {
          final mode =
              _dependencies.appearanceViewModel.appearance == AppAppearance.dark
              ? ThemeMode.dark
              : ThemeMode.light;
          return MaterialApp(
            navigatorKey: _navigatorKey,
            title: 'Nerilum',
            debugShowCheckedModeBanner: false,
            darkTheme: NerilumTheme.dark,
            themeMode: mode,
            theme: NerilumTheme.light,
            themeAnimationDuration:
                WidgetsBinding
                    .instance
                    .platformDispatcher
                    .accessibilityFeatures
                    .disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 650),
            themeAnimationCurve: Curves.easeInOutCubic,
            builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: mode == ThemeMode.dark
                    ? Brightness.light
                    : Brightness.dark,
                systemNavigationBarColor: mode == ThemeMode.dark
                    ? NerilumPalette.dark.background
                    : NerilumPalette.light.background,
                systemNavigationBarIconBrightness: mode == ThemeMode.dark
                    ? Brightness.light
                    : Brightness.dark,
              ),
              child: child!,
            ),
            initialRoute: '/splash',
            routes: {
              '/splash': (_) => const SplashScreen(),
              '/welcome': (_) => const WelcomeScreen(),
              '/login': (_) => const AuthScreen(mode: AuthMode.login),
              '/register': (_) => const AuthScreen(mode: AuthMode.register),
              '/app': (_) => const AppShell(),
              '/reset-password': (_) => const ResetPasswordView(),
              '/email-verified': (_) => const EmailVerifiedView(),
            },
          );
        },
      ),
    );
  }
}
