import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import 'staff_ticket_logic.dart';

const queueInk = Color(0xff202B23);
const queuePaper = Color(0xffF3F5FA);

enum QueueStage {
  fresh(
    'new',
    'Принять заказ',
    Color(0xffA92E60),
    Icons.notifications_active_outlined,
  ),
  waiting(
    'awaiting_customer',
    'Ожидает клиента',
    Color(0xffB7791F),
    Icons.hourglass_top_rounded,
  ),
  work('in_work', 'Готовится', Color(0xff6341AD), Icons.local_cafe_outlined),
  ready('ready', 'Готов', Color(0xff00666F), Icons.shopping_bag_outlined),
  issued('completed', 'Выдан', Color(0xff505B70), Icons.done_all_rounded);

  final String code, title;
  final Color ink;
  final IconData icon;
  const QueueStage(this.code, this.title, this.ink, this.icon);
}

class QueueRail extends StatelessWidget {
  final QueueStage? selected;
  final Map<QueueStage, int> counts;
  final ValueChanged<QueueStage?> change;
  const QueueRail({
    super.key,
    required this.selected,
    required this.counts,
    required this.change,
  });

  @override
  Widget build(BuildContext context) {
    Widget tab(String label, QueueStage? st) {
      final active = selected == st;
      return Padding(
        padding: const EdgeInsets.only(right: 4),
        child: TextButton(
          style: TextButton.styleFrom(
            foregroundColor: active
                ? const Color(0xff154CCA)
                : const Color(0xff525965),
            backgroundColor: active
                ? const Color(0xACFFFFFF)
                : Colors.transparent,
          ),
          onPressed: () => change(active ? null : st),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label),
              if (st != null && st != QueueStage.issued) ...[
                const SizedBox(width: 5),
                Text('${counts[st] ?? 0}'),
              ],
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          tab('Все статусы', null),
          tab('Новые', QueueStage.fresh),
          tab('Ожидают клиента', QueueStage.waiting),
          tab('Готовятся', QueueStage.work),
          tab('Готовы', QueueStage.ready),
          tab('Выдан', QueueStage.issued),
        ],
      ),
    );
  }
}

class QueueTicket extends StatelessWidget {
  final int id;
  final QueueStage stage;
  final String state, channel, slot, action;
  final String? timing, courier, cancelLabel, total;
  final DateTime? cookingDeadline;
  final List<TicketLine> lines;
  final VoidCallback details;
  final VoidCallback? proceed, cancel;
  final bool showActions;
  const QueueTicket({
    super.key,
    required this.id,
    required this.stage,
    required this.state,
    required this.channel,
    required this.slot,
    required this.lines,
    required this.details,
    this.timing,
    this.cookingDeadline,
    this.total,
    this.courier,
    this.action = '',
    this.proceed,
    this.cancel,
    this.cancelLabel,
    this.showActions = true,
  });

  @override
  Widget build(BuildContext context) {
    final cooking = stage == QueueStage.work;
    final ready = stage == QueueStage.ready;
    final remaining = cookingDeadline?.difference(DateTime.now());
    final overdue = remaining?.isNegative ?? false;
    final seconds = ((remaining?.inMilliseconds.abs() ?? 0) / 1000).ceil();
    final clock =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    final color = queueStageColor(stage);
    const foreground = Color(0xff20232A);
    final sideAction = showActions;
    final railWidth = cooking ? 108.0 : 92.0;
    const muted = Color(0xff555B66);
    final menu = PopupMenuButton<int>(
      iconColor: foreground,
      tooltip: 'Действия с заказом',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 4),
      color: const Color(0xF7F8FBFF),
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0x66334567),
      elevation: 14,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: const BorderSide(color: Colors.white),
      ),
      icon: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .65),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: Colors.white),
        ),
        child: const Padding(
          padding: EdgeInsets.all(5),
          child: Icon(Icons.more_vert_rounded, size: 19),
        ),
      ),
      onSelected: (value) {
        if (value == 0) {
          details();
        } else {
          cancel?.call();
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 0,
          child: _OrderMenuLabel(
            icon: Icons.receipt_long_outlined,
            label: 'Подробнее',
            color: color,
          ),
        ),
        if (showActions && cancelLabel != null)
          PopupMenuItem(
            value: 1,
            enabled: cancel != null,
            child: _OrderMenuLabel(
              icon: Icons.cancel_outlined,
              label: cancelLabel!,
              color: cancel == null ? muted : const Color(0xffA61D38),
            ),
          ),
      ],
    );

    return StaffGlass(
      key: ValueKey('$id/${stage.code}'),
      tint: cooking ? const Color(0xff9DABC6) : color,
      opacity: cooking ? .12 : .29,
      child: Stack(
        children: [
          Positioned(
            top: 0,
            bottom: 0,
            left: 0,
            width: 6,
            child: _RunningOrderLine(color: color),
          ),
          if (sideAction)
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: railWidth,
              child: Material(
                color: Colors.transparent,
                child: Ink(
                  decoration: BoxDecoration(
                    border: const Border(
                      left: BorderSide(color: Color(0xBFFFFFFF)),
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Color.lerp(
                          Colors.white,
                          color,
                          proceed == null ? .04 : .09,
                        )!,
                        Color.lerp(
                          Colors.white,
                          color,
                          proceed == null ? .09 : (cooking ? .19 : .25),
                        )!,
                      ],
                    ),
                  ),
                  child: InkWell(
                    onTap: proceed,
                    hoverColor: color.withValues(alpha: .10),
                    highlightColor: color.withValues(alpha: .13),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFFFFFFFF), Color(0x7FFFFFFF)],
                              ),
                              border: Border.all(color: Colors.white),
                              boxShadow: [
                                BoxShadow(
                                  color: color.withValues(alpha: .20),
                                  blurRadius: 9,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Icon(
                                ready
                                    ? Icons.shopping_bag_outlined
                                    : cooking
                                    ? Icons.check_circle_outline_rounded
                                    : Icons.arrow_forward_rounded,
                                color: proceed == null ? muted : color,
                                size: 20,
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            action,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: proceed == null ? muted : color,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            builder: (context, progress, child) => Opacity(
              opacity: progress,
              child: Transform.translate(
                offset: Offset(0, 4 * (1 - progress)),
                child: child,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                8,
                sideAction ? railWidth + 9 : 12,
                13,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (cooking)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                remaining == null
                                    ? 'Время не задано'
                                    : overdue
                                    ? 'Просрочен на'
                                    : 'До готовности',
                                style: TextStyle(
                                  color: overdue
                                      ? const Color(0xffA61D30)
                                      : muted,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (remaining != null)
                                Text(
                                  clock,
                                  style: TextStyle(
                                    color: overdue
                                        ? const Color(0xffA61D30)
                                        : foreground,
                                    fontSize: 48,
                                    height: 1.04,
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        menu,
                      ],
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Icon(
                                ready
                                    ? Icons.check_circle_outline_rounded
                                    : Icons.notifications_active_outlined,
                                color: color,
                                size: 21,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '№$id',
                                  style: TextStyle(
                                    color: foreground,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 23,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        menu,
                      ],
                    ),
                  const SizedBox(height: 5),
                  Text(
                    [if (cooking) '№$id', state, channel, slot].join(' · '),
                    style: TextStyle(
                      color: muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (!cooking && timing != null)
                    Text(timing!, style: TextStyle(color: muted, fontSize: 13)),
                  Divider(height: 19, color: muted.withValues(alpha: .30)),
                  if (lines.isEmpty)
                    Text('Состав не указан', style: TextStyle(color: muted)),
                  for (final line in lines)
                    QueuePortion(
                      line: line,
                      accent: foreground,
                      textColor: foreground,
                      secondaryColor: muted,
                    ),
                  if (courier != null)
                    Text('Курьер · $courier', style: TextStyle(color: muted)),
                  if (total != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      total!,
                      style: TextStyle(
                        color: foreground,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderMenuLabel extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _OrderMenuLabel({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, color: color, size: 17),
        ),
      ),
      const SizedBox(width: 9),
      Flexible(
        child: Text(
          label,
          style: TextStyle(color: color, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );
}

Color queueStageColor(QueueStage stage) => switch (stage) {
  QueueStage.waiting => const Color(0xffB7791F),
  QueueStage.fresh => const Color(0xffCD182F),
  QueueStage.work => const Color(0xff555E6E),
  QueueStage.ready => const Color(0xff008247),
  QueueStage.issued => const Color(0xff555E6E),
};

class _RunningOrderLine extends StatefulWidget {
  final Color color;
  const _RunningOrderLine({required this.color});
  @override
  State<_RunningOrderLine> createState() => _RunningOrderLineState();
}

class _RunningOrderLineState extends State<_RunningOrderLine>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _progress.stop();
    } else if (!_progress.isAnimating) {
      _progress.repeat();
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _OrderLinePainter(widget.color, _progress)),
  );
}

class _OrderLinePainter extends CustomPainter {
  final Color color;
  final Animation<double> progress;
  _OrderLinePainter(this.color, this.progress) : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Color.lerp(color, Colors.black, .18)!,
    );
    final center = (size.height + 48) * progress.value - 24;
    final stripe = Rect.fromLTRB(0, center - 24, size.width, center + 24);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xD9FFFFFF), Colors.transparent],
        ).createShader(stripe),
    );
  }

  @override
  bool shouldRepaint(_OrderLinePainter oldDelegate) =>
      color != oldDelegate.color || progress != oldDelegate.progress;
}

class QueuePortion extends StatelessWidget {
  final TicketLine line;
  final Color accent, textColor, secondaryColor;
  const QueuePortion({
    super.key,
    required this.line,
    this.accent = queueInk,
    this.textColor = queueInk,
    this.secondaryColor = const Color(0xff4F6062),
  });
  @override
  Widget build(BuildContext context) {
    final multi = (line.count ?? 0) > 1;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (line.count != null) ...[
            Semantics(
              label: 'Количество: ${line.count}',
              excludeSemantics: true,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: multi ? accent : accent.withOpacity(.09),
                  borderRadius: BorderRadius.circular(50),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  child: Text(
                    '${line.count}×',
                    style: TextStyle(
                      color: multi
                          ? (ThemeData.estimateBrightnessForColor(accent) ==
                                    Brightness.light
                                ? Colors.black
                                : Colors.white)
                          : accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.name,
                  style: TextStyle(
                    color: textColor,
                    fontSize: 16,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (line.extra.isNotEmpty)
                  Text(
                    line.extra,
                    style: TextStyle(
                      color: secondaryColor,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class QueueHistory extends StatelessWidget {
  final int id;
  final String status, label, name;
  final String? amount;
  final VoidCallback onTap;

  const QueueHistory({
    super.key,
    required this.id,
    required this.status,
    required this.label,
    required this.name,
    required this.onTap,
    this.amount,
  });

  @override
  Widget build(BuildContext context) {
    final cancelled = status == 'cancelled';
    final issued = status == 'completed';
    final tone = cancelled
        ? StaffTone.stopped
        : issued
        ? StaffTone.available
        : StaffTone.neutral;
    final icon = cancelled
        ? Icons.close_rounded
        : issued
        ? Icons.done_all_rounded
        : Icons.timer_off_outlined;

    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: StaffSurface(
        tone: tone,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: tone.start.withOpacity(.09),
                  child: Icon(icon, size: 17, color: tone.start),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [
                          '№ $id',
                          if (name.trim().isNotEmpty) name.trim(),
                        ].join(' · '),
                        style: const TextStyle(
                          color: queueInk,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        label,
                        style: TextStyle(color: tone.start, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (amount != null)
                  Flexible(
                    fit: FlexFit.loose,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text(
                        amount!,
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          color: queueInk,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right,
                  size: 17,
                  color: Color(0xff526373),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ShiftSummary extends StatelessWidget {
  final String label, title, summary;
  final Color color;
  final IconData icon;
  const ShiftSummary({
    super.key,
    required this.label,
    required this.title,
    required this.summary,
    required this.color,
    required this.icon,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(5, 7, 5, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: const Color(0xff59716D)),
            const SizedBox(width: 7),
            Text(
              label == 'ПУЛЬТ ЗАКАЗОВ' ? 'Очередь заказов' : 'Доступность меню',
              style: const TextStyle(color: Color(0xff52625D), fontSize: 14),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          title,
          style: const TextStyle(
            color: queueInk,
            fontSize: 26,
            height: 1.15,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (summary.isNotEmpty)
          Text(summary, style: const TextStyle(color: Color(0xff52625D))),
      ],
    ),
  );
}

enum StaffTone {
  incoming(Color(0xff9C400D), Color(0xffFF8C20)),
  cooking(Color(0xff175381), Color(0xff007493)),
  available(Color(0xff006551), Color(0xff008167)),
  stopped(Color(0xff9D304E), Color(0xffC33951)),
  neutral(Color(0xff505D72), Color(0xff6A7180));

  final Color start, end;
  const StaffTone(this.start, this.end);

  Color get glow => switch (this) {
    StaffTone.incoming => const Color(0xffFFAA58),
    StaffTone.cooking => const Color(0xff76C8F5),
    StaffTone.available => const Color(0xff7CDDCA),
    StaffTone.stopped => const Color(0xffFFA886),
    StaffTone.neutral => const Color(0xffDAE9FE),
  };
}

class StaffSurface extends StatelessWidget {
  final StaffTone tone;
  final Widget child;

  const StaffSurface({super.key, required this.tone, required this.child});

  @override
  Widget build(BuildContext context) =>
      StaffGlass(tint: tone.glow, opacity: .32, child: child);
}

class StaffGlass extends StatelessWidget {
  final Color tint;
  final double opacity;
  final Widget child;

  const StaffGlass({
    super.key,
    required this.tint,
    required this.opacity,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(20));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: tint.withValues(alpha: .21),
            blurRadius: 23,
            spreadRadius: -4,
            offset: const Offset(0, 11),
          ),
          const BoxShadow(
            color: Color(0x24233A67),
            blurRadius: 10,
            spreadRadius: -4,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: radius),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: Colors.white.withValues(alpha: .88)),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              stops: const [0, .31, .61, 1],
              colors: [
                const Color(0xFAFFFFFF),
                Color.lerp(Colors.white, tint, opacity * .45)!,
                const Color(0xEDFFFFFF),
                tint.withValues(alpha: opacity),
              ],
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
