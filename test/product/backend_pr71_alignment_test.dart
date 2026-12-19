import 'dart:convert';

import 'package:fikra/data/product/api/api_auth.dart';
import 'package:fikra/data/product/api/api_client.dart';
import 'package:fikra/data/product/api/api_knowledge.dart';
import 'package:fikra/data/product/development/development_auth.dart';
import 'package:fikra/data/product/local_ui_store.dart';
import 'package:fikra/data/product/models.dart';
import 'package:fikra/data/product/repositories.dart';
import 'package:fikra/features/account/profile_controller.dart';
import 'package:fikra/features/account/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTransport implements ApiTransport {
  _FakeTransport(this.handler);
  final ApiResponse Function(String method, Uri uri, Map<String, String> headers, ApiBody? body) handler;

  @override
  Future<ApiResponse> send(
    String method,
    Uri uri,
    Map<String, String> headers,
    ApiBody? body,
    ApiCancellation cancel,
  ) async => handler(method, uri, headers, body);
}

ApiResponse _jsonResponse(Object payload, {int status = 200, Map<String, String> headers = const {}}) {
  final bytes = utf8.encode(jsonEncode(payload));
  return ApiResponse(status, {'content-type': 'application/json', ...headers}, Stream.value(bytes), () {});
}

class _StubAuthRepo implements AuthRepository {
  @override
  bool get isDevelopment => false;
  @override
  Future<void> confirmRecovery(String token, String password, {required String email}) => throw UnimplementedError();
  @override
  Future<Account> currentAccount(TokenPair tokens) => throw UnimplementedError();
  @override
  Future<SessionGrant> exchangeGoogleIdToken(String idToken, {String? name}) => throw UnimplementedError();
  @override
  Future<SessionGrant> login(String email, String password) async => SessionGrant(
    const Account(id: 'u1', email: 'omar@fikraa.tech', emailVerified: true, name: 'Omar'),
    tokens: TokenPair(access: 'tok', refresh: 'ref', expiresAt: DateTime.now().add(const Duration(hours: 1))),
  );
  @override
  Future<bool> logout(TokenPair? tokens) async => true;
  @override
  Future<TokenPair> refresh(TokenPair current) => throw UnimplementedError();
  @override
  Future<void> register(String email, String password, {required String name}) => throw UnimplementedError();
  @override
  Future<void> requestRecovery(String email) => throw UnimplementedError();
  @override
  Future<void> resendVerification(String email) => throw UnimplementedError();
  @override
  Future<void> verifyEmail(String token, {required String email}) => throw UnimplementedError();
}

void main() {
  test('ApiKnowledgeRepository.notesPage sends limit/offset and reads X-Has-More', () async {
    Uri? seenUri;
    final client = ApiClient(
      Uri.parse('https://api.example.com'),
      transport: _FakeTransport((method, uri, headers, body) {
        seenUri = uri;
        expect(method, 'GET');
        return _jsonResponse(
          [
            {
              'id': 'n1',
              'project_id': 'p1',
              'title': 'Note 1',
              'content': 'Body',
              'processing_status': 'ready',
              'revision': 1,
              'processing_generation': 1,
              'is_favorite': false,
              'concepts': <String>[],
              'created_at': '2026-12-18T12:00:00Z',
              'updated_at': '2026-12-18T12:00:00Z',
            },
          ],
          headers: {'X-Has-More': 'true'},
        );
      }),
    );
    final session = SessionController(_StubAuthRepo(), MemorySessionVault());
    await session.login('omar@fikraa.tech', 'secret123');
    client.session = session;

    final repo = ApiKnowledgeRepository(client);
    final page = await repo.notesPage('u1', 'p1', limit: 20, offset: 40, isFavorite: true);
    expect(seenUri?.path, '/v1/projects/p1/notes');
    expect(seenUri?.queryParameters, {'is_favorite': 'true', 'limit': '20', 'offset': '40'});
    expect(page.notes.single.id, 'n1');
    expect(page.hasMore, isTrue);
  });

  test('ApiAuthRepository.updateDisplayName calls PATCH /v1/auth/me and ProfileController syncs it', () async {
    String? seenMethod;
    String? seenPath;
    String? seenBody;
    final client = ApiClient(
      Uri.parse('https://api.example.com'),
      transport: _FakeTransport((method, uri, headers, body) {
        seenMethod = method;
        seenPath = uri.path;
        return ApiResponse(
          200,
          const {'content-type': 'application/json'},
          () async* {
            final collected = <int>[];
            await for (final chunk in body!.open()) {
              collected.addAll(chunk);
            }
            seenBody = utf8.decode(collected);
            yield utf8.encode(
              jsonEncode({'id': 'u1', 'email': 'omar@fikraa.tech', 'email_verified': true, 'name': 'Omar S.'}),
            );
          }(),
          () {},
        );
      }),
    );
    final session = SessionController(_StubAuthRepo(), MemorySessionVault());
    await session.login('omar@fikraa.tech', 'secret123');
    client.session = session;

    final auth = ApiAuthRepository(client);
    final store = MemoryLocalUiStore();
    final profile = ProfileController(store, onSaveServerName: auth.updateDisplayName);
    await profile.bind('u1', 'omar@fikraa.tech', serverName: 'Omar');

    expect(await profile.setName('Omar S.'), isTrue);
    expect(seenMethod, 'PATCH');
    expect(seenPath, '/v1/auth/me');
    expect(jsonDecode(seenBody!), {'name': 'Omar S.'});
    expect(profile.name, 'Omar S.');
  });
}
