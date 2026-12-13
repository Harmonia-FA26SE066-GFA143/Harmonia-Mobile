import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmonia_mobile/app/widgets/member_choir_visuals.dart';
import 'package:harmonia_mobile/core/di/core_providers.dart';
import 'package:harmonia_mobile/core/session/session_manager.dart';
import 'package:harmonia_mobile/core/storage/secure_storage_service.dart';
import 'package:harmonia_mobile/features/calendar/data/calendar_dto.dart';
import 'package:harmonia_mobile/features/calendar/data/calendar_repository.dart';
import 'package:harmonia_mobile/features/lookups/data/lookup_dto.dart';
import 'package:harmonia_mobile/features/lookups/data/lookups_api_service.dart';
import 'package:harmonia_mobile/features/practice/data/practice_repository.dart';
import 'package:harmonia_mobile/features/profile/data/profile_repository.dart';
import 'package:harmonia_mobile/features/profile/data/profile_models.dart';
import 'package:harmonia_mobile/features/profile/presentation/profile_screen.dart';

import 'support/fake_profile_repository.dart';

class _DeclarationLookups implements LookupsApiService {
  @override
  Future<List<SkillDto>> getSkills({String? categoryId}) async => const [
    SkillDto(id: 'piano', categoryId: 'music', name: 'Piano demo'),
    SkillDto(id: 'guitar', categoryId: 'music', name: 'Guitar demo'),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DeclarationRepository extends MockProfileRepositoryImpl {
  final uploads = <String, String>{};

  @override
  Future<MemberSkill> uploadSkillEvidence({
    required String id,
    required String filePath,
    void Function(int sent, int total)? onSendProgress,
  }) {
    uploads[id] = filePath;
    return super.uploadSkillEvidence(id: id, filePath: filePath);
  }
}

void main() {
  testWidgets('each selected skill uploads its own evidence', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final session = SessionManager(SecureStorageService());
    await session.markAuthenticated(role: 'ChoirMember');
    addTearDown(session.dispose);
    final repo = _DeclarationRepository();
    const channel = MethodChannel('harmonia/avatar_picker');
    final messenger = tester.binding.defaultBinaryMessenger;
    var picks = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      return 'not-a-real-picker-cache/test-evidence-${++picks}.wav';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionManagerProvider.overrideWithValue(session),
          profileRepositoryProvider.overrideWithValue(repo),
          lookupsApiServiceProvider.overrideWithValue(_DeclarationLookups()),
          publicAppSettingsProvider.overrideWith(
            (ref) async => const PublicAppSettings(choirName: 'Ca đoàn chung'),
          ),
        ],
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final declare = find.widgetWithText(TextButton, 'Khai báo');
    await tester.ensureVisible(declare);
    await tester.tap(declare);
    await tester.pumpAndSettle();
    final piano = find.byKey(const ValueKey('skill-evidence-piano'));
    final guitar = find.byKey(const ValueKey('skill-evidence-guitar'));
    expect(piano, findsNothing);
    expect(guitar, findsNothing);
    for (final (skill, evidence) in [
      ('Piano demo', piano),
      ('Guitar demo', guitar),
    ]) {
      await tester.tap(find.text(skill));
      await tester.pumpAndSettle();
      await tester.ensureVisible(evidence);
      await tester.tap(evidence);
      await tester.pumpAndSettle();
    }
    expect(find.text('test-evidence-1.wav'), findsOneWidget);
    expect(find.text('test-evidence-2.wav'), findsOneWidget);
    await tester.tap(find.text('Gửi bản khai kỹ năng (2)'));
    await tester.pumpAndSettle();
    expect(repo.uploads, {
      'declaration-piano': 'not-a-real-picker-cache/test-evidence-1.wav',
      'declaration-guitar': 'not-a-real-picker-cache/test-evidence-2.wav',
    });
  });

  testWidgets('paired dialog actions fit a narrow screen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  actions: [
                    MemberChoirStyle.pairedActions(
                      cancel: TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Hủy'),
                      ),
                      confirm: FilledButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Lưu thông tin'),
                      ),
                    ),
                  ],
                ),
              ),
              child: const Text('Chỉnh sửa'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Chỉnh sửa'));
    await tester.pumpAndSettle();

    final cancel = tester.getRect(find.widgetWithText(TextButton, 'Hủy'));
    final confirm = tester.getRect(find.byType(FilledButton));
    expect(confirm.top, greaterThan(cancel.bottom));
    expect(confirm.left, cancel.left);
    expect(confirm.width, cancel.width);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile sections fit a narrow layout with larger text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    FlutterSecureStorage.setMockInitialValues({});
    final session = SessionManager(SecureStorageService());
    await session.markAuthenticated(role: 'ChoirMember');
    addTearDown(session.dispose);
    var requestedPracticeRepository = false;
    const email = 'a-very-long-profile-address@example.test';

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionManagerProvider.overrideWithValue(session),
          profileRepositoryProvider.overrideWithValue(
            MockProfileRepositoryImpl(
              profile: MemberProfileDto.fromJson({
                ...MockProfileData.profileWithChoirs.toJson(),
                'email': email,
              }),
            ),
          ),
          practiceRepositoryProvider.overrideWith((ref) {
            requestedPracticeRepository = true;
            throw StateError('Profile should not load recordings');
          }),
          publicAppSettingsProvider.overrideWith(
            (ref) async => const PublicAppSettings(choirName: 'Ca đoàn chung'),
          ),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.8)),
            child: child!,
          ),
          home: const ProfileScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    final emailText = find.text(email);
    final emailParagraph = tester.renderObject<RenderParagraph>(emailText);
    expect(emailParagraph.maxLines, 1);
    expect(emailParagraph.didExceedMaxLines, isTrue);
    expect(emailParagraph.overflow, TextOverflow.ellipsis);
    await tester.longPress(emailText);
    await tester.pumpAndSettle();
    expect(find.text(email), findsNWidgets(2));

    expect(find.text('Ca đoàn'), findsOneWidget);
    expect(find.text(MockProfileData.choirNames.join(' · ')), findsOneWidget);
    expect(find.text('Ca đoàn chung'), findsNothing);

    final declareSkill = find.widgetWithText(TextButton, 'Khai báo');
    final skillsTitle = find.text('Kỹ năng & Thẩm định\nchuyên môn');
    await tester.scrollUntilVisible(declareSkill, 160);
    expect(
      tester.getTopLeft(declareSkill).dy,
      closeTo(tester.getTopLeft(skillsTitle).dy, 1),
    );
    expect(
      tester.getTopLeft(declareSkill).dx,
      greaterThan(tester.getTopRight(skillsTitle).dx),
    );

    await tester.scrollUntilVisible(find.text('Đăng xuất'), 160);
    expect(find.text('Luyện tập gần đây'), findsNothing);
    expect(requestedPracticeRepository, isFalse);
    final settingsTop = tester.getTopLeft(find.text('Cài đặt tài khoản')).dy;
    for (final label in [
      'Đề cử ca trưởng của tôi',
      'Lịch sử tham gia & luyện tập',
    ]) {
      expect(tester.getTopLeft(find.text(label)).dy, greaterThan(settingsTop));
    }
    expect(find.text('Sao chép mã hồ sơ ca viên'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Đăng xuất'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
