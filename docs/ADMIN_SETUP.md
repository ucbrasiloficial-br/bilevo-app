# Configuração administrativa do BILEVO

## 1. Aplicar a migração

No Supabase, abra **SQL Editor** e execute o conteúdo da migração:

`supabase/migrations/202612260002_admin_and_event_sources.sql`

Ela concede os privilégios SQL necessários sem remover RLS. A leitura pública continua limitada a eventos com `active = true`; alterações no catálogo e nas fontes exigem perfil administrador.

## 2. Criar a primeira conta administradora

1. Crie uma conta normal no Supabase Auth.
2. Confirme o e-mail, se a configuração do projeto exigir.
3. No SQL Editor, execute o comando abaixo substituindo o e-mail pelo e-mail exato da conta que você criou:

```sql
update public.profiles p
set role = 'admin', updated_at = now()
from auth.users u
where u.id = p.id
  and lower(u.email) = lower('SEU_EMAIL_DE_LOGIN');
```

4. Confirme que exatamente uma linha foi atualizada. Não promova usuários desconhecidos.

## 3. Importação de eventos por feeds públicos

A função `import-event-sources` busca manualmente uma fonte RSS, Atom ou JSON API habilitada, valida HTTPS e endereço público, bloqueia redirecionamentos, limita a resposta a 1,5 MB e registra a execução em `event_import_runs`. Os itens importados são gravados em `imported_events` como `pending`; duplicatas pelo par fonte/ID externo são ignoradas. Fontes `manual` não são buscadas.

Para publicar a função:

1. No GitHub, crie os Actions secrets `SUPABASE_ACCESS_TOKEN` (token pessoal gerado no painel Supabase) e `SUPABASE_PROJECT_REF` (identificador do projeto).
2. No Supabase, configure os Edge Function secrets `SUPABASE_URL`, `SUPABASE_ANON_KEY` e `SUPABASE_SERVICE_ROLE_KEY`. A chave service role fica exclusivamente no servidor.
3. No GitHub, abra **Actions → Deploy BILEVO Edge Functions → Run workflow**. O workflow publica `supabase/functions/import-event-sources`.
4. No painel administrativo do BILEVO, habilite apenas feeds públicos cuja origem e termos você verificou; depois use **Importar agora**.

A função exige JWT válido e perfil `admin`. O APK não contém a chave service role. O suporte JSON aceita um array ou as propriedades `events`, `items` ou `data`; RSS e Atom usam os campos comuns de título, link, ID e data.

A execução é manual nesta etapa; não há agendamento automático. A importação de metadados públicos não consulta nem importa estoque, preço confirmado ou autorização de venda de bilheterias.

## 4. Segurança de vendas

O catálogo público não é inventário de ingressos. Pedidos, estoque, emissão/validação de QR Code, pagamentos e repasses permanecem sem escrita direta pelo aplicativo. Checkout só deve ser ativado após integração server-side com provedor de pagamento, credenciais privadas guardadas em Edge Function/Secrets, webhooks verificados e autorização contratual dos organizadores.

**Nunca coloque a chave `service_role` ou segredos de pagamento no Flutter, no GitHub público ou em mensagens.**
