import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/features/staff/presentation/screens/staff_queue_ui.dart';
import '../lib/features/staff/presentation/screens/staff_ticket_logic.dart';

void main() {
  testWidgets('Long and short tickets fit a narrow phone independently', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Widget card(int id, List<TicketLine> lines) => QueueTicket(
      id: id,
      stage: QueueStage.work,
      state: 'Ждём подтверждения клиента',
      channel: 'Самовывоз',
      slot: '12:58',
      cookingDeadline: DateTime.now().add(const Duration(minutes: 5)),
      lines: lines,
      action: 'Отметить готовым',
      proceed: () {},
      details: () {},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 740),
              disableAnimations: true,
              textScaler: TextScaler.linear(1.25),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  card(1, const [
                    TicketLine(1, 'Капучино', '350 мл · Миндаль'),
                    TicketLine(2, 'Хот-дог классический', 'Куриная'),
                    TicketLine(1, 'Сэндвич с креветкой', ''),
                  ]),
                  card(2, const [TicketLine(1, 'Онигири жареный', '')]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final first = tester.getRect(find.byKey(const ValueKey('1/in_work')));
    final second = tester.getRect(find.byKey(const ValueKey('2/in_work')));
    expect(find.text('До готовности'), findsNWidgets(2));
    expect(
      find.textContaining(RegExp(r'^[0-9]{2}:[0-9]{2}$')),
      findsNWidgets(2),
    );
    expect(first.width, second.width);
    expect(first.height, greaterThan(second.height));
    expect(first.bottom, lessThanOrEqualTo(second.top));
    expect(find.text('Сэндвич с креветкой'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
