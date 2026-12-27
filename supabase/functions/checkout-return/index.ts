const html = (status: string) => {
  const content = status === "success"
    ? ["Pagamento em análise/confirmado", "Recebemos seu retorno do Mercado Pago. Abra o BILEVO e consulte Meus ingressos para verificar a confirmação e seus QR Codes."]
    : status === "pending"
    ? ["Pagamento pendente", "O Mercado Pago ainda não confirmou o pagamento. Consulte Meus ingressos no BILEVO em alguns instantes."]
    : ["Pagamento não concluído", "Não identificamos a conclusão do pagamento. Você pode voltar ao BILEVO e tentar novamente."];
  return `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="theme-color" content="#101828"><title>BILEVO | Retorno do pagamento</title><style>*{box-sizing:border-box}body{margin:0;min-height:100vh;display:grid;place-items:center;padding:24px;background:#f4f7fb;color:#172033;font-family:Arial,sans-serif}.card{max-width:440px;width:100%;background:#fff;border:1px solid #e5eaf2;border-radius:22px;padding:32px;box-shadow:0 16px 50px #17203312;text-align:center}.logo{font-size:28px;font-weight:800;letter-spacing:3px;color:#1456c0}.mark{margin:26px auto 18px;width:58px;height:58px;border-radius:50%;display:grid;place-items:center;background:#eaf1ff;color:#1456c0;font-size:28px}h1{font-size:22px;margin:0 0 12px}p{line-height:1.6;color:#596579;margin:0 0 24px}a{display:inline-block;background:#1456c0;color:white;text-decoration:none;padding:14px 22px;border-radius:12px;font-weight:700}.note{font-size:12px;margin-top:20px;color:#8490a3}</style></head><body><main class="card"><div class="logo">BILEVO</div><div class="mark">✓</div><h1>${content[0]}</h1><p>${content[1]}</p><a href="https://github.com/ucbrasiloficial-br/bilevo-app">Voltar ao BILEVO</a><div class="note">A confirmação oficial depende da atualização do pagamento pelo Mercado Pago.</div></main></body></html>`;
};
Deno.serve((req) => {
  if (req.method !== "GET") return new Response("Method not allowed", { status: 405 });
  const status = new URL(req.url).searchParams.get("payment") ?? "pending";
  return new Response(html(status), { headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } });
});
