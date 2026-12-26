import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

bool supabaseConfigured = false;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  if (supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty) {
    await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
    supabaseConfigured = true;
  }
  runApp(const BilevoApp());
}

const Color ink = Color(0xFF080B12);
const Color panel = Color(0xFF111827);
const Color panel2 = Color(0xFF172238);
const Color electric = Color(0xFF287BFF);
const Color muted = Color(0xFF9AA8BD);

class BilevoApp extends StatelessWidget {
  const BilevoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BILEVO',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: ink,
        colorScheme: const ColorScheme.dark(
          primary: electric,
          surface: panel,
          secondary: Color(0xFF55C7FF),
        ),
        useMaterial3: true,
        fontFamily: 'Roboto',
      ),
      home: const MainShell(),
    );
  }
}

class EventItem {
  const EventItem({
    required this.title,
    required this.category,
    required this.city,
    required this.date,
    required this.price,
    required this.tag,
    required this.icon,
    required this.colors,
    required this.description,
    required this.sourceName,
    required this.sourceUrl,
    required this.ticketNote,
  });

  final String title;
  final String category;
  final String city;
  final String date;
  final String price;
  final String tag;
  final IconData icon;
  final List<Color> colors;
  final String description;
  final String sourceName;
  final String sourceUrl;
  final String ticketNote;
}

const List<EventItem> sampleEvents = [];

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int selectedTab = 0;
  String selectedCity = 'Manaus';
  List<EventItem> events = sampleEvents;
  bool loadingEvents = false;
  bool refreshInProgress = false;
  Timer? refreshTimer;

  @override
  void initState() {
    super.initState();
    _loadPublishedEvents();
    refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _loadPublishedEvents(showError: false);
    });
  }

  Future<void> _loadPublishedEvents({bool showError = true}) async {
    if (!supabaseConfigured || refreshInProgress) return;
    refreshInProgress = true;
    if (mounted) setState(() => loadingEvents = true);
    try {
      final rows = await Supabase.instance.client
          .from('public_event_discoveries')
          .select('title, description, category, venue_name, city, state_code, starts_at, ends_at, date_label, entry_type, ticket_status, ticket_note, source_name, source_url')
          .eq('active', true)
          .eq('city', selectedCity)
          .order('starts_at');
      final now = DateTime.now().toUtc();
      final loaded = rows.where((row) {
        final startsAt = DateTime.parse(row['starts_at'].toString()).toUtc();
        final endsAt = row['ends_at'] == null ? null : DateTime.parse(row['ends_at'].toString()).toUtc();
        return (endsAt != null && !endsAt.isBefore(now)) || !startsAt.isBefore(now);
      }).map<EventItem>((row) {
        final city = [row['city'], row['state_code']].where((v) => v != null && v.toString().isNotEmpty).join(', ');
        final entryType = (row['entry_type'] ?? 'unknown').toString();
        final priceLabel = entryType == 'free'
            ? 'Entrada gratuita (conforme fonte)'
            : 'Preço e disponibilidade a confirmar';
        final status = (row['ticket_status'] ?? 'unverified').toString();
        final ticketNote = (row['ticket_note'] ?? 'Consulte a fonte oficial.').toString();
        return EventItem(
          title: (row['title'] ?? 'Evento').toString(),
          category: (row['category'] ?? 'EVENTO').toString().toUpperCase(),
          city: city.isEmpty ? (row['venue_name'] ?? 'Brasil').toString() : city,
          date: (row['date_label'] ?? 'Data a confirmar').toString(),
          price: priceLabel,
          tag: status == 'unverified' ? 'FONTE EXTERNA' : 'AGENDA',
          icon: Icons.event_rounded,
          colors: const [Color(0xFF173B86), Color(0xFF287BFF)],
          description: (row['description'] ?? 'Confira as informações deste evento.').toString(),
          sourceName: (row['source_name'] ?? 'Fonte externa').toString(),
          sourceUrl: (row['source_url'] ?? '').toString(),
          ticketNote: ticketNote,
        );
      }).toList();
      if (mounted) setState(() => events = loaded);
    } catch (error) {
      if (showError && mounted) {
        final details = error.toString();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 12),
            content: Text(
              'Falha ao carregar eventos: ${details.length > 420 ? details.substring(0, 420) : details}',
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      }
    } finally {
      refreshInProgress = false;
      if (mounted) setState(() => loadingEvents = false);
    }
  }

  @override
  void dispose() {
    refreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomePage(
        city: selectedCity,
        events: events,
        onCityTap: _chooseCity,
        onExplore: () => setState(() => selectedTab = 1),
        onEventTap: _openEvent,
      ),
      ExplorePage(events: events, onEventTap: _openEvent),
      const TicketsPage(),
      const ProfilePage(),
    ];

    return Scaffold(
      body: IndexedStack(index: selectedTab, children: pages),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF0D1320),
        indicatorColor: electric.withValues(alpha: 0.20),
        selectedIndex: selectedTab,
        onDestinationSelected: (value) => setState(() => selectedTab = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Início'),
          NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore_rounded), label: 'Explorar'),
          NavigationDestination(icon: Icon(Icons.confirmation_number_outlined), selectedIcon: Icon(Icons.confirmation_number_rounded), label: 'Ingressos'),
          NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Perfil'),
        ],
      ),
    );
  }

  void _chooseCity() {
    const cities = ['Manaus', 'Brasília'];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: panel,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            const Text('Escolha sua cidade', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            ...cities.map((city) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.location_on_outlined, color: electric),
              title: Text(city),
              trailing: city == selectedCity ? const Icon(Icons.check_circle, color: electric) : null,
              onTap: () {
                setState(() => selectedCity = city);
                Navigator.pop(context);
                _loadPublishedEvents();
              },
            )),
          ],
        ),
      ),
    );
  }

  void _openEvent(EventItem event) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EventDetailsPage(event: event)));
  }
}

class HomePage extends StatelessWidget {
  const HomePage({
    required this.city,
    required this.events,
    required this.onCityTap,
    required this.onExplore,
    required this.onEventTap,
    super.key,
  });

  final String city;
  final List<EventItem> events;
  final VoidCallback onCityTap;
  final VoidCallback onExplore;
  final ValueChanged<EventItem> onEventTap;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: electric.withValues(alpha: .16), borderRadius: BorderRadius.circular(14)),
                    child: const Icon(Icons.confirmation_number_rounded, color: Color(0xFF62A5FF), size: 24),
                  ),
                  const SizedBox(width: 10),
                  const Text('BILEVO', style: TextStyle(fontSize: 22, letterSpacing: 2.5, fontWeight: FontWeight.w900)),
                  const Spacer(),
                  IconButton(
                    onPressed: () {},
                    icon: const Icon(Icons.notifications_none_rounded, color: Colors.white),
                    style: IconButton.styleFrom(backgroundColor: panel),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('DESCUBRA O QUE VEM AÍ', style: TextStyle(color: muted, fontSize: 10, letterSpacing: 2, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  const Text('Seu próximo momento\ncomeça aqui.', style: TextStyle(fontSize: 30, height: 1.12, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 18),
                  InkWell(
                    onTap: onCityTap,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white.withValues(alpha: .06))),
                      child: Row(
                        children: [
                          const Icon(Icons.location_on_outlined, color: Color(0xFF69A9FF), size: 20),
                          const SizedBox(width: 9),
                          Text(city, style: const TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(width: 4),
                          const Icon(Icons.keyboard_arrow_down_rounded, color: muted),
                          const Spacer(),
                          const Text('ALTERAR', style: TextStyle(color: Color(0xFF70ADFF), fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  const SectionHeading(title: 'Em destaque', action: 'Ver todos'),
                  const SizedBox(height: 12),
                  if (events.isNotEmpty)
                    FeaturedEventCard(event: events.first, onTap: () => onEventTap(events.first))
                  else
                    const Text('Nenhum evento publicado no momento.', style: TextStyle(color: muted, fontSize: 12)),
                  const SizedBox(height: 25),
                  const SectionHeading(title: 'Explore por categoria'),
                  const SizedBox(height: 13),
                  SizedBox(
                    height: 92,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: const [
                        CategoryTile(icon: Icons.music_note_rounded, label: 'Shows'),
                        CategoryTile(icon: Icons.nightlife_rounded, label: 'Festas'),
                        CategoryTile(icon: Icons.festival_rounded, label: 'Festivais'),
                        CategoryTile(icon: Icons.sports_soccer_rounded, label: 'Esportes'),
                        CategoryTile(icon: Icons.theater_comedy_rounded, label: 'Teatro'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  SectionHeading(title: 'Perto de você', action: 'Explorar', onAction: onExplore),
                  const SizedBox(height: 12),
                  ...events.skip(1).map((event) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: EventListCard(event: event, onTap: () => onEventTap(event)),
                  )),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading({required this.title, this.action, this.onAction, super.key});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Spacer(),
        if (action != null)
          TextButton(
            onPressed: onAction,
            child: Text(action!, style: const TextStyle(color: Color(0xFF78B4FF), fontSize: 12)),
          ),
      ],
    );
  }
}

class FeaturedEventCard extends StatelessWidget {
  const FeaturedEventCard({required this.event, required this.onTap, super.key});
  final EventItem event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: Container(
        height: 218,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(colors: event.colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Stack(
          children: [
            Positioned(right: -18, top: -26, child: Icon(event.icon, size: 190, color: Colors.white.withValues(alpha: .09))),
            Positioned(left: 18, top: 18, child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .24), borderRadius: BorderRadius.circular(30)),
              child: Text(event.tag, style: const TextStyle(fontSize: 9, letterSpacing: 1.2, fontWeight: FontWeight.w900)),
            )),
            Positioned(left: 18, right: 18, bottom: 18, child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(event.category, style: TextStyle(color: Colors.white.withValues(alpha: .75), fontSize: 10, letterSpacing: 2, fontWeight: FontWeight.bold)),
                const SizedBox(height: 5),
                Text(event.title, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                Row(children: [
                  const Icon(Icons.calendar_today_rounded, size: 13),
                  const SizedBox(width: 6),
                  Text(event.date, style: const TextStyle(fontSize: 11)),
                  const Spacer(),
                  const Icon(Icons.arrow_forward_rounded, size: 19),
                ]),
              ],
            )),
          ],
        ),
      ),
    );
  }
}

class CategoryTile extends StatelessWidget {
  const CategoryTile({required this.icon, required this.label, super.key});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 78,
      margin: const EdgeInsets.only(right: 10),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.white.withValues(alpha: .05))),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, color: const Color(0xFF7DB6FF), size: 23),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class EventListCard extends StatelessWidget {
  const EventListCard({required this.event, required this.onTap, super.key});
  final EventItem event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(17),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(17), border: Border.all(color: Colors.white.withValues(alpha: .05))),
        child: Row(children: [
          Container(
            width: 82,
            height: 88,
            decoration: BoxDecoration(gradient: LinearGradient(colors: event.colors), borderRadius: BorderRadius.circular(12)),
            child: Icon(event.icon, color: Colors.white.withValues(alpha: .9), size: 35),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(event.category, style: const TextStyle(color: Color(0xFF79B5FF), fontSize: 9, letterSpacing: 1.2, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(event.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 5),
            Text(event.date, style: const TextStyle(color: muted, fontSize: 10)),
            const SizedBox(height: 4),
            Text(event.price, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          ])),
          const Icon(Icons.chevron_right_rounded, color: muted),
        ]),
      ),
    );
  }
}

class ExplorePage extends StatefulWidget {
  const ExplorePage({required this.events, required this.onEventTap, super.key});
  final List<EventItem> events;
  final ValueChanged<EventItem> onEventTap;

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage> {
  String category = 'Todos';
  String query = '';
  final categories = ['Todos', 'Shows', 'Festas', 'Festivais', 'Esportes'];

  @override
  Widget build(BuildContext context) {
    final filtered = widget.events.where((event) {
      final matchesQuery = event.title.toLowerCase().contains(query.toLowerCase()) || event.city.toLowerCase().contains(query.toLowerCase());
      final matchesCategory = category == 'Todos' || event.category.toLowerCase().contains(category == 'Shows' ? 'show' : category == 'Festas' ? 'festa' : category == 'Festivais' ? 'festival' : 'esporte');
      return matchesQuery && matchesCategory;
    }).toList();

    return SafeArea(child: CustomScrollView(slivers: [
      SliverPadding(padding: const EdgeInsets.fromLTRB(20, 20, 20, 12), sliver: SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Explore', style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('Encontre experiências em todo o Brasil.', style: TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 18),
        TextField(
          onChanged: (value) => setState(() => query = value),
          decoration: InputDecoration(
            hintText: 'Buscar evento ou cidade',
            hintStyle: const TextStyle(color: muted, fontSize: 13),
            prefixIcon: const Icon(Icons.search_rounded, color: muted),
            filled: true,
            fillColor: panel,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide.none),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(height: 38, child: ListView(scrollDirection: Axis.horizontal, children: categories.map((item) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(label: Text(item), selected: category == item, onSelected: (_) => setState(() => category = item)),
        )).toList())),
      ]))),
      SliverPadding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), sliver: filtered.isEmpty
        ? const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.only(top: 50), child: Center(child: Text('Nenhum evento publicado encontrado.', style: TextStyle(color: muted)))))
        : SliverList(delegate: SliverChildBuilderDelegate((context, index) {
          final event = filtered[index];
          return Padding(padding: const EdgeInsets.only(bottom: 12), child: EventListCard(event: event, onTap: () => widget.onEventTap(event)));
        }, childCount: filtered.length))),
    ]));
  }
}

class TicketsPage extends StatelessWidget {
  const TicketsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(child: Padding(
      padding: const EdgeInsets.all(22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 12),
        const Text('Meus ingressos', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('Todos os seus momentos em um só lugar.', style: TextStyle(color: muted)),
        const Spacer(),
        Center(child: Column(children: [
          Container(width: 112, height: 112, decoration: BoxDecoration(color: electric.withValues(alpha: .12), shape: BoxShape.circle), child: const Icon(Icons.confirmation_number_outlined, color: Color(0xFF70AEFF), size: 52)),
          const SizedBox(height: 22),
          const Text('Sua próxima experiência está esperando', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 9),
          const Text('Quando você comprar um ingresso, ele aparecerá aqui com seu QR Code de acesso.', textAlign: TextAlign.center, style: TextStyle(color: muted, height: 1.5, fontSize: 12)),
        ])),
        const Spacer(),
        const SizedBox(height: 20),
      ]),
    ));
  }
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(child: ListView(padding: const EdgeInsets.all(22), children: [
      const SizedBox(height: 12),
      const Text('Sua conta', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
      const SizedBox(height: 22),
      Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18)), child: const Row(children: [
        CircleAvatar(radius: 27, backgroundColor: panel2, child: Icon(Icons.person_rounded, color: Color(0xFF83B8FF), size: 29)),
        SizedBox(width: 13),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Bem-vindo à BILEVO', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          SizedBox(height: 4),
          Text('Entre ou crie sua conta para continuar.', style: TextStyle(color: muted, fontSize: 11)),
        ])),
      ])),
      const SizedBox(height: 20),
      const ProfileOption(icon: Icons.person_outline, title: 'Dados pessoais'),
      const ProfileOption(icon: Icons.receipt_long_outlined, title: 'Histórico de compras'),
      const ProfileOption(icon: Icons.favorite_border_rounded, title: 'Eventos favoritos'),
      const ProfileOption(icon: Icons.help_outline_rounded, title: 'Ajuda e suporte'),
      const ProfileOption(icon: Icons.business_center_outlined, title: 'Quero organizar eventos'),
      const SizedBox(height: 20),
      const Text('Versão 1.0.0 • BILEVO', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 10)),
    ]));
  }
}

class ProfileOption extends StatelessWidget {
  const ProfileOption({required this.icon, required this.title, super.key});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(icon, color: const Color(0xFF80B7FF)),
      title: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      trailing: const Icon(Icons.chevron_right_rounded, color: muted),
      onTap: () {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Esta área será ativada nas próximas etapas.')));
      },
    );
  }
}

class EventDetailsPage extends StatelessWidget {
  const EventDetailsPage({required this.event, super.key});
  final EventItem event;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: CustomScrollView(slivers: [
        SliverAppBar(
          expandedHeight: 280,
          pinned: true,
          backgroundColor: ink,
          flexibleSpace: FlexibleSpaceBar(background: Container(
            decoration: BoxDecoration(gradient: LinearGradient(colors: event.colors, begin: Alignment.topLeft, end: Alignment.bottomRight)),
            child: Stack(children: [
              Positioned(right: -20, top: 30, child: Icon(event.icon, size: 260, color: Colors.white.withValues(alpha: .10))),
              Positioned(left: 22, bottom: 30, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(event.category, style: const TextStyle(letterSpacing: 2, fontWeight: FontWeight.bold, fontSize: 11)),
                const SizedBox(height: 8),
                Text(event.title, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900)),
              ])),
            ]),
          )),
        ),
        SliverPadding(padding: const EdgeInsets.all(22), sliver: SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Icon(Icons.calendar_month_rounded, color: Color(0xFF80B7FF)), const SizedBox(width: 10), Text(event.date)]),
          const SizedBox(height: 13),
          Row(children: [const Icon(Icons.location_on_outlined, color: Color(0xFF80B7FF)), const SizedBox(width: 10), Text(event.city)]),
          const SizedBox(height: 25),
          const Text('Sobre o evento', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
          const SizedBox(height: 9),
          Text(event.description, style: const TextStyle(color: muted, height: 1.6)),
          const SizedBox(height: 28),
          const Text('Disponibilidade de ingressos', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(event.price, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(event.ticketNote, style: const TextStyle(color: muted, fontSize: 11, height: 1.5)),
          ])),
          const SizedBox(height: 18),
          const Text('A BILEVO não está processando pagamentos nesta versão.', style: TextStyle(color: muted, fontSize: 11, height: 1.5)),
          const SizedBox(height: 16),
          Text('Fonte: ${event.sourceName}', style: const TextStyle(color: muted, fontSize: 11)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: event.sourceUrl.isEmpty ? null : () async {
              final uri = Uri.tryParse(event.sourceUrl);
              if (uri != null && await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 17),
            label: const Text('Consultar fonte do evento'),
          ),
          const SizedBox(height: 30),
        ]))),
      ]),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(20, 10, 20, 12), child: SizedBox(height: 52, child: FilledButton(
        onPressed: null,
        style: FilledButton.styleFrom(backgroundColor: electric, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
        child: const Text('Venda ainda não disponível', style: TextStyle(fontWeight: FontWeight.bold)),
      )))),
    );
  }
}
