-- Public event discovery catalogue for Manaus and Brasilia.
-- Discovery records are informational only: they are NOT ticket inventory and cannot be checked out.
create table if not exists public.public_event_discoveries (
  id uuid primary key default gen_random_uuid(),
  source_key text not null unique,
  source_name text not null,
  source_url text not null,
  ticket_url text,
  title text not null,
  description text,
  category text not null default 'EVENTO',
  venue_name text,
  city text not null check (city in ('Manaus','Brasília')),
  state_code text not null check (state_code in ('AM','DF')),
  starts_at timestamptz not null,
  ends_at timestamptz,
  date_label text not null,
  entry_type text not null default 'unknown' check (entry_type in ('free','paid','unknown')),
  ticket_status text not null default 'unverified' check (ticket_status in ('unverified','available_external','sold_out_external','not_applicable')),
  ticket_note text not null default 'Disponibilidade não verificada pela BILEVO.',
  active boolean not null default true,
  last_verified_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists public_event_discoveries_city_date_idx
  on public.public_event_discoveries(city, active, starts_at);

alter table public.public_event_discoveries enable row level security;

drop policy if exists "public can read active event discoveries" on public.public_event_discoveries;
create policy "public can read active event discoveries"
  on public.public_event_discoveries for select using (active = true);

drop policy if exists "admin manages event discoveries" on public.public_event_discoveries;
create policy "admin manages event discoveries"
  on public.public_event_discoveries for all
  using (public.is_admin()) with check (public.is_admin());

insert into public.public_event_discoveries
(source_key,source_name,source_url,ticket_url,title,description,category,venue_name,city,state_code,starts_at,ends_at,date_label,entry_type,ticket_status,ticket_note)
values
('manaus-reveillon-gospel-2026','Prefeitura de Manaus','https://www.manaus.am.gov.br/noticia/celebracao/reveillon-da-gente/',null,'Réveillon Gospel da Gente','Programação pública anunciada pela Prefeitura de Manaus, com Davi Sacer e Gabriela Rocha. Entrada e eventuais regras devem ser confirmadas nos canais oficiais.','MÚSICA','Praia da Ponta Negra','Manaus','AM','2026-12-30 17:00:00-04',null,'30 dez 2026 • a partir das 17h','unknown','not_applicable','Evento divulgado pela prefeitura. Não há venda de ingresso pela BILEVO.'),
('manaus-reveillon-ponta-negra-2026','Prefeitura de Manaus','https://www.manaus.am.gov.br/noticia/celebracao/reveillon-da-gente/',null,'Réveillon da Gente — Ponta Negra','Festa de virada anunciada pela Prefeitura de Manaus, com atrações nacionais e artistas locais. Consulte a programação oficial antes de sair.','FESTIVAL','Praia da Ponta Negra','Manaus','AM','2026-12-31 18:00:00-04',null,'31 dez 2026 • a partir das 18h','unknown','not_applicable','Evento divulgado pela prefeitura. Não há venda de ingresso pela BILEVO.'),
('manaus-reveillon-gigantes-2026','Prefeitura de Manaus','https://www.manaus.am.gov.br/noticia/celebracao/reveillon-da-gente/',null,'Réveillon da Gente — Gigantes da Floresta','Ponto de programação da virada de ano anunciado pela Prefeitura de Manaus.','FESTIVAL','Alameda Gigantes da Floresta','Manaus','AM','2026-12-31 19:00:00-04',null,'31 dez 2026 • a partir das 19h','unknown','not_applicable','Evento divulgado pela prefeitura. Não há venda de ingresso pela BILEVO.'),
('manaus-reveillon-educandos-2026','Prefeitura de Manaus','https://www.manaus.am.gov.br/noticia/celebracao/reveillon-da-gente/',null,'Réveillon da Gente — Educandos','Ponto de programação da virada de ano anunciado pela Prefeitura de Manaus.','FESTIVAL','Amarelinho, Educandos','Manaus','AM','2026-12-31 20:00:00-04',null,'31 dez 2026 • a partir das 20h','unknown','not_applicable','Evento divulgado pela prefeitura. Não há venda de ingresso pela BILEVO.'),
('manaus-bloco-pimentosa-2027','Agenda Manaus / Sympla','https://agenda.manaus.br/eventos','https://www.sympla.com.br/eventos?city=manaus-am','Bloco da Pimentosa 2027','Evento listado na agenda pública de eventos de Manaus. Preço, lotes e disponibilidade precisam ser conferidos diretamente com o organizador/plataforma.','FESTA','Mercado de Origem da Amazônia','Manaus','AM','2027-01-09 18:00:00-04',null,'09 jan 2027 • horário a confirmar','unknown','unverified','Evento encontrado em agenda pública. A BILEVO não consultou estoque de ingressos.'),
('manaus-sereias-panair-2027','Agenda Manaus / Sympla','https://agenda.manaus.br/eventos','https://www.sympla.com.br/eventos?city=manaus-am','Sereias da Panair — Espaço Orla','Evento listado na agenda pública de Manaus. Consulte a página da organização para condições atualizadas.','MÚSICA','Espaço Orla, Rua Saldanha Marinho','Manaus','AM','2027-01-17 15:00:00-04',null,'17 jan 2027 • 15h','unknown','unverified','Evento encontrado em agenda pública. A BILEVO não consultou estoque de ingressos.'),
('manaus-java-day-2027','Agenda Manaus / Sympla','https://agenda.manaus.br/eventos','https://www.sympla.com.br/eventos?city=manaus-am','Java Day Amazonas 2027 — 1ª Edição','Evento de tecnologia listado na agenda pública de Manaus. Confirme inscrições e disponibilidade com a organização.','TECNOLOGIA','Venturus Centro de Inovação Tecnológica','Manaus','AM','2027-01-23 14:00:00-04',null,'23 jan 2027 • 14h','unknown','unverified','Evento encontrado em agenda pública. A BILEVO não consultou estoque de ingressos.'),
('manaus-camila-barros-2027','Agenda Manaus / Sympla','https://agenda.manaus.br/eventos','https://www.sympla.com.br/eventos?city=manaus-am','Camila Barros — Luz Conf. Manaus','Evento listado na agenda pública de Manaus. Consulte a plataforma de origem para preço e disponibilidade.','RELIGIÃO','Catedral de Madureira — Nova Sede','Manaus','AM','2027-01-25 19:30:00-04',null,'25 jan 2027 • 19h30','unknown','unverified','Evento encontrado em agenda pública. A BILEVO não consultou estoque de ingressos.'),
('brasilia-natal-alvorada-2026','Ministério da Cultura / Agência Gov','https://www.gov.br/cultura/pt-br/assuntos/noticias/com-lula-e-margareth-menezes-palacio-da-alvorada-recebe-primeira-celebracao-natalina-aberta-ao-publico',null,'Natal Alvorada 2026','Festival com instalações de arte, projeções e apresentações musicais. Visitação gratuita diariamente das 18h às 22h até 5 de janeiro de 2027. Consulte a programação oficial das apresentações.','CULTURA','Estacionamento de visitantes do Palácio da Alvorada','Brasília','DF','2026-12-26 18:00:00-03','2027-01-05 22:00:00-03','26 dez 2026 a 05 jan 2027 • 18h–22h','free','not_applicable','Visitação gratuita informada pelo Ministério da Cultura. Não há ingresso vendido pela BILEVO.'),
('brasilia-capital-game-show-2027','Agência Brasília / GDF','https://agenciabrasilia.df.gov.br/w/capital-game-show-traz-20-dias-de-games-ciencia-e-tecnologia','https://agenciabrasilia.df.gov.br/web/guest/topicos?delta=40&start=6','Capital Game Show — 2ª etapa','Evento gratuito de games, ciência e tecnologia. A segunda etapa está anunciada para 21 a 30 de janeiro de 2027, das 14h às 22h.','TECNOLOGIA','JK Shopping, Taguatinga Norte','Brasília','DF','2027-01-21 14:00:00-03','2027-01-30 22:00:00-03','21 a 30 jan 2027 • 14h–22h','free','not_applicable','Evento gratuito conforme divulgação do GDF.'),
('brasilia-bnb-ferias-2027','Agência Brasília / GDF','https://agenciabrasilia.df.gov.br/w/biblioteca-nacional-de-brasilia-oferece-programacao-gratuita-de-ferias-de-9-a-31-de-janeiro',null,'Férias na Biblioteca Nacional de Brasília','Programação gratuita de férias entre 9 e 31 de janeiro de 2027, com oficinas, cinema, contação de histórias e outras atividades. Vagas e horários variam por atividade.','CULTURA','Biblioteca Nacional de Brasília','Brasília','DF','2027-01-09 10:00:00-03','2027-01-31 18:00:00-03','09 a 31 jan 2027 • horários por atividade','free','not_applicable','Programação gratuita anunciada pelo GDF; vagas podem ser limitadas.'),
('brasilia-exposicao-garimpos-2027','Agência Brasília / GDF','https://www.agenciabrasilia.df.gov.br/w/na-agenda-cultural-confira-exposi%C3%A7%C3%B5es-espet%C3%A1culos-e-homenagens-em-bras%C3%ADlia',null,'Garimpos do Cerrado — Arte, Memória e Território','Exposição no Museu Vivo da Memória Candanga, anunciada com visitação até 31 de janeiro de 2027. Confirme dias e horários de funcionamento no espaço.','EXPOSIÇÃO','Museu Vivo da Memória Candanga','Brasília','DF','2026-12-26 09:00:00-03','2027-01-31 17:00:00-03','Até 31 jan 2027 • horários do museu','unknown','not_applicable','Agenda cultural oficial. Não é ingresso de evento vendido pela BILEVO.'),
('brasilia-exposicao-tatil-2027','Agência Brasília / GDF','https://agenciabrasilia.df.gov.br/w/na-agenda-cultural-confira-exposi%C3%A7%C3%B5es-espet%C3%A1culos-e-homenagens-em-bras%C3%ADlia',null,'Tátil — exposição no Museu Nacional da República','Mostra com obras interativas de 60 artistas, anunciada até 17 de janeiro de 2027. Confirme horários e condições de visitação.','EXPOSIÇÃO','Museu Nacional da República','Brasília','DF','2026-12-26 09:00:00-03','2027-01-17 18:00:00-03','Até 17 jan 2027 • horários do museu','unknown','not_applicable','Agenda cultural oficial. Não é ingresso de evento vendido pela BILEVO.'),
('brasilia-sarau-democracia-2027','Bilheteria Digital','https://www.bilheteriadigital.com/O','https://www.bilheteriadigital.com/O','Sarau da Democracia','Evento listado no catálogo público da Bilheteria Digital para Brasília. Horário, preço e disponibilidade devem ser confirmados na página da bilheteria.','CULTURA','Clube do Choro de Brasília','Brasília','DF','2027-01-04 12:00:00-03',null,'04 jan 2027 • horário a confirmar','unknown','unverified','Listagem externa. BILEVO não possui inventário nem confirmação de estoque.'),
('brasilia-eduardo-souza-2027','Bilheteria Digital','https://www.bilheteriadigital.com/O','https://www.bilheteriadigital.com/O','Eduardo Souza — Persona','Evento listado no catálogo público da Bilheteria Digital para Brasília. Consulte a bilheteria para detalhes atualizados.','MÚSICA','Clube do Choro de Brasília','Brasília','DF','2027-01-16 12:00:00-03',null,'16 jan 2027 • horário a confirmar','unknown','unverified','Listagem externa. BILEVO não possui inventário nem confirmação de estoque.'),
('brasilia-grupo-accordi-2027','Bilheteria Digital','https://www.bilheteriadigital.com/O','https://www.bilheteriadigital.com/O','Grupo Accordi — Cortejo dos Encantamentos','Evento listado no catálogo público da Bilheteria Digital para Brasília. Consulte a bilheteria para detalhes atualizados.','MÚSICA','Clube do Choro de Brasília','Brasília','DF','2027-01-20 12:00:00-03',null,'20 jan 2027 • horário a confirmar','unknown','unverified','Listagem externa. BILEVO não possui inventário nem confirmação de estoque.'),
('brasilia-virada-djavanica-2027','Bilheteria Digital','https://www.bilheteriadigital.com/O','https://www.bilheteriadigital.com/O','Virada Djavânica — Edição Brasília','Evento listado no catálogo público da Bilheteria Digital para Brasília. Consulte a bilheteria para detalhes atualizados.','MÚSICA','Clube do Choro de Brasília','Brasília','DF','2027-01-21 12:00:00-03',null,'21 jan 2027 • horário a confirmar','unknown','unverified','Listagem externa. BILEVO não possui inventário nem confirmação de estoque.'),
('brasilia-sabor-cuba-2027','Bilheteria Digital','https://www.bilheteriadigital.com/O','https://www.bilheteriadigital.com/O','Sabor de Cuba','Evento listado no catálogo público da Bilheteria Digital para Brasília. Consulte a bilheteria para detalhes atualizados.','MÚSICA','Clube do Choro de Brasília','Brasília','DF','2027-01-22 12:00:00-03',null,'22 jan 2027 • horário a confirmar','unknown','unverified','Listagem externa. BILEVO não possui inventário nem confirmação de estoque.'),
('brasilia-bloco-divas-2027','Bilheteria Digital','https://www.bilheteriadigital.com/O','https://www.bilheteriadigital.com/O','Bloco das Divas','Evento listado no catálogo público da Bilheteria Digital para Brasília. Consulte a bilheteria para detalhes atualizados.','FESTA','Clube do Choro de Brasília','Brasília','DF','2027-01-26 12:00:00-03',null,'26 jan 2027 • horário a confirmar','unknown','unverified','Listagem externa. BILEVO não possui inventário nem confirmação de estoque.'),
('brasilia-3-no-brega-2027','Bilheteria Digital','https://www.bilheteriadigital.com/O','https://www.bilheteriadigital.com/O','3 no Brega — Celebrando o Brega','Evento listado no catálogo público da Bilheteria Digital para Brasília. Consulte a bilheteria para detalhes atualizados.','MÚSICA','Clube do Choro de Brasília','Brasília','DF','2027-01-27 12:00:00-03',null,'27 jan 2027 • horário a confirmar','unknown','unverified','Listagem externa. BILEVO não possui inventário nem confirmação de estoque.'),
('brasilia-folia-estrelas-2027','Bilheteria Digital','https://www.bilheteriadigital.com/O','https://www.bilheteriadigital.com/O','Folia das Estrelas','Evento listado no catálogo público da Bilheteria Digital para Brasília. Consulte a bilheteria para detalhes atualizados.','MÚSICA','Clube do Choro de Brasília','Brasília','DF','2027-01-28 12:00:00-03',null,'28 jan 2027 • horário a confirmar','unknown','unverified','Listagem externa. BILEVO não possui inventário nem confirmação de estoque.')
on conflict (source_key) do update set
  source_name=excluded.source_name,
  source_url=excluded.source_url,
  ticket_url=excluded.ticket_url,
  title=excluded.title,
  description=excluded.description,
  category=excluded.category,
  venue_name=excluded.venue_name,
  city=excluded.city,
  state_code=excluded.state_code,
  starts_at=excluded.starts_at,
  ends_at=excluded.ends_at,
  date_label=excluded.date_label,
  entry_type=excluded.entry_type,
  ticket_status=excluded.ticket_status,
  ticket_note=excluded.ticket_note,
  active=true,
  last_verified_at=now(),
  updated_at=now();

-- Do not list private ticketed events until age classification, organizer authority,
-- direct event URL, and current ticket inventory have been independently verified.
update public.public_event_discoveries
set active = false
where source_key in (
  'manaus-bloco-pimentosa-2027',
  'manaus-sereias-panair-2027',
  'manaus-java-day-2027',
  'manaus-camila-barros-2027',
  'brasilia-sarau-democracia-2027',
  'brasilia-eduardo-souza-2027',
  'brasilia-grupo-accordi-2027',
  'brasilia-virada-djavanica-2027',
  'brasilia-sabor-cuba-2027',
  'brasilia-bloco-divas-2027',
  'brasilia-3-no-brega-2027',
  'brasilia-folia-estrelas-2027'
);

insert into public.public_event_discoveries
(source_key,source_name,source_url,title,description,category,venue_name,city,state_code,starts_at,ends_at,date_label,entry_type,ticket_status,ticket_note)
values
('manaus-feira-encantada-2026','Prefeitura de Manaus','https://www.manaus.am.gov.br/noticia/empreendedorismo/prefeitura-semtepi-feiradenatal/','Feira Encantada de Natal 2026','Feira de economia criativa e gastronomia com programação anunciada no Complexo Turístico Ponta Negra até 13 de janeiro de 2027. Confirme dias e horários nos canais oficiais.','FEIRA','Complexo Turístico Ponta Negra','Manaus','AM','2026-12-26 10:00:00-04','2027-01-13 22:00:00-04','Até 13 jan 2027 • horários a confirmar','unknown','not_applicable','Agenda pública municipal. Não há venda de ingresso pela BILEVO.'),
('brasilia-corrida-reis-2027','Agência Brasília / GDF','https://www.agenciabrasilia.df.gov.br/w/tradicional-corrida-de-reis-tera-21-mil-vagas-gratuitas-em-2027','54ª Corrida de Reis 2027','Prova esportiva anunciada para 30 de janeiro de 2027. O GDF divulgou vagas gratuitas, mas a abertura e a disponibilidade de inscrições precisam ser confirmadas com a organização.','ESPORTE','Brasília — percurso oficial a divulgar','Brasília','DF','2027-01-30 07:00:00-03',null,'30 jan 2027 • horário a confirmar','unknown','unverified','Inscrições gratuitas foram anunciadas; a BILEVO não confirma vagas disponíveis.')
on conflict (source_key) do update set
  source_name=excluded.source_name, source_url=excluded.source_url, title=excluded.title,
  description=excluded.description, category=excluded.category, venue_name=excluded.venue_name,
  city=excluded.city, state_code=excluded.state_code, starts_at=excluded.starts_at,
  ends_at=excluded.ends_at, date_label=excluded.date_label, entry_type=excluded.entry_type,
  ticket_status=excluded.ticket_status, ticket_note=excluded.ticket_note,
  active=true, last_verified_at=now(), updated_at=now();
