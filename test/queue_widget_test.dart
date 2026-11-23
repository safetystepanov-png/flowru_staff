import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/features/staff/presentation/screens/staff_queue_ui.dart';
import '../lib/features/staff/presentation/screens/staff_ticket_logic.dart';
void main(){
 testWidgets('Narrow ticket shows count before details, action fires once',(t) async {
   int calls=0;
   await t.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(child:SizedBox(width:300,child:
     QueueTicket(id:326,stage:QueueStage.work,state:'Готовится',channel:'Самовывоз',slot:'12:58',
       lines:const [TicketLine(3,'Капучино','300 мл · ваниль')],action:'Отметить готовым',proceed:()=>calls++,details:(){}))))));
   expect(find.text('3×'),findsOneWidget);
   await t.tap(find.text('Отметить готовым'));expect(calls,1);expect(t.takeException(),isNull);
 });
 testWidgets('Issued filter and reset selectable',(t)async{
   QueueStage? picked;
   await t.pumpWidget(MaterialApp(home:Scaffold(body:StatefulBuilder(builder:(ctx,set)=>QueueRail(
     selected:picked,counts:const {},change:(s)=>set(()=>picked=s))))));
   await t.tap(find.text('Выдан'));await t.pumpAndSettle();expect(picked,QueueStage.issued);
   await t.tap(find.text('Все статусы'));await t.pumpAndSettle();expect(picked,isNull);
 });
}
