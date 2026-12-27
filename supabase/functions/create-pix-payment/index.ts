import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":Deno.env.get("APP_ORIGIN")??"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const reply=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers:{...cors,"Content-Type":"application/json"}});
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return reply({error:"Method not allowed"},405);
 let admin:any=null,orderId:string|null=null;
 try{
  const authorization=req.headers.get("Authorization");if(!authorization)return reply({error:"Unauthorized"},401);
  const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const userClient=createClient(url,anon,{global:{headers:{Authorization:authorization}}});
  const {data:userData,error:userError}=await userClient.auth.getUser();
  if(userError||!userData.user)return reply({error:"Unauthorized"},401);
  const email=userData.user.email;if(!email)return reply({error:"Sua conta precisa ter um e-mail válido para gerar o Pix."},400);
  const token=Deno.env.get("MERCADOPAGO_ACCESS_TOKEN");if(!token)return reply({error:"Mercado Pago não configurado no servidor."},503);
  const body=await req.json(),items=body.items;
  if(!Array.isArray(items)||items.length<1||items.length>10)return reply({error:"Carrinho inválido."},400);
  const normalized=items.map((x:any)=>({ticket_type_id:String(x.ticket_type_id??""),quantity:Number(x.quantity)}));
  if(normalized.some((x:any)=>!/^[0-9a-f-]{36}$/i.test(x.ticket_type_id)||!Number.isInteger(x.quantity)||x.quantity<1||x.quantity>8))return reply({error:"Ingresso ou quantidade inválida."},400);
  admin=createClient(url,service);
  const {data:order,error:reserveError}=await admin.rpc("bilevo_reserve_order",{p_customer_id:userData.user.id,p_items:normalized,p_idempotency_key:crypto.randomUUID()});
  if(reserveError)return reply({error:reserveError.message},409);
  orderId=String(order.order_id);
  if(Number(order.total_cents)===0){
   const {data:done,error}=await admin.rpc("bilevo_finalize_paid_order",{p_order_id:orderId,p_provider_payment_id:"free"});
   if(error||!done)return reply({error:"Falha ao emitir ingresso gratuito."},500);
   return reply({status:"approved",free:true,order_id:orderId});
  }
  const total=Number(order.total_cents);
  const paymentRes=await fetch("https://api.mercadopago.com/v1/payments",{method:"POST",headers:{Authorization:`Bearer ${token}`,"Content-Type":"application/json","X-Idempotency-Key":`bilevo-pix-${orderId}`},body:JSON.stringify({
   transaction_amount:Number((total/100).toFixed(2)),description:`Ingressos BILEVO - pedido ${orderId}`,payment_method_id:"pix",
   payer:{email},external_reference:orderId,notification_url:`${url}/functions/v1/mercadopago-webhook`,
   metadata:{bilevo_order_id:orderId},date_of_expiration:new Date(Date.now()+30*60*1000).toISOString()
  })});
  const payment=await paymentRes.json();
  if(!paymentRes.ok){await admin.rpc("bilevo_mark_order_failed",{p_order_id:orderId,p_status:"cancelled",p_payment_id:null});return reply({error:payment.message??"Não foi possível gerar o Pix."},502);}
  const tx=payment.point_of_interaction?.transaction_data??{};
  if(!payment.id||!tx.qr_code||!tx.qr_code_base64){await admin.rpc("bilevo_mark_order_failed",{p_order_id:orderId,p_status:"cancelled",p_payment_id:String(payment.id??"")});return reply({error:"O Mercado Pago não retornou os dados do QR Code Pix."},502);}
  await admin.from("payment_transactions").insert({order_id:orderId,provider:"mercado_pago",provider_payment_id:String(payment.id),payment_method:"pix",status:"pending",amount_cents:total,currency:"BRL",pix_qr_code:tx.qr_code_base64,pix_copy_paste:tx.qr_code,provider_payload:payment});
  await admin.from("orders").update({payment_method:"pix",payment_status:"pending",provider_payment_id:String(payment.id)}).eq("id",orderId);
  return reply({status:"pending",order_id:orderId,payment_id:String(payment.id),amount_cents:total,qr_code_base64:tx.qr_code_base64,qr_code:tx.qr_code,expires_at:payment.date_of_expiration??null});
 }catch(e){
  if(admin&&orderId)try{await admin.rpc("bilevo_mark_order_failed",{p_order_id:orderId,p_status:"cancelled",p_payment_id:null});}catch{}
  return reply({error:e instanceof Error?e.message:"Erro interno ao gerar Pix."},500);
 }
});