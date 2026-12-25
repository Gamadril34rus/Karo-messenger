// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
// Тест цветов галочек статуса: одна серая — отправлено, две серые —
// доставлено, ДВЕ ЯРКО-ЗЕЛЁНЫЕ (кислотный 0xFF39FF14) — прочитано.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:charo_messenger/shared/widgets/message_bubble.dart';

void main() {
  Future<List<Icon>> statusIcons(WidgetTester tester, MessageStatus status) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MessageBubble(
          messageId: 'm1',
          isMe: true,
          type: 'text',
          text: 'привет',
          status: status,
          sentAt: DateTime(2026, 1, 1, 12, 0),
        ),
      ),
    ));
    await tester.pump();
    // иконка статуса — единственная с size 14 в мета-строке
    return tester
        .widgetList<Icon>(find.byType(Icon))
        .where((i) => i.size == 14)
        .toList();
  }

  testWidgets('read → две галочки кислотно-зелёные', (tester) async {
    final icons = await statusIcons(tester, MessageStatus.read);
    expect(icons, isNotEmpty, reason: 'иконка статуса должна быть в дереве');
    expect(icons.first.color, const Color(0xFF39FF14),
        reason: 'прочитано должно рендериться кислотно-зелёным');
    expect(icons.first.icon, Icons.done_all, reason: 'две галочки');
  });

  testWidgets('delivered → две серые (не зелёные)', (tester) async {
    final icons = await statusIcons(tester, MessageStatus.delivered);
    expect(icons, isNotEmpty);
    expect(icons.first.color, isNot(const Color(0xFF39FF14)));
    expect(icons.first.icon, Icons.done_all);
  });

  testWidgets('sent → одна серая галочка', (tester) async {
    final icons = await statusIcons(tester, MessageStatus.sent);
    expect(icons, isNotEmpty);
    expect(icons.first.color, isNot(const Color(0xFF39FF14)));
    expect(icons.first.icon, Icons.check, reason: 'одна галочка');
  });
}
