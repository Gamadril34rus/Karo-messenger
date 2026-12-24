// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/config/server_config.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/phone_field.dart';
import '../bloc/auth_bloc.dart';

/// Регистрация: имя и номер телефона — как в привычных мессенджерах.
/// Сервера у ЧАРО нет: аккаунт создаётся на устройстве, а номер
/// (в виде хеша) публикуется в каталог, чтобы знакомые нашли вас.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _nameController = TextEditingController();
  final _phoneFieldKey = GlobalKey<PhoneFieldState>();
  final _serverController = TextEditingController();
  bool _serverSectionOpen = false;

  @override
  void initState() {
    super.initState();
    // Сохранённый свой сервер (server-lite) — сразу раскрываем секцию
    ServerConfig.ensureLoaded().then((_) {
      final saved = ServerConfig.customRaw;
      if (saved.isNotEmpty && mounted) {
        setState(() {
          _serverController.text = saved;
          _serverSectionOpen = true;
        });
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _serverController.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameController.text.trim();
    final phone = _phoneFieldKey.currentState?.fullNumber ?? '';
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Введите имя')),
      );
      return;
    }
    if ((_phoneFieldKey.currentState?.isEmpty ?? true) ||
        phone.replaceAll(RegExp(r'\D'), '').length < 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Введите номер телефона')),
      );
      return;
    }
    // Свой сервер (server-lite) ИЛИ дефолтный сервер ЧАРО: серверный вход —
    // имя+телефон регистрируют аккаунт, затем вход по коду (код покажется на
    // следующем экране — SMS не нужны). Иначе — локальная регистрация
    // на устройстве, как раньше.
    // useServerAuth: дефолтный apiBaseUrl теперь наш Render-хост, но если
    // пользователь сбросил адрес на «без сервера» — остаёмся локальными.
    if (ServerConfig.isCustom || ServerConfig.useServerAuth) {
      context.read<AuthBloc>().add(
            AuthServerSignupRequested(name: name, phone: phone),
          );
      return;
    }
    context.read<AuthBloc>().add(
          AuthLocalSignupRequested(name: name, phone: phone),
        );
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<AuthBloc, AuthState>(
      listener: (context, state) {
        if (state is AuthAuthenticated) {
          context.go('/chats');
        }
        if (state is AuthOtpSent) {
          // Серверный вход: код придёт на следующем экране
          context.go('/verify', extra: {
            'identifier': state.identifier,
            'method': state.method,
            if (state.devCode != null) 'devCode': state.devCode,
          });
        }
        if (state is AuthError) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.message),
              backgroundColor: context.colors.error,
            ),
          );
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 40),

                  // Логотип
                  Center(
                    child: Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [context.colors.primary, context.colors.secondary],
                        ),
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: context.colors.primary.withOpacity(0.3),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.bolt,
                        color: Colors.white,
                        size: 48,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    AppConstants.appName,
                    style: context.typography.headlineLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Введите имя и номер телефона — как в привычном мессенджере',
                    style: context.typography.bodyMedium?.copyWith(
                      color: context.colors.onSurface.withOpacity(0.6),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 40),

                  TextField(
                    controller: _nameController,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      hintText: 'Ваше имя',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 16),
                  PhoneField(
                    key: _phoneFieldKey,
                    onSubmitted: (_) => _submit(),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'По номеру вас найдут знакомые из телефонной книги',
                    style: context.typography.bodySmall?.copyWith(
                      color: context.colors.onSurface.withOpacity(0.5),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),

                  // ── Свой сервер (server-lite) ────────────────────
                  // Приложение умеет работать с собственным сервером
                  // (server-lite/ в репозитории): введите адрес — и
                  // вход, чаты и звонки пойдут туда вместо локального
                  // режима. Пусто = локальный режим без сервера.
                  if (_serverSectionOpen) ...[
                    TextField(
                      controller: _serverController,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        hintText: 'http://192.168.1.5:3000',
                        prefixIcon: Icon(Icons.dns_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: () async {
                              await ServerConfig.setCustom(_serverController.text);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      ServerConfig.isCustom
                                          ? 'Сервер: ${ServerConfig.apiBaseUrl}'
                                          : 'Локальный режим (без сервера)',
                                    ),
                                  ),
                                );
                                setState(() {});
                              }
                            },
                            child: const Text('Сохранить'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () async {
                              _serverController.clear();
                              await ServerConfig.setCustom(null);
                              if (mounted) setState(() {});
                            },
                            child: const Text('Локально'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ] else
                    TextButton.icon(
                      onPressed: () => setState(() => _serverSectionOpen = true),
                      icon: Icon(
                        Icons.dns_outlined,
                        size: 18,
                        color: context.colors.onSurface.withOpacity(0.5),
                      ),
                      label: Text(
                        'Работать через свой сервер',
                        style: context.typography.bodySmall?.copyWith(
                          color: context.colors.onSurface.withOpacity(0.5),
                        ),
                      ),
                    ),

                  const SizedBox(height: 16),

                  BlocBuilder<AuthBloc, AuthState>(
                    builder: (context, state) {
                      final isLoading = state is AuthLoading;
                      return FilledButton(
                        onPressed: isLoading ? null : _submit,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(double.infinity, 52),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16)),
                        ),
                        child: isLoading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Продолжить'),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
