import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

async function validSignature(req: Request, dataId: string, dataIdSource: string) {
  const secret = Deno.env.get("MERCADOPAGO_WEBHOOK_SECRET");
  if (!secret) {
    console.error("Webhook MP: MERCADOPAGO_WEBHOOK_SECRET ausente no ambiente.");
    return { valid: false, reason: "secret_missing" as const };
  }

  const signature = req.headers.get("x-signature") ?? "";
  const requestId = req.headers.get("x-request-id") ?? "";
  const parts: Record<string, string> = {};
  for (const part of signature.split(",")) {
    const separator = part.indexOf("=");
    if (separator < 0) continue;
    const key = part.slice(0, separator).trim();
    const value = part.slice(separator + 1).trim();
    if (key && value) parts[key] = value;
  }

  const timestamp = parts.ts ?? "";
  const received = (parts.v1 ?? "").toLowerCase();
  const manifest = `id:${dataId.toLowerCase()};request-id:${requestId};ts:${timestamp};`;
  const secretTrimmed = secret.trim();
  const diagnostics = {
    hasDataId: Boolean(dataId),
    dataIdLength: dataId.length,
    dataIdSource,
    hasTimestamp: Boolean(timestamp),
    timestampDigits: /^\d+$/.test(timestamp),
    hasV1: Boolean(received),
    v1Length: received.length,
    v1IsSha256Hex: /^[a-f0-9]{64}$/.test(received),
    hasRequestId: Boolean(requestId),
    requestIdLength: requestId.length,
    secretLength: secret.length,
    secretTrimLength: secretTrimmed.length,
    secretHasOuterWhitespace: secret !== secretTrimmed,
    manifestLength: manifest.length,
  };

  if (!dataId || !timestamp || !received || !requestId) {
    console.error("Webhook MP: campos de assinatura ausentes ou inválidos.", diagnostics);
    return { valid: false, reason: "signature_fields_missing" as const };
  }

  const calculateHmac = async (secretValue: string) => {
    const key = await crypto.subtle.importKey(
      "raw",
      new TextEncoder().encode(secretValue),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["sign"],
    );
    const bytes = new Uint8Array(
      await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(manifest)),
    );
    return [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  };

  const constantTimeEqual = (a: string, b: string) => {
    if (a.length !== b.length) return false;
    let difference = 0;
    for (let i = 0; i < a.length; i++) difference |= a.charCodeAt(i) ^ b.charCodeAt(i);
    return difference === 0;
  };

  const expected = await calculateHmac(secret);
  const rawMatches = /^[a-f0-9]{64}$/.test(received) &&
    constantTimeEqual(expected, received);

  // Diagnóstico adicional: verifica apenas se remover espaços externos faria
  // a assinatura coincidir. O segredo e os hashes nunca são registrados.
  const trimmedExpected = secretTrimmed === secret
    ? expected
    : await calculateHmac(secretTrimmed);
  const trimmedMatches = /^[a-f0-9]{64}$/.test(received) &&
    constantTimeEqual(trimmedExpected, received);

  if (!rawMatches) {
    console.error("Webhook MP: HMAC não confere.", {
      ...diagnostics,
      rawHmacMatches: false,
      trimmedHmacMatches: trimmedMatches,
    });
    return {
      valid: false,
      reason: trimmedMatches ? "secret_outer_whitespace" as const : "signature_mismatch" as const,
    };
  }

  console.info("Webhook MP: assinatura validada.", {
    ...diagnostics,
    rawHmacMatches: true,
    trimmedHmacMatches: true,
  });
  return { valid: true as const, reason: "ok" as const };
}

Deno.serve(async (req) => {
  if (req.method !== "POST" && req.method !== "GET") {
    return reply({ error: "Method not allowed" }, 405);
  }

  try {
    let body: any = {};
    if (req.method === "POST") {
      const rawBody = await req.text();
      if (rawBody) {
        try { body = JSON.parse(rawBody); } catch { body = {}; }
      }
    }
    const urlParams = new URL(req.url);
    const queryDataId = urlParams.searchParams.get("data.id") ??
      urlParams.searchParams.get("data_id") ??
      String(body?.data?.id ?? "");
    const legacyId = urlParams.searchParams.get("id");
    const legacyTopic = urlParams.searchParams.get("topic");
    // QR Code/Pix do Mercado Pago usa callback configurado na criação do pagamento.
    // Esse fluxo pode chegar como IPN ?id=...&topic=payment e não possui x-signature.
    const isQrCodeIpn = !queryDataId && Boolean(legacyId) && legacyTopic === "payment";
    const id = String(queryDataId || (isQrCodeIpn ? legacyId : ""));
    const type = String(body?.type ?? urlParams.searchParams.get("type") ?? "");

    if (!id) return reply({ received: true, ignored: "payment_id_required" });
    if (type && type !== "payment") return reply({ received: true });

    const token = Deno.env.get("MERCADOPAGO_ACCESS_TOKEN");
    if (!token) return reply({ error: "Gateway não configurado." }, 503);

    // Consultamos o pagamento antes da validação HMAC porque o Mercado Pago
    // documenta que notificações de QR Code não suportam validação por secret.
    // A exceção só será aplicada se a API confirmar payment_method_id=pix;
    // nesse caso, exigimos também o ID previamente registrado pelo BILEVO.
    const paymentRes = await fetch(
      `https://api.mercadopago.com/v1/payments/${encodeURIComponent(id)}`,
      { headers: { Authorization: `Bearer ${token}` } },
    );
    const payment = await paymentRes.json();
    if (!paymentRes.ok) {
      console.error("Webhook: falha ao consultar Mercado Pago", paymentRes.status, payment);
      return reply({ error: "Falha ao consultar pagamento." }, 502);
    }

    const isQrCodePayment = String(payment.payment_method_id ?? "").toLowerCase() === "pix";
    const isQrCodeCallback = isQrCodePayment;

    if (isQrCodeCallback) {
      console.info("Webhook MP: callback Pix/QR Code; HMAC dispensado conforme documentação do Mercado Pago. Pagamento será validado pela API e vinculado atomicamente ao pedido.");
    } else {
      const signatureCheck = await validSignature(req, id, "query.data.id_or_body.data.id");
      if (!signatureCheck.valid) {
        const status = signatureCheck.reason === "secret_missing" ? 503 : 401;
        return reply({ error: "Não foi possível validar a assinatura do webhook.", diagnostic: signatureCheck.reason }, status);
      }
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

    // A referência externa identifica o pedido, mas valor e moeda precisam
    // conferir em qualquer status antes de vincular o payment ID ao pedido.
    if (currency !== String(order.currency ?? "BRL") || amountCents !== Number(order.total_cents)) {
      console.error("Webhook: valor/moeda divergente", orderId, id, {
        amountCents, expectedCents: order.total_cents, currency, expectedCurrency: order.currency,
      });
      return reply({ error: "Valor ou moeda do pagamento não confere com o pedido." }, 422);
    }

    // Corrige a corrida entre a criação do Pix e o webhook: se o callback chegar
    // antes da gravação feita por create-pix-payment, registra-o agora por RPC.
    // A função SQL bloqueia o pedido, valida valor/moeda e impede que um payment ID
    // já associado a outro pedido seja reutilizado.
    const { data: recorded, error: recordError } = await admin.rpc("bilevo_record_payment", {
      p_order_id: orderId,
      p_provider_payment_id: id,
      p_payment_method: payment.payment_method_id ?? (isQrCodeCallback ? "pix" : null),
      p_amount_cents: amountCents,
      p_currency: currency,
      p_pix_qr_code: null,
      p_pix_copy_paste: null,
      p_provider_payload: payment,
    });
    if (recordError || recorded !== true) {
      console.error("Webhook: não foi possível vincular pagamento ao pedido", orderId, id, {
        code: recordError?.code ?? null,
        message: recordError?.message ?? null,
        details: recordError?.details ?? null,
        hint: recordError?.hint ?? null,
      });
      return reply({ error: "Não foi possível registrar o pagamento no pedido; o Mercado Pago poderá reenviar a notificação." }, 500);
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
