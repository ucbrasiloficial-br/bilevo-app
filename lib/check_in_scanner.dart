import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CheckInScannerPage extends StatefulWidget {
  const CheckInScannerPage({required this.isAdmin, super.key});
  final bool isAdmin;
  @override
  State<CheckInScannerPage> createState() => _CheckInScannerPageState();
}

class _CheckInScannerPageState extends State<CheckInScannerPage> {
  final MobileScannerController controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  List<Map<String, dynamic>> events = [];
  String? eventId;
  bool loading = true, processing = false, locked = false, success = false;
  String? message;

  @override
  void initState() { super.initState(); loadEvents(); }

  @override
  void dispose() { controller.dispose(); super.dispose(); }

  Future<void> loadEvents() async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) throw Exception('Sessão encerrada. Entre novamente.');
      var query = client.from('events').select('id,title,city').eq('status', 'published');
      if (!widget.isAdmin) {
        final organizer = await client.from('organizers').select('id')
          .eq('owner_id', user.id).eq('verification_status', 'approved').maybeSingle();
        if (organizer == null) throw Exception('Organização aprovada não encontrada.');
        query = query.eq('organizer_id', organizer['id']);
      }
      final rows = await query.order('starts_at');
      if (!mounted) return;
      setState(() {
        events = List<Map<String, dynamic>>.from(rows);
        eventId = events.isEmpty ? null : events.first['id'].toString();
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Falha ao carregar eventos: $e')));
    }
  }

  Future<void> onDetect(BarcodeCapture capture) async {
    if (processing || locked || eventId == null) return;
    String? token;
    for (final code in capture.barcodes) {
      final value = code.rawValue?.trim();
      if (value != null && value.isNotEmpty) { token = value; break; }
    }
    if (token == null) return;
    setState(() { processing = true; locked = true; message = 'Verificando ingresso...'; success = false; });
    try {
      final result = await Supabase.instance.client.rpc('bilevo_check_in_ticket', params: {
        'p_qr_token': token, 'p_event_id': eventId,
      });
      final data = Map<String, dynamic>.from(result as Map);
      final status = (data['status'] ?? 'invalid').toString();
      final ok = data['success'] == true;
      final messages = {
        'checked_in': 'INGRESSO VÁLIDO · ENTRADA LIBERADA',
        'invalid': 'QR CODE INVÁLIDO OU DE OUTRO EVENTO',
        'used': 'INGRESSO JÁ UTILIZADO · ENTRADA NEGADA',
        'cancelled': 'INGRESSO CANCELADO · ENTRADA NEGADA',
        'refunded': 'INGRESSO REEMBOLSADO · ENTRADA NEGADA',
        'unauthorized': 'SEM AUTORIZAÇÃO PARA VALIDAR',
      };
      if (!mounted) return;
      setState(() { success = ok; message = messages[status] ?? 'NÃO FOI POSSÍVEL VALIDAR'; });
    } catch (_) {
      if (!mounted) return;
      setState(() { success = false; message = 'Falha de conexão. Tente novamente.'; });
    } finally {
      if (mounted) setState(() => processing = false);
    }
  }

  Future<void> nextScan() async {
    setState(() { locked = false; message = null; success = false; });
    await controller.start();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Validar ingressos'), actions: [
        IconButton(onPressed: () => controller.toggleTorch(), icon: const Icon(Icons.flashlight_on)),
        IconButton(onPressed: () => controller.switchCamera(), icon: const Icon(Icons.cameraswitch)),
      ]),
      body: loading ? const Center(child: CircularProgressIndicator())
        : events.isEmpty ? const Center(child: Text('Nenhum evento publicado disponível.'))
        : ListView(padding: const EdgeInsets.all(18), children: [
          const Text('CONTROLE DE ACESSO', style: TextStyle(color: Color(0xFF9AA8BD), letterSpacing: 2, fontSize: 10)),
          const SizedBox(height: 8),
          const Text('Selecione o evento e leia o QR Code do ingresso.'),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            value: eventId, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Evento'),
            items: events.map((e) {
              final city = (e['city'] ?? '').toString();
              final label = city.isEmpty ? e['title'].toString() : e['title'].toString() + ' · ' + city;
              return DropdownMenuItem(value: e['id'].toString(), child: Text(label, overflow: TextOverflow.ellipsis));
            }).toList(),
            onChanged: locked ? null : (v) => setState(() => eventId = v),
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(fit: StackFit.expand, children: [
                MobileScanner(controller: controller, onDetect: onDetect),
                IgnorePointer(child: Center(child: Container(
                  width: 238, height: 238,
                  decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(22)),
                ))),
                if (locked) Container(color: Colors.black54, child: const Center(child: Icon(Icons.qr_code_scanner, size: 54))),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          if (message != null) Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: success ? const Color(0xFF103B2B) : const Color(0xFF3B2027),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: success ? Colors.greenAccent : Colors.redAccent),
            ),
            child: Column(children: [
              Icon(processing ? Icons.hourglass_top : success ? Icons.check_circle : Icons.cancel,
                size: 42, color: processing ? Colors.white : success ? Colors.greenAccent : Colors.redAccent),
              const SizedBox(height: 10),
              Text(message!, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold)),
              if (processing) const Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator())
              else Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SizedBox(width: double.infinity, child: FilledButton.icon(
                  onPressed: nextScan, icon: const Icon(Icons.qr_code_scanner), label: const Text('Ler próximo ingresso'),
                )),
              ),
            ]),
          ) else const Center(child: Text('Posicione o QR Code dentro da moldura', style: TextStyle(color: Color(0xFF9AA8BD)))),
          const SizedBox(height: 14),
          const Text('A validação é confirmada pelo servidor. Um ingresso aprovado não poderá ser utilizado novamente.',
            textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF9AA8BD), fontSize: 11)),
        ]),
    );
  }
}
