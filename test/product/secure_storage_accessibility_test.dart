import 'package:fikra/app/product_runtime.dart';
import 'package:fikra/app/providers.dart';
import 'package:fikra/data/product/local_ui_store.dart';
import 'package:fikra/data/product/models.dart';
import 'package:fikra/data/product/secure_attempt_store.dart';
import 'package:fikra/data/product/secure_session_vault.dart';
import 'package:fikra/data/secure_storage.dart';
import 'package:fikra/data/transcription/service_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordedWrite {
  const _RecordedWrite({required this.key, required this.options});

  final String key;
  final Map<String, String> options;
}

class _RecordingSecureStoragePlatform extends FlutterSecureStoragePlatform {
  final writes = <_RecordedWrite>[];
  final _store = <String, String>{};

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async {
    writes.add(_RecordedWrite(key: key, options: Map<String, String>.unmodifiable(options)));
    _store[key] = value;
  }

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async => _store[key];

  @override
  Future<bool> containsKey({required String key, required Map<String, String> options}) async => _store.containsKey(key);

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {
    _store.remove(key);
  }

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) async => Map<String, String>.from(_store);

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    _store.clear();
  }
}

void main() {
  const deviceOnlyLevels = {'unlocked_this_device', 'first_unlock_this_device', 'passcode'};

  test('all four secure storage wrappers use device-only iOS Keychain accessibility on write', () async {
    final previousPlatform = FlutterSecureStoragePlatform.instance;
    final previousTargetPlatform = debugDefaultTargetPlatformOverride;
    final recorder = _RecordingSecureStoragePlatform();

    addTearDown(() {
      FlutterSecureStoragePlatform.instance = previousPlatform;
      debugDefaultTargetPlatformOverride = previousTargetPlatform;
    });

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    FlutterSecureStoragePlatform.instance = recorder;

    await const SecureSessionVault().replace(
      TokenPair(
        access: 'inert-access-marker',
        refresh: 'inert-refresh-marker',
        expiresAt: DateTime.utc(2030, 1, 1),
      ),
    );
    await SecureAttemptStore(namespace: 'https://example.invalid').write(
      const CreateAttempt(
        accountId: 'inert-account',
        projectId: 'inert-project',
        key: 'inert-key',
        content: 'inert-content',
        title: 'inert-title',
      ),
    );
    await const SecureServiceKeys().write('inert-slot', 'inert-api-key-marker');
    await SecureLocalUiStore(origin: 'https://example.invalid').writeValue('inert-record', '{"marker":true}');

    expect(recorder.writes, hasLength(4));
    for (final entry in recorder.writes) {
      expect(
        entry.options['accessibility'],
        'unlocked_this_device',
        reason: 'Key ${entry.key} must use unlocked_this_device on iOS',
      );
      expect(
        deviceOnlyLevels,
        contains(entry.options['accessibility']),
        reason: 'Key ${entry.key} must use a device-only iOS Keychain accessibility level',
      );
      expect(
        entry.options['synchronizable'],
        'false',
        reason: 'Key ${entry.key} must disable iCloud Keychain synchronization',
      );
    }
  });

  test('connected providers inherit the shared device-bound secure storage configuration', () {
    final container = ProviderContainer(
      overrides: [appModeProvider.overrideWithValue(AppMode.connected)],
    );
    addTearDown(container.dispose);

    final vault = container.read(productVaultProvider) as SecureSessionVault;
    final attempts = container.read(productAttemptsProvider) as SecureAttemptStore;
    final localUi = container.read(productLocalUiProvider) as SecureLocalUiStore;
    final serviceKeys = container.read(serviceKeysProvider) as SecureServiceKeys;

    for (final storage in [vault.storage, attempts.storage, localUi.storage, serviceKeys.storage]) {
      expect(identical(storage, deviceBoundSecureStorage), isTrue);
      expect(storage.iOptions.accessibility, KeychainAccessibility.unlocked_this_device);
      expect(storage.iOptions.synchronizable, isFalse);
      expect(storage.aOptions, AndroidOptions.defaultOptions);
    }
  });
}
