import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/utils/recovery_session.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _tokenWithAmr(List<Map<String, dynamic>> amr) {
  final header = base64Url.encode(
    utf8.encode(jsonEncode({'alg': 'none', 'typ': 'JWT'})),
  );
  final payload = base64Url.encode(utf8.encode(jsonEncode({'amr': amr})));
  return '$header.$payload.firma';
}

Session _session(List<Map<String, dynamic>> amr) {
  return Session(
    accessToken: _tokenWithAmr(amr),
    tokenType: 'bearer',
    user: const User(
      id: 'usuario',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      createdAt: '',
    ),
  );
}

void main() {
  test('detecta recuperación en la entrada amr más reciente', () {
    expect(
      isRecoverySession(
        _session([
          {'method': 'password', 'timestamp': 100},
          {'method': 'recovery', 'timestamp': 200},
        ]),
      ),
      isTrue,
    );
  });

  test('ignora una recuperación antigua si después hubo otro método', () {
    expect(
      isRecoverySession(
        _session([
          {'method': 'recovery', 'timestamp': 100},
          {'method': 'password', 'timestamp': 200},
        ]),
      ),
      isFalse,
    );
  });

  test('sin amr no es una sesión de recuperación', () {
    final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'none'})));
    final payload = base64Url.encode(utf8.encode(jsonEncode({'sub': 'u'})));
    final session = Session(
      accessToken: '$header.$payload.firma',
      tokenType: 'bearer',
      user: const User(
        id: 'usuario',
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        createdAt: '',
      ),
    );
    expect(isRecoverySession(session), isFalse);
  });

  test('un token malformado no lanza excepción', () {
    final session = Session(
      accessToken: 'no-es-un-jwt',
      tokenType: 'bearer',
      user: const User(
        id: 'usuario',
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        createdAt: '',
      ),
    );
    expect(isRecoverySession(session), isFalse);
  });
}
