import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/web/web_auth_redirect.dart';

void main() {
  test('usa solo el origen y descarta ruta, query y fragmento', () {
    expect(
      webAuthRedirect(Uri.parse('https://nerilum.example/portal?code=1#x')),
      'https://nerilum.example/',
    );
  });

  test('conserva un puerto no estándar', () {
    expect(
      webAuthRedirect(Uri.parse('http://localhost:8080/portal?x=1')),
      'http://localhost:8080/',
    );
  });
}
