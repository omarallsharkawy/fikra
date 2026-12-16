import 'package:flutter_riverpod/flutter_riverpod.dart';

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
