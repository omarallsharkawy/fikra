import 'package:fikra/data/product/product_preferences.dart';
import 'package:fikra/data/product/stt/laptop_stt_client.dart';
import 'package:fikra/features/capture/laptop_live_dictation_controller.dart';
import 'package:fikra/features/capture/laptop_live_inline_view.dart';
import 'package:fikra/l10n/localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('LaptopSttClient.normalizeEndpoint allows loopback and private LAN HTTP, rejects public/non-http', () {
    expect(LaptopSttClient.normalizeEndpoint('http://127.0.0.1:8765').port, 8765);
    expect(LaptopSttClient.normalizeEndpoint('http://localhost:8765').host, 'localhost');
    expect(LaptopSttClient.normalizeEndpoint('http://192.168.1.4:8765').host, '192.168.1.4');
    final bare = LaptopSttClient.normalizeEndpoint('192.168.1.4:8765');
    expect(bare.scheme, 'http');
    expect(bare.host, '192.168.1.4');
    expect(bare.port, 8765);
    expect(LaptopSttClient.normalizeEndpoint('http://10.0.0.12:8765').host, '10.0.0.12');
    expect(LaptopSttClient.normalizeEndpoint('https://stt.example.com').scheme, 'https');
    expect(
      () => LaptopSttClient.normalizeEndpoint('http://192.168.1.50:8765', allowPrivateLan: false),
      throwsFormatException,
    );
    expect(() => LaptopSttClient.normalizeEndpoint('http://8.8.8.8:8765'), throwsFormatException);
    expect(() => LaptopSttClient.normalizeEndpoint('http://example.com:8765'), throwsFormatException);
    expect(() => LaptopSttClient.normalizeEndpoint('ftp://127.0.0.1:8765'), throwsFormatException);

    expect(LaptopSttClient.isPrivateLanUrl('http://192.168.1.4:8765'), isTrue);
    expect(LaptopSttClient.isPrivateLanUrl('10.0.0.5:8765'), isTrue);
    expect(LaptopSttClient.isPrivateLanUrl('http://172.16.0.2:8765'), isTrue);
    expect(LaptopSttClient.isPrivateLanUrl('http://127.0.0.1:8765'), isFalse);
    expect(LaptopSttClient.isPrivateLanUrl('http://172.32.0.1:8765'), isFalse);
    expect(LaptopSttClient.isPrivateLanUrl('http://8.8.8.8:8765'), isFalse);
  });

  test('ProductPreferencesStore persists laptop STT toggle and endpoint via SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    final store1 = ProductPreferencesStore();
    final initial = await store1.readLaptopStt();
    expect(initial.enabled, isFalse);
    expect(initial.url, ProductPreferencesStore.defaultLaptopSttUrl);

    await store1.setLaptopStt(
      enabled: true,
      url: 'http://192.168.1.4:8765',
      lanUrl: 'http://192.168.1.4:8765',
      token: 'tok123',
    );
    store1.dispose();

    final store2 = ProductPreferencesStore();
    final reloaded = await store2.readLaptopStt();
    expect(reloaded.enabled, isTrue);
    expect(reloaded.url, 'http://192.168.1.4:8765');
    expect(reloaded.lanUrl, 'http://192.168.1.4:8765');
    expect(reloaded.token, 'tok123');
    store2.dispose();
  });

  testWidgets('LaptopLiveInlineView renders committed text solid and tentative tail dimmed', (tester) async {
    final controller = LaptopLiveDictationController(
      client: LaptopSttClient(),
      permission: () async => PermissionStatus.granted,
    );
    String? receivedFinal;
    controller.handleEventForTest(const LiveSttReady(liveDevice: 'cuda', refineDevice: 'cuda'));
    controller.handleEventForTest(
      const LiveSttDelta(segmentId: 1, committed: 'النهارده عملت', tentative: 'refactor للـ API'),
      onFinal: (text) => receivedFinal = text,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LaptopLiveInlineView(
            controller: controller,
            onStop: () {},
            onCancel: () {},
          ),
        ),
      ),
    );

    expect(find.text('Live · CUDA'), findsOneWidget);
    final preview = tester.widget<RichText>(find.byKey(const ValueKey('laptop-stt-inline-preview')));
    final root = preview.text as TextSpan;
    expect(root.children!.length, 2);
    final committedSpan = root.children![0] as TextSpan;
    final tentativeSpan = root.children![1] as TextSpan;
    expect(committedSpan.text, 'النهارده عملت ');
    expect(tentativeSpan.text, 'refactor للـ API');
    expect(committedSpan.style?.color, isNot(tentativeSpan.style?.color));

    controller.handleEventForTest(const LiveSttRefined(segmentId: 1, text: 'النهارده عملت refactor للـ API.'));
    controller.handleEventForTest(const LiveSttChunkProgress(done: 2, total: 5, text: 'chunk partial'));
    expect(controller.chunkDone, 2);
    expect(controller.chunkTotal, 5);

    controller.handleEventForTest(const LiveSttFinal(text: 'النهارده عملت refactor للـ API.'));
    expect(receivedFinal, 'النهارده عملت refactor للـ API.');
    expect(controller.phase, LaptopDictationPhase.idle);
    controller.dispose();
  });

  testWidgets('LaptopLiveInlineView supports Hide/Show collapse and Save to draft on error', (tester) async {
    final controller = LaptopLiveDictationController(
      client: LaptopSttClient(),
      permission: () async => PermissionStatus.granted,
    );
    var kept = '';
    controller.handleEventForTest(const LiveSttReady(liveDevice: 'cuda', refineDevice: 'cuda'));
    controller.handleEventForTest(
      const LiveSttDelta(segmentId: 0, committed: 'كلام مهم', tentative: 'جداً'),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => LaptopLiveInlineView(
              controller: controller,
              onStop: () {},
              onCancel: () {},
              onKeepUnsaved: () => kept = controller.takeUnsavedText(),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('laptop-stt-hide')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('laptop-stt-hide')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('laptop-stt-inline-preview')), findsNothing);
    expect(find.byKey(const ValueKey('laptop-stt-expand')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('laptop-stt-expand')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('laptop-stt-inline-preview')), findsOneWidget);

    controller.handleEventForTest(const LiveSttDelta(segmentId: 0, committed: 'كلام مهم', tentative: ''));
    controller.handleEventForTest(const LiveSttError('drop', 'Connection lost'));
    await tester.pump();
    expect(find.byKey(const ValueKey('laptop-stt-keep')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('laptop-stt-keep')));
    await tester.pump();
    expect(kept, 'كلام مهم');
    expect(controller.phase, LaptopDictationPhase.idle);
    // Late socket_closed after idle/final must never flip back to error state.
    controller.handleEventForTest(const LiveSttError('socket_closed', 'closed'));
    expect(controller.phase, LaptopDictationPhase.idle);
    controller.dispose();
  });
}
