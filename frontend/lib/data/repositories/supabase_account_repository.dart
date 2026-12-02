import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/account.dart';
import '../../domain/repositories/account_repository.dart';
import '../datasources/supabase_account_data_source.dart';

class SupabaseAccountRepository extends AccountRepository {
  SupabaseAccountRepository(this.source);
  final SupabaseAccountDataSource source;

  @override
  bool get isDemo => false;
  @override
  bool get requiresEmailConfirmation => true;
  @override
  Account? get currentAccount => source.mapUser(source.client.auth.currentUser);
  @override
  Stream<Account?> get sessionChanges => source.sessionChanges;
  @override
  Future<Account?> restoreSession() async {
    // No esperar una petición a profiles para restaurar la identidad local.
    return currentAccount;
  }

  @override
  Future<Account?> login(String email, String password) =>
      source.login(email, password);
  @override
  Future<bool> register(String email, String password, String name) =>
      source.register(email, password, name);
  @override
  Future<void> resendConfirmation(String email) => source.resend(email);
  @override
  Future<void> resetPassword(String email, String redirectTo) =>
      source.resetPassword(email, redirectTo);
  @override
  Future<void> updatePassword(String newPassword) =>
      source.updatePassword(newPassword);
  @override
  Future<void> logout() async {
    try {
      await source.client.auth.signOut();
    } on AuthException {
      // signOut limpia primero el estado local; un fallo remoto no revierte el logout.
      if (source.client.auth.currentUser != null) {
        rethrow;
      }
    }
  }
}
