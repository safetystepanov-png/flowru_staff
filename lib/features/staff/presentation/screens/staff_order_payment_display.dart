class StaffOrderPaymentDisplay {
  final String label;
  final bool cash;
  final bool confirmed;

  const StaffOrderPaymentDisplay(
    this.label, {
    this.cash = false,
    this.confirmed = false,
  });
}

StaffOrderPaymentDisplay staffOrderPaymentDisplay(Map<String, dynamic> order) {
  final state = order['payment_state'];
  final mode = order['payment_mode']?.toString().trim().toLowerCase();
  final method = order['payment_method'];
  final hasPaymentId =
      order['payment_id']?.toString().trim().isNotEmpty ?? false;
  final cash =
      mode == 'cash' ||
      (mode != 'online' &&
          (state == 'cash_due' || (!hasPaymentId && method == 'cash')));
  final online = !cash && (mode == 'online' || hasPaymentId);

  if (state == 'refunded') {
    return StaffOrderPaymentDisplay('Оплата возвращена', cash: cash);
  }
  if (state == 'refund_pending') {
    return StaffOrderPaymentDisplay('Возврат выполняется', cash: cash);
  }
  if (state == 'canceled' || state == 'cancelled') {
    return StaffOrderPaymentDisplay('Оплата отменена', cash: cash);
  }
  if (order['payment_cancel_requested'] == true) {
    final label = state == 'succeeded'
        ? 'Возврат выполняется'
        : 'Оплата отменяется';
    return StaffOrderPaymentDisplay(label, cash: cash);
  }
  if (order['status'] == 'cancelled') {
    return StaffOrderPaymentDisplay('Заказ отменён', cash: cash);
  }

  if (state == 'succeeded') {
    final totalKopeks = num.tryParse('${order['total_kopeks']}');
    if (cash && totalKopeks == 0) {
      return const StaffOrderPaymentDisplay('К оплате 0 ₽', cash: true);
    }
    if (cash) {
      return const StaffOrderPaymentDisplay(
        'Оплачен наличными в заведении',
        cash: true,
        confirmed: true,
      );
    }
    if (online) {
      return const StaffOrderPaymentDisplay('Оплачен онлайн', confirmed: true);
    }
    return const StaffOrderPaymentDisplay(
      'Оплата подтверждена · способ не указан',
      confirmed: true,
    );
  }

  if (cash) {
    return const StaffOrderPaymentDisplay(
      'К оплате наличными в заведении',
      cash: true,
    );
  }
  if (online) {
    return const StaffOrderPaymentDisplay('Онлайн-оплата не подтверждена');
  }
  if (method == 'card') {
    return const StaffOrderPaymentDisplay('Оплата картой');
  }
  return const StaffOrderPaymentDisplay('Способ оплаты не указан');
}
