import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:harmonia_mobile/core/di/core_providers.dart';
import 'package:harmonia_mobile/core/session/session_manager.dart';
import 'package:harmonia_mobile/core/storage/secure_storage_service.dart';
import 'package:harmonia_mobile/features/calendar/data/calendar_member_dto.dart';
import 'package:harmonia_mobile/features/calendar/data/calendar_repository.dart';
import 'package:harmonia_mobile/features/lookups/data/lookup_dto.dart';
import 'package:harmonia_mobile/features/lookups/data/lookups_api_service.dart';
import 'package:harmonia_mobile/features/practice/data/practice_models.dart';
import 'package:harmonia_mobile/features/practice/data/practice_repository.dart';
import 'package:harmonia_mobile/features/practice/presentation/practice_history_screen.dart';
import 'package:harmonia_mobile/features/profile/data/profile_repository.dart';
import 'package:harmonia_mobile/features/profile/presentation/participation_history_screen.dart';

import 'support/fake_practice_repository.dart';
import 'support/fake_profile_repository.dart';

class _HistoryRepository extends MockPracticeRepositoryImpl {
  _HistoryRepository({this.empty = false});

  bool empty;

  @override
  Future<PagedList<PracticeSubmissionDetail>> getMySubmissionsPaged({
    String? assignmentId,
    int pageNumber = 1,
    int pageSize = 20,
  }) async => PagedList(
    items: [
      if (!empty)
        PracticeSubmissionDetail(
          id: 'history-submission',
          practiceAssignmentId: 'history-assignment',
          attemptNo: 2,
          submittedAt: DateTime(2026, 10, 20, 19, 30),
          status: 'NeedsRevision',
          durationSeconds: 75,
          assignmentTitle: 'Luyện bài Ca Hiệp Lễ',
          assignmentDueDate: DateTime(2026, 10, 22, 21),
          feedbacks: const [
            PracticeFeedbackItem(
              id: 'history-feedback',
              result: 'NeedsRevision',
              comment: 'Chú ý giữ đúng cao độ ở câu cuối.',
              reviewerName: 'Giuse',
            ),
          ],
        ),
    ],
    pageNumber: pageNumber,
    pageSize: pageSize,
    totalCount: empty ? 0 : 1,
    totalPages: 1,
    hasPreviousPage: false,
    hasNextPage: false,
  );
}

class _PagedHistoryRepository extends _HistoryRepository {
  @override
  Future<PagedList<PracticeSubmissionDetail>> getMySubmissionsPaged({
    String? assignmentId,
    int pageNumber = 1,
    int pageSize = 20,
  }) async {
    final first = await super.getMySubmissionsPaged(
      pageNumber: pageNumber,
      pageSize: pageSize,
    );
    return PagedList(
      items: pageNumber == 1
          ? first.items
          : [
              PracticeSubmissionDetail(
                id: 'passed-attempt',
                practiceAssignmentId: 'passed-assignment',
                attemptNo: 1,
                submittedAt: DateTime(2026, 10, 19),
                status: 'Passed',
                durationSeconds: 30,
                assignmentTitle: 'Bài tập đã đạt',
              ),
            ],
      pageNumber: pageNumber,
      pageSize: pageSize,
      totalCount: 2,
      totalPages: 2,
      hasPreviousPage: pageNumber > 1,
      hasNextPage: pageNumber == 1,
    );
  }
}

class _TestSessionManager extends SessionManager {
  _TestSessionManager() : super(SecureStorageService());
}

class _HistoryLookups implements LookupsApiService {
  @override
  Future<List<LiturgicalSeasonDto>> getLiturgicalSeasons() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('profile history shows events and recordings in the same route', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _TestSessionManager();
    addTearDown(session.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const ParticipationHistoryScreen(),
        ),
        GoRoute(
          path: '/event-detail/:id',
          builder: (_, state) =>
              Scaffold(body: Text('Chi tiết ${state.pathParameters['id']}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileRepositoryProvider.overrideWithValue(
            MockProfileRepositoryImpl(),
          ),
          practiceRepositoryProvider.overrideWithValue(_HistoryRepository()),
          eventDetailProvider.overrideWith(
            (ref, id) async => MemberEventDetail.fromJson({
              'id': id,
              'eventDate': '2026-09-20',
              'massTypeName': 'Lễ Chúa nhật',
              'time': '09:00',
              'locationName': 'Nhà nguyện',
              'assignments': [
                {'skillId': 'alto', 'skillName': 'Giọng nữ trầm'},
              ],
              'rehearsals': [],
            }),
          ),
          lookupsApiServiceProvider.overrideWithValue(_HistoryLookups()),
          sessionManagerProvider.overrideWithValue(session),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Chúa nhật XXVI Thường niên'), findsOneWidget);
    expect(find.text('Mùa phụng vụ'), findsOneWidget);
    expect(find.text('27/09/2026'), findsOneWidget);
    expect(find.text('Phản hồi: Đã xác nhận'), findsOneWidget);
    expect(find.text('Phân công: Soprano'), findsOneWidget);
    final untitledEvent = find.text('Lễ Chúa nhật');
    await tester.ensureVisible(untitledEvent);
    final untitledCard = find.ancestor(
      of: untitledEvent,
      matching: find.byType(Card),
    );
    for (final label in [
      '20/09/2026',
      'Phản hồi: Chưa phản hồi',
      'Phân công: Giọng nữ trầm',
      '0/1',
      'Chưa có bài tập',
    ]) {
      expect(
        find.descendant(of: untitledCard, matching: find.text(label)),
        findsOneWidget,
      );
    }
    await tester.tap(untitledEvent);
    await tester.pumpAndSettle();
    expect(find.text('Chi tiết event-02'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Chúa nhật XXVI Thường niên'));

    await tester.tap(find.text('Bản thu'));
    await tester.pumpAndSettle();
    expect(find.text('Lịch sử tham gia & luyện tập'), findsOneWidget);
    expect(find.text('Luyện bài Ca Hiệp Lễ'), findsOneWidget);
    expect(find.text('Mùa phụng vụ').hitTestable(), findsNothing);

    await tester.tap(find.text('Tham gia'));
    await tester.pumpAndSettle();
    expect(
      find.text('Chúa nhật XXVI Thường niên').hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reloads a cached empty history when the screen opens', (
    tester,
  ) async {
    final repository = _HistoryRepository(empty: true);
    final session = _TestSessionManager();
    addTearDown(session.dispose);
    final container = ProviderContainer.test(
      overrides: [
        practiceRepositoryProvider.overrideWithValue(repository),
        sessionManagerProvider.overrideWithValue(session),
      ],
    );
    final history = practiceSubmissionsNotifierProvider(null);
    final subscription = container.listen(history, (_, _) {});
    addTearDown(subscription.close);
    await container.read(history.notifier).loadInitial();
    expect(container.read(history).items, isEmpty);
    repository.empty = false;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PracticeHistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1 bản thu đã nộp'), findsOneWidget);
    expect(find.text('Luyện bài Ca Hiệp Lễ'), findsOneWidget);
  });

  testWidgets('centers the empty message below the submission summary', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _TestSessionManager();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          practiceRepositoryProvider.overrideWithValue(
            _HistoryRepository(empty: true),
          ),
          sessionManagerProvider.overrideWithValue(session),
        ],
        child: const MaterialApp(home: PracticeHistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final summary = tester.getRect(find.text('0 bản thu đã nộp'));
    final viewport = tester.getRect(find.byType(CustomScrollView));
    final message = tester.getCenter(
      find.text('Bạn chưa có bản thu luyện tập nào.'),
    );
    expect(message.dx, closeTo(viewport.center.dx, 1));
    expect(message.dy, closeTo((summary.bottom + viewport.bottom) / 2, 52));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a status filter keeps older pages available on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = _TestSessionManager();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          practiceRepositoryProvider.overrideWithValue(
            _PagedHistoryRepository(),
          ),
          sessionManagerProvider.overrideWithValue(session),
        ],
        child: const MaterialApp(home: PracticeHistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Đạt yêu cầu (0)').hitTestable().last);
    await tester.pumpAndSettle();
    expect(
      find.text('Không có bản thu đã tải thuộc trạng thái này.'),
      findsOneWidget,
    );

    final loadMore = find.text('Tải thêm lần nộp');
    await tester.ensureVisible(loadMore);
    await tester.pumpAndSettle();
    await tester.tap(loadMore);
    await tester.pumpAndSettle();

    expect(find.text('Bài tập đã đạt'), findsOneWidget);
    expect(find.text('Luyện bài Ca Hiệp Lễ'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows submission status, dates, and director feedback', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          practiceRepositoryProvider.overrideWithValue(_HistoryRepository()),
          sessionManagerProvider.overrideWithValue(_TestSessionManager()),
        ],
        child: const MaterialApp(home: PracticeHistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Luyện bài Ca Hiệp Lễ'), findsOneWidget);
    expect(find.text('Cần luyện thêm'), findsOneWidget);
    expect(find.text('20/10/2026 • 19:30'), findsOneWidget);
    expect(find.text('22/10/2026 • 21:00'), findsOneWidget);
    expect(find.text('Chú ý giữ đúng cao độ ở câu cuối.'), findsOneWidget);
  });
}
