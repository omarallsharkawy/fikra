import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../settings_repository.dart';

/// Preference store for product mode (`connected` / `development`), persisted
/// via `shared_preferences` so theme, language, and last search survive app
/// restarts without booting Drift SQLite at cold start.
class ProductPreferencesStore {
  ProductPreferencesStore({
    Future<SharedPreferences> Function()? preferences,
    Future<Directory> Function()? directory,
  }) : _preferences = preferences ?? SharedPreferences.getInstance,
       _legacyDirectory = directory;

  static const _fileName = 'product_preferences.json';
  static const _themeKey = 'fikrah_pref_theme';
  static const _languageKey = 'fikrah_pref_language';
  static const _lastSearchKey = 'fikrah_pref_last_search';
  static const _laptopSttEnabledKey = 'fikrah_pref_laptop_stt_enabled';
  static const _laptopSttUrlKey = 'fikrah_pref_laptop_stt_url';
  static const _laptopSttLanUrlKey = 'fikrah_pref_laptop_stt_lan_url';
  static const _laptopSttTokenKey = 'fikrah_pref_laptop_stt_token';
  static const defaultLaptopSttUrl = 'http://127.0.0.1:8765';

  final Future<SharedPreferences> Function() _preferences;
  final Future<Directory> Function()? _legacyDirectory;
  final _themeController = StreamController<AppTheme>.broadcast();
  final _languageController = StreamController<AppLanguage>.broadcast();
  final _lastSearchController = StreamController<String>.broadcast();
  final _laptopSttController =
      StreamController<({bool enabled, String url, String lanUrl, String token})>.broadcast();

  AppTheme _theme = AppTheme.system;
  AppLanguage _language = AppLanguage.en;
  String _lastSearch = '';
  bool _laptopSttEnabled = false;
  String _laptopSttUrl = defaultLaptopSttUrl;
  String _laptopSttLanUrl = '';
  String _laptopSttToken = '';
  bool _loaded = false;
  bool _disposed = false;
  Future<void>? _loading;
  Future<void> _writeQueue = Future<void>.value();

  Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    try {
      if (_legacyDirectory != null) {
        final dir = await _legacyDirectory();
        final file = File(p.join(dir.path, _fileName));
        if (await file.exists()) {
          final raw = await file.readAsString();
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            _applyMap(decoded);
          }
        }
      } else {
        final prefs = await _preferences();
        final themeName = prefs.getString(_themeKey);
        if (themeName != null) {
          _theme = AppTheme.values.asNameMap()[themeName] ?? AppTheme.system;
        }
        final languageName = prefs.getString(_languageKey);
        if (languageName != null) {
          _language = AppLanguage.values.asNameMap()[languageName] ?? AppLanguage.en;
        }
        _lastSearch = prefs.getString(_lastSearchKey) ?? '';
        _laptopSttEnabled = prefs.getBool(_laptopSttEnabledKey) ?? false;
        final savedUrl = prefs.getString(_laptopSttUrlKey);
        if (savedUrl != null && savedUrl.trim().isNotEmpty) {
          _laptopSttUrl = savedUrl.trim();
        }
        _laptopSttLanUrl = prefs.getString(_laptopSttLanUrlKey)?.trim() ?? '';
        _laptopSttToken = prefs.getString(_laptopSttTokenKey)?.trim() ?? '';
      }
    } catch (_) {
      // Corrupt data or unavailable storage falls back cleanly to defaults.
    } finally {
      _loaded = true;
    }
  }

  void _applyMap(Map<String, dynamic> decoded) {
    final themeName = decoded['theme'];
    if (themeName is String) {
      _theme = AppTheme.values.asNameMap()[themeName] ?? AppTheme.system;
    }
    final languageName = decoded['language'];
    if (languageName is String) {
      _language = AppLanguage.values.asNameMap()[languageName] ?? AppLanguage.en;
    }
    final lastSearch = decoded['lastSearch'];
    if (lastSearch is String) {
      _lastSearch = lastSearch;
    }
    final sttEnabled = decoded['laptopSttEnabled'];
    if (sttEnabled is bool) {
      _laptopSttEnabled = sttEnabled;
    }
    final sttUrl = decoded['laptopSttUrl'];
    if (sttUrl is String && sttUrl.trim().isNotEmpty) {
      _laptopSttUrl = sttUrl.trim();
    }
    final sttLanUrl = decoded['laptopSttLanUrl'];
    if (sttLanUrl is String) {
      _laptopSttLanUrl = sttLanUrl.trim();
    }
    final sttToken = decoded['laptopSttToken'];
    if (sttToken is String) {
      _laptopSttToken = sttToken.trim();
    }
  }

  Stream<AppTheme> watchTheme() => Stream<AppTheme>.multi((controller) {
    StreamSubscription<AppTheme>? sub;
    var cancelled = false;
    controller.onCancel = () {
      cancelled = true;
      return sub?.cancel();
    };
    unawaited(
      _ensureLoaded().then((_) {
        if (cancelled || _disposed) {
          if (!controller.isClosed) unawaited(controller.close());
          return;
        }
        // Subscribe synchronously before emitting initial value so updates
        // committed concurrently with load completion are never missed.
        sub = _themeController.stream.listen(controller.add, onDone: controller.close);
        controller.add(_theme);
      }),
    );
  });

  Stream<AppLanguage> watchLanguage() => Stream<AppLanguage>.multi((controller) {
    StreamSubscription<AppLanguage>? sub;
    var cancelled = false;
    controller.onCancel = () {
      cancelled = true;
      return sub?.cancel();
    };
    unawaited(
      _ensureLoaded().then((_) {
        if (cancelled || _disposed) {
          if (!controller.isClosed) unawaited(controller.close());
          return;
        }
        sub = _languageController.stream.listen(controller.add, onDone: controller.close);
        controller.add(_language);
      }),
    );
  });

  Stream<String> watchLastSearch() => Stream<String>.multi((controller) {
    StreamSubscription<String>? sub;
    var cancelled = false;
    controller.onCancel = () {
      cancelled = true;
      return sub?.cancel();
    };
    unawaited(
      _ensureLoaded().then((_) {
        if (cancelled || _disposed) {
          if (!controller.isClosed) unawaited(controller.close());
          return;
        }
        sub = _lastSearchController.stream.listen(controller.add, onDone: controller.close);
        controller.add(_lastSearch);
      }),
    );
  });

  Future<String> readLastSearch() async {
    await _ensureLoaded();
    return _lastSearch;
  }

  Stream<({bool enabled, String url, String lanUrl, String token})> watchLaptopStt() =>
      Stream<({bool enabled, String url, String lanUrl, String token})>.multi((controller) {
        StreamSubscription<({bool enabled, String url, String lanUrl, String token})>? sub;
        var cancelled = false;
        controller.onCancel = () {
          cancelled = true;
          return sub?.cancel();
        };
        unawaited(
          _ensureLoaded().then((_) {
            if (cancelled || _disposed) {
              if (!controller.isClosed) unawaited(controller.close());
              return;
            }
            sub = _laptopSttController.stream.listen(controller.add, onDone: controller.close);
            controller.add((
              enabled: _laptopSttEnabled,
              url: _laptopSttUrl,
              lanUrl: _laptopSttLanUrl,
              token: _laptopSttToken,
            ));
          }),
        );
      });

  Future<({bool enabled, String url, String lanUrl, String token})> readLaptopStt() async {
    await _ensureLoaded();
    return (enabled: _laptopSttEnabled, url: _laptopSttUrl, lanUrl: _laptopSttLanUrl, token: _laptopSttToken);
  }

  Future<void> setTheme(AppTheme theme) => _commit(theme: theme);

  Future<void> setLanguage(AppLanguage language) => _commit(language: language);

  Future<void> setLastSearch(String query) => _commit(lastSearch: query.trim());

  Future<void> setLaptopStt({bool? enabled, String? url, String? lanUrl, String? token}) => _commit(
    laptopSttEnabled: enabled,
    laptopSttUrl: url == null || url.trim().isEmpty ? null : url.trim(),
    laptopSttLanUrl: lanUrl?.trim(),
    laptopSttToken: token?.trim(),
  );

  Future<void> _commit({
    AppTheme? theme,
    AppLanguage? language,
    String? lastSearch,
    bool? laptopSttEnabled,
    String? laptopSttUrl,
    String? laptopSttLanUrl,
    String? laptopSttToken,
  }) {
    final next = _writeQueue.then((_) async {
      await _ensureLoaded();
      if (_disposed) return;
      final nextTheme = theme ?? _theme;
      final nextLanguage = language ?? _language;
      final nextSearch = lastSearch ?? _lastSearch;
      final nextSttEnabled = laptopSttEnabled ?? _laptopSttEnabled;
      final nextSttUrl = laptopSttUrl ?? _laptopSttUrl;
      final nextSttLanUrl = laptopSttLanUrl ?? _laptopSttLanUrl;
      final nextSttToken = laptopSttToken ?? _laptopSttToken;
      if (_legacyDirectory != null) {
        final snapshot = jsonEncode({
          'theme': nextTheme.name,
          'language': nextLanguage.name,
          'lastSearch': nextSearch,
          'laptopSttEnabled': nextSttEnabled,
          'laptopSttUrl': nextSttUrl,
          'laptopSttLanUrl': nextSttLanUrl,
          'laptopSttToken': nextSttToken,
        });
        final dir = await _legacyDirectory();
        await dir.create(recursive: true);
        final target = File(p.join(dir.path, _fileName));
        final temp = File(p.join(dir.path, '$_fileName.tmp'));
        try {
          await temp.writeAsString(snapshot, flush: true);
          await temp.rename(target.path);
        } catch (_) {
          try {
            if (await temp.exists()) await temp.delete();
          } catch (_) {
            /* Best-effort temp cleanup on failed write. */
          }
          rethrow;
        }
      } else {
        final prefs = await _preferences();
        if (theme != null) await prefs.setString(_themeKey, nextTheme.name);
        if (language != null) await prefs.setString(_languageKey, nextLanguage.name);
        if (lastSearch != null) await prefs.setString(_lastSearchKey, nextSearch);
        if (laptopSttEnabled != null) await prefs.setBool(_laptopSttEnabledKey, nextSttEnabled);
        if (laptopSttUrl != null) await prefs.setString(_laptopSttUrlKey, nextSttUrl);
        if (laptopSttLanUrl != null) await prefs.setString(_laptopSttLanUrlKey, nextSttLanUrl);
        if (laptopSttToken != null) await prefs.setString(_laptopSttTokenKey, nextSttToken);
      }
      if (_disposed) return;
      _theme = nextTheme;
      _language = nextLanguage;
      _lastSearch = nextSearch;
      _laptopSttEnabled = nextSttEnabled;
      _laptopSttUrl = nextSttUrl;
      _laptopSttLanUrl = nextSttLanUrl;
      _laptopSttToken = nextSttToken;
      if (theme != null && !_themeController.isClosed) _themeController.add(nextTheme);
      if (language != null && !_languageController.isClosed) _languageController.add(nextLanguage);
      if (lastSearch != null && !_lastSearchController.isClosed) _lastSearchController.add(nextSearch);
      if ((laptopSttEnabled != null ||
              laptopSttUrl != null ||
              laptopSttLanUrl != null ||
              laptopSttToken != null) &&
          !_laptopSttController.isClosed) {
        _laptopSttController.add((
          enabled: nextSttEnabled,
          url: nextSttUrl,
          lanUrl: nextSttLanUrl,
          token: nextSttToken,
        ));
      }
    });
    _writeQueue = next.catchError((Object _) {});
    return next;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_themeController.close());
    unawaited(_languageController.close());
    unawaited(_lastSearchController.close());
    unawaited(_laptopSttController.close());
  }
}

/// Product-mode [SettingsRepository] adapter backed by [ProductPreferencesStore].
/// Only appearance and language are active in product mode; legacy local-demo
/// voice/DB operations are no-ops/unsupported.
class ProductPreferencesRepository implements SettingsRepository {
  ProductPreferencesRepository(this.store);

  final ProductPreferencesStore store;

  @override
  Stream<AppTheme> watchTheme() => store.watchTheme();

  @override
  Future<void> setTheme(AppTheme theme) => store.setTheme(theme);

  @override
  Stream<AppLanguage> watchLanguage() => store.watchLanguage();

  @override
  Future<void> setLanguage(AppLanguage language) => store.setLanguage(language);

  @override
  Future<({String? modelName, String? language})> readVoiceTextChoices() async => (modelName: null, language: null);

  @override
  Future<bool> readAutoTranscribe() async => false;

  @override
  Future<void> setAutoTranscribe(bool enabled) async {}

  @override
  Future<void> setVoiceTextModel(String modelName) async {}

  @override
  Future<void> setVoiceTextLanguage(String language) async {}

  @override
  Future<bool> readTranscriptionNotificationsAsked() async => false;

  @override
  Future<void> markTranscriptionNotificationsAsked() async {}

  @override
  Future<void> wipeAllData() async {}
}
