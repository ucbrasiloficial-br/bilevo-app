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

## 3. Importação de eventos

A migração cria `event_sources` para cadastrar fontes RSS, Atom, JSON API ou registros manuais, e `event_import_runs` para registrar execuções. As fontes começam desativadas e exigem revisão. Um processo servidor-side ainda precisa ser conectado a cada fonte real; não existe uma API pública universal que permita importar automaticamente o inventário de todas as bilheterias.

## 4. Segurança de vendas

O catálogo público não é inventário de ingressos. Pedidos, estoque, emissão/validação de QR Code, pagamentos e repasses permanecem sem escrita direta pelo aplicativo. Checkout só deve ser ativado após integração server-side com provedor de pagamento, credenciais privadas guardadas em Edge Function/Secrets, webhooks verificados e autorização contratual dos organizadores.

**Nunca coloque a chave `service_role` ou segredos de pagamento no Flutter, no GitHub público ou em mensagens.**
