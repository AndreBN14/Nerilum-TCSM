import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Escucha el stream SSE de `/auth/me/events` del backend.
///
/// Emite `true` cuando llega el evento `account_deleted`. El resto de
/// eventos (keepalive u otros) se ignoran.
///
/// Uso:
/// ```dart
/// final source = HttpAccountEventsDataSource(
///   baseUri: apiConfig.baseUri,
///   accessToken: () async => supabaseClient.auth.currentSession?.accessToken,
/// );
/// source.deletedEvents.listen((_) => /* cerrar sesión */);
/// // Al cerrar sesión o destruir el widget raíz:
/// await source.dispose();
/// ```
class HttpAccountEventsDataSource {
  HttpAccountEventsDataSource({
    required this.baseUri,
    required this.accessToken,
    http.Client? client,
    this.reconnectDelay = const Duration(seconds: 5),
  }) : _client = client ?? http.Client();

  final Uri baseUri;
  final Future<String?> Function() accessToken;
  final Duration reconnectDelay;
  final http.Client _client;

  final _controller = StreamController<bool>.broadcast();

  /// Stream que emite `true` cada vez que llega `event: account_deleted`.
  Stream<bool> get deletedEvents => _controller.stream;

  StreamSubscription<String>? _lineSub;
  bool _disposed = false;

  /// Inicia la escucha SSE. Llama a esto después de que el usuario inicia
  /// sesión. Se reconecta automáticamente si la conexión se interrumpe
  /// (por ejemplo, la app vuelve al primer plano sin conexión).
  void start() {
    if (_disposed) return;
    _connect();
  }

  Future<void> _connect() async {
    if (_disposed) return;

    String? token;
    try {
      token = await accessToken();
    } catch (_) {
      token = null;
    }

    if (token == null || token.isEmpty || _disposed) {
      // Sin token no tiene sentido conectar; se reintentará cuando el
      // llamador invoque start() de nuevo (por ejemplo, al volver al
      // primer plano).
      return;
    }

    final uri = baseUri.resolve('auth/me/events');
    final request = http.Request('GET', uri);
    request.headers['Authorization'] = 'Bearer $token';
    request.headers['Accept'] = 'text/event-stream';
    request.headers['Cache-Control'] = 'no-cache';

    http.StreamedResponse response;
    try {
      response = await _client.send(request);
    } catch (_) {
      // Error de red: reintenta después del delay.
      if (!_disposed) {
        await Future<void>.delayed(reconnectDelay);
        _connect();
      }
      return;
    }

    if (response.statusCode != 200) {
      // 401/403: el token expiró o la cuenta ya no existe; no reconectar.
      if (response.statusCode == 401 || response.statusCode == 403) return;
      // Otro error temporal: reintenta.
      if (!_disposed) {
        await Future<void>.delayed(reconnectDelay);
        _connect();
      }
      return;
    }

    // Lee el stream línea a línea para parsear el protocolo SSE.
    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());

    _lineSub = lines.listen(
      (line) {
        if (line.startsWith('event:')) {
          final eventName = line.substring(6).trim();
          if (eventName == 'account_deleted' && !_disposed) {
            _controller.add(true);
          }
        }
      },
      onDone: () {
        // La conexión se cerró (el backend terminó el stream o la red cayó).
        // Reconecta automáticamente a menos que ya hayamos recibido
        // account_deleted (en ese caso dispose() habrá sido llamado).
        if (!_disposed) {
          Future<void>.delayed(reconnectDelay).then((_) {
            if (!_disposed) _connect();
          });
        }
      },
      onError: (_) {
        if (!_disposed) {
          Future<void>.delayed(reconnectDelay).then((_) {
            if (!_disposed) _connect();
          });
        }
      },
      cancelOnError: true,
    );
  }

  Future<void> dispose() async {
    _disposed = true;
    await _lineSub?.cancel();
    _lineSub = null;
    await _controller.close();
  }
}
