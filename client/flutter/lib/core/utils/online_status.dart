// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.

/// Форматирование статуса присутствия — как в привычных мессенджерах:
/// «в сети», «был(а) в 14:32», «был(а) вчера», «был(а) 3 дня назад».
class OnlineStatus {
  OnlineStatus._();

  static String format({required bool isOnline, DateTime? lastSeen}) {
    if (isOnline) return 'в сети';
    if (lastSeen == null) return 'был(а) недавно';

    final now = DateTime.now();
    final diff = now.difference(lastSeen);

    // Только что: до 5 минут считаем «недавно»
    if (diff.inMinutes < 5) return 'был(а) только что';

    // Сегодня: «был(а) в 14:32»
    final sameDay = now.year == lastSeen.year &&
        now.month == lastSeen.month &&
        now.day == lastSeen.day;
    if (sameDay) {
      final hh = lastSeen.hour.toString().padLeft(2, '0');
      final mm = lastSeen.minute.toString().padLeft(2, '0');
      return 'был(а) в $hh:$mm';
    }

    // Вчера: «был(а) вчера в 14:32»
    final yesterday = now.subtract(const Duration(days: 1));
    final isYesterday = yesterday.year == lastSeen.year &&
        yesterday.month == lastSeen.month &&
        yesterday.day == lastSeen.day;
    if (isYesterday) {
      final hh = lastSeen.hour.toString().padLeft(2, '0');
      final mm = lastSeen.minute.toString().padLeft(2, '0');
      return 'был(а) вчера в $hh:$mm';
    }

    // Дни недели (до 7 дней): «был(а) в понедельник»
    if (diff.inDays < 7) {
      const weekdays = [
        'в понедельник',
        'во вторник',
        'в среду',
        'в четверг',
        'в пятницу',
        'в субботу',
        'в воскресенье',
      ];
      return 'был(а) ${weekdays[lastSeen.weekday - 1]}';
    }

    // Старше недели: «был(а) 12.03»
    final dd = lastSeen.day.toString().padLeft(2, '0');
    final mo = lastSeen.month.toString().padLeft(2, '0');
    return 'был(а) $dd.$mo';
  }
}
