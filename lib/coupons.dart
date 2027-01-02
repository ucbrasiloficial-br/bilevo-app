import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const Color _couponBg = Color(0xFF080B12);
const Color _couponPanel = Color(0xFF111827);
const Color _couponBlue = Color(0xFF287BFF);
const Color _couponMuted = Color(0xFF9AA8BD);

class OrganizerCouponsPage extends StatefulWidget {
  const OrganizerCouponsPage({required this.organizerId, super.key});
  final String organizerId;

  @override
  State<OrganizerCouponsPage> createState() => _OrganizerCouponsPageState();
}

class _OrganizerCouponsPageState extends State<OrganizerCouponsPage> {
  bool loading = true, saving = false;
  List<Map<String, dynamic>> events = [], coupons = [];
  String? error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final db = Supabase.instance.client;
      final eventRows = await db.from('events')
        .select('id,title').eq('organizer_id', widget.organizerId)
        .order('created_at', ascending: false);
      final couponRows = await db.from('event_coupons')
        .select('id,event_id,code,discount_type,discount_value,max_uses,uses_count,starts_at,expires_at,active,events(title)')
        .eq('organizer_id', widget.organizerId)
        .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        events = List<Map<String, dynamic>>.from(eventRows);
        coupons = List<Map<String, dynamic>>.from(couponRows);
        loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  Future<void> _createCoupon() async {
    if (events.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cadastre um evento antes de criar cupons.')));
      return;
    }
    final form = GlobalKey<FormState>();
    final code = TextEditingController();
    final value = TextEditingController(text: '10');
    final maxUses = TextEditingController();
    String eventId = events.first['id'].toString();
    String type = 'percent';
    DateTime? expiresAt;
    final result = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, backgroundColor: _couponPanel,
      builder: (sheetContext) => StatefulBuilder(builder: (context, refresh) => Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 22),
        child: SingleChildScrollView(child: Form(key: form, child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Criar cupom promocional', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              value: eventId, isExpanded: true,
              decoration: const InputDecoration(labelText: 'Evento'),
              items: events.map((e) => DropdownMenuItem(
                value: e['id'].toString(), child: Text(e['title'].toString(), overflow: TextOverflow.ellipsis),
              )).toList(),
              onChanged: (v) => refresh(() => eventId = v ?? eventId),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: code, textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Código', hintText: 'EX.: BILEVO10'),
              validator: (v) {
                final s = (v ?? '').trim();
                return RegExp(r'^[A-Za-z0-9_-]{3,32}$').hasMatch(s) ? null : 'Use 3 a 32 letras, números, _ ou -.';
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: type, decoration: const InputDecoration(labelText: 'Tipo de desconto'),
              items: const [
                DropdownMenuItem(value: 'percent', child: Text('Percentual (%)')),
                DropdownMenuItem(value: 'fixed', child: Text('Valor fixo (R\$)')),
              ],
              onChanged: (v) => refresh(() => type = v ?? 'percent'),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: value, keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: type == 'percent' ? 'Desconto em %' : 'Desconto em reais'),
              validator: (v) {
                final n = int.tryParse((v ?? '').trim());
                if (n == null || n < 1) return 'Informe um valor válido.';
                if (type == 'percent' && n > 100) return 'O percentual máximo é 100%.';
                return null;
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: maxUses, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Limite de utilizações (vazio = ilimitado)'),
              validator: (v) => v == null || v.trim().isEmpty || (int.tryParse(v.trim()) ?? 0) > 0 ? null : 'Informe um limite maior que zero.',
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                  context: context, initialDate: now.add(const Duration(days: 30)),
                  firstDate: now, lastDate: DateTime(now.year + 5),
                  helpText: 'Validade do cupom',
                );
                if (picked != null) refresh(() => expiresAt = DateTime(picked.year, picked.month, picked.day, 23, 59, 59));
              },
              icon: const Icon(Icons.event_outlined),
              label: Text(expiresAt == null ? 'Sem data de expiração' : 'Expira em ${expiresAt!.day.toString().padLeft(2, '0')}/${expiresAt!.month.toString().padLeft(2, '0')}/${expiresAt!.year}'),
            ),
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, child: FilledButton(
              onPressed: () {
                if (form.currentState?.validate() == true) Navigator.pop(sheetContext, true);
              },
              child: const Text('Salvar cupom'),
            )),
          ],
        ))),
      )),
    );
    if (result != true) { code.dispose(); value.dispose(); maxUses.dispose(); return; }
    setState(() => saving = true);
    try {
      final n = int.parse(value.text.trim());
      await Supabase.instance.client.from('event_coupons').insert({
        'event_id': eventId,
        'organizer_id': widget.organizerId,
        'code': code.text.trim().toUpperCase(),
        'discount_type': type,
        'discount_value': type == 'fixed' ? n * 100 : n,
        'max_uses': maxUses.text.trim().isEmpty ? null : int.parse(maxUses.text.trim()),
        'expires_at': expiresAt?.toUtc().toIso8601String(),
        'active': true,
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cupom criado com sucesso.')));
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Não foi possível criar o cupom: $e')));
    } finally {
      code.dispose(); value.dispose(); maxUses.dispose();
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _toggle(Map<String, dynamic> coupon) async {
    try {
      await Supabase.instance.client.from('event_coupons')
        .update({'active': coupon['active'] != true})
        .eq('id', coupon['id']);
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Falha ao atualizar cupom: $e')));
    }
  }

  String _discount(Map<String, dynamic> c) {
    final n = int.tryParse(c['discount_value'].toString()) ?? 0;
    return c['discount_type'] == 'percent' ? '$n% de desconto' : 'R\$ ${(n / 100).toStringAsFixed(2).replaceAll('.', ',')} de desconto';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _couponBg,
    appBar: AppBar(title: const Text('Cupons promocionais'), backgroundColor: _couponBg),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: saving ? null : _createCoupon,
      backgroundColor: _couponBlue,
      icon: const Icon(Icons.add),
      label: const Text('Novo cupom'),
    ),
    body: loading ? const Center(child: CircularProgressIndicator())
      : error != null ? Center(child: Padding(
          padding: const EdgeInsets.all(22),
          child: Text('Não foi possível carregar os cupons.\n$error', textAlign: TextAlign.center),
        ))
      : RefreshIndicator(onRefresh: _load, child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
          children: [
            Container(
              padding: const EdgeInsets.all(17),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF153D83), Color(0xFF1765C9)]),
                borderRadius: BorderRadius.circular(17),
              ),
              child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('CAMPANHAS E PROMOÇÕES', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1.3, fontWeight: FontWeight.bold)),
                SizedBox(height: 7),
                Text('Crie ofertas para seus eventos', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                SizedBox(height: 5),
                Text('O desconto é validado no servidor antes da cobrança.', style: TextStyle(color: Colors.white70, fontSize: 11)),
              ]),
            ),
            const SizedBox(height: 15),
            if (coupons.isEmpty)
              const Padding(padding: EdgeInsets.all(25), child: Text('Nenhum cupom criado ainda.', textAlign: TextAlign.center, style: TextStyle(color: _couponMuted)))
            else
              ...coupons.map((c) {
                final active = c['active'] == true;
                final limit = c['max_uses'] == null ? 'Sem limite' : '${c['uses_count'] ?? 0}/${c['max_uses']} utilizações';
                final event = c['events'] is Map ? (c['events']['title'] ?? 'Evento').toString() : 'Evento';
                return Container(
                  margin: const EdgeInsets.only(bottom: 11),
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: _couponPanel, borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: Colors.white.withValues(alpha: .06)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(c['code'].toString(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: 1.2))),
                      Switch(value: active, onChanged: (_) => _toggle(c), activeColor: _couponBlue),
                    ]),
                    Text(_discount(c), style: const TextStyle(color: Color(0xFF83B8FF), fontWeight: FontWeight.bold)),
                    const SizedBox(height: 5),
                    Text(event, style: const TextStyle(color: _couponMuted, fontSize: 11)),
                    Text(limit, style: const TextStyle(color: _couponMuted, fontSize: 11)),
                    if (c['expires_at'] != null)
                      Text('Expira: ${DateTime.parse(c['expires_at'].toString()).toLocal().toString().substring(0, 10)}', style: const TextStyle(color: _couponMuted, fontSize: 10)),
                  ]),
                );
              }),
          ],
        )),
  );
}
