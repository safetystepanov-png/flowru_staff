import 'package:flutter_test/flutter_test.dart';
import '../lib/features/staff/presentation/screens/staff_ticket_logic.dart';
void main() {
  final due = DateTime(2026,11,22,12,58);
  String? label(String status,{int? ready,int now=47,bool delivery=false,bool wait=false}) =>
    ticketTime(status:status,onWay:delivery,waiting:wait,deadline:due,
      now:due.add(Duration(seconds:now)),readyAt:ready==null?null:due.add(Duration(seconds:ready)));
  test('Ready freezes at actual kitchen finish, even after pickup deadline',(){
    expect(label('ready',ready:-30),'Приготовлен в 12:57');
    expect(label('ready',ready:0),'Приготовлен в 12:58');
    expect(label('ready',ready:61,now:7200),'Приготовлен в 12:59 · позже плана на 2 мин');
    expect(label('ready'),isNull);
  });
  test('Minutes, waiting, delivery and closed states',(){
    expect(label('in_work',now:-61),'До готовности · 2 мин');
    expect(label('in_work'),'Опоздание · 1 мин');
    expect(label('ready',delivery:true,now:-5),'До доставки · 1 мин');
    expect(label('new',wait:true),isNull);
    expect(label('completed'),isNull);
  });
  test('Ticket quantity is independent of the line number',(){
    for(final s in ['12×Капучино','12 x Капучино','12хКапучино','Капучино ×12']){
      expect(TicketLine.legacy(s).count,12); expect(TicketLine.legacy(s).name,'Капучино');
    }
    expect(TicketLine.legacy('250 мл капучино').count,isNull);
  });
}
