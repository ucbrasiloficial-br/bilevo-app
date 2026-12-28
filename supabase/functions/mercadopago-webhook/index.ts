import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

async function validSignature(req: Request, id: string) {
  const secret = Deno.env.get("MERCADOPAGO_WEBHOOK_SECRET");
  if (!secret) return false;

  const signature = req.headers.get("x-signature") ?? "";
  const requestId = req.headers.get("x-request-id") ?? "";
  const parts = Object.fromEntries(
    signature.split(",").map((part) => part.trim().split("=")),
  );
  if (!parts.ts || !parts.v1 || !requestId) return false;

  const manifest = `id:${id};request-id:${requestId};ts:${parts.ts};`;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const bytes = new Uint8Array(
    await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(manifest)),
  );
  const expected = [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("").toLowerCase();
  const received = String(parts.v1).toLowerCase();
  if (expected.length !== received.length) return false;

  let diff = 0;
  for (let i = 0; i < expected.length; i++) {
    diff |= expected.charCodeAt(i) ^ received.charCodeAt(i);
  }
  return diff === 0;
}

Deno.serve(async (req) => {
  if (req.method !== "POST" && req.method !== "GET") {
    return reply({ error: "Method not allowed" }, 405);
  }

  try {
    const body = req.method === "POST" ? await req.json() : {};
    const urlParams = new URL(req.url);
    const id = String(
      body?.data?.id ??
      urlParams.searchParams.get("data.id") ??
      urlParams.searchParams.get("id") ??
      "",
    );
    const type = String(body?.type ?? urlParams.searchParams.get("type") ?? "");

    if (!id || (type && type !== "payment")) return reply({ received: true });
    if (!await validSignature(req, id)) return reply({ error: "Assinatura inválida." }, 401);

    const token = Deno.env.get("MERCADOPAGO_ACCESS_TOKEN");
    if (!token) return reply({ error: "Gateway não configurado." }, 503);

    const paymentRes = await fetch(
      `https://api.mercadopago.com/v1/payments/${encodeURIComponent(id)}`,
      { headers: { Authorization: `Bearer ${token}` } },
    );
    const payment = await paymentRes.json();
    if (!paymentRes.ok) {
      console.error("Webhook: falha ao consultar Mercado Pago", paymentRes.status, payment);
      return reply({ error: "Falha ao consultar pagamento." }, 502);
    }

    const orderId = String(payment.external_reference ?? payment.metadata?.bilevo_order_id ?? "");
    if (!orderId || String(payment.id) !== id || String(payment.external_reference ?? "") !== orderId) {
      return reply({ received: true });
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const admin = createClient(supabaseUrl, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: order, error: orderError } = await admin
      .from("orders")
      .select("id,total_cents,currency,status")
      .eq("id", orderId)
      .maybeSingle();

    if (orderError) {
      console.error("Webhook: falha ao consultar pedido", orderId, orderError);
      return reply({ error: "Falha ao consultar pedido." }, 500);
    }
    if (!order) return reply({ error: "Pedido não encontrado." }, 404);

    const rawStatus = String(payment.status ?? "pending");
    const status =
      rawStatus === "approved" ? "approved" :
      rawStatus === "rejected" ? "rejected" :
      rawStatus === "cancelled" ? "cancelled" :
      rawStatus === "refunded" ? "refunded" :
      rawStatus === "charged_back" ? "chargeback" : "pending";
    const amountCents = Math.round(Number(payment.transaction_amount ?? 0) * 100);
    const currency = String(payment.currency_id ?? "BRL");

    if (status === "approved" &&
        (currency !== String(order.currency ?? "BRL") || amountCents !== Number(order.total_cents))) {
      console.error("Webhook: valor/moeda divergente", orderId, id);
      return reply({ error: "Valor ou moeda do pagamento não confere com o pedido." }, 422);
    }

    const { error: transactionError } = await admin
      .from("payment_transactions")
      .upsert({
        order_id: orderId,
        provider: "mercado_pago",
        provider_payment_id: id,
        payment_method: payment.payment_method_id ?? null,
        status,
        amount_cents: amountCents,
        currency,
        provider_payload: payment,
        paid_at: status === "approved" ? payment.date_approved ?? new Date().toISOString() : null,
        updated_at: new Date().toISOString(),
      }, { onConflict: "provider,provider_payment_id" });

    if (transactionError) {
      console.error("Webhook: falha ao persistir transação", orderId, transactionError);
      return reply({ error: "Falha ao registrar transação." }, 500);
    }

    if (status === "approved") {
      const { data: finalized, error: finalizeError } = await admin.rpc(
        "bilevo_finalize_paid_order",
        { p_order_id: orderId, p_provider_payment_id: id },
      );
      if (finalizeError || finalized !== true) {
        console.error("Webhook: falha ao emitir ingressos", orderId, finalizeError, finalized);
        return reply({ error: "Pagamento aprovado; falha ao emitir ingressos." }, 500);
      }
    } else if (["rejected", "cancelled", "refunded", "chargeback"].includes(status)) {
      const { error } = await admin.rpc("bilevo_mark_order_failed", {
        p_order_id: orderId,
        p_status: status,
        p_payment_id: id,
      });
      if (error) {
        console.error("Webhook: falha ao atualizar pedido recusado/cancelado", orderId, error);
        return reply({ error: "Falha ao atualizar pedido." }, 500);
      }
    } else {
      const { error } = await admin
        .from("orders")
        .update({ payment_status: "pending", provider_payment_id: id })
        .eq("id", orderId);
      if (error) {
        console.error("Webhook: falha ao atualizar status pendente", orderId, error);
        return reply({ error: "Falha ao atualizar pedido pendente." }, 500);
      }
    }

    return reply({ received: true });
  } catch (error) {
    console.error("Webhook Mercado Pago: erro inesperado", error);
    return reply({ error: "Erro ao processar notificação." }, 500);
  }
});
