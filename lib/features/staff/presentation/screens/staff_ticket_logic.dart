class TicketLine {
  final int? count;
  final String name, extra;
  const TicketLine(this.count, this.name, this.extra);

  factory TicketLine.legacy(String value) {
    final prefix = RegExp(r'^(\d+)\s*[×хx]\s*(.+)$', caseSensitive: false, dotAll: true).firstMatch(value);
    if (prefix != null) return TicketLine(int.tryParse(prefix[1]!), prefix[2]!.trim(), '');
    final suffix = RegExp(r'^(.+?)\s+[×хx]\s*(\d+)$', caseSensitive: false, dotAll: true).firstMatch(value);
    if (suffix != null) return TicketLine(int.tryParse(suffix[2]!), suffix[1]!.trim(), '');
    return TicketLine(null, value, '');
  }
}

String? ticketTime({required String status, required bool onWay, required bool waiting,
    required DateTime now, DateTime? deadline, DateTime? readyAt}) {
  if (!const {'new','in_work','ready'}.contains(status)) return null;
  String clock(DateTime t) => '${t.hour.toString().padLeft(2,'0')}:${t.minute.toString().padLeft(2,'0')}';
  int minutes(Duration d) => (d.inMicroseconds / 60000000).ceil();
  if (status == 'ready' && !onWay) {
    if (readyAt == null) return null;
    final late = deadline != null && readyAt.isAfter(deadline)
        ? ' · позже плана на ${minutes(readyAt.difference(deadline))} мин' : '';
    return 'Приготовлен в ${clock(readyAt)}$late';
  }
  if (waiting || deadline == null) return null;
  if (now.isAfter(deadline)) return 'Опоздание · ${minutes(now.difference(deadline))} мин';
  if (now == deadline) return onWay ? 'Время доставки' : 'Пора закончить';
  return '${onWay ? 'До доставки' : 'До готовности'} · ${minutes(deadline.difference(now))} мин';
}
