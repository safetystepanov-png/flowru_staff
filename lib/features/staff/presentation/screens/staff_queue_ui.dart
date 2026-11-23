
import 'package:flutter/material.dart';
import 'staff_ticket_logic.dart';

const queueInk = Color(0xff0A2B47);
const queuePaper = Color(0xffF3F5FA);
enum QueueStage {
  fresh('new','Принять заказ',Color(0xffA92E60), Icons.notifications_active_outlined),
  work('in_work','Готовится',Color(0xff6341AD), Icons.local_cafe_outlined),
  ready('ready','Готов',Color(0xff00666F), Icons.shopping_bag_outlined),
  issued('completed','Выдан',Color(0xff505B70), Icons.done_all_rounded);
  final String code, title;
  final Color ink;
  final IconData icon;
  const QueueStage(this.code,this.title,this.ink,this.icon);
}

class QueueRail extends StatelessWidget {
  final QueueStage? selected;
  final Map<QueueStage,int> counts;
  final ValueChanged<QueueStage?> change;
  const QueueRail({super.key,required this.selected,required this.counts,required this.change});

  @override Widget build(BuildContext context) {
    Widget tab(String label,QueueStage? st){
      final active=selected==st;
      return Padding(padding:const EdgeInsets.only(right:4),child:TextButton(
        style:TextButton.styleFrom(foregroundColor:active?const Color(0xff154CCA):const Color(0xff525965),
          backgroundColor:active?const Color(0xffEAF0FF):Colors.transparent),
        onPressed:()=>change(active?null:st),child:Row(mainAxisSize:MainAxisSize.min,children:[
          Text(label),if(st!=null && st!=QueueStage.issued)...[const SizedBox(width:5),Text('${counts[st]??0}')]])));
    }
    return SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
      tab('Все статусы',null),tab('Новые',QueueStage.fresh),tab('Готовятся',QueueStage.work),
      tab('Готовы',QueueStage.ready),tab('Выдан',QueueStage.issued)]));
  }
}

class QueueTicket extends StatelessWidget {
  final int id;
  final QueueStage stage;
  final String state, channel, slot, action;
  final String? timing,courier,cancelLabel;
  final List<TicketLine> lines;
  final VoidCallback details;
  final VoidCallback? proceed,cancel;
  final bool showActions;
  const QueueTicket({super.key,required this.id,required this.stage,required this.state,
    required this.channel,required this.slot,required this.lines,required this.details,
    this.timing,this.courier,this.action='',this.proceed,this.cancel,this.cancelLabel,this.showActions=true});


  @override Widget build(BuildContext context){
    final fresh=stage==QueueStage.fresh, work=stage==QueueStage.work;
    final accent=fresh?const Color(0xffA04209):work?const Color(0xff095A83):const Color(0xff067863);
    final t=timing??(work?'Время не подтверждено':'');
    final late=t.startsWith('Опоздание');
    final tone = fresh ? StaffTone.incoming : work ? StaffTone.cooking : StaffTone.available;
    return StaffSurface(key: ValueKey('$id/${stage.code}'), active: true, tone: tone, child:Padding(padding:const EdgeInsets.fromLTRB(13,1,10,5),
      child:Column(mainAxisAlignment:MainAxisAlignment.spaceBetween,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[Icon(stage.icon,color:accent,size:17),const SizedBox(width:7),
          Expanded(child:Text(fresh&&state=='Принять заказ'?'Ждёт принятия':state,style:TextStyle(color:accent,fontSize:14,fontWeight:FontWeight.w700))),
          Text('№ $id',style:const TextStyle(color:Color(0xff586475),fontSize:13)),
          PopupMenuButton<int>(tooltip:'Действия с заказом',onSelected:(v){if(v==0){details();}else{cancel?.call();}},
            itemBuilder:(_)=>[const PopupMenuItem(value:0,child:Text('Подробнее')),
              if(showActions && cancelLabel!=null)PopupMenuItem(value:1,enabled:cancel!=null,child:Text(cancelLabel!))])]),
        for(final l in lines.take(2)) QueuePortion(line:l,accent:accent),
        if(lines.length>2)Align(alignment:Alignment.centerLeft,child:TextButton(onPressed:details,child:Text('Ещё позиций: ${lines.length-2}'))),
        Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,spacing:8,children:[
          Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('$channel · $slot',style:const TextStyle(color:Color(0xff536070),fontSize:13)),
            if(t.isNotEmpty)Text(t,style:TextStyle(color:late?const Color(0xffAC3244):queueInk,fontWeight:work?FontWeight.w700:FontWeight.w500,fontSize:work?16:13))]),
          if(showActions)DecoratedBox(decoration:BoxDecoration(borderRadius:BorderRadius.circular(40),
            gradient: proceed == null ? null : tone.buttonWash,
            color: proceed == null ? const Color(0xffE6EAED) : null),child:TextButton(onPressed:proceed,style:TextButton.styleFrom(
            backgroundColor:Colors.transparent,foregroundColor:tone.start,
            minimumSize:const Size(48,42)),child:Text(action,style:const TextStyle(fontWeight:FontWeight.w700)))) ]),
        if(courier!=null)Text('Курьер: $courier'),
        ])));
  }
}

class QueuePortion extends StatelessWidget {
  final TicketLine line;
  final Color accent;
  const QueuePortion({super.key,required this.line,this.accent=queueInk});
  @override Widget build(BuildContext context){
    final multi=(line.count??0)>1;
    return Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      if(line.count!=null)...[Semantics(label:'Количество: ${line.count}',excludeSemantics:true,
        child:DecoratedBox(decoration:BoxDecoration(color:multi?accent:const Color(0xffEBEFF4),borderRadius:BorderRadius.circular(50)),
          child:Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:3),
            child:Text('${line.count}×',style:TextStyle(color:multi?Colors.white:accent,fontWeight:FontWeight.w800,fontSize:19))))),
        const SizedBox(width:10)],
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(line.name,style:const TextStyle(color:queueInk,fontSize:19,height:1.25,fontWeight:FontWeight.w700)),
        if(line.extra.isNotEmpty)Text(line.extra,style:const TextStyle(color:Color(0xff4F6062),fontSize:15))]))]));
  }
}

class QueueHistory extends StatelessWidget {
  final int id;
  final String status,label,name;
  final VoidCallback onTap;
  const QueueHistory({super.key,required this.id,required this.status,required this.label,required this.name,required this.onTap});
  @override Widget build(BuildContext context){
    final cancelled=status=='cancelled', issued=status=='completed';
    final ink=cancelled?const Color(0xffA51D3E):issued?const Color(0xff126354):const Color(0xff875600);
    final tint=cancelled?const Color(0xffFFC7D2):issued?const Color(0xffCCEADE):const Color(0xffFFF0C7);
    final icon=cancelled?Icons.close_rounded:issued?Icons.done_all_rounded:Icons.timer_off_outlined;
    return Padding(padding:const EdgeInsets.only(bottom:6),child:StaffSurface(tone:cancelled?StaffTone.stopped:issued?StaffTone.available:StaffTone.neutral,child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:12),
      leading:CircleAvatar(radius:18,backgroundColor:tint,child:Icon(icon,size:18,color:ink)),
      title:Text(label,style:TextStyle(color:ink,fontWeight:FontWeight.w700)),
      subtitle:Text(['№ $id',if(name.trim().isNotEmpty)name.trim()].join(' · ')),
      trailing:const Icon(Icons.chevron_right,size:18),onTap:onTap)));
  }
}
class ShiftSummary extends StatelessWidget {
  final String label,title,summary; final Color color; final IconData icon;
  const ShiftSummary({super.key,required this.label,required this.title,required this.summary,required this.color,required this.icon});
  @override Widget build(BuildContext context)=>Padding(padding:const EdgeInsets.fromLTRB(5,7,5,12),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Icon(icon,size:16,color:const Color(0xff59716D)),const SizedBox(width:7),
        Text(label=='ПУЛЬТ ЗАКАЗОВ'?'Очередь заказов':'Доступность меню',style:const TextStyle(color:Color(0xff52625D),fontSize:14))]),
      const SizedBox(height:4),Text(title,style:const TextStyle(color:queueInk,fontSize:26,height:1.15,fontWeight:FontWeight.w700)),
      if(summary.isNotEmpty)Text(summary,style:const TextStyle(color:Color(0xff52625D)))]));
}

enum StaffTone {
  incoming(Color(0xffB84908), Color(0xffFF8C20)),
  cooking(Color(0xff184FB2), Color(0xff007493)),
  available(Color(0xff006551), Color(0xff008167)),
  stopped(Color(0xff9D304E), Color(0xffC33951)),
  neutral(Color(0xff505D72), Color(0xff6A7180));

  final Color start, end;
  const StaffTone(this.start, this.end);
  LinearGradient get buttonWash => LinearGradient(colors: [
    start.withOpacity(.18), end.withOpacity(.28),
  ]);

  List<Color> get surfaceColors => switch (this) {
    StaffTone.incoming => const [Color(0xffFFD19C), Color(0xffFFE9D1), Color(0xffFFF9F1)],
    StaffTone.cooking => const [Color(0xffCFEFFF), Color(0xffEAF7FF), Color(0xffF8FCFF)],
    StaffTone.available => const [Color(0xffC8F5E5), Color(0xffE9FBF1), Color(0xffFAFFFD)],
    _ => const [Colors.white, Colors.white, Colors.white],
  };
}

class StaffStripeClock extends InheritedWidget {
  final Animation<double> phase;
  const StaffStripeClock({super.key, required this.phase, required super.child});

  @override
  bool updateShouldNotify(StaffStripeClock oldWidget) => phase != oldWidget.phase;
}

class StaffSurface extends StatelessWidget {
  final StaffTone tone;
  final Widget child;
  final bool active;
  const StaffSurface({super.key, required this.tone, required this.child, this.active = false});

  @override
  Widget build(BuildContext context) {
    final clock = active ? context.dependOnInheritedWidgetOfExactType<StaffStripeClock>() : null;
    final panel = Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.passthrough, children: [
        Container(
          decoration: active ? BoxDecoration(gradient: LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight, colors: tone.surfaceColors,
          )) : null,
          padding: EdgeInsets.only(left: active ? 5 : 0),
          child: child,
        ),
        if (active) Positioned(left: 0, top: 0, bottom: 0, width: 24,
          child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(
            painter: _EdgeLight(tone, clock?.phase),
          )))),
      ]),
    );
    if (!active || MediaQuery.disableAnimationsOf(context)) return panel;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1), duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic, child: panel,
      builder: (context, value, child) => Opacity(opacity: value,
        child: Transform.translate(offset: Offset(0, 5 * (1-value)), child: child)),
    );
  }
}

class _EdgeLight extends CustomPainter {
  final StaffTone tone;
  final Animation<double>? phase;
  _EdgeLight(this.tone, this.phase) : super(repaint: phase);

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final edge = Path()
      ..moveTo(20, 0)..quadraticBezierTo(0, 0, 0, 20)
      ..lineTo(0, h-20)..quadraticBezierTo(0, h, 20, h)
      ..quadraticBezierTo(5, h-3, 5, h-20)..lineTo(5, 20)
      ..quadraticBezierTo(5, 3, 20, 0)..close();
    canvas.drawPath(edge, Paint()..shader = LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [tone.start, tone.end],
    ).createShader(Offset.zero & size));
    final center = (phase?.value ?? .45) * (h+64)-32;
    canvas.clipPath(edge);
    final band = Rect.fromLTWH(0, center-32, size.width, 64);
    canvas.drawRect(band, Paint()..shader = const LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0x00FFFFFF), Color(0xAAFFFFFF), Color(0x00FFFFFF)],
    ).createShader(band));
  }

  @override
  bool shouldRepaint(_EdgeLight old) => tone != old.tone || phase != old.phase;
}
