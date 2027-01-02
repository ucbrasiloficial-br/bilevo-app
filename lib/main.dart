import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'ticketing.dart';
import 'check_in_scanner.dart';
import 'coupons.dart';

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
    this.id,
    this.imageUrl,
    this.isBilevo = false,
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

  final String? id;
  final String? imageUrl;
  final bool isBilevo;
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
  bool publicAgendaSyncAttempted = false;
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
      // A agenda pública é sincronizada automaticamente no primeiro acesso.
      // O backend aplica um cooldown global para não consultar a fonte a cada usuário.
      if (selectedCity == 'Manaus' && !publicAgendaSyncAttempted) {
        publicAgendaSyncAttempted = true;
        try {
          await Supabase.instance.client.functions.invoke('sync-mapa-cultura', body: const {});
        } catch (_) {
          // Tenta novamente em uma próxima atualização se a fonte estiver indisponível.
          publicAgendaSyncAttempted = false;
        }
      }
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
          id: null,
          isBilevo: false,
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
      final ownRows = await Supabase.instance.client
          .from('events')
          .select('id, title, description, category, image_url, venue_name, city, state_code, starts_at, terms_url, authorization_reference')
          .eq('status', 'published')
          .order('starts_at');
      for (final row in ownRows) {
        final city = [row['city'], row['state_code']]
            .where((v) => v != null && v.toString().isNotEmpty).join(', ');
        final starts = DateTime.parse(row['starts_at'].toString()).toLocal();
        final dateLabel = '${starts.day.toString().padLeft(2, '0')}/${starts.month.toString().padLeft(2, '0')}/${starts.year} · ${starts.hour.toString().padLeft(2, '0')}:${starts.minute.toString().padLeft(2, '0')}';
        loaded.add(EventItem(
          id: row['id'].toString(),
          imageUrl: (row['image_url'] ?? '').toString(),
          isBilevo: true,
          title: (row['title'] ?? 'Evento').toString(),
          category: (row['category'] ?? 'EVENTO').toString().toUpperCase(),
          city: city.isEmpty ? (row['venue_name'] ?? 'Brasil').toString() : city,
          date: dateLabel,
          price: 'Consulte o organizador',
          tag: 'BILEVO',
          icon: Icons.event_available_rounded,
          colors: const [Color(0xFF16427D), Color(0xFF287BFF)],
          description: (row['description'] ?? 'Evento publicado na BILEVO.').toString(),
          sourceName: 'Organizador verificado na BILEVO',
          sourceUrl: (row['terms_url'] ?? row['authorization_reference'] ?? '').toString(),
          ticketNote: 'Consulte o organizador para informações atualizadas. A BILEVO não processa pagamentos nesta versão.',
        ));
      }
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
    const cities = ['Manaus', 'Brasília', 'São Paulo', 'Rio de Janeiro', 'Belo Horizonte', 'Fortaleza', 'Recife', 'Salvador', 'Curitiba', 'Porto Alegre'];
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
                    tooltip: 'Notificações',
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const NotificationsPage()),
                    ),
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
            if (event.imageUrl != null && event.imageUrl!.startsWith('https://'))
              Positioned.fill(child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Image.network(event.imageUrl!, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink()),
              )),
            Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                colors: [Colors.black.withValues(alpha: .22), Colors.black.withValues(alpha: .78)]),
            ))),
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
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(width: 82, height: 88, child: (event.imageUrl != null && event.imageUrl!.startsWith('https://'))
              ? Image.network(event.imageUrl!, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(decoration: BoxDecoration(gradient: LinearGradient(colors: event.colors)), child: const Icon(Icons.event_rounded, color: Colors.white, size: 32)))
              : Container(decoration: BoxDecoration(gradient: LinearGradient(colors: event.colors)), child: Icon(event.icon, color: Colors.white.withValues(alpha: .9), size: 35))),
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
 @override Widget build(BuildContext context)=>const MyTicketsPage();
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  User? user;
  String role = 'customer';
  bool canCheckIn = false;
  bool loading = true;
  StreamSubscription<AuthState>? authSubscription;

  @override
  void initState() {
    super.initState();
    _refreshAccount();
    authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((state) {
      if (![AuthChangeEvent.signedIn, AuthChangeEvent.signedOut, AuthChangeEvent.userUpdated].contains(state.event)) return;
      if (mounted) setState(() { user = null; role = 'customer'; canCheckIn = false; loading = true; });
      _refreshAccount();
    });
  }

  @override
  void dispose() { authSubscription?.cancel(); super.dispose(); }

  Future<void> _refreshAccount() async {
    if (!supabaseConfigured) { if (mounted) setState(() => loading = false); return; }
    final current = Supabase.instance.client.auth.currentUser;
    String currentRole = 'customer';
    bool approvedOrganizer = false;
    if (current != null) {
      try {
        final profile = await Supabase.instance.client.from('profiles')
            .select('role').eq('id', current.id).maybeSingle();
        currentRole = (profile?['role'] ?? 'customer').toString();
      } catch (_) { currentRole = 'customer'; }
      if (currentRole != 'admin') {
        try {
          final organizer = await Supabase.instance.client.from('organizers')
              .select('id').eq('owner_id', current.id)
              .eq('verification_status', 'approved').maybeSingle();
          approvedOrganizer = organizer != null;
        } catch (_) { approvedOrganizer = false; }
      }
    }
    if (!mounted || Supabase.instance.client.auth.currentUser?.id != current?.id) return;
    setState(() {
      user = current;
      role = currentRole;
      canCheckIn = approvedOrganizer;
      loading = false;
    });
  }

  Future<void> _openAuthentication() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const AuthenticationPage()));
    if (changed == true) await _refreshAccount();
  }

  Future<void> _signOut() async {
    await Supabase.instance.client.auth.signOut();
    await _refreshAccount();
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = user != null;
    return SafeArea(child: ListView(padding: const EdgeInsets.all(22), children: [
      const SizedBox(height: 12),
      const Text('Sua conta', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
      const SizedBox(height: 22),
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18)),
        child: loading ? const Center(child: CircularProgressIndicator()) : Row(children: [
          CircleAvatar(radius: 27, backgroundColor: panel2,
            child: Icon(signedIn ? Icons.person_rounded : Icons.person_outline_rounded, color: const Color(0xFF83B8FF), size: 29)),
          const SizedBox(width: 13),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(signedIn ? (user!.email ?? 'Conta BILEVO') : 'Bem-vindo à BILEVO',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 4),
            Text(signedIn ? (role == 'admin' ? 'Administrador' : 'Conta conectada') : 'Entre ou crie sua conta para continuar.',
              style: const TextStyle(color: muted, fontSize: 11)),
          ])),
        ]),
      ),
      const SizedBox(height: 16),
      if (!supabaseConfigured)
        const Text('O serviço de conta ainda não está configurado nesta instalação.', style: TextStyle(color: muted))
      else if (!signedIn)
        FilledButton.icon(
          onPressed: loading ? null : _openAuthentication,
          icon: const Icon(Icons.login_rounded), label: const Text('Entrar ou criar conta'),
          style: FilledButton.styleFrom(backgroundColor: electric, minimumSize: const Size.fromHeight(50)))
      else ...[
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: const Icon(Icons.admin_panel_settings_outlined, color: Color(0xFF80B7FF)),
          title: const Text('Painel administrativo', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          subtitle: Text(role == 'admin' ? 'Acesso de administrador ativo' : 'Verificar permissões administrativas',
            style: const TextStyle(color: muted, fontSize: 11)),
          trailing: const Icon(Icons.chevron_right_rounded, color: muted),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AdminPanelPage())),
        ),
        if (role == 'admin' || canCheckIn)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF80B7FF)),
            title: const Text('Validar ingressos', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            subtitle: const Text('Leitor QR Code e controle de entrada', style: TextStyle(color: muted, fontSize: 11)),
            trailing: const Icon(Icons.chevron_right_rounded, color: muted),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CheckInScannerPage(isAdmin: role == 'admin'),
            )),
          ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: const Icon(Icons.logout_rounded, color: Color(0xFF80B7FF)),
          title: const Text('Sair da conta', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          onTap: _signOut),
      ],
      const Divider(height: 28, color: Color(0xFF263248)),
      ProfileOption(
        icon: Icons.receipt_long_outlined,
        title: 'Histórico de compras',
        onTap: signedIn
          ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PurchaseHistoryPage()))
          : _openAuthentication,
      ),
      ProfileOption(
        icon: Icons.favorite_border_rounded,
        title: 'Eventos favoritos',
        onTap: signedIn
          ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FavoriteEventsPage()))
          : _openAuthentication,
      ),
      ProfileOption(
        icon: Icons.help_outline_rounded,
        title: 'Ajuda e suporte',
        onTap: signedIn
          ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SupportCenterPage()))
          : _openAuthentication,
      ),
      ProfileOption(
        icon: Icons.business_center_outlined,
        title: 'Quero organizar eventos',
        onTap: signedIn
          ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const OrganizerCenterPage()))
          : _openAuthentication,
      ),
      const SizedBox(height: 20),
      const Text('Versão 1.0.0 • BILEVO', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 10)),
    ]));
  }
}

class SupportCenterPage extends StatefulWidget {
  const SupportCenterPage({super.key});
  @override
  State<SupportCenterPage> createState() => _SupportCenterPageState();
}

class _SupportCenterPageState extends State<SupportCenterPage> {
  final subject = TextEditingController();
  final message = TextEditingController();
  String category = 'Pagamento';
  bool loading = true;
  bool sending = false;
  String? error;
  List<Map<String, dynamic>> requests = [];

  @override
  void initState() { super.initState(); _loadRequests(); }

  @override
  void dispose() { subject.dispose(); message.dispose(); super.dispose(); }

  Future<void> _loadRequests() async {
    final current = Supabase.instance.client.auth.currentUser;
    if (!supabaseConfigured || current == null) {
      if (mounted) setState(() { loading = false; error = 'Entre na sua conta para acompanhar suas solicitações.'; });
      return;
    }
    try {
      final rows = await Supabase.instance.client.from('support_requests')
          .select('id,category,subject,message,status,admin_reply,created_at,updated_at')
          .eq('user_id', current.id).order('created_at', ascending: false).limit(50);
      if (mounted) setState(() { requests = List<Map<String, dynamic>>.from(rows); loading = false; error = null; });
    } catch (e) {
      if (mounted) setState(() { loading = false; error = 'Não foi possível carregar suas solicitações. ${e.toString()}'; });
    }
  }

  Future<void> _submit() async {
    final title = subject.text.trim();
    final body = message.text.trim();
    if (title.length < 4 || body.length < 12) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Informe um assunto e descreva o problema com pelo menos 12 caracteres.')));
      return;
    }
    final current = Supabase.instance.client.auth.currentUser;
    if (current == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Entre na sua conta para enviar uma solicitação.')));
      return;
    }
    setState(() => sending = true);
    try {
      await Supabase.instance.client.from('support_requests').insert({
        'user_id': current.id, 'category': category, 'subject': title, 'message': body,
      });
      subject.clear();
      message.clear();
      await _loadRequests();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Solicitação enviada. Você poderá acompanhar a resposta nesta tela.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível enviar: ${e.toString()}')));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  String _statusLabel(String value) {
    switch (value) {
      case 'in_progress': return 'Em análise';
      case 'answered': return 'Respondido';
      case 'closed': return 'Encerrado';
      default: return 'Recebido';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ajuda e suporte')),
      body: RefreshIndicator(
        onRefresh: _loadRequests,
        child: ListView(padding: const EdgeInsets.all(18), children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF17396B), Color(0xFF111827)]),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: electric.withValues(alpha: .25)),
            ),
            child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.support_agent_rounded, color: Color(0xFF82B9FF), size: 30),
              SizedBox(height: 12),
              Text('Como podemos ajudar?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              SizedBox(height: 5),
              Text('Envie sua dúvida ou relate um problema com pagamentos, ingressos ou eventos. Acompanhe o andamento nesta tela.', style: TextStyle(color: Color(0xFFD0D9E8), fontSize: 12, height: 1.45)),
            ]),
          ),
          const SizedBox(height: 22),
          const Text('NOVA SOLICITAÇÃO', style: TextStyle(color: muted, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: category,
            decoration: const InputDecoration(labelText: 'Assunto', filled: true, fillColor: panel, border: OutlineInputBorder()),
            items: const ['Pagamento', 'Ingresso e QR Code', 'Evento', 'Conta e cadastro', 'Organizador', 'Outro'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) { if (v != null) setState(() => category = v); },
          ),
          const SizedBox(height: 10),
          TextField(controller: subject, maxLength: 100, decoration: const InputDecoration(labelText: 'Título da solicitação', hintText: 'Ex.: Pix pago, mas ingresso não apareceu', filled: true, fillColor: panel, border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: message, minLines: 4, maxLines: 7, maxLength: 2000, decoration: const InputDecoration(labelText: 'Descreva o que aconteceu', alignLabelWithHint: true, filled: true, fillColor: panel, border: OutlineInputBorder())),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: sending ? null : _submit,
            icon: sending ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
            label: Text(sending ? 'Enviando...' : 'Enviar solicitação'),
          ),
          const SizedBox(height: 26),
          const Text('MINHAS SOLICITAÇÕES', style: TextStyle(color: muted, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          if (loading) const Center(child: Padding(padding: EdgeInsets.all(22), child: CircularProgressIndicator())),
          if (!loading && error != null) Padding(padding: const EdgeInsets.all(12), child: Text(error!, style: const TextStyle(color: muted))),
          if (!loading && error == null && requests.isEmpty) const Padding(padding: EdgeInsets.all(18), child: Center(child: Text('Você ainda não enviou solicitações.', style: TextStyle(color: muted)))),
          ...requests.map((item) {
            final status = (item['status'] ?? 'open').toString();
            final reply = (item['admin_reply'] ?? '').toString().trim();
            final created = DateTime.tryParse((item['created_at'] ?? '').toString())?.toLocal();
            final date = created == null ? '' : '${created.day.toString().padLeft(2, '0')}/${created.month.toString().padLeft(2, '0')}/${created.year}';
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(15), border: Border.all(color: Colors.white.withValues(alpha: .06))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text((item['subject'] ?? 'Solicitação').toString(), style: const TextStyle(fontWeight: FontWeight.w700))),
                  Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5), decoration: BoxDecoration(color: electric.withValues(alpha: .15), borderRadius: BorderRadius.circular(20)), child: Text(_statusLabel(status), style: const TextStyle(color: Color(0xFF8DBDFF), fontSize: 10, fontWeight: FontWeight.bold))),
                ]),
                const SizedBox(height: 6),
                Text('${item['category'] ?? 'Outro'} • $date', style: const TextStyle(color: muted, fontSize: 11)),
                const SizedBox(height: 8),
                Text((item['message'] ?? '').toString(), style: const TextStyle(fontSize: 12, height: 1.4)),
                if (reply.isNotEmpty) ...[
                  const Divider(height: 20, color: Color(0xFF29364A)),
                  const Text('RESPOSTA DO SUPORTE', style: TextStyle(color: Color(0xFF82B9FF), fontSize: 10, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 5),
                  Text(reply, style: const TextStyle(fontSize: 12, height: 1.4)),
                ],
              ]),
            );
          }),
        ]),
      ),
    );
  }
}


String _financeMoney(dynamic cents) {
  final value = (int.tryParse((cents ?? 0).toString()) ?? 0) / 100;
  final parts = value.toStringAsFixed(2).split('.');
  return 'R\$ ${parts[0]},${parts[1]}';
}

class OrganizerFinancePage extends StatefulWidget {
  const OrganizerFinancePage({required this.organizerId, super.key});
  final String organizerId;
  @override
  State<OrganizerFinancePage> createState() => _OrganizerFinancePageState();
}

class _OrganizerFinancePageState extends State<OrganizerFinancePage> {
  bool loading = true;
  String? error;
  Map<String, dynamic> data = {};

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final result = await Supabase.instance.client.rpc(
        'bilevo_organizer_financial_summary',
        params: {'p_organizer_id': widget.organizerId},
      );
      if (!mounted) return;
      setState(() { data = Map<String, dynamic>.from(result as Map); loading = false; });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  Widget _metric(String title, String value, IconData icon, {String? subtitle}) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: .06))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(icon, color: const Color(0xFF83B8FF), size: 19), const SizedBox(width: 7),
          Expanded(child: Text(title, style: const TextStyle(color: muted, fontSize: 11)))]),
        const SizedBox(height: 10),
        Text(value, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
        if (subtitle != null) ...[const SizedBox(height: 4), Text(subtitle, style: const TextStyle(color: muted, fontSize: 10))],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final events = (data['events'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? [];
    final daily = (data['daily_sales'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? [];
    final maxDaily = daily.fold<int>(0, (m, e) {
      final v = int.tryParse((e['amount_cents'] ?? 0).toString()) ?? 0;
      return v > m ? v : m;
    });
    return Scaffold(
      appBar: AppBar(title: const Text('Painel financeiro'), backgroundColor: ink),
      body: loading ? const Center(child: CircularProgressIndicator())
        : error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.lock_outline_rounded, size: 42, color: muted),
              const SizedBox(height: 12),
              const Text('Não foi possível carregar os dados financeiros.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 11)),
              const SizedBox(height: 14),
              FilledButton(onPressed: _load, child: const Text('Tentar novamente')),
            ],
          )))
        : RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(18), children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF12366F), Color(0xFF1765C9)]), borderRadius: BorderRadius.circular(18)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('VISÃO GERAL', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1.4, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text(_financeMoney(data['ticket_sales_cents']), style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w900, color: Colors.white)),
                const Text('Vendas confirmadas de ingressos', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 8),
                Text('${data['tickets_sold'] ?? 0} ingressos vendidos · ${data['paid_orders'] ?? 0} pedidos pagos',
                  style: const TextStyle(color: Colors.white70, fontSize: 11)),
              ]),
            ),
            const SizedBox(height: 14),
            GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: 1.65, children: [
                _metric('Total pago pelos clientes', _financeMoney(data['paid_total_cents']), Icons.payments_outlined, subtitle: 'Inclui taxas do checkout'),
                _metric('Taxas do checkout', _financeMoney(data['fees_cents']), Icons.receipt_long_outlined),
                _metric('Pedidos pendentes', '${data['pending_orders'] ?? 0}', Icons.hourglass_bottom_rounded, subtitle: _financeMoney(data['pending_total_cents'])),
                _metric('Repasses em aberto', _financeMoney(data['payout_pending_cents']), Icons.account_balance_wallet_outlined, subtitle: 'Registrados no sistema'),
              ]),
            const SizedBox(height: 22),
            const Text('VENDAS · ÚLTIMOS 14 DIAS', style: TextStyle(fontSize: 11, letterSpacing: 1.3, fontWeight: FontWeight.bold, color: muted)),
            const SizedBox(height: 12),
            Container(padding: const EdgeInsets.all(15), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16)),
              child: daily.isEmpty ? const Text('Ainda não há vendas no período.', style: TextStyle(color: muted))
                : Column(children: daily.map((entry) {
                    final amount = int.tryParse((entry['amount_cents'] ?? 0).toString()) ?? 0;
                    final day = DateTime.tryParse((entry['day'] ?? '').toString());
                    final label = day == null ? '—' : '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}';
                    final ratio = maxDaily == 0 ? 0.0 : amount / maxDaily;
                    return Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
                      SizedBox(width: 42, child: Text(label, style: const TextStyle(color: muted, fontSize: 10))),
                      Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(5),
                        child: LinearProgressIndicator(value: ratio, minHeight: 8, backgroundColor: panel2, color: const Color(0xFF398BFF)))),
                      const SizedBox(width: 9),
                      SizedBox(width: 76, child: Text(_financeMoney(amount), textAlign: TextAlign.end, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600))),
                    ]));
                  }).toList())),
            const SizedBox(height: 22),
            const Text('DESEMPENHO POR EVENTO', style: TextStyle(fontSize: 11, letterSpacing: 1.3, fontWeight: FontWeight.bold, color: muted)),
            const SizedBox(height: 10),
            if (events.isEmpty) const Padding(padding: EdgeInsets.all(18), child: Text('Nenhum evento cadastrado para esta organização.', style: TextStyle(color: muted)))
            else ...events.map((event) => Container(
              margin: const EdgeInsets.only(bottom: 9), padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                Container(width: 38, height: 38, decoration: BoxDecoration(color: electric.withValues(alpha: .15), borderRadius: BorderRadius.circular(11)),
                  child: const Icon(Icons.confirmation_number_outlined, color: Color(0xFF83B8FF))),
                const SizedBox(width: 11),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text((event['title'] ?? 'Evento').toString(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 3),
                  Text('${event['tickets_sold'] ?? 0} ingressos vendidos', style: const TextStyle(color: muted, fontSize: 10)),
                ])),
                Text(_financeMoney(event['ticket_sales_cents']), style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF83B8FF), fontSize: 12)),
              ]),
            )),
            const SizedBox(height: 18),
            Container(padding: const EdgeInsets.all(15), decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(14)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('REPASSES REGISTRADOS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11, letterSpacing: 1)),
                const SizedBox(height: 8),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  const Text('Já pagos', style: TextStyle(color: muted, fontSize: 12)),
                  Text(_financeMoney(data['payout_paid_cents']), style: const TextStyle(fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 5),
                const Text('Os valores de repasse exibidos correspondem aos registros administrativos. O saldo disponível para saque não é calculado nesta tela.',
                  style: TextStyle(color: muted, fontSize: 10, height: 1.4)),
              ]),
            ),
          ])),
    );
  }
}

class OrganizerCenterPage extends StatefulWidget {
  const OrganizerCenterPage({super.key});
  @override
  State<OrganizerCenterPage> createState() => _OrganizerCenterPageState();
}

class _OrganizerCenterPageState extends State<OrganizerCenterPage> {
  bool loading = true;
  bool saving = false;
  Map<String, dynamic>? organizer;
  String? loadError;
  final legalName = TextEditingController();
  final displayName = TextEditingController();
  final contactEmail = TextEditingController();
  final eventTitle = TextEditingController();
  final eventDescription = TextEditingController();
  final eventCategory = TextEditingController(text: 'CULTURA');
  final venueName = TextEditingController();
  final address = TextEditingController();
  final city = TextEditingController(text: 'Manaus');
  final stateCode = TextEditingController(text: 'AM');
  final startsAt = TextEditingController();
  final sourceUrl = TextEditingController();

  @override
  void initState() { super.initState(); _loadOrganizer(); }

  @override
  void dispose() {
    legalName.dispose(); displayName.dispose(); contactEmail.dispose();
    eventTitle.dispose(); eventDescription.dispose(); eventCategory.dispose();
    venueName.dispose(); address.dispose(); city.dispose(); stateCode.dispose();
    startsAt.dispose(); sourceUrl.dispose();
    super.dispose();
  }

  Future<void> _loadOrganizer() async {
    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) throw Exception('Entre na sua conta para continuar.');
      final row = await Supabase.instance.client.from('organizers')
        .select('id, legal_name, display_name, contact_email, verification_status')
        .eq('owner_id', user.id).maybeSingle();
      if (mounted) setState(() { organizer = row == null ? null : Map<String, dynamic>.from(row); loading = false; });
    } catch (e) {
      if (mounted) setState(() { loadError = e.toString(); loading = false; });
    }
  }

  Future<void> _requestOrganizer() async {
    if (legalName.text.trim().isEmpty || displayName.text.trim().isEmpty || contactEmail.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Preencha nome da organização, nome público e e-mail.')));
      return;
    }
    setState(() => saving = true);
    try {
      await Supabase.instance.client.from('organizers').insert({
        'owner_id': Supabase.instance.client.auth.currentUser!.id,
        'legal_name': legalName.text.trim(),
        'display_name': displayName.text.trim(),
        'contact_email': contactEmail.text.trim(),
        'verification_status': 'pending',
      });
      await _loadOrganizer();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Solicitação enviada para análise.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível enviar: $e')));
    } finally { if (mounted) setState(() => saving = false); }
  }

  Future<void> _pickEventDateTime() async {
    final now = DateTime.now();
    final initial = DateTime.tryParse(startsAt.text.trim()) ?? now.add(const Duration(days: 7));
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
      helpText: 'Data do evento',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      helpText: 'Horário de início',
    );
    if (time == null || !mounted) return;
    final chosen = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    final formatted = '${chosen.year.toString().padLeft(4, '0')}-${chosen.month.toString().padLeft(2, '0')}-${chosen.day.toString().padLeft(2, '0')} ${chosen.hour.toString().padLeft(2, '0')}:${chosen.minute.toString().padLeft(2, '0')}';
    setState(() => startsAt.text = formatted);
  }

  Future<void> _submitEvent() async {
    final start = DateTime.tryParse(startsAt.text.trim());
    if (eventTitle.text.trim().isEmpty || venueName.text.trim().isEmpty ||
        city.text.trim().isEmpty || stateCode.text.trim().isEmpty || start == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Preencha título, local, cidade, UF e data no formato AAAA-MM-DD HH:MM.')));
      return;
    }
    setState(() => saving = true);
    try {
      final client = Supabase.instance.client;
      final created = await client.from('events').insert({
        'organizer_id': organizer!['id'],
        'title': eventTitle.text.trim(),
        'description': eventDescription.text.trim(),
        'category': eventCategory.text.trim().isEmpty ? 'EVENTO' : eventCategory.text.trim(),
        'venue_name': venueName.text.trim(),
        'address': address.text.trim().isEmpty ? null : address.text.trim(),
        'city': city.text.trim(),
        'state_code': stateCode.text.trim().toUpperCase(),
        'starts_at': start.toUtc().toIso8601String(),
        'terms_url': sourceUrl.text.trim().isEmpty ? null : sourceUrl.text.trim(),
        'status': 'draft',
      }).select('id').single();
      await client.from('events').update({'status': 'pending_review'}).eq('id', created['id']);
      if (mounted) {
        eventTitle.clear(); eventDescription.clear(); venueName.clear(); address.clear();
        startsAt.clear(); sourceUrl.clear();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Evento enviado para revisão administrativa.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Falha ao enviar evento: $e')));
    } finally { if (mounted) setState(() => saving = false); }
  }

  Widget _field(TextEditingController controller, String label, {int lines = 1, TextInputType? keyboard}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(controller: controller, maxLines: lines, keyboardType: keyboard,
        decoration: InputDecoration(labelText: label, filled: true, fillColor: panel,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = (organizer?['verification_status'] ?? '').toString();
    return Scaffold(
      appBar: AppBar(title: const Text('Área do organizador'), backgroundColor: ink),
      body: loading ? const Center(child: CircularProgressIndicator())
        : loadError != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(loadError!, textAlign: TextAlign.center)))
        : ListView(padding: const EdgeInsets.all(20), children: [
          Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF153D83), Color(0xFF1765C9)]),
            borderRadius: BorderRadius.circular(18)),
            child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('BILEVO PARA ORGANIZADORES', style: TextStyle(color: Colors.white70, letterSpacing: 1.4, fontSize: 10, fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Text('Publique seus eventos', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              SizedBox(height: 6),
              Text('Cadastre a organização e envie eventos para revisão. A publicação só acontece após validação.', style: TextStyle(color: Colors.white70, height: 1.4)),
            ])),
          const SizedBox(height: 18),
          if (organizer == null) ...[
            const Text('Cadastro da organização', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            _field(legalName, 'Nome legal da organização'),
            _field(displayName, 'Nome público / marca'),
            _field(contactEmail, 'E-mail de contato', keyboard: TextInputType.emailAddress),
            const Text('A solicitação ficará pendente até a equipe BILEVO verificar a organização.', style: TextStyle(color: muted, fontSize: 11)),
            const SizedBox(height: 12),
            FilledButton(onPressed: saving ? null : _requestOrganizer,
              style: FilledButton.styleFrom(backgroundColor: electric, minimumSize: const Size.fromHeight(50)),
              child: Text(saving ? 'Enviando...' : 'Solicitar acesso de organizador')),
          ] else if (status == 'pending') ...[
            const Icon(Icons.hourglass_top_rounded, size: 48, color: Color(0xFFFFC66D)),
            const SizedBox(height: 12),
            const Text('Cadastro em análise', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const Text('Assim que a organização for validada, esta área liberará o envio de eventos.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _loadOrganizer, child: const Text('Atualizar situação')),
          ] else if (status != 'approved') ...[
            const Text('Cadastro não aprovado. Entre em contato com o suporte para corrigir os dados.', style: TextStyle(color: muted)),
            OutlinedButton(onPressed: _loadOrganizer, child: const Text('Atualizar situação')),
          ] else ...[
            const Text('Gestão da organização', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            const Text('Eventos, vendas, cupons e resultados ficam reunidos em um único painel.', style: TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => OrganizerEventsPage(organizerId: organizer!['id'].toString()),
              )),
              icon: const Icon(Icons.dashboard_customize_rounded),
              label: const Text('Abrir painel de gestão'),
              style: FilledButton.styleFrom(backgroundColor: electric, minimumSize: const Size.fromHeight(50)),
            ),
            const SizedBox(height: 16),
            const Text('Novo evento', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            const Text('Os dados serão enviados como rascunho para revisão. Não há venda de ingressos ou cobrança nesta etapa.', style: TextStyle(color: muted, fontSize: 11)),
            const SizedBox(height: 12),
            _field(eventTitle, 'Nome do evento'),
            _field(eventDescription, 'Descrição', lines: 4),
            _field(eventCategory, 'Categoria'),
            _field(venueName, 'Local / espaço'),
            _field(address, 'Endereço (opcional)'),
            _field(city, 'Cidade'),
            _field(stateCode, 'UF'),
            OutlinedButton.icon(
              onPressed: saving ? null : _pickEventDateTime,
              icon: const Icon(Icons.calendar_month_rounded),
              label: Text(startsAt.text.isEmpty ? 'Selecionar data e horário' : startsAt.text),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            ),
            _field(sourceUrl, 'Site oficial / autorização (URL, opcional)', keyboard: TextInputType.url),
            FilledButton.icon(onPressed: saving ? null : _submitEvent,
              icon: const Icon(Icons.send_rounded),
              label: Text(saving ? 'Enviando...' : 'Enviar evento para revisão'),
              style: FilledButton.styleFrom(backgroundColor: electric, minimumSize: const Size.fromHeight(50))),
          ],
        ]),
    );
  }
}

class OrganizerCheckInReportPage extends StatefulWidget {
  final String eventId;
  final String eventTitle;
  const OrganizerCheckInReportPage({super.key, required this.eventId, required this.eventTitle});
  @override
  State<OrganizerCheckInReportPage> createState() => _OrganizerCheckInReportPageState();
}

class _OrganizerCheckInReportPageState extends State<OrganizerCheckInReportPage> {
  bool loading = true;
  String? error;
  Map<String, dynamic> report = {};

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final result = await Supabase.instance.client.rpc(
        'bilevo_event_checkin_summary',
        params: {'p_event_id': widget.eventId},
      );
      if (!mounted) return;
      setState(() {
        report = Map<String, dynamic>.from(result as Map);
        loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  int _number(String key) => int.tryParse((report[key] ?? 0).toString()) ?? 0;

  Widget _metric(String label, int value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(15)),
      child: Row(children: [
        Container(
          width: 42, height: 42,
          decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(label, style: const TextStyle(color: muted, fontSize: 12))),
        Text(value.toString(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _number('total');
    final entered = _number('checked_in');
    final remaining = _number('valid');
    final percent = total == 0 ? 0.0 : entered / total;
    final lots = report['by_lot'] is List
        ? List<Map<String, dynamic>>.from((report['by_lot'] as List).map((x) => Map<String, dynamic>.from(x as Map)))
        : <Map<String, dynamic>>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Relatório de entradas'),
        actions: [IconButton(onPressed: loading ? null : _load, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.error_outline_rounded, size: 42, color: Colors.orangeAccent),
                    const SizedBox(height: 10),
                    const Text('Não foi possível carregar o relatório.', textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 11)),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _load, child: const Text('Tentar novamente')),
                  ]),
                ))
              : ListView(padding: const EdgeInsets.all(18), children: [
                  Text(widget.eventTitle, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 5),
                  const Text('ACOMPANHAMENTO DO CHECK-IN', style: TextStyle(color: muted, fontSize: 10, letterSpacing: 1.4)),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [Color(0xFF153D83), Color(0xFF1765C9)]),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        const Text('Entradas realizadas', style: TextStyle(color: Colors.white70)),
                        Text('${(percent * 100).toStringAsFixed(1).replaceAll('.', ',')}%',
                          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
                      ]),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: LinearProgressIndicator(
                          value: percent.clamp(0.0, 1.0).toDouble(),
                          minHeight: 10,
                          backgroundColor: Colors.white24,
                          valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text('$entered de $total ingressos emitidos', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  _metric('Ingressos válidos ainda não utilizados', remaining, Icons.confirmation_number_outlined, const Color(0xFF78B4FF)),
                  const SizedBox(height: 9),
                  _metric('Entradas confirmadas', entered, Icons.how_to_reg_rounded, const Color(0xFF55D6A0)),
                  const SizedBox(height: 9),
                  _metric('Cancelados', _number('cancelled'), Icons.cancel_outlined, const Color(0xFFFF8585)),
                  const SizedBox(height: 9),
                  _metric('Reembolsados', _number('refunded'), Icons.currency_exchange_rounded, const Color(0xFFFFC66D)),
                  const SizedBox(height: 20),
                  const Text('DESEMPENHO POR LOTE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: Color(0xFF80B7FF))),
                  const SizedBox(height: 9),
                  if (lots.isEmpty)
                    const Text('Ainda não há ingressos emitidos para este evento.', style: TextStyle(color: muted))
                  else
                    ...lots.map((lot) => Container(
                      margin: const EdgeInsets.only(bottom: 9),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text((lot['name'] ?? 'Lote').toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(height: 7),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                          Text('${lot['checked_in'] ?? 0} entradas', style: const TextStyle(color: Color(0xFF55D6A0), fontSize: 12)),
                          Text('${lot['valid'] ?? 0} pendentes · ${lot['total'] ?? 0} emitidos', style: const TextStyle(color: muted, fontSize: 11)),
                        ]),
                      ]),
                    )),
                ]),
    );
  }
}

class OrganizerEventsPage extends StatefulWidget {
  final String organizerId;
  const OrganizerEventsPage({super.key, required this.organizerId});
  @override State<OrganizerEventsPage> createState() => _OrganizerEventsPageState();
}

class _OrganizerEventsPageState extends State<OrganizerEventsPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> events = [];
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final rows = await Supabase.instance.client.from('events')
          .select('id,title,description,category,image_url,venue_name,address,city,state_code,starts_at,status,ticket_sales_enabled')
          .eq('organizer_id', widget.organizerId).order('starts_at');
      if (mounted) setState(() { events = List<Map<String, dynamic>>.from(rows); loading = false; });
    } catch (e) { if (mounted) setState(() { error = e.toString(); loading = false; }); }
  }
  String _date(dynamic value) {
    final d = DateTime.tryParse((value ?? '').toString())?.toLocal();
    if (d == null) return 'Data não informada';
    final day = d.day.toString().padLeft(2, '0'); final month = d.month.toString().padLeft(2, '0');
    final hour = d.hour.toString().padLeft(2, '0'); final minute = d.minute.toString().padLeft(2, '0');
    return '$day/$month/${d.year} às $hour:$minute';
  }
  String _status(String value) {
    switch (value) { case 'published': return 'Publicado'; case 'pending_review': return 'Em análise';
      case 'rejected': return 'Precisa de ajustes'; case 'draft': return 'Rascunho'; case 'cancelled': return 'Cancelado';
      default: return value.isEmpty ? 'Status indisponível' : value; }
  }
  Future<void> _toggleSales(Map<String, dynamic> event) async {
    final id = event['id'].toString(); final enabled = event['ticket_sales_enabled'] != true;
    try {
      await Supabase.instance.client.from('events').update({'ticket_sales_enabled': enabled}).eq('id', id).eq('organizer_id', widget.organizerId);
      if (!mounted) return;
      setState(() { final i = events.indexWhere((e) => e['id'].toString() == id); if (i >= 0) events[i]['ticket_sales_enabled'] = enabled; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(enabled ? 'Vendas ativadas.' : 'Vendas pausadas.')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível alterar as vendas: $e'))); }
  }
  Future<void> _editEvent(Map<String, dynamic> event) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => OrganizerEditEventPage(organizerId: widget.organizerId, event: event)));
    if (changed == true) _load();
  }
  @override Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Painel de gestão'), backgroundColor: ink, actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF153D83), Color(0xFF1765C9)]), borderRadius: BorderRadius.circular(16)),
          child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('CENTRAL DO ORGANIZADOR', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1.3)), SizedBox(height: 6), Text('Gerencie sua operação', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)), Text('Seus eventos, vendas, cupons e desempenho em um só lugar.', style: TextStyle(color: Colors.white70, fontSize: 12))])),
        const SizedBox(height: 12),
        _managementAction(Icons.insights_rounded, 'Painel financeiro', 'Vendas, taxas e repasses', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => OrganizerFinancePage(organizerId: widget.organizerId)))),
        _managementAction(Icons.local_offer_outlined, 'Cupons promocionais', 'Criar e administrar descontos', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => OrganizerCouponsPage(organizerId: widget.organizerId)))),
        const SizedBox(height: 18),
        const Text('MEUS EVENTOS', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: Color(0xFF80B7FF))),
        const SizedBox(height: 8),
        if (loading) const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()))
        else if (error != null) Text('Não foi possível carregar seus eventos.\n$error', textAlign: TextAlign.center)
        else if (events.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Você ainda não enviou eventos. Use o formulário da Área do organizador para cadastrar o primeiro.', textAlign: TextAlign.center))
        else ...events.map((event) {
          final status = (event['status'] ?? '').toString(); final published = status == 'published'; final sales = event['ticket_sales_enabled'] == true;
          final imageUrl = (event['image_url'] ?? '').toString();
          return Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.white10)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (imageUrl.startsWith('https://')) ClipRRect(borderRadius: BorderRadius.circular(11), child: Image.network(imageUrl, height: 130, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox(height: 70, child: Center(child: Icon(Icons.broken_image_outlined)))))
              else Container(height: 76, width: double.infinity, decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(11)), child: const Icon(Icons.image_outlined, color: muted, size: 30)),
              const SizedBox(height: 10),
              Text((event['title'] ?? 'Evento sem título').toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 5), Text('${event['city'] ?? 'Cidade não informada'} • ${_date(event['starts_at'])}', style: const TextStyle(color: muted, fontSize: 11)),
              const SizedBox(height: 8), Row(children: [Text(_status(status), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)), const Spacer(), if (published) Text(sales ? 'Vendas ativas' : 'Vendas pausadas', style: TextStyle(fontSize: 11, color: sales ? const Color(0xFF72D6A0) : const Color(0xFFFFC66D)))]),
              const SizedBox(height: 8),
              Row(children: [Expanded(child: OutlinedButton.icon(onPressed: () => _editEvent(event), icon: const Icon(Icons.edit_outlined), label: const Text('Editar evento'))),
                if (published) ...[const SizedBox(width: 8), Expanded(child: OutlinedButton.icon(onPressed: () => _toggleSales(event), icon: Icon(sales ? Icons.pause_circle_outline : Icons.play_circle_outline), label: Text(sales ? 'Pausar vendas' : 'Retomar vendas')))]
              ]),
              const SizedBox(height: 6),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => TicketingPage(eventId: event['id'].toString(), eventTitle: (event['title'] ?? '').toString()),
                )),
                icon: const Icon(Icons.confirmation_number_outlined),
                label: const Text('Gerenciar lotes e ingressos'),
              )),
              const SizedBox(height: 6),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => OrganizerCheckInReportPage(
                    eventId: event['id'].toString(),
                    eventTitle: (event['title'] ?? 'Evento').toString(),
                  ),
                )),
                icon: const Icon(Icons.analytics_outlined),
                label: const Text('Relatório de entradas'),
              )),
            ]));
        }),
      ]),
    );
  }
  Widget _managementAction(IconData icon, String title, String subtitle, VoidCallback onTap) => Card(color: panel, child: ListTile(leading: Icon(icon, color: const Color(0xFF80B7FF)), title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(subtitle, style: const TextStyle(color: muted, fontSize: 11)), trailing: const Icon(Icons.chevron_right_rounded), onTap: onTap));
}

class OrganizerEditEventPage extends StatefulWidget {
  final String organizerId; final Map<String, dynamic> event;
  const OrganizerEditEventPage({super.key, required this.organizerId, required this.event});
  @override State<OrganizerEditEventPage> createState() => _OrganizerEditEventPageState();
}

class _OrganizerEditEventPageState extends State<OrganizerEditEventPage> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController title, description, category, venue, address, city, stateCode, imageUrl;
  late DateTime startsAt;
  XFile? selectedImage; bool saving = false; bool uploading = false;
  @override void initState() { super.initState(); final e = widget.event;
    title = TextEditingController(text: (e['title'] ?? '').toString()); description = TextEditingController(text: (e['description'] ?? '').toString());
    category = TextEditingController(text: (e['category'] ?? '').toString()); venue = TextEditingController(text: (e['venue_name'] ?? '').toString());
    address = TextEditingController(text: (e['address'] ?? '').toString()); city = TextEditingController(text: (e['city'] ?? '').toString());
    stateCode = TextEditingController(text: (e['state_code'] ?? '').toString()); imageUrl = TextEditingController(text: (e['image_url'] ?? '').toString());
    startsAt = DateTime.tryParse((e['starts_at'] ?? '').toString())?.toLocal() ?? DateTime.now().add(const Duration(days: 7));
  }
  @override void dispose() { title.dispose(); description.dispose(); category.dispose(); venue.dispose(); address.dispose(); city.dispose(); stateCode.dispose(); imageUrl.dispose(); super.dispose(); }
  Future<void> _pickImage() async {
    try { final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 86, maxWidth: 1800);
      if (file != null && mounted) setState(() => selectedImage = file);
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível selecionar a imagem: $e'))); }
  }
  Future<void> _pickDate() async {
    final now = DateTime.now(); final date = await showDatePicker(context: context, initialDate: startsAt.isBefore(now) ? now : startsAt, firstDate: DateTime(now.year, now.month, now.day), lastDate: DateTime(now.year + 5));
    if (date == null || !mounted) return; final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(startsAt));
    if (time != null) setState(() => startsAt = DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }
  Future<void> _save() async {
    if (!formKey.currentState!.validate()) return; setState(() { saving = true; uploading = selectedImage != null; });
    try {
      final client = Supabase.instance.client; var finalImageUrl = imageUrl.text.trim();
      if (selectedImage != null) {
        final file = selectedImage!; final bytes = await file.readAsBytes(); final ext = file.name.contains('.') ? file.name.split('.').last.toLowerCase() : 'jpg';
        final mime = ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
        final path = '${widget.event['id']}/cover_${DateTime.now().millisecondsSinceEpoch}.$ext';
        await client.storage.from('event-covers').uploadBinary(path, bytes, fileOptions: FileOptions(contentType: mime, upsert: true));
        finalImageUrl = client.storage.from('event-covers').getPublicUrl(path);
      }
      await client.from('events').update({
        'title': title.text.trim(), 'description': description.text.trim(), 'category': category.text.trim(),
        'venue_name': venue.text.trim(), 'address': address.text.trim().isEmpty ? null : address.text.trim(),
        'city': city.text.trim(), 'state_code': stateCode.text.trim().toUpperCase(),
        'starts_at': startsAt.toUtc().toIso8601String(), 'image_url': finalImageUrl.isEmpty ? null : finalImageUrl,
      }).eq('id', widget.event['id'].toString()).eq('organizer_id', widget.organizerId);
      if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Dados do evento atualizados.'))); Navigator.pop(context, true);
    } on StorageException catch (e) {
      if (mounted) {
        final message = e.statusCode == '404' || e.message.toLowerCase().contains('bucket not found')
            ? 'O armazenamento de fotos ainda não foi configurado no Supabase. Execute a migration 202701020004_event_cover_upload.sql e tente novamente.'
            : 'Falha ao enviar a foto: ' + e.message;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível salvar o evento: $e'))); }
    finally { if (mounted) setState(() { saving = false; uploading = false; }); }
  }
  Widget _field(TextEditingController c, String label, {int lines = 1, bool required = false}) => Padding(padding: const EdgeInsets.only(bottom: 11), child: TextFormField(controller: c, maxLines: lines, validator: required ? (v) => v == null || v.trim().isEmpty ? 'Campo obrigatório' : null : null, decoration: InputDecoration(labelText: label, filled: true, fillColor: panel, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)))));
  @override Widget build(BuildContext context) {
    final currentImage = selectedImage;
    return Scaffold(appBar: AppBar(title: const Text('Editar evento'), backgroundColor: ink),
      body: Form(key: formKey, child: ListView(padding: const EdgeInsets.all(18), children: [
        if (currentImage != null) ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.file(File(currentImage.path), height: 180, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox(height: 100, child: Center(child: Icon(Icons.image_outlined)))))
        else if (imageUrl.text.startsWith('https://')) ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.network(imageUrl.text, height: 180, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox(height: 100, child: Center(child: Icon(Icons.broken_image_outlined)))))
        else Container(height: 120, decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14)), child: const Icon(Icons.image_outlined, size: 36, color: muted)),
        const SizedBox(height: 10), OutlinedButton.icon(onPressed: saving ? null : _pickImage, icon: const Icon(Icons.photo_library_outlined), label: const Text('Escolher foto da galeria')),
        _field(title, 'Nome do evento', required: true), _field(description, 'Descrição', lines: 4), _field(category, 'Categoria', required: true),
        _field(venue, 'Local / espaço', required: true), _field(address, 'Endereço'), _field(city, 'Cidade', required: true), _field(stateCode, 'UF', required: true),
        OutlinedButton.icon(onPressed: saving ? null : _pickDate, icon: const Icon(Icons.calendar_month_rounded), label: Text('Data: ${startsAt.day.toString().padLeft(2, '0')}/${startsAt.month.toString().padLeft(2, '0')}/${startsAt.year} ${startsAt.hour.toString().padLeft(2, '0')}:${startsAt.minute.toString().padLeft(2, '0')}')),
        _field(imageUrl, 'URL da imagem (opcional)'),
        const SizedBox(height: 8), FilledButton.icon(onPressed: saving ? null : _save, icon: const Icon(Icons.save_rounded), label: Text(saving ? (uploading ? 'Enviando foto...' : 'Salvando...') : 'Salvar alterações'), style: FilledButton.styleFrom(backgroundColor: electric, minimumSize: const Size.fromHeight(50))),
      ])),
    );
  }
}
class ProfileOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final VoidCallback? onTap;

  const ProfileOption({super.key, required this.icon, required this.title, this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(icon, color: const Color(0xFF80B7FF)),
      title: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      trailing: const Icon(Icons.chevron_right_rounded, color: muted),
      onTap: onTap ?? () {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Esta função será disponibilizada em uma próxima atualização.')),
        );
      },
    );
  }
}

class AuthenticationPage extends StatefulWidget {
  const AuthenticationPage({super.key});
  @override
  State<AuthenticationPage> createState() => _AuthenticationPageState();
}

class _AuthenticationPageState extends State<AuthenticationPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  final nameController = TextEditingController();
  bool creatingAccount = false;
  bool busy = false;
  bool obscurePassword = true;

  @override
  void dispose() {
    emailController.dispose(); passwordController.dispose(); nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = emailController.text.trim();
    final password = passwordController.text;
    if (email.isEmpty || password.length < 6 || (creatingAccount && nameController.text.trim().isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Informe os dados. A senha deve ter pelo menos 6 caracteres.')));
      return;
    }
    setState(() => busy = true);
    try {
      final auth = Supabase.instance.client.auth;
      if (creatingAccount) {
        final result = await auth.signUp(email: email, password: password,
          data: {'full_name': nameController.text.trim()});
        if (result.session == null) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Cadastro enviado. Confirme seu e-mail e depois entre na conta.')));
          setState(() => creatingAccount = false);
          return;
        }
      } else {
        await auth.signInWithPassword(email: email, password: password);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível concluir: $error')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Acesso BILEVO'), backgroundColor: ink),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(22, 28, 22, 30), children: [
        Container(width: 62, height: 62,
          decoration: BoxDecoration(color: electric.withValues(alpha: .16), borderRadius: BorderRadius.circular(18)),
          child: const Icon(Icons.confirmation_number_rounded, color: Color(0xFF78B4FF), size: 32)),
        const SizedBox(height: 22),
        Text(creatingAccount ? 'Crie sua conta' : 'Que bom ter você aqui',
          style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('Acesse seus recursos e acompanhe sua experiência.', style: TextStyle(color: muted, height: 1.5)),
        const SizedBox(height: 28),
        if (creatingAccount) ...[
          TextField(controller: nameController, textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Nome completo', prefixIcon: Icon(Icons.person_outline))),
          const SizedBox(height: 14),
        ],
        TextField(controller: emailController, keyboardType: TextInputType.emailAddress, autocorrect: false,
          decoration: const InputDecoration(labelText: 'E-mail', prefixIcon: Icon(Icons.email_outlined))),
        const SizedBox(height: 14),
        TextField(controller: passwordController, obscureText: obscurePassword,
          decoration: InputDecoration(labelText: 'Senha', prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(onPressed: () => setState(() => obscurePassword = !obscurePassword),
              icon: Icon(obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined)))),
        const SizedBox(height: 22),
        FilledButton(onPressed: busy ? null : _submit,
          style: FilledButton.styleFrom(backgroundColor: electric, minimumSize: const Size.fromHeight(52)),
          child: busy ? const SizedBox(width: 21, height: 21, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(creatingAccount ? 'Criar conta' : 'Entrar')),
        const SizedBox(height: 12),
        TextButton(onPressed: busy ? null : () => setState(() => creatingAccount = !creatingAccount),
          child: Text(creatingAccount ? 'Já tenho uma conta · Entrar' : 'Ainda não tenho conta · Cadastrar')),
      ])),
    );
  }
}

class AdminPanelPage extends StatefulWidget {
  const AdminPanelPage({super.key});
  @override
  State<AdminPanelPage> createState() => _AdminPanelPageState();
}

class _AdminPanelPageState extends State<AdminPanelPage> {
  bool loading = true;
  bool authorized = false;
  String? errorMessage;
  List<Map<String, dynamic>> pendingEvents = [];
  int pendingOrganizers = 0;
  List<Map<String, dynamic>> organizerQueue = [];
  List<Map<String, dynamic>> organizerEventQueue = [];
  int publishedEvents = 0;
  int publicDiscoveryCount = 0;
  int enabledSources = 0;
  List<Map<String, dynamic>> sources = [];
  List<Map<String, dynamic>> recentImportRuns = [];
  final Set<String> processing = {};
  bool syncingPublicAgenda = false;
  bool importingTicketmaster = false;

  @override
  void initState() { super.initState(); _loadPendingEvents(); }

  Future<void> _loadPendingEvents() async {
    if (!supabaseConfigured) return;
    setState(() { loading = true; errorMessage = null; });
    try {
      final client = Supabase.instance.client;
      final current = client.auth.currentUser;
      if (current == null) {
        authorized = false; pendingEvents = [];
      } else {
        final profile = await client.from('profiles').select('role').eq('id', current.id).maybeSingle();
        authorized = profile?['role'] == 'admin';
        if (authorized) {
          final rows = await client.from('imported_events')
            .select('id, provider, provider_event_id, name, description, image_url, source_url, venue_name, city, state_code, starts_at, review_status, imported_at')
            .eq('review_status', 'pending').order('imported_at', ascending: false);
          pendingEvents = List<Map<String, dynamic>>.from(rows);
          final organizerRows = await client.from('organizers')
            .select('id, legal_name, display_name, contact_email, verification_status, created_at')
            .eq('verification_status', 'pending').order('created_at', ascending: false);
          organizerQueue = List<Map<String, dynamic>>.from(organizerRows);
          pendingOrganizers = organizerQueue.length;
          final organizerEventRows = await client.from('events')
            .select('id, organizer_id, title, description, category, venue_name, city, state_code, starts_at, terms_url, created_at')
            .eq('status', 'pending_review').order('created_at', ascending: false);
          organizerEventQueue = List<Map<String, dynamic>>.from(organizerEventRows);
          final publishedRows = await client.from('events').select('id').eq('status', 'published');
          publishedEvents = publishedRows.length;
          final discoveryRows = await client.from('public_event_discoveries').select('id').eq('active', true);
          publicDiscoveryCount = discoveryRows.length;
          final sourceRows = await client.from('event_sources')
            .select('id, name, source_type, feed_url, city, state_code, enabled, requires_review, last_synced_at, last_sync_status')
            .order('created_at', ascending: false);
          sources = List<Map<String, dynamic>>.from(sourceRows);
          enabledSources = sources.where((source) => source['enabled'] == true).length;
          final runRows = await client.from('event_import_runs')
            .select('id, status, items_seen, items_added, items_updated, error_message, started_at, finished_at')
            .order('started_at', ascending: false).limit(5);
          recentImportRuns = List<Map<String, dynamic>>.from(runRows);
        } else { pendingEvents = []; organizerQueue = []; pendingOrganizers = 0; publishedEvents = 0; publicDiscoveryCount = 0; enabledSources = 0; sources = []; recentImportRuns = []; organizerEventQueue = []; }
      }
    } catch (error) { errorMessage = error.toString(); }
    finally { if (mounted) setState(() => loading = false); }
  }

  Future<void> _toggleSource(Map<String, dynamic> source, bool enabled) async {
    final id = source['id'].toString();
    setState(() => processing.add(id));
    try {
      await Supabase.instance.client.from('event_sources')
        .update({'enabled': enabled, 'updated_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(enabled ? 'Fonte ativada.' : 'Fonte desativada.')));
      await _loadPendingEvents();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível atualizar a fonte: $error')));
    } finally { if (mounted) setState(() => processing.remove(id)); }
  }

  Future<void> _runSourceImport(Map<String, dynamic> source) async {
    final id = source['id'].toString();
    setState(() => processing.add(id));
    try {
      final result = await Supabase.instance.client.functions.invoke(
        'import-event-sources',
        body: {'source_id': id},
      );
      final payload = result.data;
      if (result.status < 200 || result.status >= 300) {
        final message = payload is Map ? (payload['error'] ?? 'Falha na importação') : 'Falha na importação';
        throw Exception(message);
      }
      final added = payload is Map ? (payload['items_added'] ?? 0) : 0;
      final seen = payload is Map ? (payload['items_seen'] ?? 0) : 0;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Importação concluída: $added novo(s) registro(s), $seen item(ns) analisado(s).'),
      ));
      await _loadPendingEvents();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível importar: $error')),
      );
      await _loadPendingEvents();
    } finally {
      if (mounted) setState(() => processing.remove(id));
    }
  }

  Future<void> _syncPublicAgenda() async {
    if (syncingPublicAgenda) return;
    setState(() => syncingPublicAgenda = true);
    try {
      final result = await Supabase.instance.client.functions.invoke(
        'sync-mapa-cultura',
        body: const {},
      );
      final payload = result.data;
      if (result.status < 200 || result.status >= 300) {
        final message = payload is Map ? (payload['error'] ?? 'Falha na sincronização') : 'Falha na sincronização';
        throw Exception(message);
      }
      final seen = payload is Map ? (int.tryParse(payload['items_seen'].toString()) ?? 0) : 0;
      final saved = payload is Map ? (int.tryParse(payload['items_saved'].toString()) ?? 0) : 0;
      final diagnostics = payload is Map && payload['diagnostics'] is Map
          ? Map<String, dynamic>.from(payload['diagnostics'] as Map)
          : <String, dynamic>{};
      final occurrences = diagnostics['occurrences_seen'] ?? 0;
      final locations = diagnostics['location_matches'] ?? 0;
      final dates = diagnostics['date_matches'] ?? 0;
      final matching = payload is Map ? (payload['items_matching'] ?? 0) : 0;
      final dateSamples = diagnostics['date_samples'] is List
          ? diagnostics['date_samples'] as List
          : const [];
      final firstDateSample = dateSamples.isNotEmpty && dateSamples.first is Map
          ? Map<String, dynamic>.from(dateSamples.first as Map)
          : <String, dynamic>{};
      final rawStart = 'início: ${firstDateSample['starts_on'] ?? 'n/d'} / ${firstDateSample['starts_at'] ?? 'n/d'}';
      final rawFields = firstDateSample['occurrence_fields']?.toString() ?? 'campos indisponíveis';
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 25),
        content: Text('Mapa da Cultura: $seen eventos; $occurrences ocorrências; $locations em Manaus; $dates no período; $matching compatíveis; $saved salvos. Amostra: $rawStart. Campos: $rawFields'),
      ));
      await _loadPendingEvents();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(duration: const Duration(seconds: 12), content: Text('Falha na agenda pública: $error')),
      );
    } finally { if (mounted) setState(() => syncingPublicAgenda = false); }
  }

  Future<void> _addSource() async {
    final name = TextEditingController();
    final url = TextEditingController();
    final city = TextEditingController();
    final stateCode = TextEditingController();
    String sourceType = 'rss';
    bool requiresReview = true;
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialogState) =>
        AlertDialog(
          backgroundColor: panel,
          title: const Text('Adicionar fonte de eventos'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(controller: name, decoration: const InputDecoration(labelText: 'Nome da fonte'),
                validator: (value) => value == null || value.trim().isEmpty ? 'Informe o nome.' : null),
              const SizedBox(height: 10),
              TextFormField(controller: url, keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'URL do feed HTTPS'),
                validator: (value) {
                  final uri = Uri.tryParse((value ?? '').trim());
                  return uri == null || uri.scheme != 'https' || uri.host.isEmpty
                    ? 'Informe uma URL HTTPS válida.' : null;
                }),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: sourceType,
                decoration: const InputDecoration(labelText: 'Formato da fonte'),
                items: const [
                  DropdownMenuItem(value: 'rss', child: Text('RSS')),
                  DropdownMenuItem(value: 'atom', child: Text('Atom')),
                  DropdownMenuItem(value: 'json_api', child: Text('API JSON')),
                  DropdownMenuItem(value: 'manual', child: Text('Manual')),
                ],
                onChanged: (value) => setDialogState(() => sourceType = value ?? 'rss')),
              const SizedBox(height: 10),
              TextFormField(controller: city, decoration: const InputDecoration(labelText: 'Cidade (opcional)')),
              TextFormField(controller: stateCode, textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'UF (opcional)')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: requiresReview,
                onChanged: (value) => setDialogState(() => requiresReview = value),
                title: const Text('Exigir revisão manual'),
                subtitle: const Text('Recomendado para toda fonte nova.', style: TextStyle(color: muted, fontSize: 11))),
            ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(dialogContext, true);
            }, child: const Text('Salvar fonte')),
          ],
        )),
    );
    if (result == true) {
      try {
        await Supabase.instance.client.from('event_sources').insert({
          'name': name.text.trim(),
          'feed_url': url.text.trim(),
          'source_type': sourceType,
          'city': city.text.trim().isEmpty ? null : city.text.trim(),
          'state_code': stateCode.text.trim().isEmpty ? null : stateCode.text.trim().toUpperCase(),
          'enabled': false,
          'requires_review': requiresReview,
          'created_by': Supabase.instance.client.auth.currentUser?.id,
        });
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fonte cadastrada e mantida desativada até a validação.')));
        await _loadPendingEvents();
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Falha ao cadastrar fonte: $error')));
      }
    }
    name.dispose(); url.dispose(); city.dispose(); stateCode.dispose();
  }

  Future<void> _reviewOrganizer(Map<String, dynamic> organizer, String decision) async {
    final id = organizer['id'].toString();
    setState(() => processing.add(id));
    try {
      await Supabase.instance.client.from('organizers')
        .update({'verification_status': decision}).eq('id', id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(decision == 'approved' ? 'Cadastro do organizador aprovado.' : 'Cadastro do organizador rejeitado.')));
      await _loadPendingEvents();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Falha ao revisar organizador: $error')));
    } finally { if (mounted) setState(() => processing.remove(id)); }
  }

  Future<void> _publishOrganizerEvent(Map<String, dynamic> event) async {
    final proof = TextEditingController(text: (event['terms_url'] ?? '').toString());
    final reference = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Validar publicação'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Confirme a URL oficial que comprova a autorização do evento. Só publique após conferir a fonte.', style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 12),
          TextField(controller: proof, keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'URL oficial / autorização')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          FilledButton(onPressed: () {
            final value = proof.text.trim();
            if (value.startsWith('https://')) Navigator.pop(dialogContext, value);
          }, child: const Text('Confirmar')),
        ],
      ),
    );
    proof.dispose();
    if (reference == null) return;
    final id = event['id'].toString();
    setState(() => processing.add(id));
    try {
      await Supabase.instance.client.from('events').update({
        'status': 'published',
        'authorization_reference': reference,
        'authorization_confirmed_at': DateTime.now().toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Evento publicado na agenda BILEVO.')));
      await _loadPendingEvents();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível publicar: $error')));
    } finally { if (mounted) setState(() => processing.remove(id)); }
  }

  Future<void> _rejectOrganizerEvent(Map<String, dynamic> event) async {
    final id = event['id'].toString();
    setState(() => processing.add(id));
    try {
      await Supabase.instance.client.from('events').update({'status': 'rejected'}).eq('id', id);
      await _loadPendingEvents();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Falha ao rejeitar evento: $error')));
    } finally { if (mounted) setState(() => processing.remove(id)); }
  }

  Widget _buildOrganizerEventCard(Map<String, dynamic> event) {
    final id = event['id'].toString();
    final busy = processing.contains(id);
    final date = DateTime.tryParse((event['starts_at'] ?? '').toString())?.toLocal().toString() ?? 'Data indisponível';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(15), border: Border.all(color: Colors.white.withValues(alpha: .06))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text((event['title'] ?? 'Evento').toString(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        const SizedBox(height: 5),
        Text('${event['venue_name']} · ${event['city']}/${event['state_code']}', style: const TextStyle(color: muted, fontSize: 11)),
        Text(date, style: const TextStyle(color: muted, fontSize: 11)),
        Text((event['terms_url'] ?? 'Sem URL oficial informada').toString(), style: const TextStyle(color: Color(0xFF80B7FF), fontSize: 10)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: busy ? null : () => _rejectOrganizerEvent(event), child: const Text('Rejeitar'))),
          const SizedBox(width: 8),
          Expanded(child: FilledButton(onPressed: busy ? null : () => _publishOrganizerEvent(event),
            style: FilledButton.styleFrom(backgroundColor: electric),
            child: Text(busy ? 'Aguarde...' : 'Validar e publicar'))),
        ]),
      ]),
    );
  }

  Future<void> _editEventImage(Map<String, dynamic> event) async {
    final controller = TextEditingController(text: (event['image_url'] ?? '').toString());
    final formKey = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text('Imagem do evento'),
        content: Form(
          key: formKey,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'URL HTTPS da imagem'),
              validator: (value) {
                final uri = Uri.tryParse((value ?? '').trim());
                if ((value ?? '').trim().isEmpty) return null;
                return uri == null || uri.scheme != 'https' || uri.host.isEmpty
                    ? 'Informe uma URL HTTPS válida.' : null;
              },
            ),
            const SizedBox(height: 8),
            const Text('Use uma arte própria ou uma imagem cuja utilização esteja autorizada. Deixe vazio para remover a imagem.',
              style: TextStyle(color: muted, fontSize: 11)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () {
            if (formKey.currentState!.validate()) Navigator.pop(dialogContext, true);
          }, child: const Text('Salvar imagem')),
        ],
      ),
    );
    if (saved != true) { controller.dispose(); return; }
    final id = event['id'].toString();
    setState(() => processing.add(id));
    try {
      final value = controller.text.trim();
      await Supabase.instance.client.from('imported_events')
        .update({'image_url': value.isEmpty ? null : value}).eq('id', id);
      event['image_url'] = value.isEmpty ? null : value;
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Imagem do evento atualizada.')),
        );
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível salvar a imagem: $error')),
      );
    } finally {
      controller.dispose();
      if (mounted) setState(() => processing.remove(id));
    }
  }

  Future<void> _reviewEvent(Map<String, dynamic> event, String decision) async {
    final id = event['id'].toString();
    setState(() => processing.add(id));
    try {
      final client = Supabase.instance.client;
      await client.from('imported_events').update({
        'review_status': decision,
        'reviewed_by': client.auth.currentUser!.id,
        'reviewed_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', id);
      if (decision == 'approved') {
        final cityRaw = (event['city'] ?? '').toString().trim();
        const cityStates = <String, String>{
          'manaus': 'Manaus|AM', 'brasília': 'Brasília|DF', 'brasilia': 'Brasília|DF',
          'são paulo': 'São Paulo|SP', 'sao paulo': 'São Paulo|SP',
          'rio de janeiro': 'Rio de Janeiro|RJ', 'belo horizonte': 'Belo Horizonte|MG',
          'fortaleza': 'Fortaleza|CE', 'recife': 'Recife|PE', 'salvador': 'Salvador|BA',
          'curitiba': 'Curitiba|PR', 'porto alegre': 'Porto Alegre|RS',
        };
        final cityInfo = cityStates[cityRaw.toLowerCase()]?.split('|');
        final cityName = cityInfo == null ? '' : cityInfo[0];
        final startsRaw = event['starts_at']?.toString();
        final starts = startsRaw == null ? null : DateTime.tryParse(startsRaw);
        final state = cityInfo == null ? '' : cityInfo[1];
        final sourceUrl = (event['source_url'] ?? '').toString();
        if (cityName.isNotEmpty && starts != null && sourceUrl.startsWith('https://')) {
          final dateLabel = DateTime.parse(starts.toUtc().toIso8601String()).toLocal().toString();
          await client.from('public_event_discoveries').upsert({
            'source_key': '${event['provider']}-${event['provider_event_id']}',
            'source_name': (event['provider'] ?? 'Fonte externa').toString(),
            'source_url': sourceUrl,
            'ticket_url': sourceUrl,
            'title': (event['name'] ?? 'Evento').toString(),
            'description': (event['description'] ?? 'Consulte a fonte oficial para detalhes.').toString(),
            'category': (event['category'] ?? 'EVENTO').toString(),
            'venue_name': (event['venue_name'] ?? 'Local a confirmar').toString(),
            'city': cityName,
            'state_code': state,
            'starts_at': starts.toUtc().toIso8601String(),
            'date_label': dateLabel,
            'entry_type': 'unknown',
            'ticket_status': 'unverified',
            'ticket_note': 'Evento importado para agenda informativa. Preço, classificação etária e disponibilidade devem ser confirmados na fonte original.',
            'active': true,
            'last_verified_at': DateTime.now().toUtc().toIso8601String(),
          }, onConflict: 'source_key');
        }
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(decision == 'approved' ? 'Registro revisado; se tinha cidade e data compatíveis, entrou na agenda pública.' : 'Registro rejeitado.')));
      await _loadPendingEvents();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Falha ao revisar: $error')));
    } finally { if (mounted) setState(() => processing.remove(id)); }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Painel administrativo'), backgroundColor: ink),
      body: loading ? const Center(child: CircularProgressIndicator())
        : !authorized ? const Center(child: Padding(padding: EdgeInsets.all(28),
            child: Text('Acesso restrito. Esta conta não possui permissão de administrador.',
              textAlign: TextAlign.center, style: TextStyle(color: muted))))
        : RefreshIndicator(onRefresh: _loadPendingEvents, child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Container(padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF153D83), Color(0xFF1765C9)]),
                  borderRadius: BorderRadius.circular(18)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('CENTRAL DE CONTROLE', style: TextStyle(fontSize: 10, letterSpacing: 1.8,
                    fontWeight: FontWeight.bold, color: Color(0xFFB9D7FF))),
                  const SizedBox(height: 8),
                  const Text('Revisão de eventos', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 5),
                  Text(pendingEvents.length.toString() + ' evento(s) aguardando revisão',
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  const SizedBox(height: 14),
                  Wrap(spacing: 9, runSpacing: 9, children: [
                    _adminMetric('Organizadores pendentes', pendingOrganizers, Icons.business_outlined),
                    _adminMetric('Eventos publicados', publishedEvents, Icons.event_available_outlined),
                    _adminMetric('Na agenda pública', publicDiscoveryCount, Icons.public_rounded),
                    _adminMetric('Fontes ativas', enabledSources, Icons.rss_feed_rounded),
                    _adminMetric('Eventos para revisar', pendingEvents.length, Icons.fact_check_outlined),
                  ]),
                ])),
              const SizedBox(height: 22),
              Row(children: [
                const Expanded(child: SectionHeading(title: 'Fontes de importação')),
                FilledButton.icon(
                  onPressed: _addSource,
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Adicionar'),
                  style: FilledButton.styleFrom(backgroundColor: electric)),
              ]),
              const SizedBox(height: 8),
              const Text('Feeds RSS/Atom e APIs JSON compatíveis são importados para revisão. Fontes manuais não fazem coleta automática. A agenda pública aparece no contador acima e na área Explorar.', style: TextStyle(color: muted, fontSize: 11, height: 1.45)),
              const SizedBox(height: 8),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: syncingPublicAgenda ? null : _syncPublicAgenda,
                icon: syncingPublicAgenda
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.public_rounded),
                label: Text(syncingPublicAgenda ? 'Atualizando agenda pública...' : 'Buscar eventos públicos de Manaus'),
              )),
              const SizedBox(height: 8),
              const Text('Consulta a API pública do Mapa da Cultura, sem chave Ticketmaster. Os resultados são informativos, sujeitos à cobertura da fonte e não representam estoque ou venda de ingressos.', style: TextStyle(color: muted, fontSize: 11, height: 1.45)),
              const SizedBox(height: 12),
              if (sources.isEmpty)
                const Text('Nenhuma fonte cadastrada. Adicione um feed público e confiável.',
                  style: TextStyle(color: muted, fontSize: 12))
              else
                ...sources.map(_buildSourceCard),
              const SizedBox(height: 12),
              const Text('As fontes novas começam desativadas. A ativação apenas habilita a fonte para um serviço de importação no servidor; não executa a coleta pelo aplicativo.',
                style: TextStyle(color: muted, fontSize: 11, height: 1.5)),
              const SizedBox(height: 18),
              const SectionHeading(title: 'Últimas execuções de importação'),
              const SizedBox(height: 8),
              if (recentImportRuns.isEmpty)
                const Text('Nenhuma execução registrada até agora.',
                  style: TextStyle(color: muted, fontSize: 12))
              else
                ...recentImportRuns.map(_buildImportRunCard),
              const SizedBox(height: 22),
              const SectionHeading(title: 'Organizadores aguardando análise'),
              const SizedBox(height: 10),
              if (organizerQueue.isEmpty)
                const Text('Nenhum cadastro de organizador pendente.', style: TextStyle(color: muted, fontSize: 12))
              else
                ...organizerQueue.map(_buildOrganizerCard),
              const SizedBox(height: 22),
              const SectionHeading(title: 'Eventos enviados por organizadores'),
              const SizedBox(height: 10),
              if (organizerEventQueue.isEmpty)
                const Text('Nenhum evento próprio aguardando revisão.', style: TextStyle(color: muted, fontSize: 12))
              else
                ...organizerEventQueue.map(_buildOrganizerEventCard),
              const SizedBox(height: 22),
              const SectionHeading(title: 'Eventos importados aguardando revisão'),
              const SizedBox(height: 10),
              if (errorMessage != null)
                Text('Erro ao carregar: $errorMessage', style: const TextStyle(color: Colors.redAccent))
              else if (pendingEvents.isEmpty)
                const Padding(padding: EdgeInsets.only(top: 55),
                  child: Column(children: [
                    Icon(Icons.task_alt_rounded, color: Color(0xFF70AEFF), size: 48),
                    SizedBox(height: 12),
                    Text('Tudo em dia', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    SizedBox(height: 6),
                    Text('Não há eventos importados aguardando revisão.', textAlign: TextAlign.center,
                      style: TextStyle(color: muted, fontSize: 12)),
                  ]))
              else
                ...pendingEvents.map(_buildEventCard),
              const SizedBox(height: 22),
              const Text('Aprovar aqui não publica o evento nem autoriza venda. A publicação exige autorização documentada e uma etapa própria de validação.',
                style: TextStyle(color: muted, fontSize: 11, height: 1.5)),
            ],
          )),
    );
  }

  Widget _adminMetric(String label, int value, IconData icon) {
    return Container(
      width: 155,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.white.withValues(alpha: .06))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: const Color(0xFF80B7FF), size: 19),
        const SizedBox(height: 9),
        Text(value.toString(), style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text(label, style: const TextStyle(color: muted, fontSize: 10)),
      ]),
    );
  }

  Widget _buildSourceCard(Map<String, dynamic> source) {
    final id = source['id'].toString();
    final busy = processing.contains(id);
    final enabled = source['enabled'] == true;
    final place = [source['city'], source['state_code']]
      .where((value) => value != null && value.toString().isNotEmpty).join(' / ');
    final lastSync = source['last_synced_at'] == null
      ? 'Ainda não sincronizada'
      : DateTime.tryParse(source['last_synced_at'].toString())?.toLocal().toString() ?? 'Data indisponível';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.white.withValues(alpha: .06))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text((source['name'] ?? 'Fonte').toString(),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
          Text(enabled ? 'ATIVA' : 'DESATIVADA',
            style: TextStyle(color: enabled ? const Color(0xFF70D6A0) : muted,
              fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 1)),
        ]),
        const SizedBox(height: 5),
        Text(source['source_type'].toString() + ' · ' + place,
          style: const TextStyle(color: muted, fontSize: 11)),
        const SizedBox(height: 5),
        Text((source['feed_url'] ?? '').toString(), maxLines: 2,
          overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF80B7FF), fontSize: 10)),
        const SizedBox(height: 5),
        Text('Última sincronização: ' + lastSync,
          style: const TextStyle(color: muted, fontSize: 10)),
        Text('Revisão manual: ' + (source['requires_review'] == true ? 'obrigatória' : 'não exigida'),
          style: const TextStyle(color: muted, fontSize: 10)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: enabled,
          onChanged: busy ? null : (value) => _toggleSource(source, value),
          title: const Text('Fonte habilitada', style: TextStyle(fontSize: 12)),
          subtitle: const Text('Feeds habilitados podem ser importados para revisão.',
            style: TextStyle(color: muted, fontSize: 10)),
        ),
        if (enabled && source['source_type'] != 'manual')
          SizedBox(width: double.infinity, child: OutlinedButton.icon(
            onPressed: busy ? null : () => _runSourceImport(source),
            icon: busy
              ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.sync_rounded, size: 17),
            label: const Text('Importar agora'),
          )),
      ]),
    );
  }

  Widget _buildImportRunCard(Map<String, dynamic> run) {
    final status = (run['status'] ?? 'desconhecido').toString();
    final failed = status == 'failed';
    final started = DateTime.tryParse((run['started_at'] ?? '').toString())?.toLocal().toString()
      ?? 'Data indisponível';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(13)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(failed ? Icons.error_outline : Icons.history_rounded,
            color: failed ? Colors.orangeAccent : const Color(0xFF80B7FF), size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(status.toUpperCase(),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
          Text(started, style: const TextStyle(color: muted, fontSize: 9)),
        ]),
        const SizedBox(height: 6),
        Text('Vistos: ' + run['items_seen'].toString() + ' · Novos: ' +
          run['items_added'].toString() + ' · Atualizados: ' + run['items_updated'].toString(),
          style: const TextStyle(color: muted, fontSize: 10)),
        if ((run['error_message'] ?? '').toString().isNotEmpty)
          Text(run['error_message'].toString(), maxLines: 2, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.orangeAccent, fontSize: 10)),
      ]),
    );
  }

  Widget _buildOrganizerCard(Map<String, dynamic> organizer) {
    final id = organizer['id'].toString();
    final busy = processing.contains(id);
    return Container(
      margin: const EdgeInsets.only(bottom: 11),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.white.withValues(alpha: .06))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text((organizer['display_name'] ?? organizer['legal_name'] ?? 'Organizador').toString(),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
        const SizedBox(height: 5),
        Text((organizer['legal_name'] ?? '').toString(), style: const TextStyle(color: muted, fontSize: 11)),
        Text((organizer['contact_email'] ?? '').toString(), style: const TextStyle(color: muted, fontSize: 11)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: busy ? null : () => _reviewOrganizer(organizer, 'rejected'),
            child: const Text('Rejeitar'))),
          const SizedBox(width: 9),
          Expanded(child: FilledButton(onPressed: busy ? null : () => _reviewOrganizer(organizer, 'approved'),
            style: FilledButton.styleFrom(backgroundColor: electric),
            child: const Text('Aprovar cadastro'))),
        ]),
      ]),
    );
  }

  Widget _buildEventCard(Map<String, dynamic> event) {
    final id = event['id'].toString();
    final busy = processing.contains(id);
    final place = [event['city'], event['state_code']].where((v) => v != null && v.toString().isNotEmpty).join(' / ');
    final date = event['starts_at'] == null ? 'Data não informada'
      : DateTime.tryParse(event['starts_at'].toString())?.toLocal().toString() ?? 'Data não informada';
    return Container(margin: const EdgeInsets.only(bottom: 13), padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(17),
        border: Border.all(color: Colors.white.withValues(alpha: .06))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if ((event['image_url'] ?? '').toString().startsWith('https://')) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              event['image_url'].toString(),
              width: double.infinity,
              height: 180,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                height: 100, color: panel2,
                alignment: Alignment.center,
                child: const Text('Não foi possível carregar a imagem', style: TextStyle(color: muted, fontSize: 11)),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ] else ...[
          Container(
            height: 92, width: double.infinity,
            decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(12)),
            child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.image_outlined, color: muted, size: 28),
              SizedBox(height: 5),
              Text('Evento sem imagem', style: TextStyle(color: muted, fontSize: 11)),
            ]),
          ),
          const SizedBox(height: 10),
        ],
        Text((event['provider'] ?? 'Fonte').toString().toUpperCase(),
          style: const TextStyle(color: Color(0xFF79B5FF), fontSize: 9, letterSpacing: 1.4, fontWeight: FontWeight.bold)),
        const SizedBox(height: 7),
        Text((event['name'] ?? 'Evento sem nome').toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 7),
        Text('$place · $date', style: const TextStyle(color: muted, fontSize: 11)),
        if ((event['description'] ?? '').toString().isNotEmpty) ...[
          const SizedBox(height: 9),
          Text(event['description'].toString(), maxLines: 4, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: muted, fontSize: 11, height: 1.4)),
        ],
        if ((event['source_url'] ?? '').toString().isNotEmpty)
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: () async {
              final uri = Uri.tryParse(event['source_url'].toString());
              if (uri != null && await canLaunchUrl(uri)) await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 15), label: const Text('Abrir fonte'))),
        const SizedBox(height: 5),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: busy ? null : () => _editEventImage(event),
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 17),
          label: Text((event['image_url'] ?? '').toString().isEmpty ? 'Adicionar imagem' : 'Alterar imagem'),
        )),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: busy ? null : () => _reviewEvent(event, 'rejected'),
            child: const Text('Rejeitar'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton(onPressed: busy ? null : () => _reviewEvent(event, 'approved'),
            style: FilledButton.styleFrom(backgroundColor: electric),
            child: busy ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Aprovar registro'))),
        ]),
      ]));
  }
}

class EventDetailsPage extends StatefulWidget {
 const EventDetailsPage({required this.event,super.key});
 final EventItem event;
 @override
 State<EventDetailsPage> createState() => _EventDetailsPageState();
}

class _EventDetailsPageState extends State<EventDetailsPage> {
 bool favoriteLoading = true;
 bool isFavorite = false;
 EventItem get event => widget.event;

 @override
 void initState() {
  super.initState();
  _loadFavorite();
 }

 Future<void> _loadFavorite() async {
  final user = Supabase.instance.client.auth.currentUser;
  if (user == null || (!event.isBilevo && event.sourceUrl.isEmpty)) {
   if (mounted) setState(() => favoriteLoading = false);
   return;
  }
  try {
   var query = Supabase.instance.client.from('event_favorites').select('id').eq('user_id', user.id);
   query = event.isBilevo ? query.eq('event_id', event.id!) : query.eq('source_url', event.sourceUrl);
   final row = await query.maybeSingle();
   if (mounted) setState(() { isFavorite = row != null; favoriteLoading = false; });
  } catch (_) {
   if (mounted) setState(() => favoriteLoading = false);
  }
 }

 Future<void> _toggleFavorite() async {
  final user = Supabase.instance.client.auth.currentUser;
  if (user == null) {
   ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Entre na sua conta para salvar favoritos.')));
   return;
  }
  if (!event.isBilevo && event.sourceUrl.isEmpty) {
   ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Este evento não possui um link de origem para ser salvo.')));
   return;
  }
  setState(() => favoriteLoading = true);
  try {
   final client = Supabase.instance.client;
   if (isFavorite) {
    var query = client.from('event_favorites').delete().eq('user_id', user.id);
    query = event.isBilevo ? query.eq('event_id', event.id!) : query.eq('source_url', event.sourceUrl);
    await query;
    if (mounted) {
     setState(() { isFavorite = false; favoriteLoading = false; });
     ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Evento removido dos favoritos.')));
    }
   } else {
    await client.from('event_favorites').insert({
     'user_id': user.id,
     'event_id': event.isBilevo ? event.id : null,
     'source_url': event.isBilevo ? null : event.sourceUrl,
     'event_title': event.title,
     'city': event.city,
     'category': event.category,
     'date_label': event.date,
    });
    if (mounted) {
     setState(() { isFavorite = true; favoriteLoading = false; });
     ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Evento salvo nos favoritos.')));
    }
   }
  } catch (e) {
   if (mounted) {
    setState(() => favoriteLoading = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível atualizar favorito: $e')));
   }
  }
 }

 @override
 Widget build(BuildContext context) => Scaffold(
  backgroundColor: ink,
  body: CustomScrollView(slivers:[
   SliverAppBar(
    expandedHeight:250,
    pinned:true,
    backgroundColor:ink,
    actions:[
     IconButton(
      tooltip:isFavorite?'Remover dos favoritos':'Salvar nos favoritos',
      onPressed:favoriteLoading?null:_toggleFavorite,
      icon:Icon(isFavorite?Icons.favorite_rounded:Icons.favorite_border_rounded,
       color:isFavorite?const Color(0xFFFF6D91):Colors.white),
     ),
    ],
    flexibleSpace:FlexibleSpaceBar(background:Container(
     decoration:BoxDecoration(gradient:LinearGradient(colors:event.colors,begin:Alignment.topLeft,end:Alignment.bottomRight)),
     child:Stack(children:[
      if(event.imageUrl!=null&&event.imageUrl!.startsWith('https://'))
       Positioned.fill(child:Image.network(event.imageUrl!,fit:BoxFit.cover,
        errorBuilder:(_,__,___)=>const SizedBox.shrink())),
      Positioned.fill(child:DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(
       begin:Alignment.topCenter,end:Alignment.bottomCenter,
       colors:[Colors.black.withValues(alpha:.24),Colors.black.withValues(alpha:.78)])))),
      Positioned(right:-20,top:30,child:Icon(event.icon,size:230,color:Colors.white.withValues(alpha:.1))),
      Positioned(left:22,bottom:28,right:20,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
       Text(event.category,style:const TextStyle(letterSpacing:2,fontWeight:FontWeight.bold,fontSize:11)),
       const SizedBox(height:8),
       Text(event.title,style:const TextStyle(fontSize:28,fontWeight:FontWeight.w900)),
      ])),
     ]),
    )),
   ),
   SliverPadding(padding:const EdgeInsets.all(22),sliver:SliverToBoxAdapter(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(event.date),const SizedBox(height:8),Text(event.city,style:const TextStyle(color:muted)),const SizedBox(height:22),
    const Text('Sobre o evento',style:TextStyle(fontSize:19,fontWeight:FontWeight.bold)),
    const SizedBox(height:8),Text(event.description,style:const TextStyle(color:muted,height:1.5)),
    const SizedBox(height:24),
    if(event.isBilevo&&event.id!=null)
     SizedBox(width:double.infinity,height:52,child:FilledButton.icon(
      onPressed:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>TicketingPage(eventId:event.id!,eventTitle:event.title))),
      icon:const Icon(Icons.confirmation_number_rounded),label:const Text('Ver lotes e comprar ingressos'),
      style:FilledButton.styleFrom(backgroundColor:electric)))
    else ...[
     const Text('Ingressos',style:TextStyle(fontSize:19,fontWeight:FontWeight.bold)),
     const SizedBox(height:8),
     Text(event.ticketNote,style:const TextStyle(color:muted,fontSize:12)),
     OutlinedButton.icon(
      onPressed:event.sourceUrl.isEmpty?null:()async{
       final u=Uri.tryParse(event.sourceUrl);
       if(u!=null&&await canLaunchUrl(u))await launchUrl(u,mode:LaunchMode.externalApplication);
      },
      icon:const Icon(Icons.open_in_new),label:const Text('Consultar fonte do evento')),
    ],
    const SizedBox(height:20),Text('Fonte: ${event.sourceName}',style:const TextStyle(color:muted,fontSize:11)),
   ]))),
  ]),
 );
}

class FavoriteEventsPage extends StatefulWidget {
 const FavoriteEventsPage({super.key});
 @override
 State<FavoriteEventsPage> createState() => _FavoriteEventsPageState();
}

class _FavoriteEventsPageState extends State<FavoriteEventsPage> {
 bool loading = true;
 String? error;
 List<Map<String,dynamic>> favorites = [];

 @override
 void initState() { super.initState(); _load(); }

 Future<void> _load() async {
  try {
   final client = Supabase.instance.client;
   final user = client.auth.currentUser;
   if (user == null) throw Exception('Entre na sua conta para consultar favoritos.');
   final rows = await client.from('event_favorites')
    .select('id,event_id,source_url,event_title,city,category,date_label,events(id,title,description,category,image_url,venue_name,city,state_code,starts_at,terms_url,authorization_reference)')
    .eq('user_id',user.id).order('created_at',ascending:false);
   if (!mounted || client.auth.currentUser?.id != user.id) return;
   setState(() { favorites=List<Map<String,dynamic>>.from(rows); loading=false; });
  } catch(e) {
   if(!mounted)return;
   setState(() { error=e.toString(); loading=false; });
  }
 }

 Future<void> _remove(String id) async {
  try {
   final user=Supabase.instance.client.auth.currentUser;
   if(user==null)return;
   await Supabase.instance.client.from('event_favorites').delete().eq('id',id).eq('user_id',user.id);
   if(mounted)setState(()=>favorites.removeWhere((f)=>f['id'].toString()==id));
  } catch(e) {
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Não foi possível remover: $e')));
  }
 }

 EventItem _toEvent(Map<String,dynamic> favorite) {
  final raw=favorite['events'];
  final event=raw is Map?Map<String,dynamic>.from(raw):<String,dynamic>{};
  final isBilevo=event.isNotEmpty;
  String date=(favorite['date_label']??'Data a confirmar').toString();
  if(isBilevo && event['starts_at']!=null) {
   final starts=DateTime.tryParse(event['starts_at'].toString())?.toLocal();
   if(starts!=null)date='${starts.day.toString().padLeft(2,'0')}/${starts.month.toString().padLeft(2,'0')}/${starts.year} · ${starts.hour.toString().padLeft(2,'0')}:${starts.minute.toString().padLeft(2,'0')}';
  }
  return EventItem(
   id:isBilevo?event['id'].toString():null,
   imageUrl:isBilevo?(event['image_url']??'').toString():null,
   isBilevo:isBilevo,
   title:(isBilevo?event['title']:favorite['event_title']??'Evento').toString(),
   category:(isBilevo?event['category']:favorite['category']??'EVENTO').toString(),
   city:(isBilevo?[event['city'],event['state_code']].where((v)=>v!=null&&v.toString().isNotEmpty).join(', '):favorite['city']??'').toString(),
   date:date,
   price:'Consulte a fonte do evento',
   tag:isBilevo?'BILEVO':'FAVORITO',
   icon:Icons.favorite_rounded,
   colors:const [Color(0xFF173B86),Color(0xFF287BFF)],
   description:(isBilevo?event['description']:'Evento salvo nos seus favoritos.').toString(),
   sourceName:isBilevo?'Organizador BILEVO':'Fonte externa',
   sourceUrl:(isBilevo?event['terms_url']??event['authorization_reference']:favorite['source_url']??'').toString(),
   ticketNote:'Consulte as informações atualizadas na fonte do evento.',
  );
 }

 @override
 Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(title:const Text('Eventos favoritos')),
  body:loading?const Center(child:CircularProgressIndicator())
   :error!=null?Center(child:Padding(padding:const EdgeInsets.all(24),child:Text('Não foi possível carregar favoritos.\\n$error',textAlign:TextAlign.center)))
   :favorites.isEmpty?const Center(child:Padding(padding:EdgeInsets.all(26),child:Column(mainAxisSize:MainAxisSize.min,children:[
    Icon(Icons.favorite_border_rounded,size:52,color:Color(0xFF83B8FF)),
    SizedBox(height:14),
    Text('Sua lista está vazia.',style:TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
    SizedBox(height:6),
    Text('Toque no coração de um evento para salvá-lo aqui.',textAlign:TextAlign.center,style:TextStyle(color:muted,fontSize:12)),
   ])))
   :RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(16),children:[
    const Text('SALVOS POR VOCÊ',style:TextStyle(color:muted,fontSize:10,letterSpacing:2,fontWeight:FontWeight.bold)),
    const SizedBox(height:12),
    ...favorites.map((favorite){
     final event=_toEvent(favorite);
     return Dismissible(
      key:ValueKey(favorite['id']),
      direction:DismissDirection.endToStart,
      onDismissed:(_)=>_remove(favorite['id'].toString()),
      background:Container(alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:20),margin:const EdgeInsets.only(bottom:12),decoration:BoxDecoration(color:const Color(0xFF8B263B),borderRadius:BorderRadius.circular(17)),child:const Icon(Icons.delete_outline,color:Colors.white)),
      child:Padding(padding:const EdgeInsets.only(bottom:12),child:EventListCard(
       event:event,
       onTap:()=>Navigator.of(context).push(MaterialPageRoute(builder:(_)=>EventDetailsPage(event:event))),
      )),
     );
    }),
   ])),
 );
}



class NotificationsPage extends StatefulWidget {
 const NotificationsPage({super.key});
 @override
 State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
 bool loading=true;
 String? error;
 List<Map<String,dynamic>> notifications=[];

 @override
 void initState(){super.initState();_load();}

 Future<void> _load() async {
  try{
   final client=Supabase.instance.client;
   final user=client.auth.currentUser;
   if(user==null)throw Exception('Entre na sua conta para consultar notificações.');
   final rows=await client.from('notifications')
    .select('id,title,body,notification_type,reference_id,read_at,created_at')
    .eq('user_id',user.id).order('created_at',ascending:false).limit(100);
   if(!mounted||client.auth.currentUser?.id!=user.id)return;
   setState(()=>notifications=List<Map<String,dynamic>>.from(rows));
  }catch(e){
   if(mounted)setState(()=>error=e.toString());
  }finally{
   if(mounted)setState(()=>loading=false);
  }
 }

 Future<void> _markRead(String id) async {
  final user=Supabase.instance.client.auth.currentUser;
  if(user==null)return;
  try{
   final stamp=DateTime.now().toUtc().toIso8601String();
   await Supabase.instance.client.from('notifications').update({'read_at':stamp})
    .eq('id',id).eq('user_id',user.id);
   if(mounted)setState((){
    final index=notifications.indexWhere((n)=>n['id'].toString()==id);
    if(index>=0)notifications[index]['read_at']=stamp;
   });
  }catch(e){
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Não foi possível marcar como lida: $e')));
  }
 }

 @override
 Widget build(BuildContext context){
  final unread=notifications.where((n)=>n['read_at']==null).length;
  return Scaffold(
   appBar:AppBar(title:const Text('Notificações'),actions:[
    if(unread>0)Padding(
     padding:const EdgeInsets.only(right:14),
     child:Center(child:Text('$unread não lida(s)',style:const TextStyle(color:Color(0xFF83B8FF),fontSize:11))),
    ),
   ]),
   body:loading?const Center(child:CircularProgressIndicator())
    :error!=null?Center(child:Padding(padding:const EdgeInsets.all(24),child:Column(
      mainAxisSize:MainAxisSize.min,children:[
       const Icon(Icons.notifications_off_outlined,size:44,color:Color(0xFF9AA8BD)),
       const SizedBox(height:12),
       const Text('Não foi possível carregar notificações.',textAlign:TextAlign.center),
       const SizedBox(height:8),
       Text(error!,textAlign:TextAlign.center,style:const TextStyle(color:Color(0xFF9AA8BD),fontSize:11)),
       const SizedBox(height:14),
       FilledButton(onPressed:(){setState((){loading=true;error=null;});_load();},child:const Text('Tentar novamente')),
      ],
     )))
    :notifications.isEmpty?const Center(child:Padding(padding:EdgeInsets.all(28),child:Column(
      mainAxisSize:MainAxisSize.min,children:[
       Icon(Icons.notifications_none_rounded,size:54,color:Color(0xFF83B8FF)),
       SizedBox(height:14),
       Text('Tudo tranquilo por aqui.',style:TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
       SizedBox(height:6),
       Text('Avisos sobre pagamentos, ingressos e pedidos aparecerão nesta tela.',
        textAlign:TextAlign.center,style:TextStyle(color:Color(0xFF9AA8BD),fontSize:12)),
      ],
     )))
    :RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(16),children:[
      ...notifications.map((n){
       final read=n['read_at']!=null;
       final created=DateTime.tryParse((n['created_at']??'').toString())?.toLocal();
       final date=created==null?'':'${created.day.toString().padLeft(2,'0')}/${created.month.toString().padLeft(2,'0')}/${created.year} · ${created.hour.toString().padLeft(2,'0')}:${created.minute.toString().padLeft(2,'0')}';
       final type=(n['notification_type']??'').toString();
       final icon=type=='order_paid'?Icons.check_circle_rounded:type=='order_refunded'?Icons.currency_exchange_rounded:type=='order_cancelled'?Icons.info_outline_rounded:Icons.notifications_active_rounded;
       return InkWell(
        onTap:read?null:()=>_markRead(n['id'].toString()),
        borderRadius:BorderRadius.circular(16),
        child:Container(
         margin:const EdgeInsets.only(bottom:10),
         padding:const EdgeInsets.all(15),
         decoration:BoxDecoration(
          color:const Color(0xFF111827),
          borderRadius:BorderRadius.circular(16),
          border:Border.all(color:read?Colors.white.withValues(alpha:.05):const Color(0xFF287BFF).withValues(alpha:.45)),
         ),
         child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Icon(icon,color:read?const Color(0xFF9AA8BD):const Color(0xFF83B8FF),size:23),
          const SizedBox(width:12),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
           Text((n['title']??'Aviso BILEVO').toString(),style:TextStyle(fontWeight:read?FontWeight.w600:FontWeight.w800)),
           const SizedBox(height:5),
           Text((n['body']??'').toString(),style:const TextStyle(color:Color(0xFFB7C3D5),fontSize:12,height:1.4)),
           if(date.isNotEmpty)Padding(padding:const EdgeInsets.only(top:8),child:Text(date,style:const TextStyle(color:Color(0xFF8795AA),fontSize:10))),
          ])),
          if(!read)Container(width:7,height:7,decoration:const BoxDecoration(color:Color(0xFF287BFF),shape:BoxShape.circle)),
         ]),
        ),
       );
      }),
    ])),
  );
 }
}
