import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/auth_repository.dart';
import '../../data/supabase_auth_repository.dart';
import '../../data/biometric_unlock.dart';
import '../../data/device_lock_store.dart';
import '../../domain/auth_models.dart';
import 'auth_providers.dart';
import 'auth_state.dart';

class AuthNotifier extends Notifier<AuthState> {
  AuthNotifier({this.initialStage, this.initialPhone, this.initialFirstName});

  /// Tests start already unlocked.
  final AuthStage? initialStage;
  final String? initialPhone;
  final String? initialFirstName;

  DeviceLock? _cachedLock;
  String? _pin;

  DeviceLockStore get _lockStore => ref.read(deviceLockStoreProvider);
  BiometricUnlock get _biometrics => ref.read(biometricUnlockProvider);
  AuthRepository get _repository => ref.read(authRepositoryProvider);

  @override
  AuthState build() {
    final restored = ref.watch(restoredDeviceProvider);

    _lockStore.read().then((l) {
      if (l != null) _cachedLock = l;
    });

    if (initialStage != null) {
      return AuthState(
        stage: initialStage!,
        phone: initialPhone ?? restored.phone,
        firstName: initialFirstName ?? restored.firstName,
        biometricLabel: restored.biometricLabel,
        biometricsEnabled: restored.biometricsEnabled,
      );
    }

    if (restored.canUnlockWithPin) {
      return AuthState(
        stage: AuthStage.locked,
        phone: restored.phone,
        firstName: restored.firstName,
        biometricLabel: restored.biometricLabel,
        biometricsEnabled: restored.biometricsEnabled,
        failedPinAttempts: restored.failedAttempts,
        isTemporaryPin: restored.isTemporary,
      );
    }

    return AuthState(stage: AuthStage.signedOut, phone: restored.phone);
  }

  Future<void> signIn({required String phone, required String password}) async {
    if (state.isBusy) return;
    final normalized = normalizeKenyanPhone(phone);
    if (normalized == null) {
      state = state.copyWith(
        errorText: () =>
            'Enter a valid 10-digit mobile number starting with 07 or 01',
      );
      return;
    }
    if (password.isEmpty) {
      state = state.copyWith(errorText: () => 'Enter your 4-digit PIN');
      return;
    }

    state = state.copyWith(isBusy: true, errorText: () => null);
    final outcome = await _repository.signIn(
      phone: normalized,
      password: password,
    );
    if (!ref.mounted) return;

    if (outcome == SignInOutcome.success) {
      final isTemporary = _repository.isCurrentUserTemporary;
      // The tenant's own PIN (already their password): straight in. A PIN
      // from the manager is temporary, so they choose their own first.
      if (password.trim().length == 4 && !isTemporary) {
        final pin = password.trim();
        _pin = pin;
        final userId = _repository.currentUserId ?? 'user-$normalized';
        final lock = DeviceLock.create(
          userId: userId,
          phone: normalized,
          pin: pin,
          firstName: state.firstName,
          isTemporary: isTemporary,
        );
        _cachedLock = lock;
        _lockStore.write(lock);
        await _checkBiometricsAfterPin(
          phone: normalized,
          firstName: state.firstName,
          isTemporary: isTemporary,
        );
        return;
      }
      state = AuthState(
        stage: AuthStage.createPin,
        phone: normalized,
        isTemporaryPin: isTemporary,
      );
      return;
    }

    state = switch (outcome) {
      SignInOutcome.invalidCredentials => state.copyWith(
        isBusy: false,
        errorText: () => 'That phone number and PIN don\'t match',
      ),
      SignInOutcome.oneTimePasswordExpired => state.copyWith(
        isBusy: false,
        errorText: () =>
            'That PIN has expired. Ask your property manager for a new one.',
      ),
      SignInOutcome.networkError => state.copyWith(
        isBusy: false,
        errorText: () =>
            'Couldn\'t reach Makazi. Check your connection and try again.',
      ),
      SignInOutcome.success => state,
    };
  }

  /// Returns false (with errorText set) when the PIN is too easy to guess.
  bool checkNewPin(String pin) {
    final problem = pinProblem(pin);
    state = state.copyWith(errorText: () => problem);
    return problem == null;
  }

  Future<void> createPin({
    required String pin,
    required String confirmation,
  }) async {
    if (state.stage != AuthStage.createPin || state.isBusy) return;
    if (!checkNewPin(pin)) return;
    if (pin != confirmation) {
      state = state.copyWith(
        errorText: () => 'The PINs didn\'t match. Try again.',
      );
      return;
    }

    // The PIN is the account's password from now on, so signing in again
    // (new phone, expired session) works with the same four digits. Saving
    // it also clears the manager's temporary PIN and its 72-hour expiry.
    state = state.copyWith(isBusy: true, errorText: () => null);
    try {
      await _repository.changePassword(newPassword: pin);
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isBusy: false,
        errorText: () =>
            'Couldn\'t save your PIN. Check your connection and try again.',
      );
      return;
    }
    if (!ref.mounted) return;

    _pin = pin;
    final phone = state.phone ?? '';
    final userId = _repository.currentUserId ?? 'user-$phone';
    final firstName = state.firstName;

    final lock = DeviceLock.create(
      userId: userId,
      phone: phone,
      pin: pin,
      firstName: firstName,
    );
    _cachedLock = lock;
    _lockStore.write(lock);

    if (_biometrics is NoBiometricUnlock) {
      state = AuthState(
        stage: AuthStage.unlocked,
        phone: phone,
        firstName: firstName,
      );
      return;
    }

    _checkBiometricsAfterPin(phone: phone, firstName: firstName);
  }

  /// Allows an authenticated tenant to change their 4-digit PIN on the app.
  /// If [currentPin] is provided, verifies that it matches the stored lock.
  /// Returns null on success, or a human-friendly error string.
  Future<String?> changePin({
    String? currentPin,
    required String newPin,
    required String confirmation,
  }) async {
    final lock = _cachedLock ?? await _lockStore.read();
    if (currentPin != null && currentPin.isNotEmpty) {
      if (lock != null && !lock.matches(currentPin)) {
        return 'Current PIN is incorrect';
      }
    }

    final problem = pinProblem(newPin);
    if (problem != null) return problem;

    if (newPin != confirmation) {
      return 'The new PINs don\'t match';
    }

    try {
      await _repository.changePassword(newPassword: newPin);
    } catch (_) {
      return 'Could not update PIN on server. Check your connection.';
    }

    _pin = newPin;
    final phone = state.phone ?? lock?.phone ?? '';
    final userId = _repository.currentUserId ?? lock?.userId ?? 'user-$phone';
    final updatedLock = DeviceLock.create(
      userId: userId,
      phone: phone,
      pin: newPin,
      firstName: state.firstName ?? lock?.firstName,
      isTemporary: false,
    ).copyWith(biometricsEnabled: lock?.biometricsEnabled ?? false);
    _cachedLock = updatedLock;
    await _lockStore.write(updatedLock);
    state = state.copyWith(isTemporaryPin: false);
    return null;
  }

  Future<void> _checkBiometricsAfterPin({
    required String phone,
    String? firstName,
    bool isTemporary = false,
  }) async {
    final bioLabel = await _biometrics.availableLabel();
    if (!ref.mounted) return;

    if (bioLabel != null) {
      state = state.copyWith(
        stage: AuthStage.enableBiometrics,
        isBusy: false,
        firstName: firstName,
        biometricLabel: () => bioLabel,
        errorText: () => null,
        isTemporaryPin: isTemporary,
      );
    } else {
      state = AuthState(
        stage: AuthStage.unlocked,
        phone: phone,
        firstName: firstName,
        isTemporaryPin: isTemporary,
      );
    }
  }

  Future<void> enableBiometrics() async {
    if (state.stage != AuthStage.enableBiometrics) return;
    final label = state.biometricLabel ?? 'biometrics';
    final ok = await _biometrics.authenticate('Enable $label for quick unlock');
    if (!ref.mounted) return;
    if (ok) {
      await _updateBiometricsEnabled(true);
    }
    state = AuthState(
      stage: AuthStage.unlocked,
      phone: state.phone,
      firstName: state.firstName,
      biometricLabel: state.biometricLabel,
      biometricsEnabled: ok,
      isTemporaryPin: state.isTemporaryPin,
    );
  }

  Future<void> skipBiometrics() async {
    if (state.stage != AuthStage.enableBiometrics) return;
    await _updateBiometricsEnabled(false);
    if (!ref.mounted) return;
    state = AuthState(
      stage: AuthStage.unlocked,
      phone: state.phone,
      firstName: state.firstName,
      biometricLabel: state.biometricLabel,
      biometricsEnabled: false,
      isTemporaryPin: state.isTemporaryPin,
    );
  }

  Future<bool> toggleBiometrics(bool enable) async {
    if (enable) {
      final label =
          state.biometricLabel ??
          await _biometrics.availableLabel() ??
          'biometrics';
      final ok = await _biometrics.authenticate('Enable $label for Makazi');
      if (ok) {
        await _updateBiometricsEnabled(true);
        state = state.copyWith(
          biometricsEnabled: true,
          biometricLabel: () => label,
        );
        return true;
      }
      return false;
    } else {
      await _updateBiometricsEnabled(false);
      state = state.copyWith(biometricsEnabled: false);
      return true;
    }
  }

  Future<void> _updateBiometricsEnabled(bool enabled) async {
    final lock = _cachedLock ?? await _lockStore.read();
    if (lock != null) {
      final updated = lock.copyWith(biometricsEnabled: enabled);
      _cachedLock = updated;
      await _lockStore.write(updated);
    }
  }

  void clearError() {
    if (state.errorText != null) state = state.copyWith(errorText: () => null);
  }

  Future<void> unlock(String pin) async {
    if (state.stage != AuthStage.locked) return;
    var lock = _cachedLock;
    if (lock == null) {
      lock = await _lockStore.read();
      if (lock != null) _cachedLock = lock;
    }
    final matches = lock != null ? lock.matches(pin) : (pin == _pin);

    if (matches) {
      if (lock != null && lock.failedAttempts > 0) {
        final resetLock = lock.copyWith(failedAttempts: 0);
        _cachedLock = resetLock;
        _lockStore.write(resetLock);
      }
      state = AuthState(
        stage: AuthStage.unlocked,
        phone: state.phone ?? lock?.phone,
        firstName: state.firstName ?? lock?.firstName,
        isTemporaryPin: lock?.isTemporary ?? state.isTemporaryPin,
      );
      return;
    }

    final failed = state.failedPinAttempts + 1;
    if (lock != null) {
      final updated = lock.copyWith(failedAttempts: failed);
      _cachedLock = updated;
      _lockStore.write(updated);
    }

    if (failed >= kMaxPinAttempts) {
      _endSession(
        'Too many wrong PINs. Sign in with your password to set a new one.',
      );
      return;
    }

    final left = kMaxPinAttempts - failed;
    state = state.copyWith(
      failedPinAttempts: failed,
      errorText: () => 'Wrong PIN. $left ${left == 1 ? 'try' : 'tries'} left.',
    );
  }

  Future<void> unlockWithBiometrics() async {
    if (state.stage != AuthStage.locked) return;
    final label = state.biometricLabel ?? 'biometrics';
    final ok = await _biometrics.authenticate('Unlock Makazi with $label');
    if (!ref.mounted) return;
    if (ok) {
      await _updateBiometricsEnabled(true);
      if (_cachedLock != null && _cachedLock!.failedAttempts > 0) {
        final resetLock = _cachedLock!.copyWith(failedAttempts: 0);
        _cachedLock = resetLock;
        _lockStore.write(resetLock);
      }
      state = AuthState(
        stage: AuthStage.unlocked,
        phone: state.phone ?? _cachedLock?.phone,
        firstName: state.firstName ?? _cachedLock?.firstName,
        isTemporaryPin: _cachedLock?.isTemporary ?? state.isTemporaryPin,
        biometricLabel: state.biometricLabel,
        biometricsEnabled: true,
      );
    }
  }

  /// Called when the app has been in the background for a while.
  void lock() {
    if (state.stage != AuthStage.unlocked) return;
    state = AuthState(
      stage: AuthStage.locked,
      phone: state.phone,
      firstName: state.firstName,
      biometricLabel: state.biometricLabel,
      biometricsEnabled: state.biometricsEnabled,
      isTemporaryPin: state.isTemporaryPin,
    );
  }

  void forgotPin() {
    _lockStore.clear();
    _cachedLock = null;
    _pin = null;
    _endSession('Sign in with your password to set a new PIN.');
  }

  Future<void> signOut() async {
    await _lockStore.clear();
    _cachedLock = null;
    _pin = null;
    await _repository.signOut();
    if (!ref.mounted) return;
    state = AuthState(stage: AuthStage.signedOut, phone: state.phone);
  }

  Future<void> forceSignOut({
    String message = 'Your login details were updated. Sign in again.',
  }) async {
    await _lockStore.clear();
    _cachedLock = null;
    _pin = null;
    await _repository.signOut();
    if (!ref.mounted) return;
    state = AuthState(
      stage: AuthStage.signedOut,
      phone: state.phone,
      errorText: message,
    );
  }

  Future<void> checkSessionValidity() async {
    final repo = _repository;
    if (repo is SupabaseAuthRepository && await repo.hasCredentialsChanged()) {
      await forceSignOut();
    }
  }

  void _endSession(String message) {
    _lockStore.clear();
    _cachedLock = null;
    _pin = null;
    _repository.signOut();
    state = AuthState(
      stage: AuthStage.signedOut,
      phone: state.phone,
      errorText: message,
    );
  }
}
