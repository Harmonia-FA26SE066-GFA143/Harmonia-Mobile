import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmonia_mobile/core/di/core_providers.dart';
import 'package:harmonia_mobile/core/realtime/signalr_service.dart';
import 'package:harmonia_mobile/core/session/session_manager.dart';
import 'package:harmonia_mobile/core/storage/secure_storage_service.dart';
import 'package:harmonia_mobile/features/calendar/data/calendar_dto.dart'
    show PublicAppSettings;
import 'package:harmonia_mobile/features/calendar/data/calendar_repository.dart'
    show publicAppSettingsProvider;
import 'package:harmonia_mobile/features/lookups/data/lookup_dto.dart';
import 'package:harmonia_mobile/features/lookups/data/lookups_api_service.dart';
import 'package:harmonia_mobile/features/notifications/data/notification_dto.dart';
import 'package:harmonia_mobile/features/profile/data/profile_models.dart';
import 'package:harmonia_mobile/features/profile/data/profile_repository.dart';

import 'package:harmonia_mobile/app/theme/app_theme.dart';
import 'package:harmonia_mobile/features/profile/presentation/profile_screen.dart';

import 'support/fake_profile_repository.dart';

class _SignalR extends SignalRService {
  _SignalR(super.storage);
  @override
  Future<void> connect() async {}
  final events = StreamController<Map<String, dynamic>>.broadcast();
  final connections = StreamController<void>.broadcast();
  @override
  Stream<void> get connectedStream => connections.stream;
  @override
  Stream<Map<String, dynamic>> get notificationStream => events.stream;
  @override
  void dispose() {
    events.close();
    connections.close();
    super.dispose();
  }
}

class _SkillLookups extends LookupsApiService {
  _SkillLookups(super.client);

  @override
  Future<List<SkillDto>> getSkills({String? categoryId}) async => [
    SkillDto.fromJson({
      'id': 'singing',
      'categoryId': 'voice',
      'name': 'Xướng đáp ca',
      'gender': 'Female',
    }),
    for (var index = 1; index <= 16; index++)
      SkillDto(id: 'voice-$index', categoryId: 'voice', name: 'Giọng $index'),
    const SkillDto(id: 'organ', categoryId: 'instrument', name: 'Đàn organ'),
  ];
}

class _Profiles extends MockProfileRepositoryImpl {
  final declarationRequests = <List<String>>[];
  final failDeclarationsOnce = <String, String>{};
  @override
  Future<SkillDeclaration<MemberSkill>> declareSkills(
    List<String> skillIds,
  ) async {
    declarationRequests.add(skillIds);
    final failed = {
      for (final id in skillIds)
        id: ?failDeclarationsOnce.remove(id),
    };
    final result = await super.declareSkills(
      skillIds.where((id) => !failed.containsKey(id)).toList(),
    );
    skills = [...skills, ...result.declared];
    return (declared: result.declared, failed: failed);
  }

  @override
  Future<MemberSkill?> getSkillById(String id) async =>
      skills.where((s) => s.id == id).firstOrNull;

  List<MemberSkill> skills = [_skill(SkillApprovalStatus.pending)];
  final statuses = <String?>[];
  Completer<PagedList<MemberSkill>>? nextResponse;

  @override
  Future<PagedList<MemberSkill>> getSkillsPaged({
    String? status,
    int pageNumber = 1,
    int pageSize = 50,
  }) async {
    statuses.add(status);
    final response = nextResponse;
    nextResponse = null;
    if (response != null) return response.future;
    final filtered = skills
        .where(
          (s) =>
              status == null ||
              s.status.name.toLowerCase() == status.toLowerCase(),
        )
        .toList();
    return PagedList<MemberSkill>(
      items: filtered.skip((pageNumber - 1) * pageSize).take(pageSize).toList(),
      pageNumber: pageNumber,
      pageSize: pageSize,
      totalCount: filtered.length,
      totalPages: (filtered.length / pageSize).ceil(),
      hasPreviousPage: pageNumber > 1,
      hasNextPage: pageNumber * pageSize < filtered.length,
    );
  }
}

MemberSkill _skill(SkillApprovalStatus status) => MemberSkill(
  id: 'declaration',
  name: 'Thanh nhạc',
  categoryName: 'Giọng hát',
  status: status,
  rejectReason: status == SkillApprovalStatus.rejected
      ? 'Cần luyện thêm'
      : null,
);

PagedList<MemberSkill> _page(List<MemberSkill> items) => PagedList(
  items: items,
  pageNumber: 1,
  pageSize: 10,
  totalCount: items.length,
  totalPages: 1,
  hasPreviousPage: false,
  hasNextPage: false,
);

Map<String, dynamic> _review({
  String id = 'review',
  Object type = 'SkillReview',
}) => {
  'id': id,
  'type': type,
  'title': 'Kết quả duyệt kỹ năng',
  'content': '',
  'referenceType': (type == 6 || type == 'SkillReview')
      ? 'MemberSkill'
      : 'PracticeAssignment',
  'referenceId': 'declaration',
  'isRead': false,
  'createdAt': '2026-10-17T00:00:00Z',
};

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late SessionManager session;
  late _SignalR signalR;
  late _Profiles profiles;

  setUp(() async {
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
    binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (
      message,
    ) async {
      final key = const StringCodec().decodeMessage(message)!;
      if (key == 'AssetManifest.bin') {
        return const StandardMessageCodec().encodeMessage(fontAssets);
      }
      if (key.startsWith('fonts/PlusJakartaSans-')) return ByteData(0);
      return null;
    });
    FlutterSecureStorage.setMockInitialValues({});
    final storage = SecureStorageService();
    session = SessionManager(storage);
    await session.markAuthenticated(role: 'ChoirMember');
    signalR = _SignalR(storage);
    profiles = _Profiles();
    container = ProviderContainer(
      overrides: [
        sessionManagerProvider.overrideWithValue(session),
        signalRServiceProvider.overrideWithValue(signalR),
        profileRepositoryProvider.overrideWithValue(profiles),
        publicAppSettingsProvider.overrideWith(
          (ref) async => const PublicAppSettings(choirName: 'Ca đoàn kiểm thử'),
        ),
        lookupsApiServiceProvider.overrideWith(
          (ref) => _SkillLookups(ref.watch(apiClientProvider)),
        ),
      ],
    );
  });
  tearDown(() {
    container.dispose();
    signalR.dispose();
    session.dispose();
  });

  test(
    'decodes backend SkillReview instead of falling back to director note',
    () {
      expect(NotificationDto.fromJson(_review()).type.name, 'skillReview');
      expect(
        NotificationDto.fromJson(_review(type: 6)).type.name,
        'skillReview',
      );
      expect(
        NotificationDto.fromJson(_review(type: 'EventPublished')).type,
        NotificationType.weekPublished,
      );
    },
  );

  test('approval updates the mounted skills list and duplicate events do not refetch', () async {
    await container.read(memberSkillsNotifierProvider.notifier).loadInitial();
    expect(
      container.read(memberSkillsNotifierProvider).items.single.status,
      SkillApprovalStatus.pending,
    );
    profiles.skills = [_skill(SkillApprovalStatus.approved)];
    signalR.events.add(_review());
    await pumpEventQueue();
    expect(
      container.read(memberSkillsNotifierProvider).items.single.status,
      SkillApprovalStatus.approved,
    );
    final count = profiles.statuses.length;
    signalR.events.add(_review());
    signalR.events.add(_review(id: 'unrelated', type: 4));
    await pumpEventQueue();
    expect(profiles.statuses.length, count);
  });

  test('rejection refresh respects the selected Pending filter', () async {
    await container
        .read(memberSkillsNotifierProvider.notifier)
        .loadInitial(status: 'Pending');
    profiles.skills = [_skill(SkillApprovalStatus.rejected)];
    signalR.events.add(_review());
    await pumpEventQueue();
    final state = container.read(memberSkillsNotifierProvider);
    expect(state.items, isEmpty);
    expect(state.totalCount, 0);
    expect(profiles.statuses.last, 'Pending');
  });

  test('approval during initial load wins over stale Pending response without stuck loading', () async {
    final pending = Completer<PagedList<MemberSkill>>();
    profiles.nextResponse = pending;
    final loading = container
        .read(memberSkillsNotifierProvider.notifier)
        .loadInitial();
    profiles.skills = [_skill(SkillApprovalStatus.approved)];
    signalR.events.add(_review());
    await pumpEventQueue();
    pending.complete(_page([_skill(SkillApprovalStatus.pending)]));
    await loading;
    final state = container.read(memberSkillsNotifierProvider);
    expect(state.items.single.status, SkillApprovalStatus.approved);
    expect(state.isLoading, isFalse);
    expect(state.isRefreshing, isFalse);
  });

  test('reconnect catches up a decision missed while offline', () async {
    await container.read(memberSkillsNotifierProvider.notifier).loadInitial();
    profiles.skills = [_skill(SkillApprovalStatus.approved)];
    signalR.connections.add(null);
    await pumpEventQueue();
    expect(
      container.read(memberSkillsNotifierProvider).items.single.status,
      SkillApprovalStatus.approved,
    );
  });
  test(
    'load more waits for realtime refresh before choosing the next page',
    () async {
      profiles.skills = List.generate(
        40,
        (i) => MemberSkill(
          id: 'skill-$i',
          name: 'Thanh nhạc $i',
          categoryName: 'Giọng hát',
          status: SkillApprovalStatus.approved,
        ),
      );
      final notifier = container.read(memberSkillsNotifierProvider.notifier);
      await notifier.loadInitial();
      await notifier.loadMore();
      await notifier.loadMore();
      expect(container.read(memberSkillsNotifierProvider).pageNumber, 3);
      final response = Completer<PagedList<MemberSkill>>();
      profiles.nextResponse = response;
      final refreshing = notifier.refresh();
      final calls = profiles.statuses.length;
      await notifier.loadMore();
      expect(profiles.statuses.length, calls);
      response.complete(
        PagedList(
          items: profiles.skills.take(10).toList(),
          pageNumber: 1,
          pageSize: 10,
          totalCount: 40,
          totalPages: 4,
          hasPreviousPage: false,
          hasNextPage: true,
        ),
      );
      await refreshing;
      await notifier.loadMore();
      final state = container.read(memberSkillsNotifierProvider);
      expect(state.pageNumber, 2);
      expect(
        state.items.map((s) => s.id),
        List.generate(20, (i) => 'skill-$i'),
      );
    },
  );

  testWidgets(
    'open skill detail shows the new rejection reason without reopening',
    (tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chưa xác minh được ca đoàn'), findsOneWidget);
      final skill = find.text('Thanh nhạc');
      await tester.scrollUntilVisible(skill, 160);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(skill), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(skill);
      await tester.pumpAndSettle();
      expect(find.text('Chi tiết kỹ năng'), findsOneWidget);
      expect(find.text('Cần luyện thêm'), findsNothing);
      profiles.skills = [_skill(SkillApprovalStatus.rejected)];
      signalR.events.add(_review());
      await tester.pumpAndSettle();
      expect(find.text('Cần luyện thêm'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final failureCode in [
    null,
    'SERVER_ERROR',
    'MEMBER_SKILL_ALREADY_DECLARED',
  ]) {
    testWidgets(
      'active skills are locked during declaration; failure=$failureCode',
      (tester) async {
        tester.view.physicalSize = const Size(360, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        profiles.skills = [
          for (var i = 0; i < 50; i++)
            MemberSkill(
              id: 'existing-$i',
              skillId: 'hidden-$i',
              name: 'Kỹ năng cũ $i',
              categoryName: 'Giọng hát',
              status: SkillApprovalStatus.pending,
            ),
          for (final (id, status) in [
            ('VOICE-13', SkillApprovalStatus.pending),
            ('voice-14', SkillApprovalStatus.approved),
            ('voice-15', SkillApprovalStatus.rejected),
            ('voice-16', SkillApprovalStatus.revoked),
          ])
            MemberSkill(
              id: 'existing-$id',
              skillId: id,
              name: id,
              categoryName: 'Giọng hát',
              status: status,
            ),
        ];

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: const ProfileScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final declare = find.text('Khai báo');
        await tester.scrollUntilVisible(declare, 150);
        await tester.pumpAndSettle();
        await tester.tap(declare);
        await tester.pumpAndSettle();
        expect(find.text('Khai báo kỹ năng mới'), findsOneWidget);
        expect(find.text('Cấp độ năng lực'), findsNothing);
        expect(
          find.text(
            'Hãy cập nhật giới tính trong hồ sơ để khai báo kỹ năng này.',
          ),
          findsOneWidget,
        );
        final submit = find.widgetWithText(
          FilledButton,
          'Gửi bản khai kỹ năng (0)',
        );
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        final restricted = find.widgetWithText(
          CheckboxListTile,
          'Xướng đáp ca',
        );
        expect(tester.widget<CheckboxListTile>(restricted).onChanged, isNull);
        for (final name in ['Giọng 13', 'Giọng 14']) {
          final tile = find.widgetWithText(CheckboxListTile, name);
          final widget = tester.widget<CheckboxListTile>(tile);
          expect(widget.onChanged, isNull);
          expect(widget.value, isFalse);
          expect(
            find.descendant(
              of: tile,
              matching: find.text('Bạn đã khai báo kỹ năng này trước đó.'),
            ),
            findsOneWidget,
          );
        }
        for (final name in ['Giọng 15', 'Giọng 16']) {
          final tile = find.widgetWithText(CheckboxListTile, name);
          expect(tester.widget<CheckboxListTile>(tile).onChanged, isNotNull);
        }
        final firstSkill = find.widgetWithText(CheckboxListTile, 'Giọng 1');
        await tester.ensureVisible(firstSkill);
        await tester.tap(firstSkill);
        await tester.pumpAndSettle();
        final organ = find.widgetWithText(CheckboxListTile, 'Đàn organ');
        expect(organ.hitTestable(), findsNothing);
        await tester.ensureVisible(organ);
        await tester.tap(organ);
        await tester.pumpAndSettle();
        if (failureCode != null) {
          profiles.failDeclarationsOnce['organ'] = failureCode;
        }
        await tester.tap(find.text('Gửi bản khai kỹ năng (2)'));
        await tester.pumpAndSettle();

        if (failureCode != null) {
          expect(find.text('Khai báo kỹ năng mới'), findsOneWidget);
          expect(tester.widget<CheckboxListTile>(firstSkill).onChanged, isNull);
          if (failureCode == 'MEMBER_SKILL_ALREADY_DECLARED') {
            expect(tester.widget<CheckboxListTile>(organ).onChanged, isNull);
            expect(tester.widget<CheckboxListTile>(organ).value, isFalse);
            expect(tester.widget<FilledButton>(submit).onPressed, isNull);
            await tester.tap(find.text('Hủy'));
          } else {
            expect(find.textContaining('Chưa gửi được:'), findsOneWidget);
            await tester.tap(find.text('Gửi bản khai kỹ năng (1)'));
          }
          await tester.pumpAndSettle();
        }

        expect(find.text('Khai báo kỹ năng mới'), findsNothing);
        expect(
          profiles.skills.any((skill) => skill.skillId == 'organ'),
          failureCode != 'MEMBER_SKILL_ALREADY_DECLARED',
        );
        expect(profiles.declarationRequests, [
          ['voice-1', 'organ'],
          if (failureCode == 'SERVER_ERROR') ['organ'],
        ]);
        expect(
          profiles.skills.where((skill) => skill.skillId == 'voice-1'),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('returning from background catches up a missed approval', (
    tester,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    profiles.skills = [_skill(SkillApprovalStatus.approved)];
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(
      container.read(memberSkillsNotifierProvider).items.single.status,
      SkillApprovalStatus.approved,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('late refresh cannot restore skills after logout', () async {
    await container.read(memberSkillsNotifierProvider.notifier).loadInitial();
    final pending = Completer<PagedList<MemberSkill>>();
    profiles.nextResponse = pending;
    signalR.events.add(_review());
    await pumpEventQueue();
    await session.endSession();
    pending.complete(_page([_skill(SkillApprovalStatus.approved)]));
    await pumpEventQueue();
    expect(container.read(memberSkillsNotifierProvider).items, isEmpty);
    final count = profiles.statuses.length;
    signalR.events.add(_review(id: 'late-event'));
    await pumpEventQueue();
    expect(profiles.statuses.length, count);
  });
}
