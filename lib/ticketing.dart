import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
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
 final name=TextEditingController(),price=TextEditingController(),fee=TextEditingController(text:'0'),stock=TextEditingController();
 String kind='paid';
 @override void initState(){super.initState();_load();}
 @override void dispose(){name.dispose();price.dispose();fee.dispose();stock.dispose();super.dispose();}
 Future<void> _load()async{
  try{
   final c=Supabase.instance.client,e=await c.from('events').select('organizer_id,ticket_sales_enabled').eq('id',widget.eventId).single();
   sales=e['ticket_sales_enabled']==true;
   final o=await c.from('organizers').select('owner_id').eq('id',e['organizer_id']).maybeSingle();
   owner=o?['owner_id']==c.auth.currentUser?.id;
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
 Future<void> _toggle()async{
  setState(()=>busy=true);try{await Supabase.instance.client.rpc('bilevo_set_event_sales_enabled',params:{'p_event_id':widget.eventId,'p_enabled':!sales});setState(()=>sales=!sales);}
  catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Falha ao alterar vendas: $e')));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> _buy()async{
  final c=Supabase.instance.client;if(c.auth.currentUser==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Entre pela aba Perfil para comprar.')));return;}
  final items=selected.entries.where((e)=>e.value>0).map((e)=>{'ticket_type_id':e.key,'quantity':e.value}).toList();
  if(items.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Escolha ao menos um ingresso.')));return;}
  setState(()=>busy=true);
  try{
   final r=await c.functions.invoke('create-checkout',body:{'items':items}),d=Map<String,dynamic>.from(r.data as Map);
   if(r.status<200||r.status>=300)throw Exception(d['error']??'Checkout indisponível.');
   if(d['free']==true){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Ingresso gratuito emitido! Veja Meus ingressos.')));return;}
   final u=Uri.tryParse((d['checkout_url']??'').toString());if(u==null||!await launchUrl(u,mode:LaunchMode.externalApplication))throw Exception('Não foi possível abrir o Mercado Pago.');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Finalize o pagamento no Mercado Pago. A confirmação será automática.')));
  }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Erro no checkout: $e')));}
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
     if(!owner&&canBuy&&remaining>0)Row(mainAxisAlignment:MainAxisAlignment.end,children:[
      IconButton(onPressed:n>0?()=>setState(()=>selected[id]=n-1):null,icon:const Icon(Icons.remove_circle_outline)),Text('$n'),
      IconButton(onPressed:n<remaining&&n<int.parse(lot['max_per_order'].toString())?()=>setState(()=>selected[id]=n+1):null,icon:const Icon(Icons.add_circle_outline)),
     ]),
    ]));
   }),
   if(!owner)...[const SizedBox(height:14),if(!canBuy)const Text('As vendas ainda não estão abertas.',textAlign:TextAlign.center,style:TextStyle(color:_muted)),FilledButton(onPressed:busy||!canBuy?null:_buy,style:FilledButton.styleFrom(backgroundColor:_blue,minimumSize:const Size.fromHeight(50)),child:busy?const CircularProgressIndicator():const Text('Continuar para pagamento')),const Text('O ingresso só é emitido após confirmação do pagamento.',textAlign:TextAlign.center,style:TextStyle(color:_muted,fontSize:10))],
  ]));
 }
}

class MyTicketsPage extends StatefulWidget{
 const MyTicketsPage({super.key});
 @override State<MyTicketsPage> createState()=>_MyTicketsPageState();
}
class _MyTicketsPageState extends State<MyTicketsPage>{
 bool loading=true;List<Map<String,dynamic>> tickets=[];
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{
  try{final u=Supabase.instance.client.auth.currentUser;if(u!=null){final r=await Supabase.instance.client.from('tickets').select('id,status,qr_code_payload,events(title,venue_name,city),ticket_types(name)').eq('owner_id',u.id).order('issued_at',ascending:false);tickets=List<Map<String,dynamic>>.from(r);}}
  catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Erro ao carregar ingressos: $e')));}
  finally{if(mounted)setState(()=>loading=false);}
 }
 @override Widget build(BuildContext context){
  if(Supabase.instance.client.auth.currentUser==null)return const Center(child:Text('Entre na sua conta para consultar seus ingressos.',style:TextStyle(color:_muted)));
  return SafeArea(child:RefreshIndicator(onRefresh:_load,child:loading?const Center(child:CircularProgressIndicator()):tickets.isEmpty?const Center(child:Text('Seus ingressos confirmados aparecerão aqui.',style:TextStyle(color:_muted))):ListView(padding:const EdgeInsets.all(18),children:[
   const Text('Meus ingressos',style:TextStyle(fontSize:28,fontWeight:FontWeight.w800)),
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
