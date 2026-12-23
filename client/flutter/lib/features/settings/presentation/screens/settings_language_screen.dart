// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../i18n/localizations_delegate.dart';
import '../../../../shared/widgets/charo_widgets.dart';
import '../bloc/settings_bloc.dart';

/// Настройки языка — выбор применяется мгновенно через SettingsBloc
/// (MaterialApp пересобирается с новой locale) и сохраняется локально.
class SettingsLanguageScreen extends StatefulWidget {
  const SettingsLanguageScreen({super.key});

  @override
  State<SettingsLanguageScreen> createState() => _SettingsLanguageScreenState();
}

class _SettingsLanguageScreenState extends State<SettingsLanguageScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = CharoLocalizations.of(context);
    // Текущий язык — из состояния блока, а не локальной переменной
    final selectedLanguage = context.watch<SettingsBloc>().state.language;

    return Scaffold(
      appBar: AppBar(title: Text(l10n['language'])),
      body: Column(
        children: [
          // Search field
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: l10n['search_language'],
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),

          // System language option
          CharoCard(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            radius: 16,
            borderWidth: selectedLanguage == 'system' ? 2 : 0,
            borderColor: selectedLanguage == 'system'
                ? context.colors.primary
                : null,
            gradientColors: selectedLanguage == 'system'
                ? [
                    context.colors.primary.withOpacity(0.06),
                    context.colors.outlineVariant,
                  ]
                : null,
            child: CharoTile(
              icon: Icons.language,
              iconColor: context.colors.primary,
              title: l10n['system_language'],
              subtitle: l10n['system_language_subtitle'],
              trailing: selectedLanguage == 'system'
                  ? Icon(Icons.check_circle, color: context.colors.primary)
                  : null,
              onTap: () => _select('system'),
            ),
          ),

          // All languages
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                CharoSection(
                  title: l10n['available_languages'],
                  children: _buildLanguageTiles(selectedLanguage),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _select(String code) {
    HapticService.instance.selectionClick();
    context.read<SettingsBloc>().add(SettingsLanguageChanged(language: code));
  }

  List<Widget> _buildLanguageTiles(String selectedLanguage) {
    final filtered = AppConstants.supportedLanguages.entries
        .where((e) => _matchesSearch(e.value))
        .toList();

    return filtered.map((entry) {
      final isSelected = selectedLanguage == entry.key;
      return CharoTile(
        title: entry.value,
        trailing: isSelected
            ? Icon(Icons.check_circle, color: context.colors.primary)
            : Icon(
                Icons.circle_outlined,
                size: 20,
                color: context.colors.onSurface.withOpacity(0.3),
              ),
        onTap: () => _select(entry.key),
      );
    }).toList();
  }

  bool _matchesSearch(String name) {
    if (_searchController.text.isEmpty) return true;
    return name.toLowerCase().contains(_searchController.text.toLowerCase());
  }
}
