// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/nostr/nostr_service.dart';
import '../../../../core/theme/app_theme.dart';

/// Экран «Аккаунт»: имя, «О себе», номер телефона и имя пользователя —
/// как в привычных мессенджерах. Номер публикуется (хешем) в каталог
/// на Nostr-релеях, чтобы знакомые нашли вас по телефону.
class SettingsAccountScreen extends StatefulWidget {
  const SettingsAccountScreen({super.key});

  @override
  State<SettingsAccountScreen> createState() => _SettingsAccountScreenState();
}

class _SettingsAccountScreenState extends State<SettingsAccountScreen> {
  final _nameController = TextEditingController();
  final _aboutController = TextEditingController();
  final _usernameController = TextEditingController();
  String _phone = '';
  bool _loaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _nameController.text = prefs.getString('profile_name') ?? '';
      _aboutController.text = prefs.getString('profile_about') ?? '';
      _usernameController.text = prefs.getString('profile_username') ?? '';
      _phone = prefs.getString('profile_phone') ?? '';
      _loaded = true;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('profile_name', _nameController.text.trim());
    await prefs.setString('profile_about', _aboutController.text.trim());
    await prefs.setString('profile_username', _usernameController.text.trim());
    // Если поменяли номер — публикуем новый хеш в каталоге
    final newPhone = _phone.replaceAll(RegExp(r'\D'), '');
    await prefs.setString('profile_phone', newPhone);
    if (newPhone.length >= 10) {
      if (!NostrService.instance.isReady) {
        await NostrService.instance.start();
      }
      NostrService.instance
          .publishPhoneDirectory(newPhone, name: _nameController.text.trim())
          .catchError((_) {});
    }
    if (mounted) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Сохранено')),
      );
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _aboutController.dispose();
    _usernameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Аккаунт')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                // ── Имя ─────────────────────────────────────────────
                const _GroupLabel('Имя'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _nameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      hintText: 'Имя',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                ),

                // ── О себе ──────────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: TextField(
                    controller: _aboutController,
                    maxLength: 140,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      hintText: 'О себе',
                      helperText: 'Напишите немного о себе',
                      prefixIcon: Icon(Icons.notes_outlined),
                    ),
                  ),
                ),

                // ── Информация о Вас ────────────────────────────────
                const _GroupLabel('Информация о Вас'),
                _InfoTile(
                  icon: Icons.phone,
                  iconColor: const Color(0xFF10B981),
                  title: _phone.isEmpty ? 'Добавьте номер' : _formatPhone(_phone),
                  subtitle: 'Номер телефона — по нему вас найдут знакомые',
                  onTap: () => _editPhone(),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _usernameController,
                    decoration: const InputDecoration(
                      hintText: 'username',
                      prefixIcon: Icon(Icons.alternate_email),
                      helperText: 'Имя пользователя',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                _InfoTile(
                  icon: Icons.key,
                  iconColor: const Color(0xFF8B5CF6),
                  title: _shortNpub(),
                  subtitle: 'Ваш ЧАРО-ID — им делятся вместо номера',
                  onTap: () => _copyNpub(),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: const Icon(Icons.check),
                    label: const Text('Сохранить'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 48),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  // ─── Смена номера ────────────────────────────────────────────────
  Future<void> _editPhone() async {
    final controller = TextEditingController(text: _phone);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Изменить номер'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(hintText: '+7 999 123-45-67'),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Сохранить')),
        ],
      ),
    );
    if (confirmed == true) {
      final digits = controller.text.replaceAll(RegExp(r'\D'), '');
      if (digits.length >= 10) {
        setState(() => _phone = digits);
        await _save();
      }
    }
    controller.dispose();
  }

  String _formatPhone(String digits) {
    if (digits.length == 11) {
      return '+${digits[0]} (${digits.substring(1, 4)}) ${digits.substring(4, 7)}-'
          '${digits.substring(7, 9)}-${digits.substring(9)}';
    }
    return digits;
  }

  String _shortNpub() {
    final npub = NostrService.instance.myNpub;
    if (npub.isEmpty) return 'Генерируется…';
    return '${npub.substring(0, 16)}…';
  }

  Future<void> _copyNpub() async {
    final npub = NostrService.instance.myNpub;
    if (npub.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: npub));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ЧАРО-ID скопирован')),
      );
    }
  }
}

/// Серый маленький заголовок группы — как в настройках мессенджеров.
class _GroupLabel extends StatelessWidget {
  final String text;
  const _GroupLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Text(
        text,
        style: context.typography.labelLarge?.copyWith(
          color: context.colors.onSurface.withOpacity(0.5),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Строка с круглой цветной иконкой, как в MAX/Telegram.
class _InfoTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _InfoTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: iconColor,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
      title: Text(title, style: context.typography.bodyLarge),
      subtitle: Text(subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.typography.bodySmall?.copyWith(
            color: context.colors.onSurface.withOpacity(0.55),
          )),
    );
  }
}
