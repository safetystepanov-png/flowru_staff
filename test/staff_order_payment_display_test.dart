import 'package:flutter_test/flutter_test.dart';

import '../lib/features/staff/presentation/screens/staff_order_payment_display.dart';

void main() {
  for (final points in [0, 120]) {
    test('Confirmed cash checkout with $points points', () {
      final payment = staffOrderPaymentDisplay({
        'payment_state': 'succeeded',
        'payment_mode': 'cash',
        'payment_method': 'cash',
        'payment_id': 'cash-order-id',
        'status': 'completed',
        'total_kopeks': 48400,
        'redeem_points': points,
      });
      expect(payment.label, 'Оплачен наличными в заведении');
      expect(payment.confirmed, isTrue);
    });

    test('Confirmed online checkout with $points points', () {
      final payment = staffOrderPaymentDisplay({
        'payment_state': 'succeeded',
        'payment_method': 'card',
        'payment_id': 'online-order-id',
        'redeem_points': points,
      });
      expect(payment.label, 'Оплачен онлайн');
      expect(payment.confirmed, isTrue);
    });
  }

  test('Cash due and zero payable are distinct from cash paid', () {
    final due = staffOrderPaymentDisplay({
      'payment_state': 'cash_due',
      'payment_mode': 'cash',
      'total_kopeks': 48400,
    });
    expect(due.label, 'К оплате наличными в заведении');
    expect(due.confirmed, isFalse);
    final zero = staffOrderPaymentDisplay({
      'payment_state': 'succeeded',
      'payment_mode': 'cash',
      'total_kopeks': '0',
    });
    expect(zero.label, 'К оплате 0 ₽');
    expect(zero.confirmed, isFalse);
  });

  test('Refund and legacy states do not claim a payment occurred', () {
    final refunded = staffOrderPaymentDisplay({
      'payment_state': 'refunded',
      'payment_mode': 'online',
    });
    expect(refunded.label, 'Оплата возвращена');
    final cancelled = staffOrderPaymentDisplay({
      'payment_state': 'canceled',
      'payment_cancel_requested': true,
      'payment_id': 'order-id',
      'status': 'cancelled',
    });
    expect(cancelled.label, 'Оплата отменена');
    final legacy = staffOrderPaymentDisplay({
      'payment_method': 'cash',
      'status': 'completed',
    });
    expect(legacy.confirmed, isFalse);
  });
}
