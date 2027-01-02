import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
const Color _panel=Color(0xFF111827),_blue=Color(0xFF287BFF),_muted=Color(0xFF9AA8BD);
String _money(dynamic v)=>'R\$ '+((int.tryParse(v.toString())??0)/100).toStringAsFixed(2).replaceAll('.',',');

class TicketingPage extends StatefulWidget{
 const TicketingPage({required this.eventId,required this.eventTitle,super.key});
 final String eventId,eventTitle;
 @override State<TicketingPage> createState()=>_TicketingPageState();
}
class _TicketingPageState extends State<TicketingPage>{
 bool loading=true,busy=false,owner=false,sales=false;
 List<Map<String,dynamic>> lots=[];
 final Map<String,int> selected={};
 final name=TextEditingController(),price=TextEditingController(),fee=TextEditingController(text:'0'),stock=TextEditingController(),couponCode=TextEditingController();
 String kind='paid';
 StreamSubscription<AuthState>? authSubscription;
 @override void initState(){
  super.initState();
  authSubscription=Supabase.instance.client.auth.onAuthStateChange.listen((state){
   if(![AuthChangeEvent.signedIn,AuthChangeEvent.signedOut,AuthChangeEvent.userUpdated].contains(state.event))return;
   if(!mounted)return;
   setState(()=>owner=false);
   _load();
  });
  _load();
 }
 @override void dispose(){authSubscription?.cancel();name.dispose();price.dispose();fee.dispose();stock.dispose();couponCode.dispose();super.dispose();}
 Future<void> _load()async{
  try{
   final c=Supabase.instance.client,e=await c.from('events').select('organizer_id,ticket_sales_enabled').eq('id',widget.eventId).single();
   sales=e['ticket_sales_enabled']==true;
   final o=await c.from('organizers').select('owner_id').eq('id',e['organizer_id']).maybeSingle();
   final userId=c.auth.currentUser?.id;
   // Never treat null == null as ownership: anonymous users must not see controls.
   owner=userId!=null && o?['owner_id']!=null && o?['owner_id']==userId;
   final r=await c.from('ticket_types').select('id,name,price_cents,service_fee_cents,quantity_total,quantity_sold,quantity_reserved,ticket_kind,max_per_order').eq('event_id',widget.eventId).eq('active',true).eq('is_hidden',false).order('sort_order');
   lots=List<Map<String,dynamic>>.from(r);
  }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Falha ao carregar lotes: $e')));}
  finally{if(mounted)setState(()=>loading=false);}
 }
 Future<void> _addLot()async{
  name.clear();price.clear();fee.text='0';stock.clear();kind='paid';final form=GlobalKey<FormState>();
  final ok=await showModalBottomSheet<bool>(context:context,isScrollControlled:true,backgroundColor:_panel,builder:(ctx)=>StatefulBuilder(builder:(ctx,ss)=>Padding(
   padding:EdgeInsets.fromLTRB(20,20,20,MediaQuery.of(ctx).viewInsets.bottom+20),
   child:SingleChildScrollView(child:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
    const Text('Novo lote',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
    TextFormField(controller:name,decoration:const InputDecoration(labelText:'Nome do lote'),validator:(v)=>v==null||v.trim().isEmpty?'Informe o nome.':null),
    DropdownButtonFormField<String>(value:kind,decoration:const InputDecoration(labelText:'Tipo'),items:const [DropdownMenuItem(value:'paid',child:Text('Pago')),DropdownMenuItem(value:'free',child:Text('Gratuito'))],onChanged:(v)=>ss(()=>kind=v??'paid')),
    if(kind=='paid')...[
     TextFormField(controller:price,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Preço em reais (ex.: 50,00)'),validator:(v)=>double.tryParse((v??'').replaceAll(',','.'))==null||double.parse((v??'0').replaceAll(',','.'))<=0?'Preço inválido.':null),
     TextFormField(controller:fee,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Taxa em reais (ex.: 5,00)'),validator:(v)=>double.tryParse((v??'').replaceAll(',','.'))==null?'Taxa inválida.':null),
    ],
    TextFormField(controller:stock,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Quantidade disponível'),validator:(v)=>int.tryParse(v??'')==null||int.parse(v!)<1?'Quantidade inválida.':null),
    const SizedBox(height:14),SizedBox(width:double.infinity,child:FilledButton(onPressed:()=>form.currentState!.validate()?Navigator.pop(ctx,true):null,child:const Text('Salvar lote'))),
   ]))))));
  if(ok!=true)return;setState(()=>busy=true);
  try{
   final p=kind=='free'?0:(double.parse(price.text.replaceAll(',','.'))*100).round(),f=kind=='free'?0:(double.parse(fee.text.replaceAll(',','.'))*100).round();
   await Supabase.instance.client.from('ticket_types').insert({'event_id':widget.eventId,'name':name.text.trim(),'price_cents':p,'service_fee_cents':f,'quantity_total':int.parse(stock.text),'ticket_kind':kind,'min_per_order':1,'max_per_order':8,'sort_order':lots.length,'active':true,'is_hidden':false});
   await _load();
  }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Falha ao salvar lote: $e')));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> _editLot(Map<String,dynamic> lot)async{
  final n=TextEditingController(text:(lot['name']??'').toString());
  final p=TextEditingController(text:((int.tryParse(lot['price_cents'].toString())??0)/100).toStringAsFixed(2).replaceAll('.',','));
  final f=TextEditingController(text:((int.tryParse(lot['service_fee_cents'].toString())??0)/100).toStringAsFixed(2).replaceAll('.',','));
  final q=TextEditingController(text:lot['quantity_total'].toString());
  final form=GlobalKey<FormState>();
  final ok=await showModalBottomSheet<bool>(context:context,isScrollControlled:true,backgroundColor:_panel,builder:(ctx)=>Padding(
   padding:EdgeInsets.fromLTRB(20,20,20,MediaQuery.of(ctx).viewInsets.bottom+20),
   child:SingleChildScrollView(child:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
    const Text('Editar lote',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
    TextFormField(controller:n,decoration:const InputDecoration(labelText:'Nome do lote'),validator:(v)=>v==null||v.trim().isEmpty?'Informe o nome.':null),
    if(lot['ticket_kind']!='free')...[
     TextFormField(controller:p,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Preço em reais'),validator:(v)=>double.tryParse((v??'').replaceAll(',','.'))==null||double.parse((v??'0').replaceAll(',','.'))<0?'Preço inválido.':null),
     TextFormField(controller:f,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Taxa em reais'),validator:(v)=>double.tryParse((v??'').replaceAll(',','.'))==null?'Taxa inválida.':null),
    ],
    TextFormField(controller:q,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Quantidade total'),validator:(v)=>int.tryParse(v??'')==null||int.parse(v!)<((int.tryParse(lot['quantity_sold'].toString())??0)+(int.tryParse(lot['quantity_reserved'].toString())??0))?'Não pode ficar abaixo dos vendidos e reservados.':null),
    const SizedBox(height:14),SizedBox(width:double.infinity,child:FilledButton(onPressed:()=>form.currentState!.validate()?Navigator.pop(ctx,true):null,child:const Text('Salvar alterações'))),
   ])))));
  if(ok==true){
   setState(()=>busy=true);
   try{
    final free=lot['ticket_kind']=='free';
    await Supabase.instance.client.from('ticket_types').update({
     'name':n.text.trim(),
     'price_cents':free?0:(double.parse(p.text.replaceAll(',','.'))*100).round(),
     'service_fee_cents':free?0:(double.parse(f.text.replaceAll(',','.'))*100).round(),
     'quantity_total':int.parse(q.text),
    }).eq('id',lot['id'].toString());
    await _load();
   }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Falha ao editar lote: $e')));}
   finally{if(mounted)setState(()=>busy=false);}
  }
  n.dispose();p.dispose();f.dispose();q.dispose();
 }
 Future<void> _toggle()async{
  setState(()=>busy=true);try{await Supabase.instance.client.rpc('bilevo_set_event_sales_enabled',params:{'p_event_id':widget.eventId,'p_enabled':!sales});setState(()=>sales=!sales);}
  catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Falha ao alterar vendas: $e')));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> _buy()async{
  final c=Supabase.instance.client;
  if(c.auth.currentUser==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Entre pela aba Perfil para comprar.')));return;}
  final items=selected.entries.where((e)=>e.value>0).map((e)=>{'ticket_type_id':e.key,'quantity':e.value}).toList();
  if(items.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Escolha ao menos um ingresso.')));return;}
  setState(()=>busy=true);
  try{
   final r=await c.functions.invoke('create-pix-payment',body:{'items':items,'coupon_code':couponCode.text.trim().isEmpty?null:couponCode.text.trim().toUpperCase()});
   final d=Map<String,dynamic>.from(r.data as Map);
   if(r.status<200||r.status>=300)throw Exception(d['error']??'Não foi possível iniciar o pagamento.');
   if(d['free']==true){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Ingresso gratuito emitido! Veja Meus ingressos.')));return;}
   if(!mounted)return;
   await showDialog<void>(context:context,barrierDismissible:false,builder:(_)=>PixPaymentDialog(
    orderId:d['order_id'].toString(),qrCodeBase64:d['qr_code_base64'].toString(),
    copyPaste:d['qr_code'].toString(),amountCents:int.tryParse(d['amount_cents'].toString())??0,
   ));
  }catch(e){
   // Keep technical backend details out of the customer-facing checkout.
   debugPrint('BILEVO checkout error: $e');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content:Text('Não foi possível iniciar o pagamento. Confira o cupom ou tente novamente em instantes.')));
  }
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context){
  final canBuy=sales&&lots.isNotEmpty;
  return Scaffold(appBar:AppBar(title:const Text('Ingressos e lotes')),body:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(18),children:[
   Text(widget.eventTitle,style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
   if(owner)...[const SizedBox(height:12),OutlinedButton.icon(onPressed:busy?null:_addLot,icon:const Icon(Icons.add),label:const Text('Cadastrar lote')),FilledButton(onPressed:busy||lots.isEmpty?null:_toggle,style:FilledButton.styleFrom(backgroundColor:sales?Colors.orange:_blue),child:Text(sales?'Pausar vendas':'Abrir vendas'))],
   if(lots.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Text('Nenhum lote cadastrado.',textAlign:TextAlign.center,style:TextStyle(color:_muted))),
   ...lots.map((lot){
    final id=lot['id'].toString(),remaining=(int.parse(lot['quantity_total'].toString())-int.parse(lot['quantity_sold'].toString())-int.parse(lot['quantity_reserved'].toString())).clamp(0,999999),n=selected[id]??0;
    return Container(margin:const EdgeInsets.only(top:12),padding:const EdgeInsets.all(15),decoration:BoxDecoration(color:_panel,borderRadius:BorderRadius.circular(15)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Text(lot['name'].toString(),style:const TextStyle(fontSize:16,fontWeight:FontWeight.bold)),
     Text(lot['ticket_kind']=='free'?'Gratuito':_money(lot['price_cents']),style:const TextStyle(color:Color(0xFF83B8FF),fontSize:18,fontWeight:FontWeight.bold)),
     Text('$remaining disponíveis · Taxa ${_money(lot['service_fee_cents'])}',style:const TextStyle(color:_muted,fontSize:11)),
     if(owner)Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:busy?null:()=>_editLot(lot),icon:const Icon(Icons.edit_outlined,size:16),label:const Text('Editar lote'))),
     if(!owner&&canBuy&&remaining>0)Row(mainAxisAlignment:MainAxisAlignment.end,children:[
      IconButton(onPressed:n>0?()=>setState(()=>selected[id]=n-1):null,icon:const Icon(Icons.remove_circle_outline)),Text('$n'),
      IconButton(onPressed:n<remaining&&n<int.parse(lot['max_per_order'].toString())?()=>setState(()=>selected[id]=n+1):null,icon:const Icon(Icons.add_circle_outline)),
     ]),
    ]));
   }),
   if(!owner)...[const SizedBox(height:14),TextField(controller:couponCode,textCapitalization:TextCapitalization.characters,decoration:const InputDecoration(labelText:'Cupom promocional (opcional)',hintText:'Digite seu código',prefixIcon:Icon(Icons.local_offer_outlined))),const SizedBox(height:10),if(!canBuy)const Text('As vendas ainda não estão abertas.',textAlign:TextAlign.center,style:TextStyle(color:_muted)),FilledButton(onPressed:busy||!canBuy?null:_buy,style:FilledButton.styleFrom(backgroundColor:_blue,minimumSize:const Size.fromHeight(50)),child:busy?const CircularProgressIndicator():const Text('Continuar para pagamento')),const Text('O ingresso só é emitido após confirmação do pagamento.',textAlign:TextAlign.center,style:TextStyle(color:_muted,fontSize:10))],
  ]));
 }
}

class MyTicketsPage extends StatefulWidget{
 const MyTicketsPage({super.key});
 @override State<MyTicketsPage> createState()=>_MyTicketsPageState();
}
class _MyTicketsPageState extends State<MyTicketsPage>{
 bool loading=true,recovering=false;List<Map<String,dynamic>> tickets=[];
 StreamSubscription<AuthState>? authSubscription;
 int sessionGeneration=0;
 @override void initState(){
  super.initState();
  authSubscription=Supabase.instance.client.auth.onAuthStateChange.listen((state){
   if(![AuthChangeEvent.signedIn,AuthChangeEvent.signedOut,AuthChangeEvent.userUpdated].contains(state.event))return;
   sessionGeneration++;
   if(mounted)setState(() { tickets=[]; loading=true; recovering=false; });
   _recoverOrders();
  });
  _recoverOrders();
 }
 @override void dispose(){authSubscription?.cancel();super.dispose();}
 Future<void> _recoverOrders()async{
  if(recovering)return;
  final generation=sessionGeneration;
  if(mounted)setState(()=>recovering=true);
  var checked=0,failures=0;
  try{
   final c=Supabase.instance.client,user=c.auth.currentUser;
   if(user==null){await _load();return;}
   // Recupera somente pedidos da sessão atualmente autenticada.
   final rows=await c.from('orders').select('id,status,total_cents')
    .eq('customer_id',user.id).order('created_at',ascending:false).limit(30);
   if(!mounted||generation!=sessionGeneration||c.auth.currentUser?.id!=user.id)return;
   for(final row in rows){
    if(!mounted||generation!=sessionGeneration||c.auth.currentUser?.id!=user.id)return;
    final status=(row['status']??'').toString();
    final total=int.tryParse((row['total_cents']??0).toString())??0;
    if(total<=0||!['pending','paid'].contains(status))continue;
    checked++;
    try{
     final result=await c.functions.invoke('get-order-status',body:{'order_id':row['id'].toString()});
     if(result.status<200||result.status>=300)failures++;
    }catch(_){failures++;}
   }
   if(generation!=sessionGeneration||c.auth.currentUser?.id!=user.id)return;
   await _load();
   if(mounted&&generation==sessionGeneration&&checked>0)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(
    failures==0?'Pedidos consultados. Seus ingressos foram atualizados.':'Consulta concluída com $failures falha(s); tente atualizar novamente.')));
  }catch(e){
   if(mounted&&generation==sessionGeneration)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Não foi possível recuperar os pedidos: $e')));
   if(generation==sessionGeneration)await _load();
  }finally{if(mounted&&generation==sessionGeneration)setState(()=>recovering=false);}
 }
 Future<void> _load()async{
  final c=Supabase.instance.client,u=c.auth.currentUser;
  if(u==null){if(mounted)setState(() { tickets=[]; loading=false; });return;}
  try{
   final r=await c.from('tickets').select('id,status,qr_code_payload,events(title,venue_name,city),ticket_types(name)')
    .eq('owner_id',u.id).order('issued_at',ascending:false);
   if(!mounted||c.auth.currentUser?.id!=u.id)return;
   tickets=List<Map<String,dynamic>>.from(r);
  }catch(e){
   if(mounted&&c.auth.currentUser?.id==u.id)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Erro ao carregar ingressos: $e')));
  }finally{if(mounted&&c.auth.currentUser?.id==u.id)setState(()=>loading=false);}
 }
 @override Widget build(BuildContext context){
  if(Supabase.instance.client.auth.currentUser==null)return const Center(child:Text('Entre na sua conta para consultar seus ingressos.',style:TextStyle(color:_muted)));
  return SafeArea(child:RefreshIndicator(onRefresh:_load,child:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(18),children:[
   const Text('Meus ingressos',style:TextStyle(fontSize:28,fontWeight:FontWeight.w800)),
   const SizedBox(height:10),
   SizedBox(width:double.infinity,child:OutlinedButton.icon(
    onPressed:recovering?null:_recoverOrders,
    icon:recovering?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.sync),
    label:Text(recovering?'Consultando seus pedidos...':'Atualizar / recuperar meus ingressos'))),
   if(tickets.isEmpty)const Padding(padding:EdgeInsets.only(top:28),child:Text('Seus ingressos confirmados aparecerão aqui.',textAlign:TextAlign.center,style:TextStyle(color:_muted))),
   ...tickets.map((t){
    final e=t['events'] is Map?Map<String,dynamic>.from(t['events']):<String,dynamic>{},lot=t['ticket_types'] is Map?Map<String,dynamic>.from(t['ticket_types']):<String,dynamic>{},qr=(t['qr_code_payload']??'').toString();
    return Container(margin:const EdgeInsets.only(top:14),padding:const EdgeInsets.all(15),decoration:BoxDecoration(color:_panel,borderRadius:BorderRadius.circular(16)),child:Column(children:[
     Text((e['title']??'Evento').toString(),style:const TextStyle(fontSize:16,fontWeight:FontWeight.bold)),Text((lot['name']??'Ingresso').toString(),style:const TextStyle(color:Color(0xFF83B8FF))),
     Text('${e['venue_name']??''} · ${e['city']??''}',style:const TextStyle(color:_muted,fontSize:11)),
     if(qr.isNotEmpty)QrImageView(data:qr,size:190,backgroundColor:Colors.white,padding:const EdgeInsets.all(10)),
     Text('STATUS: ${(t['status']??'valid').toString().toUpperCase()}',style:const TextStyle(color:Color(0xFF83B8FF),fontWeight:FontWeight.bold)),
     const Text('Apresente este QR Code na entrada.',style:TextStyle(color:_muted,fontSize:10)),
    ]));
   }),
  ])));
 }
}

class PixPaymentDialog extends StatefulWidget{
 const PixPaymentDialog({required this.orderId,required this.qrCodeBase64,required this.copyPaste,required this.amountCents,super.key});
 final String orderId,qrCodeBase64,copyPaste;
 final int amountCents;
 @override State<PixPaymentDialog> createState()=>_PixPaymentDialogState();
}
class _PixPaymentDialogState extends State<PixPaymentDialog>{
 Timer? timer; bool checking=false; String paymentStatus='pending'; String? error;
 bool get paid=>paymentStatus=='approved';
 bool get failed=>['rejected','cancelled','refunded','chargeback'].contains(paymentStatus);
 @override void initState(){super.initState();timer=Timer.periodic(const Duration(seconds:5),(_)=>_check());}
 @override void dispose(){timer?.cancel();super.dispose();}
 Future<void> _check()async{
  if(checking||paid||failed)return;checking=true;
  try{
   final result=await Supabase.instance.client.functions.invoke('get-order-status',body:{'order_id':widget.orderId});
   if(result.status>=200&&result.status<300&&result.data is Map){
    final data=Map<String,dynamic>.from(result.data as Map);
    final next=(data['payment_status']??'pending').toString();
    if(mounted&&next!=paymentStatus)setState(()=>paymentStatus=next);
   }
  }catch(_){if(mounted)setState(()=>error='Aguardando confirmação do servidor.');}
  finally{checking=false;}
 }
 @override Widget build(BuildContext context){
  final amount='R\$ '+(widget.amountCents/100).toStringAsFixed(2).replaceAll('.',',');
  return AlertDialog(
   backgroundColor:_panel,
   title:Text(paid?'Pagamento confirmado':failed?'Pagamento não aprovado':'Pague com Pix'),
   content:SizedBox(width:320,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    if(paid)...[
     const Icon(Icons.check_circle_rounded,color:Colors.greenAccent,size:64),const SizedBox(height:12),
     const Text('Seu ingresso foi emitido e já pode ser consultado em Meus ingressos.',textAlign:TextAlign.center),
    ]else if(failed)...[
     const Icon(Icons.error_outline_rounded,color:Colors.orangeAccent,size:58),
     const Text('Este pagamento não foi aprovado. Volte aos lotes para tentar novamente.',textAlign:TextAlign.center),
    ]else...[
     Text(amount,style:const TextStyle(fontSize:24,fontWeight:FontWeight.w800,color:Color(0xFF83B8FF))),
     const SizedBox(height:12),
     Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(14)),
      child:Image.memory(base64Decode(widget.qrCodeBase64),width:210,height:210,fit:BoxFit.contain,
       errorBuilder:(_,__,___)=>const SizedBox(width:210,height:210,child:Center(child:Text('QR Code indisponível',style:TextStyle(color:Colors.black)))))),
     const SizedBox(height:12),
     const Text('Escaneie com o aplicativo do seu banco ou copie o código Pix abaixo.',textAlign:TextAlign.center,style:TextStyle(color:_muted,fontSize:12)),
     const SizedBox(height:10),SelectableText(widget.copyPaste,maxLines:4,style:const TextStyle(fontSize:10)),
     const SizedBox(height:8),
     SizedBox(width:double.infinity,child:OutlinedButton.icon(
      onPressed:()=>Clipboard.setData(ClipboardData(text:widget.copyPaste)),
      icon:const Icon(Icons.copy_rounded),label:const Text('Copiar código Pix'))),
     const SizedBox(height:8),
     const Row(mainAxisAlignment:MainAxisAlignment.center,children:[
      SizedBox(width:14,height:14,child:CircularProgressIndicator(strokeWidth:2)),SizedBox(width:8),
      Text('Aguardando confirmação automática',style:TextStyle(color:_muted,fontSize:11))
     ]),
     if(error!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text(error!,style:const TextStyle(color:_muted,fontSize:10))),
    ]
   ]))),
   actions:[TextButton(onPressed:paid||failed?()=>Navigator.pop(context):null,child:Text(paid||failed?'Fechar':'Aguardando pagamento'))],
  );
 }
}


class PurchaseHistoryPage extends StatefulWidget {
  const PurchaseHistoryPage({super.key});
  @override
  State<PurchaseHistoryPage> createState() => _PurchaseHistoryPageState();
}

class _PurchaseHistoryPageState extends State<PurchaseHistoryPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> orders = [];

  @override
  void initState() { super.initState(); _load(); }

  String money(dynamic value) {
    final cents = int.tryParse(value.toString()) ?? 0;
    return 'R\$ ${(cents / 100).toStringAsFixed(2).replaceAll('.', ',')}';
  }

  String statusLabel(Map<String, dynamic> order) {
    final status = (order['status'] ?? '').toString();
    final payment = (order['payment_status'] ?? '').toString();
    if (status == 'paid' || payment == 'approved') return 'Pagamento aprovado';
    if (status == 'pending') return 'Aguardando pagamento';
    if (status == 'cancelled' || payment == 'cancelled') return 'Cancelado';
    if (status == 'refunded' || payment == 'refunded') return 'Reembolsado';
    if (status == 'expired') return 'Expirado';
    if (payment == 'rejected') return 'Pagamento recusado';
    return 'Em processamento';
  }

  Color statusColor(Map<String, dynamic> order) {
    final status = (order['status'] ?? '').toString();
    final payment = (order['payment_status'] ?? '').toString();
    if (status == 'paid' || payment == 'approved') return const Color(0xFF55D6A0);
    if (status == 'pending') return const Color(0xFFFFC46B);
    if (status == 'refunded' || status == 'cancelled' || status == 'expired' ||
        payment == 'rejected' || payment == 'cancelled' || payment == 'refunded') {
      return const Color(0xFFFF8585);
    }
    return const Color(0xFF9AA8BD);
  }

  Future<void> _load() async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) throw Exception('Entre na sua conta para consultar suas compras.');
      final rows = await client
          .from('orders')
          .select('id,status,payment_status,total_cents,created_at,order_items(quantity,line_total_cents,ticket_types(name,events(title,city,starts_at)))')
          .eq('customer_id', user.id)
          .order('created_at', ascending: false)
          .limit(100);
      if (!mounted || client.auth.currentUser?.id != user.id) return;
      setState(() {
        orders = List<Map<String, dynamic>>.from(rows);
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { error = e.toString(); loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Histórico de compras')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.error_outline_rounded, size: 42, color: Color(0xFFFF8585)),
                      const SizedBox(height: 12),
                      const Text('Não foi possível carregar seu histórico.', textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      Text(error!, textAlign: TextAlign.center,
                          style: const TextStyle(color: Color(0xFF9AA8BD), fontSize: 11)),
                      const SizedBox(height: 14),
                      FilledButton(onPressed: () { setState(() { loading = true; error = null; }); _load(); },
                          child: const Text('Tentar novamente')),
                    ]),
                  ),
                )
              : orders.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(28),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.receipt_long_outlined, size: 52, color: Color(0xFF83B8FF)),
                          SizedBox(height: 14),
                          Text('Suas compras aparecerão aqui.',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          SizedBox(height: 6),
                          Text('Quando você comprar ou reservar um ingresso, poderá acompanhar o pedido nesta tela.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Color(0xFF9AA8BD), fontSize: 12)),
                        ]),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          const Text('SEUS PEDIDOS',
                              style: TextStyle(color: Color(0xFF9AA8BD), letterSpacing: 2,
                                  fontSize: 10, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 12),
                          ...orders.map((order) {
                            final created = DateTime.tryParse((order['created_at'] ?? '').toString())?.toLocal();
                            final items = order['order_items'] is List
                                ? List<Map<String, dynamic>>.from(order['order_items'] as List)
                                : <Map<String, dynamic>>[];
                            final itemCount = items.fold<int>(0, (sum, item) =>
                                sum + (int.tryParse((item['quantity'] ?? 0).toString()) ?? 0));
                            final firstItem = items.isNotEmpty ? items.first : <String, dynamic>{};
                            final lot = firstItem['ticket_types'] is Map
                                ? Map<String, dynamic>.from(firstItem['ticket_types'] as Map)
                                : <String, dynamic>{};
                            final event = lot['events'] is Map
                                ? Map<String, dynamic>.from(lot['events'] as Map)
                                : <String, dynamic>{};
                            final status = statusLabel(order);
                            final orderId = order['id'].toString();
                            return Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFF111827),
                                borderRadius: BorderRadius.circular(17),
                                border: Border.all(color: Colors.white.withValues(alpha: .06)),
                              ),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  const Icon(Icons.receipt_long_rounded, color: Color(0xFF83B8FF)),
                                  const SizedBox(width: 9),
                                  Expanded(child: Text('Pedido #${orderId.substring(0, orderId.length < 8 ? orderId.length : 8).toUpperCase()}',
                                      style: const TextStyle(fontWeight: FontWeight.bold))),
                                  Text(money(order['total_cents']),
                                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                ]),
                                const SizedBox(height: 12),
                                Text(event['title']?.toString() ?? 'Pedido BILEVO',
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                                if ((event['city'] ?? '').toString().isNotEmpty)
                                  Text(event['city'].toString(),
                                      style: const TextStyle(color: Color(0xFF9AA8BD), fontSize: 11)),
                                const SizedBox(height: 7),
                                Text('$itemCount ingresso(s) · ${items.length} lote(s)',
                                    style: const TextStyle(color: Color(0xFF9AA8BD), fontSize: 11)),
                                if (created != null)
                                  Text('Compra em ${created.day.toString().padLeft(2, '0')}/${created.month.toString().padLeft(2, '0')}/${created.year} às ${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}',
                                      style: const TextStyle(color: Color(0xFF9AA8BD), fontSize: 11)),
                                const SizedBox(height: 12),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: statusColor(order).withValues(alpha: .12),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(status.toUpperCase(),
                                      style: TextStyle(color: statusColor(order), fontSize: 10,
                                          fontWeight: FontWeight.bold, letterSpacing: .5)),
                                ),
                              ]),
                            );
                          }),
                        ],
                      ),
                    ),
    );
  }
}
