-- BILEVO: importação manual para revisão administrativa.
-- Não cria evento publicado, lotes, ingressos ou estoque.
-- A classificação 17+ foi informada pelo administrador e deve ser conferida na revisão.

insert into public.imported_events (
  provider,
  provider_event_id,
  source_url,
  name,
  description,
  image_url,
  category,
  venue_name,
  city,
  state_code,
  starts_at,
  ends_at,
  currency,
  source_payload,
  review_status
)
values (
  'sympla',
  '3670203',
  'https://www.sympla.com.br/evento/bloco-da-pimentosa/3670203',
  'Bloco da Pimentosa 2027',
  $description$
Bloco da Pimentosa 2027.

Data: 09 de janeiro de 2027.
Horário: das 18h de 09/01 às 03h de 10/01.
Local: Mercado de Origem da Amazônia, Rua Tamandaré, 22, Centro Histórico, Manaus - AM.

Atrações divulgadas na página de origem: Valesca, Rebecca Grana, Rogerinho da Bahia, Guetta, Thai, Rafa Militão, Felp Antunes, Ariana Paes e Peter Abreu.

Setores informados: Pista, Camarote VIP e Área PCD.

Descrição resumida conforme a página de origem: evento presencial de Carnaval com atrações nacionais e regionais.
$description$,
  null,
  'Carnaval / Música',
  'Mercado de Origem da Amazônia',
  'Manaus',
  'AM',
  '2027-01-09 18:00:00-04',
  '2027-01-10 03:00:00-04',
  'BRL',
  jsonb_build_object(
    'age_rating', '17+',
    'age_rating_note', 'Informado pelo administrador; confirmar na revisão do evento.',
    'organizer', 'Peppers Events',
    'sectors', jsonb_build_array('Pista', 'Camarote VIP', 'Área PCD'),
    'performers', jsonb_build_array('Valesca', 'Rebecca Grana', 'Rogerinho da Bahia', 'Guetta', 'Thai', 'Rafa Militão', 'Felp Antunes', 'Ariana Paes', 'Peter Abreu'),
    'manual_import', true,
    'ticket_lots_checked', false,
    'image_rights_checked', false
  ),
  'pending'
)
on conflict (provider, provider_event_id) do nothing;

-- Verificação: deve retornar o registro importado como pendente.
select
  id,
  name,
  review_status,
  image_url,
  source_url,
  starts_at,
  ends_at,
  source_payload->>'age_rating' as age_rating
from public.imported_events
where provider = 'sympla'
  and provider_event_id = '3670203';
