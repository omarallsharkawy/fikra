import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/product/product_preferences.dart';
import '../data/product/stt/laptop_stt_client.dart';
import 'providers.dart';

/// Riverpod [Notifier] managing the currently selected tag filter on the Notes screen.
class NotesTagFilterNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? tagId) => state = tagId;

  void clear() => state = null;
}

final notesTagFilterProvider = NotifierProvider<NotesTagFilterNotifier, String?>(NotesTagFilterNotifier.new);

/// Riverpod [Notifier] managing client-side scroll pagination batch size for large note lists.
class NotesPageLimitNotifier extends Notifier<int> {
  static const int pageSize = 20;

  @override
  int build() => pageSize;

  void loadMore() => state = state + pageSize;

  void reset() => state = pageSize;
}

final notesPageLimitProvider = NotifierProvider<NotesPageLimitNotifier, int>(NotesPageLimitNotifier.new);

/// Streams the last search query persisted in `shared_preferences`.
final lastSearchQueryProvider = StreamProvider<String>(
  (ref) => ref.watch(productPreferencesStoreProvider).watchLastSearch(),
);

class LaptopSttSettings {
  const LaptopSttSettings({
    required this.enabled,
    required this.url,
    this.lanUrl = '',
    this.token = '',
  });
  final bool enabled;
  final String url;
  final String lanUrl;
  final String token;

  bool get isLan => url.contains('192.168.') || url.contains('10.') || RegExp(r'://172\.(1[6-9]|2\d|3[0-1])\.').hasMatch(url);
}

/// Manages opt-in laptop local STT settings persisted in `shared_preferences`.
class LaptopSttSettingsNotifier extends Notifier<LaptopSttSettings> {
  @override
  LaptopSttSettings build() {
    final store = ref.watch(productPreferencesStoreProvider);
    final sub = store.watchLaptopStt().listen((next) {
      state = LaptopSttSettings(
        enabled: next.enabled,
        url: next.url,
        lanUrl: next.lanUrl,
        token: next.token,
      );
    });
    ref.onDispose(sub.cancel);
    return const LaptopSttSettings(enabled: false, url: ProductPreferencesStore.defaultLaptopSttUrl);
  }

  Future<void> setEnabled(bool enabled) async {
    state = LaptopSttSettings(enabled: enabled, url: state.url, lanUrl: state.lanUrl, token: state.token);
    await ref.read(productPreferencesStoreProvider).setLaptopStt(enabled: enabled);
  }

  Future<void> saveUrl(String url, {String? lanUrl, String? token}) async {
    final trimmed = url.trim().isEmpty ? ProductPreferencesStore.defaultLaptopSttUrl : url.trim();
    final nextLan = lanUrl?.trim() ?? state.lanUrl;
    final nextToken = token?.trim() ?? state.token;
    state = LaptopSttSettings(enabled: state.enabled, url: trimmed, lanUrl: nextLan, token: nextToken);
    await ref.read(productPreferencesStoreProvider).setLaptopStt(
      url: trimmed,
      lanUrl: nextLan,
      token: nextToken,
    );
  }

  Future<void> saveToken(String token) async {
    final nextToken = token.trim();
    state = LaptopSttSettings(enabled: state.enabled, url: state.url, lanUrl: state.lanUrl, token: nextToken);
    await ref.read(productPreferencesStoreProvider).setLaptopStt(token: nextToken);
  }
}

final laptopSttSettingsProvider = NotifierProvider<LaptopSttSettingsNotifier, LaptopSttSettings>(
  LaptopSttSettingsNotifier.new,
);

final laptopSttClientProvider = Provider<LaptopSttClient>((ref) => LaptopSttClient());
