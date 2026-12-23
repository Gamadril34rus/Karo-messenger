// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
/// Модель контакта
class ContactItem {
  final String userId;
  final String displayName;
  final String username;
  final String? avatarUrl;
  final bool isOnline;

  const ContactItem({
    required this.userId,
    required this.displayName,
    required this.username,
    this.avatarUrl,
    this.isOnline = false,
  });
}

/// Пользователь ЧАРО, найденный по номеру телефона (из телефонной книги
/// или поиском по номеру): если опубликован ЧАРО-ID — можно писать
/// через интернет без сервера.
class PhoneUser {
  final String userId;
  final String displayName;
  final String username;
  final String phone;
  final String? avatarUrl;
  final String? nostrNpub;
  final bool isOnline;

  const PhoneUser({
    required this.userId,
    required this.displayName,
    required this.username,
    this.phone = '',
    this.avatarUrl,
    this.nostrNpub,
    this.isOnline = false,
  });
}

/// Запись из телефонной книги устройства: имя, номер и — если владелец
/// номера в ЧАРО — его карточка (charoUser ≠ null → «в ЧАРО»,
/// иначе — кнопка «Пригласить»).
class PhoneBookEntry {
  final String name;
  final String phone;
  final PhoneUser? charoUser;

  const PhoneBookEntry({
    required this.name,
    required this.phone,
    this.charoUser,
  });
}
