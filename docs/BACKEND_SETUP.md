# BILEVO — backend e bilheteria

## O que esta etapa entrega

- Esquema Supabase para perfis, organizadores, eventos, eventos importados, lotes, pedidos, ingressos e repasses.
- RLS habilitado nas tabelas.
- Catálogo informativo inicial de eventos públicos em Manaus e Brasília, com fonte e link de referência.
- Eventos descobertos não são estoque de ingressos nem autorização de revenda.
- Checkout em modo de homologação: não cobra e não simula pagamento aprovado.
- Eventos importados ficam em `pending`; não são publicados nem liberados para venda automaticamente.

## Atualizar o catálogo público de Manaus e Brasília

1. Abra o Supabase Dashboard do projeto BILEVO.
2. Entre em **SQL Editor** e crie uma nova consulta.
3. Copie e execute o conteúdo de `supabase/migrations/202612260001_public_event_discoveries.sql`.
4. O catálogo inicial inclui agendas institucionais e eventos públicos com fonte identificada. Registros comerciais sem classificação etária, página individual confiável ou confirmação de estoque permanecem ocultos.
5. O aplicativo consulta `public_event_discoveries` por cidade e atualiza a consulta local a cada 60 segundos enquanto estiver aberto.

**Limite da atualização:** os 60 segundos atualizam a leitura do banco no aplicativo; não significam que cada site externo seja consultado a cada minuto. As fontes públicas consultadas não oferecem um feed universal e autorizado com disponibilidade de ingressos em tempo real. Cada fonte precisa de integração própria e permissão/limites documentados.

## Criar o projeto Supabase

1. Crie um projeto em https://supabase.com.
2. Abra SQL Editor e execute `supabase/migrations/202612250001_bilevo_core.sql`.
3. Em Authentication, configure os métodos de login que serão usados no BILEVO.
4. Cadastre o primeiro administrador diretamente em `profiles` após a criação do usuário Auth. Não existe cadastro público de administrador.

## Segredos das Edge Functions

Configure no projeto Supabase, nunca no Flutter:

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY`
- `TICKETMASTER_API_KEY`
- `APP_ORIGIN` (origem autorizada do app/site, quando aplicável)

A chave de API da Ticketmaster deve ser obtida no portal oficial de desenvolvedores e usada conforme os termos e limites da API.

Deploy:

```bash
supabase functions deploy import-ticketmaster
supabase functions deploy create-checkout
supabase secrets set TICKETMASTER_API_KEY=...
supabase secrets set APP_ORIGIN=...
```

O Supabase fornece URL, anon key e service role key no painel do projeto. A service role key deve permanecer apenas nos secrets do servidor.

## Fluxo de importação

1. Administrador chama `import-ticketmaster` com JWT válido.
2. A função confirma o usuário e confere `profiles.role = admin`.
3. Busca eventos com `countryCode=BR`.
4. Faz upsert em `imported_events`, mantendo a origem e o payload.
5. Eventos aguardam revisão. Um administrador precisa confirmar legitimidade, autorização comercial e estoque antes de criar um evento vendável.

A API de descoberta é um catálogo, não uma autorização de revenda. Respeite direitos de imagem, termos de uso, disponibilidade regional e limites do fornecedor.

## Pagamentos e repasses

O endpoint `create-checkout` está intencionalmente bloqueado (HTTP 503). Nenhuma cobrança real é feita nesta versão.

Antes de habilitar produção:
- Contratar e homologar um provedor que aceite marketplace/subcredenciados e a atividade de venda de ingressos.
- Validar titularidade, KYC/KYB, contratos e regras de liquidação.
- Definir quem é o vendedor oficial, responsabilidade por cancelamentos, reembolsos, chargebacks e atendimento.
- Implementar reserva transacional de estoque, idempotência e expiração de pedidos.
- Validar assinatura dos webhooks do provedor.
- Emitir QR Code imprevisível e armazenar apenas hash do token.
- Liberar repasses com trilha de auditoria e conciliação.

Não grave dados de cartão. Use checkout/tokenização hospedados pelo provedor. Nunca confie em retorno do app para marcar pedido como pago; somente webhook assinado e verificado no servidor.

## Limitações conhecidas

- O catálogo inicial é curado e informativo, não representa todos os eventos existentes nas duas cidades.
- Eventos comerciais externos permanecem ocultos até validação de classificação etária, página individual, autorização de divulgação e fonte de estoque.
- O app consulta o catálogo a cada 60 segundos enquanto está aberto; a ingestão externa não é universal nem ocorre a cada minuto.
- A disponibilidade mostrada em sites externos não é garantida para a BILEVO. Não há checkout nem venda habilitada nesta versão.
- A função Ticketmaster continua opcional e depende de aprovação e credenciais próprias; não é necessária para o catálogo institucional inicial.
