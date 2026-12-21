// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:charo_messenger/core/routing/app_router.dart';
import 'package:go_router/go_router.dart';
import 'package:charo_messenger/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:charo_messenger/features/settings/presentation/screens/settings_main_screen.dart';
import 'package:charo_messenger/features/auth/presentation/screens/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:charo_messenger/core/domain/charo_repository.dart';
import 'package:charo_messenger/core/network/ws_client.dart';

class MockCharoRepository extends Mock implements CharoRepository {}
class MockWsClient extends Mock implements WsClient {}
class MockAuthBloc extends Mock implements AuthBloc {
  @override
  AuthState get state => AuthUnauthenticated();

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

/// Регрессия v1.8.0: вход по имени и телефону, никаких автономных
/// режимов и Wi-Fi-связи, настройки — как в привычных мессенджерах.
void main() {
  setUpAll(() {
    registerFallbackValue(AuthRefreshRequested());
  });

  Widget wrap(Widget child) =>
      BlocProvider<AuthBloc>.value(value: MockAuthBloc(), child: MaterialApp(home: child));

  testWidgets('логин: имя и телефон, без OAuth и автономного режима',
      (tester) async {
    await tester.pumpWidget(wrap(const LoginScreen()));

    expect(find.text('Ваше имя'), findsOneWidget);
    expect(find.text('Продолжить'), findsOneWidget);
    // Ни автономного режима, ни соцсетей, ни email
    expect(find.textContaining('Автономный'), findsNothing);
    expect(find.textContaining('Google'), findsNothing);
    expect(find.textContaining('Email'), findsNothing);
  });

  testWidgets('настройки: группы как в привычных мессенджерах', (tester) async {
    await tester.pumpWidget(wrap(const SettingsMainScreen()));
    await tester.pumpAndSettle();

    // Список длинный: сначала верх, потом прокрутка до низа
    final topItems = [
      'Аккаунт',
      'Настройки чатов',
      'Конфиденциальность',
      'Уведомления',
    ];
    for (final item in topItems) {
      expect(find.text(item), findsWidgets, reason: 'пункт «$item» должен быть');
    }

    await tester.scrollUntilVisible(
      find.text('Политика конфиденциальности'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    for (final item in ['Данные и память', 'Энергосбережение', 'Язык', 'Политика конфиденциальности', 'О ЧАРО']) {
      expect(find.text(item), findsWidgets, reason: 'пункт «$item» должен быть');
    }
    // Сетевые/автономные экраны снесены
    expect(find.textContaining('Сеть и прокси'), findsNothing);
    expect(find.textContaining('Wi-Fi'), findsNothing);
    expect(find.textContaining('автоном'), findsNothing);
  });

  test('маршруты: /direct и /internet удалены', () {
    final router = AppRouter.router;
    final paths = router.configuration.routes
        .expand(_allPaths)
        .toSet();
    expect(paths, contains('/settings/account'));
    expect(paths, isNot(contains('/direct')));
    expect(paths, isNot(contains('/internet')));
  });
}

Iterable<String> _allPaths(RouteBase route) sync* {
  if (route is GoRoute) {
    yield route.path;
    for (final child in route.routes) {
      yield* _allPaths(child);
    }
  } else if (route is ShellRoute) {
    for (final child in route.routes) {
      yield* _allPaths(child);
    }
  }
}
