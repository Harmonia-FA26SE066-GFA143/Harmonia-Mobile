import 'support/fake_practice_repository.dart';
import 'support/fake_music_repository.dart';

import 'dart:async' hide TimeoutException;
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmonia_mobile/app/theme/app_theme.dart';
import 'package:harmonia_mobile/core/di/core_providers.dart';
import 'package:harmonia_mobile/core/errors/app_exceptions.dart';
import 'package:harmonia_mobile/core/errors/error_messages.dart';
import 'package:harmonia_mobile/core/session/session_manager.dart';
import 'package:harmonia_mobile/core/storage/secure_storage_service.dart';
import 'package:harmonia_mobile/features/music/data/music_dto.dart' as music;
import 'package:harmonia_mobile/features/music/data/music_repository.dart';
import 'package:harmonia_mobile/features/music/data/score_package.dart';
import 'package:harmonia_mobile/features/music/data/score_timeline.dart';
import 'package:harmonia_mobile/features/music/presentation/interactive_score_screen.dart';
import 'package:harmonia_mobile/features/music/presentation/score_engraving.dart';
import 'package:harmonia_mobile/features/practice/data/practice_models.dart';
import 'package:harmonia_mobile/features/practice/data/practice_repository.dart';
import 'package:harmonia_mobile/features/practice/presentation/practice_detail_screen.dart';
import 'package:harmonia_mobile/features/practice/presentation/practice_submission_detail_screen.dart';
import 'package:harmonia_mobile/features/staff_workspace/data/staff_operations_api.dart';

class DraftScoreApi implements StaffOperationsApi {
  Object? error;
  final calls = <(String, String)>[];

  @override
  Future<AudioScore> scoreDraft(String assignment, String filePath) async {
    calls.add((assignment, filePath));
    if (error case final error?) throw error;
    return (
      score: 86,
      pitch: 90,
      chord: null,
      isInstrument: false,
      rhythm: 82,
      coverage: 94,
      track: 'Alto',
      matchedTrack: null,
      isTrackVoicePartUnknown: false,
      comment: null,
      commentError: null,
      issues: const <AudioScoreIssue>[],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class RecordingRepository extends MockPracticeRepositoryImpl {
  Object? uploadError;
  Object? assignmentError;
  bool assignmentMissing = false;
  PracticeAssignment assignment = recordingAssignment();
  Completer<PracticeAssignment?>? assignmentPending;
  void Function()? onUpload;
  int uploads = 0;
  final List<String> submittedPaths = [];
  final List<int> submittedDurations = [];
  int detailCalls = 0;
  int assignmentCalls = 0;

  @override
  Future<PracticeAssignment?> getAssignmentDetail(String id) async {
    assignmentCalls++;
    if (assignmentError case final error?) throw error;
    if (assignmentMissing) return null;
    if (assignmentPending case final pending?) return pending.future;
    return assignment;
  }

  @override
  Future<PracticeSubmissionDetail?> getMySubmissionDetail(String id) async {
    detailCalls++;
    return PracticeSubmissionDetail(
      id: id,
      practiceAssignmentId: 'record-test',
      attemptNo: 1,
      submittedAt: DateTime(2026, 10, 16),
      status: 'Submitted',
      durationSeconds: 3,
      audioUrl: 'https://private.test/audio?token=revision-$detailCalls',
    );
  }

  @override
  Future<void> submitRecording({
    required String assignmentId,
    required String audioPath,
    required int durationSeconds,
  }) async {
    uploads++;
    submittedPaths.add(audioPath);
    submittedDurations.add(durationSeconds);
    onUpload?.call();
    if (uploadError case final error?) throw error;
  }

  @override
  Future<PagedList<PracticeSubmissionDetail>> getMySubmissionsPaged({
    String? assignmentId,
    int pageNumber = 1,
    int pageSize = 20,
  }) async => const PagedList(
    items: [],
    pageNumber: 1,
    pageSize: 20,
    totalCount: 0,
    totalPages: 0,
    hasPreviousPage: false,
    hasNextPage: false,
  );
}

PracticeAssignment recordingAssignment({
  String? songId,
  List<PracticeMaterial> materials = const [],
  bool? canSubmit = true,
  String? reason,
  bool isOverdue = false,
  PracticeStatus status = PracticeStatus.pending,
}) => PracticeAssignment(
  id: 'record-test',
  title: 'Bài tập kiểm thử',
  songTitle: 'Bài hát kiểm thử',
  songId: songId,
  materials: materials,
  instruction: 'Hướng dẫn kiểm thử',
  dueDate: isOverdue ? DateTime(2000) : DateTime(2030),
  vocalPart: 'Soprano',
  status: status,
  isOverdue: isOverdue,
  canSubmit: canSubmit,
  cannotSubmitReason: reason,
);

const _attachedScore = (
  id: 'interactive',
  title: 'Phổ tương tác kiểm thử',
  type: music.MaterialType.interactiveScore,
);

class RecordingSession extends SessionManager {
  RecordingSession() : super(SecureStorageService());
  int epoch = 0;
  @override
  int get sessionEpoch => epoch;
}

class _AssignmentAudioRepository extends MockMusicRepositoryImpl {
  static const url = 'https://media.example.test/guide.mp3';
  final requestedMaterials = <String>[];

  @override
  Future<music.MusicMaterialDetailDto?> getMyMaterial(
    String materialId,
    String songId,
  ) async {
    requestedMaterials.add(materialId);
    return music.MusicMaterialDetailDto(
      id: materialId,
      songId: songId,
      materialType: music.MaterialType.sampleAudio,
      title: 'Audio ca trưởng',
      fileName: 'guide.mp3',
      fileUrl: url,
      createdAt: '',
      learningStatus: music.LearningStatus.notStarted,
    );
  }
}

class _PdfMetadataRepository extends MockMusicRepositoryImpl {
  _PdfMetadataRepository({this.withPdf = true, this.withScore = true});

  final bool withPdf;
  final bool withScore;

  @override
  Future<PagedList<music.MusicMaterialDetailDto>> getMyMaterialsPage(
    music.SearchMusicMaterialsRequest request,
  ) async => PagedList(
    items: [
      if (withPdf)
        const music.MusicMaterialDetailDto(
          id: 'score',
          songId: 'test-song',
          materialType: music.MaterialType.sheetMusic,
          title: 'Bản phổ kiểm thử',
          fileName: 'score.pdf',
          fileUrl: '',
          createdAt: '',
          learningStatus: music.LearningStatus.notStarted,
        ),
      if (withScore)
        const music.MusicMaterialDetailDto(
          id: 'interactive',
          songId: 'test-song',
          materialType: music.MaterialType.interactiveScore,
          title: 'Phổ tương tác kiểm thử',
          fileName: 'score.musicxml',
          fileUrl: '',
          createdAt: '',
          learningStatus: music.LearningStatus.notStarted,
        ),
    ],
    pageNumber: 1,
    pageSize: 20,
    totalCount: (withPdf ? 1 : 0) + (withScore ? 1 : 0),
    totalPages: 1,
    hasPreviousPage: false,
    hasNextPage: false,
  );
}

class _PracticeScoreFixture implements DownloadedScore {
  _PracticeScoreFixture(this.score);

  @override
  final File score;
  @override
  File get audio => score;
  @override
  final metadata = ScorePackageDto.fromJson({
    'status': 'Ready',
    'title': 'Phổ tương tác kiểm thử',
    'revision': 1,
    'durationSeconds': 10,
    'scoreFormat': 'musicxml',
    'scoreSha256': '0' * 64,
    'audioSha256': '0' * 64,
    'notesSha256': '0' * 64,
    'notesSchemaVersion': 2,
  });
  @override
  ScoreTimeline get timeline => (
    notes: const [(pitch: 60, start: 0.0, end: 10.0)],
    locators: const [(id: 'P1:0:0', start: 0.0, end: 10.0)],
  );
  @override
  String? get engravingPreview => null;
  @override
  Future<void> Function(String)? get saveEngravingPreview => null;
  @override
  Future<void> dispose() async {}
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const codec = StandardMethodCodec();
  late Directory temp;
  late RecordingRepository repository;
  late RecordingSession session;
  late List<String> recordCalls;
  late List<String> playerCalls;
  late List<String> sourceUrls;
  String? recordingPath;
  Map<dynamic, dynamic>? recordingConfig;
  String? playerId;
  bool failPlayback = false;
  bool failPlayerStop = false;
  int playerDurationMs = 1000;
  bool permissionGranted = true;
  Completer<Map<int, int>>? permissionPending;
  Completer<void>? playbackPending;

  void mock(String channel, Future<Object?> Function(MethodCall) handler) {
    messenger.setMockMethodCallHandler(MethodChannel(channel), handler);
  }

  void audioEvent(Map<String, Object> event) {
    binding.channelBuffers.push(
      'xyz.luan/audioplayers/events/$playerId',
      codec.encodeSuccessEnvelope(event),
      (_) {},
    );
  }

  setUp(() {
    temp = Directory.systemTemp.createTempSync('harmonia-recording-test-');
    repository = RecordingRepository();
    session = RecordingSession();
    addTearDown(session.dispose);
    recordCalls = [];
    playerCalls = [];
    sourceUrls = [];
    recordingPath = null;
    recordingConfig = null;
    playerId = null;
    failPlayback = false;
    failPlayerStop = false;
    playerDurationMs = 1000;
    permissionGranted = true;
    permissionPending = null;
    playbackPending = null;
    // Font metrics are irrelevant to audio flow tests; avoid network fetching.
    final fontAssets = {
      for (final weight in [
        'Regular',
        'Medium',
        'SemiBold',
        'Bold',
        'ExtraBold',
      ])
        'fonts/PlusJakartaSans-$weight.ttf': [
          {'asset': 'fonts/PlusJakartaSans-$weight.ttf'},
        ],
    };
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final key = const StringCodec().decodeMessage(message)!;
      if (key == 'AssetManifest.bin') {
        return const StandardMessageCodec().encodeMessage(fontAssets);
      }
      if (key.startsWith('fonts/PlusJakartaSans-')) return ByteData(0);
      return messenger.delegate.send('flutter/assets', message);
    });
    mock('flutter.baseflow.com/permissions/methods', (call) async {
      if (call.method == 'requestPermissions') {
        return permissionPending?.future ?? {7: permissionGranted ? 1 : 0};
      }
      return 1;
    });
    mock('plugins.flutter.io/path_provider', (_) async => temp.path);
    mock('com.llfbandit.record/messages', (call) async {
      recordCalls.add(call.method);
      final args = call.arguments as Map?;
      if (call.method == 'create') {
        mock(
          'com.llfbandit.record/events/${args!['recorderId']}',
          (_) async => null,
        );
      }
      if (call.method == 'hasPermission') return true;
      if (call.method == 'start') {
        recordingConfig = args!;
        recordingPath = args['path'] as String;
        File(recordingPath!).writeAsBytesSync(List.filled(64, 1));
      }
      if (call.method == 'stop') return recordingPath;
      return null;
    });
    mock('xyz.luan/audioplayers.global', (_) async => null);
    mock('xyz.luan/audioplayers.global/events', (_) async => null);
    mock('xyz.luan/audioplayers', (call) async {
      playerCalls.add(call.method);
      if (call.method == 'create') {
        playerId = (call.arguments as Map)['playerId'] as String;
        mock('xyz.luan/audioplayers/events/$playerId', (_) async => null);
      }
      if (call.method == 'setSourceUrl') {
        sourceUrls.add((call.arguments as Map)['url'] as String);
        audioEvent({'event': 'audio.onPrepared', 'value': true});
        if (playbackPending != null) await playbackPending!.future;
        if (failPlayback) {
          throw PlatformException(
            code: 'decode',
            message: 'private://audio?token=secret',
          );
        }
      }
      if (call.method == 'stop' && failPlayerStop) {
        throw PlatformException(
          code: 'stop',
          message: 'private://audio?token=secret',
        );
      }
      if (call.method == 'getDuration') return playerDurationMs;
      if (call.method == 'getCurrentPosition') return 1000;
      return null;
    });
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    Widget? screen,
    Object? detailError,
    PracticeSubmissionDetail? submission,
    bool overrideSubmission = true,
    PracticeStatus assignmentStatus = PracticeStatus.pending,
    bool? canSubmit = true,
    String? reason,
    bool isOverdue = false,
    bool useAppTheme = false,
    String? songId,
    List<PracticeMaterial> materials = const [],
    MusicRepository? musicRepository,
    DownloadedScore? score,
    StaffOperationsApi? draftScoreApi,
  }) async {
    repository.assignment = recordingAssignment(
      songId: songId,
      materials: materials,
      canSubmit: assignmentStatus == PracticeStatus.passed ? false : canSubmit,
      reason: assignmentStatus == PracticeStatus.passed
          ? 'PRACTICE_SUBMISSION_ALREADY_PASSED'
          : reason,
      isOverdue: isOverdue,
      status: assignmentStatus,
    );
    await tester.runAsync(() => AudioPlayer.global.ensureInitialized());
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() async {
      failPlayerStop = false;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          practiceRepositoryProvider.overrideWithValue(repository),
          musicRepositoryProvider.overrideWithValue(
            musicRepository ?? MockMusicRepositoryImpl(),
          ),
          if (score != null)
            interactiveScoreProvider.overrideWith((ref, key) => score),
          if (draftScoreApi != null)
            staffOperationsApiProvider.overrideWithValue(draftScoreApi),
          sessionManagerProvider.overrideWithValue(session),
          practiceDetailProvider('record-test').overrideWith((ref) async {
            if (detailError != null) throw detailError;
            return repository.getAssignmentDetail('record-test');
          }),
          if (screen != null && overrideSubmission)
            mySubmissionDetailProvider('submission-test')
                .overrideWith((ref) async {
                  if (detailError != null) throw detailError;
                  return submission;
                }),
        ],
        child: MaterialApp(
          theme: useAppTheme ? AppTheme.lightTheme : null,
          home: const Scaffold(body: Text('Entry')),
          initialRoute: '/record',
          routes: {
            '/record': (_) =>
                screen ??
                const PracticeDetailScreen(assignmentId: 'record-test'),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester) async {
    final mic = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == 'Bắt đầu thu âm',
    );
    await tester.ensureVisible(mic);
    await tester.tap(mic);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> waitForValidRecording(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 5)),
    );
  }

  Future<void> stop(WidgetTester tester) async {
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Dừng thu âm',
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> draft(WidgetTester tester) async {
    await start(tester);
    await waitForValidRecording(tester);
    await stop(tester);
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
  }

  Future<void> confirmSubmit(WidgetTester tester, Finder action) async {
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Nộp bản thu cho Ca trưởng'), findsOneWidget);
    await tester.tap(find.text('Nộp bản thu'));
  }

  Future<void> close(WidgetTester tester) async {
    failPlayerStop = false;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  testWidgets('tries MIDI scoring without submitting or clearing the draft', (
    tester,
  ) async {
    final api = DraftScoreApi();
    await open(tester, draftScoreApi: api);
    await draft(tester);

    final score = find.text('Chấm thử');
    await tester.ensureVisible(score);
    await tester.runAsync(() async {
      await tester.tap(score);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(api.calls.single.$1, 'record-test');
    expect(api.calls.single.$2, endsWith('.wav'));
    expect(find.text('Kết quả chấm thử MIDI'), findsOneWidget);
    expect(find.text('86/100'), findsOneWidget);
    expect(find.text('Cao độ 90/100'), findsOneWidget);
    expect(find.text('Nhịp 82/100'), findsOneWidget);
    expect(find.text('Hát được 94% giai điệu'), findsOneWidget);
    await tester.tap(find.text('Về bài tập'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    api.error = const AppException(
      code: 'PRACTICE_REFERENCE_MISSING',
      message: 'Missing reference',
    );
    await tester.runAsync(() async {
      await tester.tap(score);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('Bài tập chưa có MIDI mẫu để chấm thử.'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    expect(repository.uploads, 0);
  });

  testWidgets(
    'scores an imported draft and keeps it available for submission',
    (tester) async {
      final api = DraftScoreApi();
      final file = File('${temp.path}/picked.mp3');
      final handle = file.openSync(mode: FileMode.write);
      handle.truncateSync(100 * 1024 * 1024);
      handle.closeSync();
      const channel = 'harmonia/avatar_picker';
      mock(channel, (call) async {
        expect(call.method, 'pickStaffFile');
        expect(call.arguments['extensions'], ['mp3', 'm4a', 'wav']);
        expect(call.arguments['practiceRecording'], isTrue);
        return {'path': file.path, 'name': 'picked.mp3'};
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel(channel),
          null,
        ),
      );
      await open(tester, draftScoreApi: api);
      playerDurationMs = 12000;
      expect(find.text('Chọn tệp âm thanh để chấm thử'), findsNothing);
      final button = find.text('Chọn tệp để nộp');
      await tester.ensureVisible(button);
      await tester.runAsync(() async {
        await tester.tap(button);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.text('picked.mp3'), findsOneWidget);
      final score = find.text('Chấm thử');
      await tester.ensureVisible(score);
      await tester.runAsync(() async {
        await tester.tap(score);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(api.calls, [('record-test', file.path)]);
      expect(find.text('Kết quả chấm thử MIDI'), findsOneWidget);
      expect(repository.uploads, 0);
      expect(file.existsSync(), isTrue);
      await tester.tap(find.text('Chấm lại'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(api.calls, [
        ('record-test', file.path),
        ('record-test', file.path),
      ]);
      await tester.tap(find.text('Về bài tập'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(file.existsSync(), isTrue);
      expect(find.text('Nộp bản thu này'), findsOneWidget);
    },
  );

  testWidgets(
    'keeps an imported file as a draft and submits it after confirmation',
    (tester) async {
      await open(tester);
      playerDurationMs = 12000;
      final file = File('${temp.path}/selected.wav');
      final handle = file.openSync(mode: FileMode.write);
      handle.truncateSync(25 * 1024 * 1024);
      handle.closeSync();
      const channel = 'harmonia/avatar_picker';
      mock(channel, (call) async {
        expect(call.method, 'pickStaffFile');
        return {'path': file.path, 'name': 'Trời Cao.wav'};
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel(channel),
          null,
        ),
      );
      final import = find.text('Chọn tệp để nộp');
      await tester.ensureVisible(import);
      await tester.runAsync(() async {
        await tester.tap(import);
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();
      expect(find.text('Trời Cao.wav'), findsOneWidget);
      expect(repository.uploads, 0);
      await confirmSubmit(tester, find.text('Nộp bản thu này'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(repository.submittedPaths, [file.path]);
      expect(repository.submittedDurations, [12]);
      expect(recordCalls, isNot(contains('start')));
    },
  );

  testWidgets('a song with only a score uses its integrated recorder', (
    tester,
  ) async {
    await open(
      tester,
      songId: 'test-song',
      materials: const [_attachedScore],
      musicRepository: _PdfMetadataRepository(withPdf: false),
      score: _PracticeScoreFixture(File('${temp.path}/score.wav')),
    );
    expect(find.text('Tài liệu đi kèm'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Bản nhạc PDF'), findsNothing);
    expect(find.text('Trình phát phổ'), findsOneWidget);
    expect(find.byTooltip('Bắt đầu thu âm'), findsOneWidget);
    expect(find.text('Phòng thu âm cá nhân'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('a PDF-only song shows the PDF and standalone recorder', (
    tester,
  ) async {
    await open(
      tester,
      songId: 'test-song',
      musicRepository: _PdfMetadataRepository(withScore: false),
    );
    final pdf = find.widgetWithText(ListTile, 'Bản nhạc PDF');
    final recorder = find.text('Phòng thu âm cá nhân');
    expect(find.text('Tài liệu đi kèm'), findsOneWidget);
    expect(find.text('Trình phát phổ'), findsNothing);
    expect(tester.widget<ListTile>(pdf).onTap, isNotNull);
    expect(find.text('Phổ tương tác kiểm thử'), findsNothing);
    expect(
      tester.getBottomLeft(pdf).dy,
      lessThan(tester.getTopLeft(recorder).dy),
    );
    await start(tester);
    expect(pdf, findsOneWidget);
    expect(find.text('Đang thu âm...'), findsOneWidget);
    expect(recordCalls.where((call) => call == 'start'), hasLength(1));
    expect(recordCalls, isNot(contains('stop')));
    await stop(tester);
  });

  testWidgets(
    'attached score row opens the recorder and draft can be submitted',
    (tester) async {
      await open(
        tester,
        songId: 'test-song',
        materials: const [_attachedScore],
        musicRepository: _PdfMetadataRepository(),
        score: _PracticeScoreFixture(File('${temp.path}/score.wav')),
      );
      tester.view.physicalSize = const Size(400, 800);
      await tester.pumpAndSettle();
      final scoreRow = find.widgetWithText(ListTile, _attachedScore.title);
      expect(
        tester.getTopLeft(find.widgetWithText(ListTile, 'Bản nhạc PDF')).dy,
        lessThan(tester.getTopLeft(scoreRow).dy),
      );
      await tester.tap(scoreRow);
      await tester.pumpAndSettle();
      final mic = find.byTooltip('Bắt đầu thu âm');
      await tester.ensureVisible(mic);
      await tester.tap(mic);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(recordCalls.where((call) => call == 'start'), hasLength(1));
      expect(find.byTooltip('Dừng thu âm'), findsOneWidget);
      expect(
        tester
            .widget<ScoreEngraving>(find.byType(ScoreEngraving))
            .position
            .value,
        greaterThan(0),
      );
      await waitForValidRecording(tester);
      await tester.tap(find.byTooltip('Dừng thu âm'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
      expect(find.text('Xem bản thu'), findsNothing);
      final submit = find.text('Nộp bản thu này');
      expect(submit.hitTestable(), findsOneWidget);
      await confirmSubmit(tester, submit);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(repository.submittedPaths, [recordingPath]);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  testWidgets(
    'a library score appears as a link with the standalone recorder',
    (tester) async {
      await open(
        tester,
        songId: 'test-song',
        musicRepository: _PdfMetadataRepository(withPdf: false),
      );
      expect(
        tester
            .widget<ListTile>(
              find.widgetWithText(ListTile, _attachedScore.title),
            )
            .onTap,
        isNotNull,
      );
      expect(find.text('Phòng thu âm cá nhân'), findsOneWidget);
      expect(find.byType(PracticeScorePlayer), findsNothing);
    },
  );

  testWidgets('a passed score shows the reason beside its disabled mic', (
    tester,
  ) async {
    await open(
      tester,
      assignmentStatus: PracticeStatus.passed,
      materials: const [_attachedScore],
      score: _PracticeScoreFixture(File('${temp.path}/score.wav')),
    );
    final mic = find.widgetWithIcon(IconButton, Icons.mic_rounded);
    expect(tester.widget<IconButton>(mic).onPressed, isNull);
    final label = find.text('Ghi âm để nộp cho Ca trưởng');
    expect(label, findsOneWidget);
    expect(tester.getTopLeft(label).dy, greaterThan(tester.getTopLeft(mic).dy));
    expect(find.byTooltip('Về đầu bản nhạc'), findsOneWidget);
    expect(
      find.text('Bài tập này đã đạt yêu cầu, không thể nộp lại.'),
      findsOneWidget,
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  testWidgets('stopping before five seconds rejects the recording', (
    tester,
  ) async {
    await open(tester);
    expect(find.textContaining('Thu ít nhất 5 giây'), findsNothing);
    await start(tester);
    expect(recordingPath, endsWith('.wav'));
    expect(recordingConfig?['encoder'], 'wav');
    expect(recordingConfig?['sampleRate'], 16000);
    expect(recordingConfig?['numChannels'], 1);
    await stop(tester);

    expect(recordCalls, contains('stop'));
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsNothing);
    expect(
      find.text('Bản thu phải dài ít nhất 5 giây. Vui lòng thu âm lại.'),
      findsOneWidget,
    );
    expect(File(recordingPath!).existsSync(), isFalse);
    expect(repository.uploads, 0);
    await close(tester);
  });

  testWidgets('plays the assigned audio only while the microphone records', (
    tester,
  ) async {
    final musicRepository = _AssignmentAudioRepository();
    await open(
      tester,
      songId: 'test-song',
      musicRepository: musicRepository,
      materials: const [
        (
          id: 'guide',
          title: 'Audio ca trưởng',
          type: music.MaterialType.sampleAudio,
        ),
      ],
    );
    expect(sourceUrls, isEmpty);
    await start(tester);
    expect(musicRepository.requestedMaterials, ['guide']);
    expect(sourceUrls, [_AssignmentAudioRepository.url]);
    expect(playerCalls, contains('resume'));
    expect(recordCalls, contains('start'));
    expect(find.textContaining('Đang phát audio đi kèm'), findsNothing);

    await stop(tester);
    expect(playerCalls, contains('stop'));
    expect(recordCalls, contains('stop'));
    expect(repository.uploads, 0);
    await close(tester);
  });

  testWidgets('backgrounding stops recording and retains a draft', (
    tester,
  ) async {
    await open(tester);
    await start(tester);
    expect(find.text('Đang thu âm...'), findsOneWidget);
    await waitForValidRecording(tester);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(recordCalls, contains('stop'));
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await close(tester);
  });

  testWidgets('microphone denial never starts recorder', (tester) async {
    permissionGranted = false;
    await open(tester);
    await start(tester);
    expect(recordCalls, isNot(contains('start')));
    expect(
      find.text('Ứng dụng cần quyền Micro để thực hiện thu âm bài tập.'),
      findsOneWidget,
    );
    await close(tester);
  });

  testWidgets('passed assignment cannot start a new recording', (tester) async {
    await open(tester, assignmentStatus: PracticeStatus.passed);
    await start(tester);
    expect(recordCalls, isNot(contains('start')));
    expect(
      find.text('Bài tập này đã đạt yêu cầu, không thể nộp lại.'),
      findsOneWidget,
    );
    await close(tester);
  });

  for (final reason in [
    'PRACTICE_SUBMISSION_PAST_DUE',
    'FUTURE_REASON_PRIVATE_DETAIL',
    null,
  ]) {
    testWidgets('server denial blocks microphone: $reason', (tester) async {
      await open(tester, canSubmit: false, reason: reason, isOverdue: true);
      await start(tester);
      expect(recordCalls, isNot(contains('start')));
      expect(
        find.text(
          reason == 'PRACTICE_SUBMISSION_PAST_DUE'
              ? 'Bài tập đã quá hạn nộp.'
              : 'Hiện bạn chưa được phép nộp bản thu cho bài tập này.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('FUTURE_REASON_PRIVATE_DETAIL'), findsNothing);
      await close(tester);
    });
  }

  testWidgets('missing capability blocks recording without a reload button', (
    tester,
  ) async {
    await open(tester, canSubmit: null);
    await start(tester);
    expect(recordCalls, isNot(contains('start')));
    expect(
      find.text('Chưa xác minh được quyền nộp bản thu. Vui lòng thử lại sau.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Tải lại bài tập'), findsNothing);
    await close(tester);
  });

  testWidgets('server permits an overdue recording and submission', (
    tester,
  ) async {
    await open(tester, isOverdue: true);
    await draft(tester);
    final callsBeforeSubmit = repository.assignmentCalls;
    final submit = find.text('Nộp bản thu này');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('Nghe lại trước khi gửi'), findsOneWidget);
    expect(repository.uploads, 0);
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();
    await confirmSubmit(tester, submit);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(repository.assignmentCalls, greaterThan(callsBeforeSubmit));
    expect(repository.uploads, 1);
    expect(find.text('Đã nộp bản thu thành công!'), findsOneWidget);
    await close(tester);
  });

  testWidgets('permission revoked during mic dialog prevents recording', (
    tester,
  ) async {
    permissionPending = Completer<Map<int, int>>();
    await open(tester);
    await start(tester);
    repository.assignment = recordingAssignment(
      canSubmit: false,
      reason: 'PRACTICE_SUBMISSION_ALREADY_PASSED',
    );
    ProviderScope.containerOf(tester.element(find.byType(PracticeDetailScreen)))
        .invalidate(practiceDetailProvider('record-test'));
    await tester.pumpAndSettle();
    permissionPending!.complete({7: 1});
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(recordCalls, isNot(contains('start')));
    await close(tester);
  });

  testWidgets('revoked permission preserves draft and blocks stale submit', (
    tester,
  ) async {
    await open(tester);
    await draft(tester);
    repository.assignment = recordingAssignment(
      canSubmit: false,
      reason: 'PRACTICE_SUBMISSION_ALREADY_PASSED',
      status: PracticeStatus.passed,
    );
    final submit = find.text('Nộp bản thu này');
    await tester.ensureVisible(submit);
    await confirmSubmit(tester, submit);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(repository.uploads, 0);
    expect(File(recordingPath!).existsSync(), isTrue);
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    expect(
      tester
          .widget<ElevatedButton>(
            find.ancestor(of: submit, matching: find.byType(ElevatedButton)),
          )
          .onPressed,
      isNull,
    );
    final play = find.widgetWithIcon(IconButton, Icons.play_arrow_rounded);
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(playerCalls, contains('setSourceUrl'));
    await close(tester);
  });

  testWidgets('preflight failure keeps draft without a reload button', (
    tester,
  ) async {
    await open(tester);
    await draft(tester);
    repository.assignmentError = const TimeoutException();
    final submit = find.text('Nộp bản thu này');
    await tester.ensureVisible(submit);
    await confirmSubmit(tester, submit);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(repository.uploads, 0);
    expect(File(recordingPath!).existsSync(), isTrue);
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    expect(find.byTooltip('Tải lại bài tập'), findsNothing);
    await close(tester);
  });

  testWidgets('session change during preflight never uploads old draft', (
    tester,
  ) async {
    await open(tester);
    await draft(tester);
    repository.assignmentPending = Completer<PracticeAssignment?>();
    final submit = find.text('Nộp bản thu này');
    await tester.ensureVisible(submit);
    await confirmSubmit(tester, submit);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    session.epoch++;
    repository.assignmentPending!.complete(repository.assignment);
    await tester.pumpAndSettle();
    expect(repository.uploads, 0);
    expect(find.text('Đã nộp bản thu thành công!'), findsNothing);
    expect(File(recordingPath!).existsSync(), isTrue);
    await close(tester);
  });

  testWidgets(
    'server rejection after preflight refreshes permission and keeps draft',
    (tester) async {
      await open(tester);
      await draft(tester);
      repository.onUpload = () {
        repository.assignment = recordingAssignment(
          canSubmit: false,
          reason: 'PRACTICE_SUBMISSION_PAST_DUE',
        );
      };
      repository.uploadError = const ConflictException(
        code: 'PRACTICE_SUBMISSION_PAST_DUE',
      );
      final submit = find.text('Nộp bản thu này');
      await tester.ensureVisible(submit);
      await confirmSubmit(tester, submit);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(repository.uploads, 1);
      expect(find.text('Bài tập đã quá hạn nộp.'), findsWidgets);
      expect(File(recordingPath!).existsSync(), isTrue);
      expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
      expect(
        tester
            .widget<ElevatedButton>(
              find.ancestor(of: submit, matching: find.byType(ElevatedButton)),
            )
            .onPressed,
        isNull,
      );
      await close(tester);
    },
  );

  testWidgets('permission result after leaving screen never starts recorder', (
    tester,
  ) async {
    permissionPending = Completer<Map<int, int>>();
    await open(tester);
    await start(tester);
    await close(tester);
    permissionPending!.complete({7: 1});
    await tester.pumpAndSettle();
    expect(recordCalls, isNot(contains('start')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'missing assignment after preflight keeps draft controls accessible',
    (tester) async {
      await open(tester);
      await draft(tester);
      repository.assignmentMissing = true;
      final submit = find.text('Nộp bản thu này');
      await tester.ensureVisible(submit);
      await confirmSubmit(tester, submit);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(repository.uploads, 0);
      expect(File(recordingPath!).existsSync(), isTrue);
      expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
      expect(find.byTooltip('Tải lại bài tập'), findsNothing);
      expect(find.byTooltip('Tùy chọn bản thu'), findsOneWidget);
      final play = find.widgetWithIcon(IconButton, Icons.play_arrow_rounded);
      await tester.ensureVisible(play);
      await tester.tap(play);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(playerCalls, contains('setSourceUrl'));
      await close(tester);
    },
  );

  testWidgets('revoked permission never prevents stopping active recording', (
    tester,
  ) async {
    await open(tester);
    await start(tester);
    await waitForValidRecording(tester);
    repository.assignment = recordingAssignment(
      canSubmit: false,
      reason: 'PRACTICE_SUBMISSION_PAST_DUE',
    );
    ProviderScope.containerOf(tester.element(find.byType(PracticeDetailScreen)))
        .invalidate(practiceDetailProvider('record-test'));
    await tester.pump();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Dừng thu âm',
      ),
    );
    await tester.pumpAndSettle();
    expect(recordCalls, contains('stop'));
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    await close(tester);
  });

  testWidgets('preview failure keeps draft and hides technical details', (
    tester,
  ) async {
    await open(tester);
    await draft(tester);
    failPlayback = true;
    final play = find.widgetWithIcon(IconButton, Icons.play_arrow_rounded);
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.text('Không thể nghe lại bản thu. Bản nháp vẫn được giữ lại.'),
      findsOneWidget,
    );
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    expect(find.textContaining('private://'), findsNothing);
    await close(tester);
  });

  testWidgets('draft controls fit the production button theme', (tester) async {
    await open(tester, useAppTheme: true);
    tester.view.physicalSize = const Size(393, 852);
    await tester.pumpAndSettle();
    await draft(tester);
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Tùy chọn bản thu'), findsOneWidget);
    expect(find.text('Nộp bản thu này'), findsOneWidget);
    repository.assignment = recordingAssignment(
      canSubmit: false,
      reason: 'PRACTICE_SUBMISSION_PAST_DUE',
    );
    ProviderScope.containerOf(tester.element(find.byType(PracticeDetailScreen)))
        .invalidate(practiceDetailProvider('record-test'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Tùy chọn bản thu'), findsOneWidget);
    await close(tester);
  });

  testWidgets('preview finishing preparation in background stays paused', (
    tester,
  ) async {
    await open(tester);
    await draft(tester);
    playbackPending = Completer<void>();
    final play = find.widgetWithIcon(IconButton, Icons.play_arrow_rounded);
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.pump(const Duration(milliseconds: 100));
    expect(playerCalls, contains('setSourceUrl'));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    playbackPending!.complete();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(playerCalls, contains('pause'));
    expect(find.widgetWithIcon(IconButton, Icons.pause_rounded), findsNothing);
    await close(tester);
  });

  testWidgets('failed upload keeps draft and allows retry', (tester) async {
    repository.uploadError = const ServerException(
      code: 'EXTERNAL_STORAGE_FAILED',
    );
    await open(tester);
    await draft(tester);
    final submit = find.text('Nộp bản thu này');
    await tester.ensureVisible(submit);
    await confirmSubmit(tester, submit);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(repository.uploads, 1);
    expect(File(recordingPath!).existsSync(), isTrue);
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    expect(find.text('Đã nộp bản thu thành công!'), findsNothing);
    await confirmSubmit(tester, submit);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(repository.uploads, 2);
    await close(tester);
  });

  testWidgets('keeps multiple recordings and submits only the chosen one', (
    tester,
  ) async {
    await open(tester);
    await draft(tester);
    final firstPath = recordingPath!;

    await start(tester);
    await waitForValidRecording(tester);
    await stop(tester);
    final secondPath = recordingPath!;

    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsNWidgets(2));
    final submitButtons = find.text('Nộp bản thu này');
    await tester.ensureVisible(submitButtons.last);
    await confirmSubmit(tester, submitButtons.first);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(repository.uploads, 1);
    expect(repository.submittedPaths, [secondPath]);
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    expect(File(firstPath).existsSync(), isTrue);
    expect(File(secondPath).existsSync(), isFalse);
    await close(tester);
  });

  testWidgets('a new recording replaces the current submission attempt', (
    tester,
  ) async {
    await open(tester, assignmentStatus: PracticeStatus.submitted);
    await draft(tester);

    final submit = find.widgetWithText(ElevatedButton, 'Nộp bản mới');
    final score = find.widgetWithText(OutlinedButton, 'Chấm thử');
    expect(submit, findsOneWidget);
    expect(find.text('Bản nộp mới sẽ thay bản đã nộp.'), findsOneWidget);
    expect(tester.getRect(score).top, tester.getRect(submit).top);
    expect(tester.getSize(score), tester.getSize(submit));

    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(score).bottom,
      lessThanOrEqualTo(tester.getRect(submit).top),
    );
    await close(tester);
  });

  testWidgets('leaving a draft requires confirmation and cancel preserves it', (
    tester,
  ) async {
    await open(tester);
    await draft(tester);
    await tester.runAsync(() => binding.handlePopRoute());
    await tester.pumpAndSettle();
    expect(find.text('Bỏ các bản thu nháp?'), findsOneWidget);
    await tester.tap(find.text('Ở lại'));
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    expect(File(recordingPath!).existsSync(), isTrue);
    await tester.runAsync(() => binding.handlePopRoute());
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Bỏ bản thu'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('Entry'), findsOneWidget);
    expect(File(recordingPath!).existsSync(), isFalse);
    await close(tester);
  });

  testWidgets('player stop failure releases submit state and preserves draft', (
    tester,
  ) async {
    await open(tester);
    await draft(tester);
    final play = find.widgetWithIcon(IconButton, Icons.play_arrow_rounded);
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(playerCalls, contains('setSourceUrl'));
    expect(
      find.widgetWithIcon(IconButton, Icons.pause_rounded),
      findsOneWidget,
    );
    failPlayerStop = true;
    final submit = find.text('Nộp bản thu này');
    await tester.ensureVisible(submit);
    await confirmSubmit(tester, submit);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.text('Đang gửi bản thu...'), findsNothing);
    expect(find.textContaining(RegExp(r'^Bản thu \d+$')), findsOneWidget);
    expect(repository.uploads, 0);
    await close(tester);
  });

  for (final submission in [false, true]) {
    testWidgets(
      '${submission ? 'submission' : 'assignment'} load error hides raw exception',
      (tester) async {
        await open(
          tester,
          detailError: Exception('https://private.test/audio?token=secret'),
          screen: submission
              ? const PracticeSubmissionDetailScreen(
                  submissionId: 'submission-test',
                )
              : null,
        );
        expect(find.textContaining('token=secret'), findsNothing);
        expect(find.text('Thử lại'), findsOneWidget);
        await close(tester);
      },
    );
  }

  for (final status in ['Submitted', 'Passed', 'NeedsRevision']) {
    testWidgets('submission $status shows the correct feedback state', (
      tester,
    ) async {
      await open(
        tester,
        screen: const PracticeSubmissionDetailScreen(
          submissionId: 'submission-test',
        ),
        submission: PracticeSubmissionDetail(
          id: 'submission-test',
          practiceAssignmentId: 'record-test',
          attemptNo: 2,
          submittedAt: DateTime(2026, 10, 16),
          status: status,
          durationSeconds: 3,
          feedbacks: status == 'Submitted'
              ? []
              : [
                  PracticeFeedbackItem(
                    id: 'feedback',
                    result: status,
                    comment: 'Nhận xét kiểm thử',
                    reviewerName: 'Ca trưởng kiểm thử',
                  ),
                ],
        ),
      );
      expect(
        find.text(
          status == 'Passed'
              ? 'Đạt yêu cầu'
              : status == 'NeedsRevision'
              ? 'Cần luyện thêm'
              : 'Đã nộp • Chờ chấm',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Nhận xét kiểm thử'),
        status == 'Submitted' ? findsNothing : findsOneWidget,
      );
      await close(tester);
    });
  }

  testWidgets('each playback retry fetches a fresh URL and hides SDK errors', (
    tester,
  ) async {
    failPlayback = true;
    await open(
      tester,
      screen: const PracticeSubmissionDetailScreen(
        submissionId: 'submission-test',
      ),
      overrideSubmission: false,
    );
    expect(repository.detailCalls, 1);
    for (var attempt = 0; attempt < 2; attempt++) {
      await tester.tap(
        find.widgetWithIcon(IconButton, Icons.play_arrow_rounded),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(repository.detailCalls, 2 + attempt);
      expect(find.textContaining('token='), findsNothing);
      expect(tester.takeException(), isNull);
    }
    expect(
      find.text(
        'Không thể phát bản thu. Vui lòng thử lại để lấy liên kết mới.',
      ),
      findsWidgets,
    );
    await close(tester);
  });

  test('storage failure is translated without the server detail', () {
    expect(
      ErrorMessages.forException(
        const ServerException(
          code: 'EXTERNAL_STORAGE_FAILED',
          message: 'Cloudinary provider detail',
        ),
      ),
      'Dịch vụ lưu trữ đang gặp sự cố. Vui lòng thử lại sau.',
    );
  });
}
