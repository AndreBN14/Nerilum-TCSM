import '../models/account.dart';
import '../repositories/account_repository.dart';

class LoginAccount {
  const LoginAccount(this.repository);
  final AccountRepository repository;
  Future<Account?> call(String email, String password) =>
      repository.login(email.trim(), password);
}

class RegisterAccount {
  const RegisterAccount(this.repository);
  final AccountRepository repository;
  Future<bool> call(String email, String password, String name) =>
      repository.register(email.trim(), password, name.trim());
}

class LogoutAccount {
  const LogoutAccount(this.repository);
  final AccountRepository repository;
  Future<void> call() => repository.logout();
}

class CurrentAccount {
  const CurrentAccount(this.repository);
  final AccountRepository repository;
  Account? call() => repository.currentAccount;
}

class ResendConfirmation {
  const ResendConfirmation(this.repository);
  final AccountRepository repository;
  Future<void> call(String email) =>
      repository.resendConfirmation(email.trim());
}

class RequestPasswordReset {
  const RequestPasswordReset(this.repository);
  final AccountRepository repository;
  Future<void> call(String email, String redirectTo) =>
      repository.resetPassword(email.trim(), redirectTo);
}

class UpdatePassword {
  const UpdatePassword(this.repository);
  final AccountRepository repository;
  Future<void> call(String newPassword) => repository.updatePassword(newPassword);
}

/// Expone las capacidades de autenticación del repositorio sin que el
/// ViewModel deba conocer la implementación concreta.
class GetAuthCapabilities {
  const GetAuthCapabilities(this.repository);
  final AccountRepository repository;
  bool get isDemo => repository.isDemo;
  bool get requiresEmailConfirmation => repository.requiresEmailConfirmation;
}
