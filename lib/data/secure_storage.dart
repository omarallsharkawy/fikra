import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Shared device-bound secure storage configuration.
///
/// Restricts iOS Keychain items to `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`
/// with iCloud Keychain sync disabled (`synchronizable: false`), matching
/// Android's device-bound backup exclusion policy.
const FlutterSecureStorage deviceBoundSecureStorage = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.unlocked_this_device,
    synchronizable: false,
  ),
);
