import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmonia_mobile/app/app.dart';
import 'package:harmonia_mobile/app/router/app_router.dart';
import 'package:harmonia_mobile/core/di/core_providers.dart';
import 'package:harmonia_mobile/core/session/session_manager.dart';
import 'package:harmonia_mobile/core/storage/secure_storage_service.dart';
import 'package:harmonia_mobile/features/auth/presentation/forgot_password_screen.dart';
import 'package:harmonia_mobile/features/auth/presentation/login_screen.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'HarmoniaApp boots and redirects unauthenticated user to LoginScreen in real mode',
    (WidgetTester tester) async {
      final session = SessionManager(SecureStorageService());
      await session.initialize();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionManagerProvider.overrideWithValue(session)],
          child: const HarmoniaApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Verify LoginScreen is displayed
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('Đăng nhập'), findsOneWidget);
      final googleLabel = find.text('Đăng nhập bằng Google');
      final googleButton = find.widgetWithText(
        OutlinedButton,
        'Đăng nhập bằng Google',
      );
      final googleIcon = find.descendant(
        of: googleButton,
        matching: find.byType(Image),
      );
      final iconToLabelGap =
          tester.getTopLeft(googleLabel).dx - tester.getTopRight(googleIcon).dx;
      expect(iconToLabelGap, inInclusiveRange(0, 12));
      final groupCenter =
          (tester.getTopLeft(googleIcon).dx +
              tester.getTopRight(googleLabel).dx) /
          2;
      expect(groupCenter, closeTo(tester.getCenter(googleButton).dx, 1));
      expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
    },
  );

  testWidgets(
    'forgot password opens a separate screen and keeps entered email',
    (WidgetTester tester) async {
      final session = SessionManager(SecureStorageService());
      await session.initialize();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionManagerProvider.overrideWithValue(session)],
          child: const HarmoniaApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextFormField).first,
        'member@example.com',
      );
      await tester.tap(find.text('Quên mật khẩu?'));
      await tester.pumpAndSettle();

      expect(find.byType(ForgotPasswordScreen), findsOneWidget);
      expect(find.text('Quên mật khẩu?'), findsOneWidget);
      expect(find.text('member@example.com'), findsOneWidget);
    },
  );

  testWidgets('login fits a narrow screen with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const supportChannel = MethodChannel('harmonia/support');
    final messenger = tester.binding.defaultBinaryMessenger;
    MethodCall? emailRequest;
    messenger.setMockMethodCallHandler(supportChannel, (call) async {
      emailRequest = call;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(supportChannel, null));

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final emailLink = find.widgetWithText(
      TextButton,
      'harmoniafall26@gmail.com',
    );
    await tester.ensureVisible(emailLink);
    await tester.pumpAndSettle();
    await tester.tap(emailLink);
    await tester.pumpAndSettle();

    expect(emailRequest?.method, 'openEmail');
    expect(emailRequest?.arguments, 'mailto:harmoniafall26@gmail.com');
    expect(tester.getCenter(find.text('hoặc')).dx, closeTo(160, 1));
    expect(tester.takeException(), isNull);
    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets(
    'HarmoniaApp with authenticated session displays HomeScreen with navigation tabs',
    (WidgetTester tester) async {
      final session = SessionManager(SecureStorageService());
      session.markAuthenticated(role: 'ChoirMember');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionManagerProvider.overrideWithValue(session)],
          child: const HarmoniaApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final navigation = tester.widget<NavigationBar>(
        find.byType(NavigationBar),
      );
      expect(
        navigation.destinations.cast<NavigationDestination>().map(
          (destination) => destination.label,
        ),
        ['Trang chủ', 'Lịch', 'Tài liệu', 'Luyện tập', 'Cá nhân'],
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(HarmoniaApp)),
      );
      final router = container.read(appRouterProvider);
      router.go('/music-library');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Thư viện thánh ca'), findsOneWidget);
      final libraryNavigation = tester.widget<NavigationBar>(
        find.byType(NavigationBar),
      );
      expect(libraryNavigation.selectedIndex, 2);

      expect(find.byType(BackButtonIcon), findsOneWidget);
      await tester.tap(find.byTooltip('Quay lại'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(router.routeInformationProvider.value.uri.path, '/home');
      expect(find.text('Luyện tập'), findsOneWidget);

      await tester.tap(find.widgetWithText(NavigationDestination, 'Luyện tập'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(router.routeInformationProvider.value.uri.path, '/practice');
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        3,
      );
    },
  );
}
