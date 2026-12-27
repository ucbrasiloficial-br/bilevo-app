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
  const {order_id}=await req.json();if(typeof order_id!=="string"||!/^[0-9a-f-]{36}$/i.test(order_id))return reply({error:"Pedido inválido."},400);
  const admin=createClient(url,service);
  const {data:order,error}=await admin.from("orders").select("id,status,payment_status,total_cents,paid_at").eq("id",order_id).eq("customer_id",userData.user.id).maybeSingle();
  if(error||!order)return reply({error:"Pedido não encontrado."},404);
  return reply({order_id:order.id,status:order.status,payment_status:order.payment_status,total_cents:order.total_cents,paid_at:order.paid_at});
 }catch{return reply({error:"Erro ao consultar pedido."},500);}
});