import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmonia_mobile/core/di/core_providers.dart';
import 'package:harmonia_mobile/core/session/session_manager.dart';
import 'package:harmonia_mobile/core/storage/secure_storage_service.dart';
import 'package:harmonia_mobile/features/music/data/music_dto.dart';
import 'package:harmonia_mobile/features/music/data/music_repository.dart';
import 'package:harmonia_mobile/features/music/presentation/reference_audio_panel.dart';

import 'support/fake_music_repository.dart';

const _sample = MusicMaterialDetailDto(
  id: 'audio',
  songId: 'song',
  materialType: MaterialType.sampleAudio,
  title: 'Bản mẫu',
  fileName: 'sample.mp3',
  fileUrl: 'https://example.test/sample.mp3',
  createdAt: '',
  learningStatus: LearningStatus.notStarted,
);

class _SampleRepository extends MockMusicRepositoryImpl {
  int requests = 0;

  @override
  Future<MusicMaterialDetailDto> getMyMaterial(
    String materialId,
    String songId,
  ) async {
    requests++;
    return _sample;
  }
}

void main() {
  testWidgets('Play prepares a fresh source after a seek times out', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    void mock(String channel, Future<Object?> Function(MethodCall) handler) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), handler);
    }

    mock('xyz.luan/audioplayers.global', (_) async => null);
    mock('xyz.luan/audioplayers.global/events', (_) async => null);
    mock('xyz.luan/audioplayers', (call) async {
      calls.add(call.method);
      final id = (call.arguments as Map)['playerId'];
      final events = 'xyz.luan/audioplayers/events/$id';
      if (call.method == 'create') mock(events, (_) async => null);
      if (call.method == 'setSourceUrl') {
        for (final event in [
          {'event': 'audio.onPrepared', 'value': true},
          {'event': 'audio.onDuration', 'value': 60_000},
        ]) {
          tester.binding.channelBuffers.push(
            events,
            const StandardMethodCodec().encodeSuccessEnvelope(event),
            (_) {},
          );
        }
      }
      if (call.method == 'getCurrentPosition') return 0;
      return null; // The platform never dispatches onSeekComplete.
    });

    await tester.runAsync(() => AudioPlayer.global.ensureInitialized());
    final session = SessionManager(SecureStorageService());
    addTearDown(session.dispose);
    final repository = _SampleRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionManagerProvider.overrideWithValue(session),
          musicRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: EmbeddedReferenceAudioCard(songId: 'song', tracks: [_sample]),
          ),
        ),
      ),
    );

    Future<void> waitForPlayback() async {
      // Flush both widget microtasks and platform event-channel callbacks.
      for (var attempt = 0; attempt < 20; attempt++) {
        await tester.pump();
        if (find.bySemanticsLabel('Tạm dừng').evaluate().isNotEmpty) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(find.bySemanticsLabel('Tạm dừng'), findsOneWidget);
    }

    await tester.tap(find.bySemanticsLabel('Phát bản mẫu'));
    await waitForPlayback();
    await tester.tap(find.bySemanticsLabel('Tạm dừng'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tới 10 giây'));
    await tester.pump();
    await tester.pump(AudioPlayer.seekingTimeout);
    await tester.pumpAndSettle();

    expect(find.textContaining('Không thể tua bản mẫu.'), findsOneWidget);
    expect(calls, contains('release'));
    await tester.tap(find.bySemanticsLabel('Phát bản mẫu'));
    await waitForPlayback();

    expect(repository.requests, 2);
    expect(calls.where((call) => call == 'setSourceUrl'), hasLength(2));
    expect(find.bySemanticsLabel('Tạm dừng'), findsOneWidget);
    expect(find.textContaining('Không thể tua bản mẫu.'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
