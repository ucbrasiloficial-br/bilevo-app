import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json"}});
async function validSignature(req:Request,id:string){
 const secret=Deno.env.get("MERCADOPAGO_WEBHOOK_SECRET");if(!secret)return false;
 const signature=req.headers.get("x-signature")??"",requestId=req.headers.get("x-request-id")??"";
 const parts=Object.fromEntries(signature.split(",").map(p=>p.trim().split("=")));
 if(!parts.ts||!parts.v1||!requestId)return false;
 const manifest=`id:${id};request-id:${requestId};ts:${parts.ts};`;
 const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(secret),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
 const bytes=new Uint8Array(await crypto.subtle.sign("HMAC",key,new TextEncoder().encode(manifest)));
 const expected=[...bytes].map(b=>b.toString(16).padStart(2,"0")).join("").toLowerCase(),received=String(parts.v1).toLowerCase();
 if(expected.length!==received.length)return false;let diff=0;for(let i=0;i<expected.length;i++)diff|=expected.charCodeAt(i)^received.charCodeAt(i);return diff===0;
}
Deno.serve(async(req)=>{
 if(req.method!=="POST"&&req.method!=="GET")return reply({error:"Method not allowed"},405);
 try{
  const body=req.method==="POST"?await req.json():{},u=new URL(req.url);
  const id=String(body?.data?.id??u.searchParams.get("data.id")??u.searchParams.get("id")??""),type=String(body?.type??u.searchParams.get("type")??"");
  if(!id||(type&&type!=="payment"))return reply({received:true});
  if(!await validSignature(req,id))return reply({error:"Assinatura inválida."},401);
  const token=Deno.env.get("MERCADOPAGO_ACCESS_TOKEN");if(!token)return reply({error:"Gateway não configurado."},503);
  const paymentRes=await fetch(`https://api.mercadopago.com/v1/payments/${encodeURIComponent(id)}`,{headers:{Authorization:`Bearer ${token}`}});
  const payment=await paymentRes.json();if(!paymentRes.ok)return reply({error:"Falha ao consultar pagamento."},502);
  const orderId=String(payment.external_reference??payment.metadata?.bilevo_order_id??"");if(!orderId)return reply({received:true});
  const url=Deno.env.get("SUPABASE_URL")!,admin=createClient(url,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const {data:order,error:orderError}=await admin.from("orders").select("id,total_cents,currency,status").eq("id",orderId).maybeSingle();
  if(orderError||!order)return reply({error:"Pedido não encontrado."},404);
  if(status==="approved"&&(String(payment.currency_id??"")!==String(order.currency??"BRL")||Math.round(Number(payment.transaction_amount??0)*100)!==Number(order.total_cents)))return reply({error:"Valor ou moeda do pagamento não confere com o pedido."},422);
  const s=String(payment.status??"pending"),status=s==="approved"?"approved":s==="rejected"?"rejected":s==="cancelled"?"cancelled":s==="refunded"?"refunded":s==="charged_back"?"chargeback":"pending";
  await admin.from("payment_transactions").upsert({order_id:orderId,provider:"mercado_pago",provider_payment_id:String(payment.id),payment_method:payment.payment_method_id??null,status,amount_cents:Math.round(Number(payment.transaction_amount??0)*100),currency:payment.currency_id??"BRL",provider_payload:payment,paid_at:status==="approved"?new Date().toISOString():null,updated_at:new Date().toISOString()},{onConflict:"provider,provider_payment_id"});
  if(status==="approved"){const {error}=await admin.rpc("bilevo_finalize_paid_order",{p_order_id:orderId,p_provider_payment_id:String(payment.id)});if(error)return reply({error:"Falha ao confirmar pedido."},500);}
  else if(["rejected","cancelled","refunded","chargeback"].includes(status)){await admin.rpc("bilevo_mark_order_failed",{p_order_id:orderId,p_status:status,p_payment_id:String(payment.id)});}
  else await admin.from("orders").update({payment_status:"pending"}).eq("id",orderId);
  return reply({received:true});
 }catch{return reply({error:"Erro ao processar notificação."},500);}
});
