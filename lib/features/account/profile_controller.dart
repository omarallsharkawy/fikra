import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';

import '../../data/product/local_ui_store.dart';
import '../../data/product/models.dart';

/// Persists display name updates to the backend when [onSaveServerName] is
/// wired (`PATCH /v1/auth/me`) and mirrors them in [LocalUiStore].
class ProfileController extends ChangeNotifier {
  ProfileController(this.store, {this.onSaveServerName, this.onUnauthorized});
  final LocalUiStore store;
  final Future<Account> Function(String accountId, String name)? onSaveServerName;
  final VoidCallback? onUnauthorized;
  String? accountId, name;
  bool loading = false, promptSeen = false, busy = false;
  ProductFailure? failure;
  int _epoch = 0;
  bool _disposed = false;
  static bool validName(String value) => value.trim().isNotEmpty && value.trim().characters.length <= 40;
  static String? sanitizeServerName(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.characters.length <= 120 ? trimmed : trimmed.characters.take(120).toString().trim();
  }
  String get initial => name == null || name!.isEmpty ? 'F' : name!.characters.first.toUpperCase();
  bool get needsNamePrompt => !loading && !promptSeen && name == null && accountId != null;
  void clearFailure() {
    if (failure == null) return;
    failure = null;
    _emit();
  }
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  bool _valid(int ticket) => !_disposed && ticket == _epoch;

  Future<void> bind(String? id, String email, {String? serverName}) async {
    final ticket = ++_epoch;
    accountId = id;
    name = null;
    promptSeen = false;
    loading = id != null;
    busy = false;
    failure = null;
    _emit();
    if (id == null) return;
    try {
      final record = await store.read('account:$id');
      final pending = await store.read('registration:${email.trim().toLowerCase()}');
      if (!_valid(ticket)) return;
      final saved = record['display_name'], staged = pending['display_name'];
      var resolved = saved is String ? sanitizeServerName(saved) : null;
      resolved ??= sanitizeServerName(serverName);
      if (resolved == null && staged is String && validName(staged)) {
        resolved = staged.trim();
        await store.update('account:$id', (r) => r['display_name'] = resolved);
        await store.delete('registration:${email.trim().toLowerCase()}');
      }
      if (!_valid(ticket)) return;
      name = resolved;
      promptSeen = record['name_prompt_seen'] == true || resolved != null;
    } catch (_) {
      if (_valid(ticket)) failure = const ProductFailure(FailureKind.unavailable);
    } finally {
      if (_valid(ticket)) {
        loading = false;
        _emit();
      }
    }
  }

  Future<bool> stageRegistration(String email, String value) async {
    if (!validName(value)) return false;
    try {
      await store.update('registration:${email.trim().toLowerCase()}', (r) => r['display_name'] = value.trim());
      return true;
    } catch (_) {
      if (!_disposed) {
        failure = const ProductFailure(FailureKind.unavailable);
        _emit();
      }
      return false;
    }
  }

  Future<bool> setName(String value) async {
    final id = accountId, ticket = _epoch;
    if (id == null || busy || !validName(value)) return false;
    busy = true;
    failure = null;
    _emit();
    try {
      var savedName = value.trim();
      final saveRemote = onSaveServerName;
      if (saveRemote != null) {
        final updated = await saveRemote(id, savedName);
        if (!_valid(ticket)) return false;
        savedName = sanitizeServerName(updated.name) ?? savedName;
      }
      await store.update('account:$id', (r) {
        r['display_name'] = savedName;
        r['name_prompt_seen'] = true;
      });
      if (!_valid(ticket)) return false;
      name = savedName;
      promptSeen = true;
      return true;
    } catch (error) {
      if (_valid(ticket)) {
        final mapped = ProductFailure.from(error);
        failure = mapped;
        if (mapped.kind == FailureKind.unauthorized) onUnauthorized?.call();
      }
      return false;
    } finally {
      if (_valid(ticket)) {
        busy = false;
        _emit();
      }
    }
  }

  Future<bool> claimNamePrompt() async {
    final id = accountId;
    if (!needsNamePrompt || id == null) return false;
    promptSeen = true;
    _emit();
    try {
      await store.update('account:$id', (r) => r['name_prompt_seen'] = true);
    } catch (_) {
      /* No repeated prompts this session. */
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    super.dispose();
  }
}
