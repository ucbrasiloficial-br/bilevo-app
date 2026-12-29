import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405);

  let orderId: string | null = null;

  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) return reply({ error: "Unauthorized" }, 401);

    const url = Deno.env.get("SUPABASE_URL")!;
    const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const userClient = createClient(url, anon, {
      global: { headers: { Authorization: authorization } },
    });
    const { data: userData, error: userError } = await userClient.auth.getUser();
    if (userError || !userData.user) return reply({ error: "Unauthorized" }, 401);

    const email = userData.user.email;
    if (!email) return reply({ error: "Sua conta precisa ter um e-mail válido para gerar o Pix." }, 400);

    const token = Deno.env.get("MERCADOPAGO_ACCESS_TOKEN");
    if (!token) return reply({ error: "Mercado Pago não configurado no servidor." }, 503);

    const body = await req.json();
    const items = body.items;
    if (!Array.isArray(items) || items.length < 1 || items.length > 10) {
      return reply({ error: "Carrinho inválido." }, 400);
    }

    const normalized = items.map((item: any) => ({
      ticket_type_id: String(item.ticket_type_id ?? ""),
      quantity: Number(item.quantity),
    }));
    if (normalized.some((item: any) =>
      !/^[0-9a-f-]{36}$/i.test(item.ticket_type_id) ||
      !Number.isInteger(item.quantity) || item.quantity < 1 || item.quantity > 8
    )) {
      return reply({ error: "Ingresso ou quantidade inválida." }, 400);
    }

    const admin = createClient(url, service);
    // Libera reservas pendentes cujo Pix já ultrapassou o prazo de validade
    // antes de calcular o estoque para um novo pedido.
    const { data: expiredReservations, error: expiryError } = await admin.rpc("bilevo_expire_pending_orders", {
      p_order_id: null,
    });
    if (expiryError) {
      console.error("Falha ao liberar reservas expiradas antes do checkout", expiryError);
      return reply({ error: "Não foi possível atualizar a disponibilidade dos ingressos. Tente novamente." }, 503);
    }
    if (Number(expiredReservations ?? 0) > 0) {
      console.info("Reservas expiradas liberadas antes do checkout", expiredReservations);
    }

    const { data: order, error: reserveError } = await admin.rpc("bilevo_reserve_order", {
      p_customer_id: userData.user.id,
      p_items: normalized,
      p_idempotency_key: crypto.randomUUID(),
    });
    if (reserveError || !order?.order_id) {
      console.error("Falha ao reservar pedido BILEVO", reserveError);
      return reply({ error: reserveError?.message ?? "Não foi possível criar o pedido." }, 409);
    }

    orderId = String(order.order_id);
    const total = Number(order.total_cents);

    if (total === 0) {
      const { data: done, error } = await admin.rpc("bilevo_finalize_paid_order", {
        p_order_id: orderId,
        p_provider_payment_id: "free",
      });
      if (error || done !== true) {
        console.error("Falha ao emitir ingresso gratuito", orderId, error);
        return reply({ error: "Falha ao emitir ingresso gratuito." }, 500);
      }
      return reply({ status: "approved", free: true, order_id: orderId });
    }

    const paymentRes = await fetch("https://api.mercadopago.com/v1/payments", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
        "X-Idempotency-Key": `bilevo-pix-${orderId}`,
      },
      body: JSON.stringify({
        transaction_amount: Number((total / 100).toFixed(2)),
        description: `Ingressos BILEVO - pedido ${orderId}`,
        payment_method_id: "pix",
        payer: { email },
        external_reference: orderId,
        metadata: { bilevo_order_id: orderId },
        // QR Code/Pix notifications must be configured on the payment itself.
        // Mercado Pago sends this callback in legacy IPN format; the webhook
        // validates it by fetching the payment and matching the pre-recorded ID.
        notification_url: `${url}/functions/v1/mercadopago-webhook`,
        date_of_expiration: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
      }),
    });

    const payment = await paymentRes.json();
    if (!paymentRes.ok) {
      console.error("Mercado Pago recusou a criação do Pix", paymentRes.status, payment);
      await admin.rpc("bilevo_mark_order_failed", {
        p_order_id: orderId,
        p_status: "cancelled",
        p_payment_id: null,
      });
      return reply({ error: payment.message ?? "Não foi possível gerar o Pix." }, 502);
    }

    const tx = payment.point_of_interaction?.transaction_data ?? {};
    const returnedOrderId = String(payment.external_reference ?? "");
    const returnedAmountCents = Math.round(Number(payment.transaction_amount ?? 0) * 100);
    const returnedCurrency = String(payment.currency_id ?? "");
    if (String(payment.id ?? "").length === 0 ||
        returnedOrderId !== orderId ||
        returnedAmountCents !== total ||
        returnedCurrency !== "BRL") {
      console.error("Resposta do Mercado Pago não corresponde ao pedido BILEVO", {
        orderId,
        paymentId: payment.id ?? null,
        returnedOrderId,
        returnedAmountCents,
        returnedCurrency,
      });
      return reply({
        error: "O Mercado Pago retornou dados que não correspondem ao pedido. Não tente pagar novamente; solicite a conferência.",
        order_id: orderId,
        payment_id: payment.id ? String(payment.id) : null,
      }, 502);
    }

    if (!tx.qr_code || !tx.qr_code_base64) {
      console.error("Mercado Pago não retornou QR Pix completo", orderId, payment);
      return reply({
        error: "O Mercado Pago não retornou os dados completos do QR Code.",
        order_id: orderId,
        payment_id: payment.id ? String(payment.id) : null,
      }, 502);
    }

    // Grava a transação e o ID no pedido em uma única transação SQL.
    // Não ignorar erro: sem persistência, a conciliação posterior fica comprometida.
    const { data: recorded, error: recordError } = await admin.rpc("bilevo_record_payment", {
      p_order_id: orderId,
      p_provider_payment_id: String(payment.id),
      p_payment_method: payment.payment_method_id ?? "pix",
      p_amount_cents: total,
      p_currency: payment.currency_id ?? "BRL",
      p_pix_qr_code: tx.qr_code_base64,
      p_pix_copy_paste: tx.qr_code,
      p_provider_payload: payment,
    });

    if (recordError || recorded !== true) {
      console.error("Pix criado no Mercado Pago, mas não persistido no BILEVO", {
        orderId,
        paymentId: String(payment.id),
        code: recordError?.code,
        message: recordError?.message,
        details: recordError?.details,
        hint: recordError?.hint,
      });
      // Não cancelar: o pagamento já existe no provedor. A busca por external_reference
      // poderá recuperá-lo sem criar uma segunda cobrança.
      return reply({
        error: "O Pix foi criado, mas o BILEVO não conseguiu registrar a transação. Não gere outro Pix; procure o suporte com este pedido.",
        order_id: orderId,
        payment_id: String(payment.id),
        recovery_required: true,
      }, 500);
    }

    return reply({
      status: "pending",
      order_id: orderId,
      payment_id: String(payment.id),
      amount_cents: total,
      qr_code_base64: tx.qr_code_base64,
      qr_code: tx.qr_code,
      expires_at: payment.date_of_expiration ?? null,
    });
  } catch (error) {
    console.error("Erro ao criar Pix BILEVO", { orderId, error });
    // Não marcar pedido como cancelado em erro genérico: a requisição ao Mercado Pago
    // pode ter sido aceita antes de ocorrer uma falha de rede/resposta.
    return reply({
      error: error instanceof Error ? error.message : "Erro interno ao gerar Pix.",
      order_id: orderId,
      recovery_required: Boolean(orderId),
    }, 500);
  }
});
