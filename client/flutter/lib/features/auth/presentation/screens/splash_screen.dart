// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../i18n/localizations_delegate.dart';
import '../bloc/auth_bloc.dart';

/// Экран-заставка: тёмный градиент, иконка приложения с мягким свечением,
/// «дышащая» анимация логотипа, тонкий индикатор загрузки и версия.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  StreamSubscription<AuthState>? _authSub;
  bool _navigated = false;
  Timer? _timeoutTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..forward();
    _navigateNext();
  }

  Future<void> _navigateNext() async {
    // Минимальное время показа заставки — 2.2 с (анимация логотипа)
    final minShow = Future<void>.delayed(const Duration(milliseconds: 2200));

    final authBloc = context.read<AuthBloc>();
    final state = authBloc.state;

    // Сессия уже восстановлена (автономный режим — мгновенно)
    if (state is AuthAuthenticated || state is AuthUnauthenticated) {
      await minShow;
      _go(state is AuthAuthenticated);
      return;
    }

    // Иначе ждём решения AuthBloc: стрим срабатывает, когда проверка
    // токена завершится (серверный режим может думать до 15 с —
    // таймера 2.2 с уже недостаточно, и авторизация «терялась»).
    final decided = Completer<bool>();
    _authSub = authBloc.stream.listen((s) {
      if (!decided.isCompleted) {
        if (s is AuthAuthenticated) {
          decided.complete(true);
        } else if (s is AuthUnauthenticated) {
          decided.complete(false);
        }
      }
    });

    // Страховочный таймаут: если сервер молчит дольше 20 с —
    // считаем сессию несуществующей (обычно это serverless-сборка).
    _timeoutTimer = Timer(const Duration(seconds: 20), () {
      if (!decided.isCompleted) decided.complete(false);
    });

    final authenticated = await decided.future;
    await minShow;
    _go(authenticated);
  }

  void _go(bool authenticated) {
    if (!mounted || _navigated) return;
    _navigated = true;
    _authSub?.cancel();
    _timeoutTimer?.cancel();
    context.go(authenticated ? '/chats' : '/login');
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _timeoutTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Плавный вход…
    final entrance = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.45, curve: Curves.easeOutCubic),
    );

    return Scaffold(
      body: Container(
        // Глубокий тёмный градиент — премиально в любой теме
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0B1220), Color(0xFF101A2E), Color(0xFF0B1220)],
            stops: [0.0, 0.55, 1.0],
          ),
        ),
        child: Stack(
          children: [
            // Мягкое цветовое пятно за логотипом
            Center(
              child: FadeTransition(
                opacity: entrance,
                child: Container(
                  width: 340,
                  height: 340,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        const Color(0xFF3D7BFF).withOpacity(0.18),
                        const Color(0xFF3D7BFF).withOpacity(0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Иконка приложения со свечением
                  FadeTransition(
                    opacity: entrance,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.82,
                        end: 1.0,
                      ).animate(entrance),
                      child: AnimatedBuilder(
                        animation: _controller,
                        builder: (context, child) => Transform.rotate(
                          // Едва заметное покачивание
                          angle: math.sin(_controller.value * math.pi) * 0.03,
                          child: child,
                        ),
                        child: Container(
                          width: 108,
                          height: 108,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(26),
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF2E5FE8), Color(0xFF0B1220)],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(
                                  0xFF3D7BFF,
                                ).withOpacity(0.35),
                                blurRadius: 42,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(22),
                            child: Image.asset(
                              'assets/icons/app_icon.png',
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  // Вордмарк
                  FadeTransition(
                    opacity: entrance,
                    child: const Text(
                      'ЧАРО',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 10,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FadeTransition(
                    opacity: entrance,
                    child: Text(
                      'Быстрый. Приватный. Мощный.',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.55),
                        fontSize: 14,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  const SizedBox(height: 48),
                  // Тонкий индикатор загрузки
                  FadeTransition(
                    opacity: entrance,
                    child: BreathingBar(controller: _controller),
                  ),
                ],
              ),
            ),
            // Версия — внизу
            Positioned(
              left: 0,
              right: 0,
              bottom: 32,
              child: FadeTransition(
                opacity: entrance,
                child: Text(
                  'ЧАРО v${AppConstants.appVersion} · работает без сервера',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.30),
                    fontSize: 12,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Тонкая полоска прогресса, мягко «плывущая» по ширине.
class BreathingBar extends StatelessWidget {
  final AnimationController controller;

  const BreathingBar({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final t = controller.value;
        // Ползунок ходит туда-обратно по синусоиде
        final pos = (math.sin(t * math.pi * 2 - math.pi / 2) + 1) / 2;
        return Container(
          width: 132,
          height: 3,
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.08),
            borderRadius: BorderRadius.circular(2),
          ),
          child: Align(
            alignment: Alignment(-1.0 + 2.0 * pos, 0),
            child: Container(
              width: 44,
              height: 3,
              decoration: BoxDecoration(
                color: const Color(0xFF6E9BFF),
                borderRadius: BorderRadius.circular(2),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF6E9BFF).withOpacity(0.7),
                    blurRadius: 8,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
