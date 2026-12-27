import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":Deno.env.get("APP_ORIGIN")??"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const reply=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers:{...cors,"Content-Type":"application/json"}});
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return reply({error:"Method not allowed"},405);
 try{
  const authorization=req.headers.get("Authorization");if(!authorization)return reply({error:"Unauthorized"},401);
  const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const userClient=createClient(url,anon,{global:{headers:{Authorization:authorization}}});
  const {data:userData,error:userError}=await userClient.auth.getUser();
  if(userError||!userData.user)return reply({error:"Unauthorized"},401);
  const token=Deno.env.get("MERCADOPAGO_ACCESS_TOKEN"),returnUrl=Deno.env.get("CHECKOUT_RETURN_URL");
  if(!token||!returnUrl)return reply({error:"Configure MERCADOPAGO_ACCESS_TOKEN e CHECKOUT_RETURN_URL nos secrets do Supabase."},503);
  const body=await req.json(),items=body.items;
  if(!Array.isArray(items)||items.length<1||items.length>10)return reply({error:"Carrinho inválido."},400);
  const normalized=items.map((x:any)=>({ticket_type_id:String(x.ticket_type_id??""),quantity:Number(x.quantity)}));
  if(normalized.some((x:any)=>!/^[0-9a-f-]{36}$/i.test(x.ticket_type_id)||!Number.isInteger(x.quantity)||x.quantity<1||x.quantity>8))return reply({error:"Ingresso ou quantidade inválida."},400);
  const admin=createClient(url,service);
  const {data:order,error:reserveError}=await admin.rpc("bilevo_reserve_order",{p_customer_id:userData.user.id,p_items:normalized,p_idempotency_key:crypto.randomUUID()});
  if(reserveError)return reply({error:reserveError.message},409);
  if(Number(order.total_cents)===0){
   const {data:done,error}=await admin.rpc("bilevo_finalize_paid_order",{p_order_id:order.order_id,p_provider_payment_id:"free"});
   if(error||!done)return reply({error:"Falha ao emitir ingresso gratuito."},500);
   return reply({status:"approved",free:true,order_id:order.order_id});
  }
  const preferenceResponse=await fetch("https://api.mercadopago.com/checkout/preferences",{method:"POST",headers:{Authorization:`Bearer ${token}`,"Content-Type":"application/json"},body:JSON.stringify({
   items:(order.items??[]).map((x:any)=>({id:x.ticket_type_id,title:x.title,quantity:x.quantity,currency_id:"BRL",unit_price:Number(x.unit_amount)+Number(x.service_fee_cents??0)/100})),
   external_reference:order.order_id,notification_url:`${url}/functions/v1/mercadopago-webhook`,
   back_urls:{success:`${returnUrl}?payment=success`,failure:`${returnUrl}?payment=failure`,pending:`${returnUrl}?payment=pending`},
   auto_return:"approved",payment_methods:{installments:12},statement_descriptor:"BILEVO",metadata:{bilevo_order_id:order.order_id}
  })});
  const preference=await preferenceResponse.json();
  if(!preferenceResponse.ok){await admin.rpc("bilevo_mark_order_failed",{p_order_id:order.order_id,p_status:"cancelled",p_payment_id:null});return reply({error:preference.message??"Erro ao criar checkout no Mercado Pago."},502);}
  await admin.from("payment_transactions").insert({order_id:order.order_id,provider:"mercado_pago",provider_preference_id:preference.id,status:"pending",amount_cents:order.total_cents,currency:"BRL",checkout_url:preference.init_point,provider_payload:{preference_id:preference.id}});
  await admin.from("orders").update({checkout_reference:preference.id,payment_status:"pending"}).eq("id",order.order_id);
  const checkoutUrl=token.startsWith("TEST-")?(preference.sandbox_init_point??preference.init_point):preference.init_point;
  if(!checkoutUrl){await admin.rpc("bilevo_mark_order_failed",{p_order_id:order.order_id,p_status:"cancelled",p_payment_id:null});return reply({error:"O Mercado Pago não retornou um link de pagamento."},502);}
  return reply({status:"pending",order_id:order.order_id,checkout_url:checkoutUrl,sandbox_checkout_url:preference.sandbox_init_point??null});
 }catch(e){return reply({error:e instanceof Error?e.message:"Erro interno."},500);}
});
