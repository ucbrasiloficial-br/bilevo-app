import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405);

  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) return reply({ error: "Unauthorized" }, 401);

    const url = Deno.env.get("SUPABASE_URL")!;
    const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const userClient = createClient(url, anon, { global: { headers: { Authorization: authorization } } });
    const { data: userData, error: userError } = await userClient.auth.getUser();
    if (userError || !userData.user) return reply({ error: "Unauthorized" }, 401);

    const body = await req.json();
    const orderId = body?.order_id;
    const suppliedPaymentId = body?.payment_id;
    if (orderId != null && (typeof orderId !== "string" || !/^[0-9a-f-]{36}$/i.test(orderId))) {
      return reply({ error: "Pedido inválido." }, 400);
    }
    if (suppliedPaymentId != null && !/^[0-9]{5,25}$/.test(String(suppliedPaymentId))) {
      return reply({ error: "ID de pagamento inválido." }, 400);
    }

    const admin = createClient(url, service);
    // A tela de lotes chama este modo para conciliar reservas antigas de forma
    // segura: cada pedido é consultado no Mercado Pago antes de liberar estoque.
    if (orderId == null) {
      const accessToken = Deno.env.get("MERCADOPAGO_ACCESS_TOKEN");
      if (!accessToken) return reply({ error: "Mercado Pago não configurado." }, 503);
      const { data: claimed, error: claimError } = await admin.rpc("bilevo_claim_inventory_reconcile", {
        p_cooldown_seconds: 60,
      });
      if (claimError) {
        console.error("Falha ao reservar reconciliação de estoque", claimError);
        return reply({ error: "Não foi possível atualizar a disponibilidade." }, 503);
      }
      if (claimed !== true) return reply({ status: "inventory_recently_checked", released: 0 });

      const cutoff = new Date(Date.now() - 10 * 60 * 1000).toISOString();
      const { data: staleOrders, error: staleError } = await admin.from("orders")
        .select("id,total_cents,currency,expires_at,provider_payment_id")
        .eq("status", "pending").lte("expires_at", cutoff)
        .order("expires_at", { ascending: true }).limit(50);
      if (staleError) {
        console.error("Falha ao listar reservas antigas", staleError);
        return reply({ error: "Não foi possível consultar reservas antigas." }, 500);
      }

      let released = 0, finalized = 0, checked = 0, skipped = 0;
      for (const staleOrder of staleOrders ?? []) {
        checked++;
        try {
          let paymentId = String(staleOrder.provider_payment_id ?? "");
          if (!paymentId) {
            const { data: tx } = await admin.from("payment_transactions")
              .select("provider_payment_id").eq("order_id", staleOrder.id)
              .eq("provider", "mercado_pago").not("provider_payment_id", "is", null)
              .order("created_at", { ascending: false }).limit(1).maybeSingle();
            paymentId = String(tx?.provider_payment_id ?? "");
          }

          let payment: any = null;
          if (!paymentId) {
            const searchUrl = new URL("https://api.mercadopago.com/v1/payments/search");
            searchUrl.searchParams.set("external_reference", String(staleOrder.id));
            searchUrl.searchParams.set("sort", "date_created");
            searchUrl.searchParams.set("criteria", "desc");
            searchUrl.searchParams.set("limit", "20");
            const searchResponse = await fetch(searchUrl, { headers: { Authorization: `Bearer ${accessToken}` } });
            if (!searchResponse.ok) { skipped++; continue; }
            const searchData = await searchResponse.json();
            const match = (Array.isArray(searchData.results) ? searchData.results : []).find((item: any) =>
              String(item.external_reference ?? "") === String(staleOrder.id) && item.id != null);
            if (match) paymentId = String(match.id);
            else {
              const { data: expired, error: expiryError } = await admin.rpc("bilevo_expire_pending_orders", {
                p_order_id: staleOrder.id,
              });
              if (expiryError) skipped++; else if (Number(expired ?? 0) > 0) released++;
              continue;
            }
          }

          const paymentResponse = await fetch(
            `https://api.mercadopago.com/v1/payments/${encodeURIComponent(paymentId)}`,
            { headers: { Authorization: `Bearer ${accessToken}` } },
          );
          if (!paymentResponse.ok) { skipped++; continue; }
          payment = await paymentResponse.json();
          if (String(payment.id) !== paymentId || String(payment.external_reference ?? payment.metadata?.bilevo_order_id ?? "") !== String(staleOrder.id)) {
            skipped++; continue;
          }
          const amountCents = Math.round(Number(payment.transaction_amount ?? 0) * 100);
          const currency = String(payment.currency_id ?? "BRL");
          if (amountCents !== Number(staleOrder.total_cents) || currency !== String(staleOrder.currency ?? "BRL")) {
            console.error("Reconciliação de estoque: valor/moeda divergente", staleOrder.id, paymentId);
            skipped++; continue;
          }

          const providerStatus = String(payment.status ?? "pending");
          if (providerStatus === "approved") {
            const { data: recorded, error: recordError } = await admin.rpc("bilevo_record_payment", {
              p_order_id: staleOrder.id, p_provider_payment_id: paymentId,
              p_payment_method: payment.payment_method_id ?? "pix",
              p_amount_cents: amountCents, p_currency: currency,
              p_pix_qr_code: null, p_pix_copy_paste: null, p_provider_payload: payment,
            });
            if (recordError || recorded !== true) { skipped++; continue; }
            const { data: done, error: finalizeError } = await admin.rpc("bilevo_finalize_paid_order", {
              p_order_id: staleOrder.id, p_provider_payment_id: paymentId,
            });
            if (finalizeError || done !== true) { skipped++; continue; }
            finalized++;
            continue;
          }

          const terminal = providerStatus === "rejected" ? "rejected" :
            providerStatus === "cancelled" ? "cancelled" :
            providerStatus === "refunded" ? "refunded" :
            providerStatus === "charged_back" ? "chargeback" : null;
          const expiration = payment.date_of_expiration ? Date.parse(payment.date_of_expiration) : NaN;
          const pixExpired = providerStatus === "pending" && Number.isFinite(expiration) &&
            expiration <= Date.now() - 5 * 60 * 1000;
          if (terminal || pixExpired) {
            const { data: failed, error: failedError } = await admin.rpc("bilevo_mark_order_failed", {
              p_order_id: staleOrder.id,
              p_status: terminal ?? "cancelled",
              p_payment_id: paymentId,
            });
            if (failedError) skipped++; else if (failed === true) released++;
          } else skipped++;
        } catch (error) {
          console.error("Falha ao reconciliar reserva antiga", staleOrder.id, error);
          skipped++;
        }
      }
      return reply({ status: "inventory_reconciled", checked, released, finalized, skipped });
    }
    const { data: order, error: orderError } = await admin
      .from("orders")
      .select("id,status,payment_status,total_cents,currency,paid_at,provider_payment_id,customer_id")
      .eq("id", orderId)
      .maybeSingle();

    if (orderError) {
      console.error("Falha ao consultar pedido para recuperação", orderId, {
        code: orderError.code,
        message: orderError.message,
        details: orderError.details,
        hint: orderError.hint,
      });
      return reply({
        error: "Falha ao consultar o pedido.",
        diagnostic: "order_query_error",
        database_code: orderError.code ?? null,
        database_message: orderError.message ?? null,
        database_details: orderError.details ?? null,
        database_hint: orderError.hint ?? null,
      }, 500);
    }
    if (!order) {
      console.error("Pedido não existe na consulta administrativa", orderId);
      return reply({ error: "Pedido não encontrado no banco.", diagnostic: "order_missing" }, 404);
    }
    if (String(order.customer_id) !== String(userData.user.id)) {
      console.error("Usuário autenticado não corresponde ao dono do pedido", {
        orderId,
        authenticatedUserId: userData.user.id,
        orderCustomerId: order.customer_id,
        authenticatedEmail: userData.user.email,
      });
      return reply({
        error: "Este pedido pertence a outra conta.",
        diagnostic: "customer_mismatch",
        authenticated_email: userData.user.email ?? null,
      }, 403);
    }

    // A tela consulta este endpoint periodicamente. Não dependa exclusivamente do webhook:
    // consulte o pagamento diretamente no Mercado Pago e reconcilie o pedido com segurança.
    const accessToken = Deno.env.get("MERCADOPAGO_ACCESS_TOKEN");
    // Recupera o ID também da tabela de transações. A criação do QR precisa persistir
    // em dois registros; se a atualização de orders falhar, não podemos perder a conciliação.
    const { data: latestTransaction, error: transactionLookupError } = await admin
      .from("payment_transactions")
      .select("provider_payment_id,status")
      .eq("order_id", order.id)
      .eq("provider", "mercado_pago")
      .not("provider_payment_id", "is", null)
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle();

    if (transactionLookupError) {
      console.error("Falha ao localizar transação do pedido", order.id, transactionLookupError);
      return reply({ error: "Não foi possível localizar a transação do pedido." }, 500);
    }

    let paymentId = order.provider_payment_id
      ? String(order.provider_payment_id)
      : String(latestTransaction?.provider_payment_id ?? "");

    // IDs fornecidos pelo cliente só são usados após autenticar a propriedade do pedido.
    if (!paymentId && suppliedPaymentId) paymentId = String(suppliedPaymentId);

    // Se o ID não foi persistido no banco, recupera o pagamento pela referência
    // externa única do pedido. Isso também permite reconciliar pagamentos já feitos.
    if (Number(order.total_cents) > 0 && !paymentId && accessToken) {
      const searchUrl = new URL("https://api.mercadopago.com/v1/payments/search");
      searchUrl.searchParams.set("sort", "date_created");
      searchUrl.searchParams.set("criteria", "desc");
      searchUrl.searchParams.set("external_reference", order.id);
      searchUrl.searchParams.set("limit", "50");
      const searchResponse = await fetch(searchUrl, {
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      if (!searchResponse.ok) {
        const detail = await searchResponse.text();
        console.error("Falha ao buscar pagamento pela referência externa", order.id, searchResponse.status, detail);
        return reply({ error: "Não foi possível localizar o pagamento no Mercado Pago.", provider_http_status: searchResponse.status }, 502);
      }
      const searchData = await searchResponse.json();
      const matches = Array.isArray(searchData.results) ? searchData.results : [];
      const exactMatch = matches.find((item: any) =>
        String(item.external_reference ?? "") === order.id &&
        String(item.id ?? "").length > 0
      );
      if (exactMatch) paymentId = String(exactMatch.id);
    }

    if (Number(order.total_cents) > 0 && paymentId && accessToken) {
      const mpResponse = await fetch(
        `https://api.mercadopago.com/v1/payments/${encodeURIComponent(paymentId)}`,
        { headers: { Authorization: `Bearer ${accessToken}` } },
      );

      if (mpResponse.ok) {
        const payment = await mpResponse.json();
        const externalOrderId = String(payment.external_reference ?? payment.metadata?.bilevo_order_id ?? "");

        // Confirma que a transação consultada pertence exatamente a este pedido.
        if (String(payment.id) === paymentId && externalOrderId === order.id) {
          const providerStatus = String(payment.status ?? "pending");
          const status =
            providerStatus === "approved" ? "approved" :
            providerStatus === "rejected" ? "rejected" :
            providerStatus === "cancelled" ? "cancelled" :
            providerStatus === "refunded" ? "refunded" :
            providerStatus === "charged_back" ? "chargeback" : "pending";

          const amountCents = Math.round(Number(payment.transaction_amount ?? 0) * 100);
          const currency = String(payment.currency_id ?? "BRL");

          if (currency !== String(order.currency ?? "BRL") || amountCents !== Number(order.total_cents)) {
            console.error("Pagamento com valor/moeda divergente", order.id, paymentId, {
              amountCents, expectedCents: order.total_cents, currency, expectedCurrency: order.currency,
            });
            return reply({ error: "O pagamento foi localizado, mas valor/moeda não conferem com o pedido." }, 409);
          }

          // A mesma rotina atômica usada pelo webhook também recupera IDs que
          // não chegaram a ser gravados durante a criação do Pix/checkout.
          // Ela rejeita IDs já vinculados a outro pedido.
          const { data: recorded, error: recordError } = await admin.rpc("bilevo_record_payment", {
            p_order_id: order.id,
            p_provider_payment_id: paymentId,
            p_payment_method: payment.payment_method_id ?? "pix",
            p_amount_cents: amountCents,
            p_currency: currency,
            p_pix_qr_code: null,
            p_pix_copy_paste: null,
            p_provider_payload: payment,
          });
          if (recordError || recorded !== true) {
            console.error("Falha ao vincular pagamento durante recuperação", order.id, paymentId, {
              code: recordError?.code ?? null,
              message: recordError?.message ?? null,
              details: recordError?.details ?? null,
              hint: recordError?.hint ?? null,
            });
            return reply({ error: "Pagamento localizado, mas não foi possível vinculá-lo ao pedido." }, 409);
          }

          if (status === "approved") {
            const { error: txError } = await admin.from("payment_transactions").upsert({
              order_id: order.id,
              provider: "mercado_pago",
              provider_payment_id: paymentId,
              payment_method: payment.payment_method_id ?? "pix",
              status: "approved",
              amount_cents: amountCents,
              currency,
              provider_payload: payment,
              paid_at: payment.date_approved ?? new Date().toISOString(),
              updated_at: new Date().toISOString(),
            }, { onConflict: "provider,provider_payment_id" });

            if (txError) {
              console.error("Falha ao registrar transação aprovada", txError);
              return reply({ error: "Pagamento aprovado; falha ao registrar a transação." }, 500);
            }

            const { data: finalized, error: finalizeError } = await admin.rpc(
              "bilevo_finalize_paid_order",
              { p_order_id: order.id, p_provider_payment_id: paymentId },
            );
            if (finalizeError || finalized !== true) {
              console.error("Falha ao emitir ingressos do pedido pago", order.id, {
                code: finalizeError?.code ?? null,
                message: finalizeError?.message ?? null,
                details: finalizeError?.details ?? null,
                hint: finalizeError?.hint ?? null,
                finalized,
              });
              return reply({
                error: "Pagamento aprovado; falha ao emitir os ingressos.",
                diagnostic: "ticket_finalize_error",
                database_code: finalizeError?.code ?? null,
                database_message: finalizeError?.message ?? null,
                database_details: finalizeError?.details ?? null,
                database_hint: finalizeError?.hint ?? null,
                finalized: finalized ?? null,
              }, 500);
            }
          } else {
            const { error: pendingTxError } = await admin.from("payment_transactions").upsert({
              order_id: order.id,
              provider: "mercado_pago",
              provider_payment_id: paymentId,
              payment_method: payment.payment_method_id ?? "pix",
              status,
              amount_cents: amountCents,
              currency,
              provider_payload: payment,
              updated_at: new Date().toISOString(),
            }, { onConflict: "provider,provider_payment_id" });

            if (pendingTxError) {
              console.error("Falha ao atualizar transação não aprovada", order.id, pendingTxError);
              return reply({ error: "Não foi possível atualizar a transação." }, 500);
            }

            if (["rejected", "cancelled", "refunded", "chargeback"].includes(status)) {
              const { error: failedError } = await admin.rpc("bilevo_mark_order_failed", {
                p_order_id: order.id,
                p_status: status,
                p_payment_id: paymentId,
              });
              if (failedError) {
                console.error("Falha ao atualizar pedido não aprovado", order.id, failedError);
                return reply({ error: "Não foi possível atualizar o pedido." }, 500);
              }
            } else {
              const { error: pendingOrderError } = await admin.from("orders")
                .update({ payment_status: "pending", provider_payment_id: paymentId })
                .eq("id", order.id);
              if (pendingOrderError) {
                console.error("Falha ao atualizar pedido pendente", order.id, pendingOrderError);
                return reply({ error: "Não foi possível atualizar o pedido." }, 500);
              }
            }
          }
        } else {
          console.error("Referência do pagamento não corresponde ao pedido", order.id, paymentId);
        }
      } else {
        const detail = await mpResponse.text();
        console.error("Falha ao consultar pagamento no Mercado Pago", mpResponse.status, detail);
        return reply({
          error: "O Mercado Pago não permitiu consultar esta transação.",
          provider_http_status: mpResponse.status,
        }, 502);
      }
    }

    const { data: refreshed, error: refreshError } = await admin
      .from("orders")
      .select("id,status,payment_status,total_cents,paid_at")
      .eq("id", order.id)
      .single();

    if (refreshError || !refreshed) return reply({ error: "Não foi possível atualizar o pedido." }, 500);
    return reply({
      order_id: refreshed.id,
      status: refreshed.status,
      payment_status: refreshed.payment_status,
      total_cents: refreshed.total_cents,
      paid_at: refreshed.paid_at,
    });
  } catch (error) {
    console.error("Erro ao consultar status do pedido", error);
    return reply({ error: "Erro ao consultar pedido." }, 500);
  }
});
