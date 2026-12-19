import 'package:dio/dio.dart';
import 'package:fikra/app/product_state_providers.dart';
import 'package:fikra/core/theme/product_theme.dart';
import 'package:fikra/core/widgets/redesign_widgets.dart';
import 'package:fikra/data/product/api/api_client.dart';
import 'package:fikra/data/product/models.dart';
import 'package:fikra/data/product/product_preferences.dart';
import 'package:fikra/data/settings_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Core requirement: DioException mapping', () {
    final requestOptions = RequestOptions(path: '/v1/projects');

    test('maps connectionError, timeouts, TLS, cancel, and badResponse cleanly', () {
      expect(
        ApiClient.fromDioException(
          DioException(requestOptions: requestOptions, type: DioExceptionType.connectionError),
        ).cause,
        FailureCause.connection,
      );
      expect(
        ApiClient.fromDioException(
          DioException(requestOptions: requestOptions, type: DioExceptionType.connectionTimeout),
        ).cause,
        FailureCause.timeout,
      );
      expect(
        ApiClient.fromDioException(
          DioException(requestOptions: requestOptions, type: DioExceptionType.receiveTimeout),
        ).cause,
        FailureCause.timeout,
      );
      expect(
        ApiClient.fromDioException(
          DioException(requestOptions: requestOptions, type: DioExceptionType.badCertificate),
        ).cause,
        FailureCause.secureConnection,
      );
      expect(
        ApiClient.fromDioException(
          DioException(requestOptions: requestOptions, type: DioExceptionType.cancel),
        ).kind,
        FailureKind.uncertain,
      );
      final serverErr = ApiClient.fromDioException(
        DioException(
          requestOptions: requestOptions,
          type: DioExceptionType.badResponse,
          response: Response<dynamic>(requestOptions: requestOptions, statusCode: 503),
        ),
      );
      expect(serverErr.kind, FailureKind.unavailable);
      expect(serverErr.status, 503);
    });
  });

  group('Core requirement: Model.fromJson factories', () {
    test('parses Account, KnowledgeProject, KnowledgeNote, and KnowledgeGraph from JSON', () {
      final account = Account.fromJson({
        'id': 'acc-1',
        'email': 'team@fikraa.tech',
        'email_verified': true,
        'name': 'Fikrah Team',
      });
      expect(account.id, 'acc-1');
      expect(account.emailVerified, isTrue);

      final project = KnowledgeProject.fromJson({
        'id': 'proj-1',
        'name': 'General',
        'is_general': true,
        'created_at': '2026-12-01T10:00:00Z',
      });
      expect(project.isGeneral, isTrue);

      final note = KnowledgeNote.fromJson({
        'id': 'note-1',
        'project_id': 'proj-1',
        'title': 'Architecture',
        'content': 'Riverpod + Dio + GoRouter',
        'concepts': ['riverpod', 'dio'],
        'refinement_proposal': null,
        'revision': 2,
        'processing_generation': 1,
        'processing_status': 'completed',
        'created_at': '2026-12-01T10:00:00Z',
        'updated_at': '2026-12-01T10:05:00Z',
        'is_favorite': true,
      });
      expect(note.concepts, ['riverpod', 'dio']);
      expect(note.isFavorite, isTrue);
      expect(note.processing, ProcessingState.completed);

      final graph = KnowledgeGraph.fromJson({
        'nodes': [
          {
            'id': 'note-1',
            'title': 'Architecture',
            'concepts': ['dio'],
            'updated_at': '2026-12-01T10:05:00Z',
          },
        ],
        'edges': [
          {
            'source_note_id': 'note-1',
            'target_note_id': 'note-2',
            'shared_concepts': ['dio'],
          },
        ],
      });
      expect(graph.nodes, hasLength(1));
      expect(graph.edges.single.sharedConcepts, ['dio']);
    });
  });

  group('Core requirement: shared_preferences persistence', () {
    test('persists theme, language, and last search across fresh store instances', () async {
      SharedPreferences.setMockInitialValues({});

      final store1 = ProductPreferencesStore();
      expect(await store1.watchTheme().first, AppTheme.system);
      expect(await store1.watchLanguage().first, AppLanguage.en);
      expect(await store1.readLastSearch(), '');

      await store1.setTheme(AppTheme.dark);
      await store1.setLanguage(AppLanguage.ar);
      await store1.setLastSearch('flutter dio');
      store1.dispose();

      // Simulate app restart with a brand new store reading SharedPreferences.
      final store2 = ProductPreferencesStore();
      expect(await store2.watchTheme().first, AppTheme.dark);
      expect(await store2.watchLanguage().first, AppLanguage.ar);
      expect(await store2.readLastSearch(), 'flutter dio');
      store2.dispose();
    });
  });

  group('Core requirement: Riverpod NotifierProvider & Image.asset logo', () {
    test('NotesTagFilterNotifier and NotesPageLimitNotifier update state cleanly', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(notesTagFilterProvider), isNull);
      container.read(notesTagFilterProvider.notifier).select('tag-ideas');
      expect(container.read(notesTagFilterProvider), 'tag-ideas');
      container.read(notesTagFilterProvider.notifier).clear();
      expect(container.read(notesTagFilterProvider), isNull);

      expect(container.read(notesPageLimitProvider), NotesPageLimitNotifier.pageSize);
      container.read(notesPageLimitProvider.notifier).loadMore();
      expect(container.read(notesPageLimitProvider), NotesPageLimitNotifier.pageSize * 2);
      container.read(notesPageLimitProvider.notifier).reset();
      expect(container.read(notesPageLimitProvider), NotesPageLimitNotifier.pageSize);
    });

    testWidgets('RdLogo renders local Image.asset in light and dark themes', (tester) async {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildProductTheme(brightness),
            home: const Scaffold(body: Center(child: RdLogo())),
          ),
        );
        await tester.pumpAndSettle();
        final img = tester.widget<Image>(find.byType(Image));
        expect(img.image, isA<AssetImage>());
        final asset = img.image as AssetImage;
        expect(
          asset.assetName,
          brightness == Brightness.dark
              ? 'assets/icons/fikrah-icon-dark-mode.png'
              : 'assets/icons/fikrah-icon-light-mode.png',
        );
      }
    });
  });
}
