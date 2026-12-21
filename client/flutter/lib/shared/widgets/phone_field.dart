// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/country_codes.dart';

/// Поле телефона с кодом страны: код подставляется автоматически по локали
/// устройства (в России — +7), нажатие на код открывает выбор страны.
/// Полный номер — через [PhoneFieldState.fullNumber].
class PhoneField extends StatefulWidget {
  final ValueChanged<String>? onChanged;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;

  const PhoneField({
    super.key,
    this.onChanged,
    this.textInputAction = TextInputAction.done,
    this.onSubmitted,
  });

  @override
  State<PhoneField> createState() => PhoneFieldState();
}

class PhoneFieldState extends State<PhoneField> {
  final TextEditingController _digitsController = TextEditingController();
  CountryCode _country = kDefaultCountry;

  @override
  void initState() {
    super.initState();
    // Автоподстановка кода страны: ru_RU → RU → +7
    final detected = detectCountryFromLocale(PlatformDispatcher.instance.locale) ??
        detectCountryFromLocale(
            PlatformDispatcher.instance.locales.firstOrNull ?? const Locale('ru'));
    if (detected != null) _country = detected;
  }

  @override
  void dispose() {
    _digitsController.dispose();
    super.dispose();
  }

  /// Полный номер: код страны + цифры (например, +79991234567).
  String get fullNumber => '${_country.dial}$digits';

  /// Только цифры номера без кода страны.
  String get digits => _digitsController.text.replaceAll(RegExp(r'\D'), '');

  bool get isEmpty => digits.isEmpty;

  Future<void> _pickCountry() async {
    final picked = await showModalBottomSheet<CountryCode>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _CountryPickerSheet(),
    );
    if (picked != null) {
      setState(() => _country = picked);
      widget.onChanged?.call(fullNumber);
    }
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _digitsController,
      keyboardType: TextInputType.phone,
      textInputAction: widget.textInputAction,
      onChanged: (_) => widget.onChanged?.call(fullNumber),
      onSubmitted: widget.onSubmitted,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ()\-]'))],
      decoration: InputDecoration(
        hintText: '999 123-45-67',
        prefixIcon: InkWell(
          onTap: _pickCountry,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_country.flag, style: const TextStyle(fontSize: 20)),
                const SizedBox(width: 4),
                Text(
                  _country.dial,
                  style: context.typography.bodyLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const Icon(Icons.arrow_drop_down, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Нижний лист выбора страны: поиск по названию/коду, текущая — с галочкой.
class _CountryPickerSheet extends StatefulWidget {
  const _CountryPickerSheet();

  @override
  State<_CountryPickerSheet> createState() => _CountryPickerSheetState();
}

class _CountryPickerSheetState extends State<_CountryPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final list = q.isEmpty
        ? kCountryCodes
        : kCountryCodes
            .where((c) =>
                c.nameRu.toLowerCase().contains(q) ||
                c.dial.contains(q) ||
                c.iso.toLowerCase().startsWith(q))
            .toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      builder: (context, scrollController) => Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: context.colors.onSurface.withOpacity(0.2),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text('Код страны', style: context.typography.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              autofocus: false,
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                hintText: 'Поиск: Россия, +7…',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('Ничего не найдено'))
                : ListView.builder(
                    controller: scrollController,
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final c = list[i];
                      return ListTile(
                        dense: true,
                        leading: Text(c.flag,
                            style: const TextStyle(fontSize: 22)),
                        title: Text(c.nameRu),
                        trailing: Text(c.dial,
                            style: context.typography.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w600)),
                        onTap: () => Navigator.pop(context, c),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
