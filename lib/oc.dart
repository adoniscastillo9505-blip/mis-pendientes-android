import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'data.dart';
import 'model.dart';

/// Órdenes de compra que llegan solas de los correos de Yovany (función oc-ingest).
/// Por correo solo se sabe si está pedida o pagada; la entrega la marca Adonis.
class Oc {
  final String id, numero;
  String? groupId;
  final String? obraCodigo, proyectoTxt, proveedor, cotizacion, fecha, moneda;
  final String? estadoAuto, estadoAutoAt, gmailThread, pdfPath, ultimoCorreo;
  String? estadoManual;
  final num? total;
  final List<Map<String, dynamic>> partidas;

  Oc.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        numero = j['numero'] as String,
        groupId = j['group_id'] as String?,
        obraCodigo = j['obra_codigo'] as String?,
        proyectoTxt = j['proyecto_txt'] as String?,
        proveedor = j['proveedor'] as String?,
        cotizacion = j['cotizacion'] as String?,
        fecha = j['fecha'] as String?,
        moneda = j['moneda'] as String?,
        estadoAuto = j['estado_auto'] as String?,
        estadoAutoAt = j['estado_auto_at'] as String?,
        estadoManual = j['estado_manual'] as String?,
        gmailThread = j['gmail_thread'] as String?,
        pdfPath = j['pdf_path'] as String?,
        ultimoCorreo = j['ultimo_correo'] as String?,
        total = j['total'] as num?,
        partidas = ((j['oc_partidas'] ?? []) as List).cast<Map<String, dynamic>>();

  /// pedida, pagada o entregada (lo que puso Adonis manda sobre lo que dicen los correos).
  String get estado => estadoManual ?? estadoAuto ?? 'pedida';
  bool get pagada => estado == 'pagada' || estado == 'entregada' || estadoAuto == 'pagada';

  /// Si ya llegó: null, 'completa' o 'incompleta' según las cantidades registradas.
  String? get entrega {
    final reg = partidas.any((p) => p['llegaron'] != null);
    if (estadoManual != 'entregada' && !reg) return null;
    if (partidas.isEmpty) return 'completa';
    return partidas.every((p) => ((p['llegaron'] ?? 0) as num) >= (p['cantidad'] as num)) ? 'completa' : 'incompleta';
  }

  String get importe {
    if (total == null) return '';
    final f = NumberFormat('#,##0.00', 'en_US').format(total);
    return moneda == 'USD' ? 'USD $f' : '\$$f';
  }

  String get proveedorCorto {
    final p = proveedor ?? 'Proveedor sin leer';
    final c = p.replaceAll(RegExp(r',?\s*(S\.?\s*A\.?|S\. de R\.L\.).*$', caseSensitive: false), '').trim();
    return c.isEmpty ? p : c;
  }
}

/// Lista de OC compartida por las pantallas. Se recarga al abrir y al deslizar hacia abajo.
class OcStore extends ChangeNotifier {
  OcStore._();
  static final i = OcStore._();
  List<Oc> ocs = [];
  bool cargado = false, cargando = false;
  String? error;

  Future<void> load() async {
    if (cargando) return;
    cargando = true;
    try {
      final rows = await db
          .from('ocs')
          .select('id,numero,group_id,obra_codigo,proyecto_txt,proveedor,cotizacion,fecha,total,moneda,'
              'estado_auto,estado_auto_at,estado_manual,gmail_thread,pdf_path,ultimo_correo,'
              'oc_partidas(pos,cantidad,llegaron)')
          .order('numero', ascending: false);
      ocs = rows.map(Oc.fromJson).toList();
      cargado = true;
      error = null;
    } catch (e) {
      error = 'No pude cargar las OC. Revisa tu conexión.';
    } finally {
      cargando = false;
      notifyListeners();
    }
  }

  void cargarSiHaceFalta() {
    if (!cargado && !cargando) WidgetsBinding.instance.addPostFrameCallback((_) => load());
  }

  List<Oc> deObra(String? groupId) => ocs.where((o) => o.groupId == groupId).toList();

  Future<void> estado(Oc o, String? manual) async {
    o.estadoManual = manual;
    notifyListeners();
    await db.from('ocs').update({'estado_manual': manual, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', o.id);
  }

  Future<void> asignar(Oc o, String? groupId) async {
    o.groupId = groupId;
    notifyListeners();
    await db.from('ocs').update({'group_id': groupId}).eq('id', o.id);
  }

  /// Elimina (o restaura con Deshacer) OCs. Quedan ocultas en la app y el chat,
  /// y el lector de correos no las vuelve a mostrar.
  Future<void> eliminar(List<Oc> lista, {bool restaurar = false}) async {
    if (lista.isEmpty) return;
    if (restaurar) {
      for (final o in lista) {
        if (!ocs.any((x) => x.id == o.id)) ocs.add(o);
      }
      ocs.sort((a, b) => b.numero.compareTo(a.numero));
    } else {
      final ids = lista.map((o) => o.id).toSet();
      ocs.removeWhere((o) => ids.contains(o.id));
    }
    notifyListeners();
    try {
      await db.rpc('oc_eliminar', params: {'p_ids': lista.map((o) => o.id).toList(), 'p_eliminar': !restaurar});
    } catch (_) {
      await load(); // si falló, vuelve a mostrar lo que hay de verdad
    }
  }

  /// Al borrar un proyecto la base oculta sus OC (y las devuelve si se deshace).
  void quitarDeObra(String groupId) {
    ocs.removeWhere((o) => o.groupId == groupId);
    notifyListeners();
  }

  /// Pide al script de Gmail que vuelva a buscar una OC (número) o una obra (O00xx).
  Future<void> revisar(String consulta) => db.from('oc_revisiones').insert({'consulta': consulta.toUpperCase()});
}

const _estados = {'pedida': 'Pedida', 'pagada': 'Pagada', 'entregada': 'Entregada'};

String _fechaCorta(String? f) {
  if (f == null || f.length < 10) return '';
  final d = DateTime.tryParse(f)?.toLocal();
  if (d == null) return '';
  return '${d.day} ${meses[d.month - 1].substring(0, 3)}';
}

/// Chip de color según estado.
Widget estadoChip(BuildContext context, Oc o) {
  final ent = o.entrega;
  final (txt, bg, fg) = switch (ent ?? o.estado) {
    'completa' => ('ENTREGADA', const Color(0xFFDDEBFF), const Color(0xFF1B3A8A)),
    'incompleta' => ('INCOMPLETA', const Color(0xFFFDEBD3), const Color(0xFF8A4A06)),
    'entregada' => ('ENTREGADA', const Color(0xFFDDEBFF), const Color(0xFF1B3A8A)),
    'pagada' => ('PAGADA', const Color(0xFFE3F1E8), const Color(0xFF1D5C36)),
    _ => ('PEDIDA', const Color(0xFFEEF0F3), const Color(0xFF333842)),
  };
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
    child: Text(txt, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
  );
}

/// Resumen corto para la tarjeta de la obra: "12 OC · 3 sin pagar".
String resumenOcs(List<Oc> l) {
  if (l.isEmpty) return '';
  final sinPagar = l.where((o) => !o.pagada).length;
  final inc = l.where((o) => o.entrega == 'incompleta').length;
  return '${l.length} OC'
      '${sinPagar > 0 ? ' · $sinPagar sin pagar' : ' · todas pagadas'}'
      '${inc > 0 ? ' · $inc incompleta${inc == 1 ? '' : 's'}' : ''}';
}

class OcTile extends StatelessWidget {
  const OcTile({super.key, required this.o, required this.s});
  final Oc o;
  final Store s;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ult = _fechaCorta(o.ultimoCorreo);
    final cuando = o.estadoManual != null
        ? 'Editado por ti'
        : '${_estados[o.estado]} ${_fechaCorta(o.estadoAutoAt)}';
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => OcPage(s: s, ocId: o.id))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('OC ${o.numero}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
              estadoChip(context, o),
            ]),
            const SizedBox(height: 4),
            Text('${o.proveedorCorto}${o.importe.isEmpty ? '' : ' · ${o.importe}'}',
                style: TextStyle(color: cs.onSurface), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text('$cuando${ult.isEmpty ? '' : ' · último correo $ult'}',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

/// Pestaña "OC" dentro de una obra.
class ObraOcs extends StatefulWidget {
  const ObraOcs({super.key, required this.s, required this.g});
  final Store s;
  final Group? g;
  @override
  State<ObraOcs> createState() => _ObraOcsState();
}

class _ObraOcsState extends State<ObraOcs> {
  String filtro = 'todas';
  final _num = TextEditingController();

  @override
  void dispose() {
    _num.dispose();
    super.dispose();
  }

  Future<void> _revisar(String q) async {
    q = q.trim().replaceFirst(RegExp(r'^OC\s*', caseSensitive: false), '');
    if (!RegExp(r'^(\d{3,7}|O0\d{3})$', caseSensitive: false).hasMatch(q)) {
      _msg('Escribe el número de la OC (por ejemplo 11407).');
      return;
    }
    try {
      await OcStore.i.revisar(q);
      _num.clear();
      _msg('Listo. En menos de 10 minutos reviso tus correos de ${RegExp(r'^\d').hasMatch(q) ? 'la OC $q' : 'la obra $q'}.');
    } catch (_) {
      _msg('No se pudo pedir la revisión. Revisa tu conexión.');
    }
  }

  void _msg(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  @override
  Widget build(BuildContext context) {
    final st = OcStore.i;
    return ListenableBuilder(
      listenable: st,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final todas = st.deObra(widget.g?.id);
        final pagadas = todas.where((o) => o.pagada).length;
        final l = switch (filtro) {
          'pagadas' => todas.where((o) => o.pagada).toList(),
          'sin' => todas.where((o) => !o.pagada).toList(),
          _ => todas,
        };
        final g = widget.g;
        return RefreshIndicator(
          onRefresh: st.load,
          child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
            if (st.error != null)
              Padding(padding: const EdgeInsets.all(16), child: Text(st.error!, style: TextStyle(color: cs.error))),
            if (todas.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Row(children: [
                  for (final (k, t) in [
                    ('todas', 'Todas ${todas.length}'),
                    ('pagadas', 'Pagadas $pagadas'),
                    ('sin', 'Sin pagar ${todas.length - pagadas}'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(label: Text(t), selected: filtro == k, onSelected: (_) => setState(() => filtro = k)),
                    ),
                ]),
              ),
            if (!st.cargado && st.cargando) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
            if (st.cargado && todas.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(g?.codigo == null ? 'Sin órdenes de compra.' : 'Aún no hay OC de ${g!.codigo}.',
                    style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            for (final o in l) OcTile(o: o, s: widget.s),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
              child: Text('¿Se me pasó algo?', style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _num,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Revisar una OC', hintText: 'Número, p. ej. 11407', isDense: true),
                    onSubmitted: _revisar,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(onPressed: () => _revisar(_num.text), child: const Text('Revisar')),
              ]),
            ),
            if (g?.codigo != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: OutlinedButton.icon(
                  onPressed: () => _revisar(g.codigo!),
                  icon: const Icon(Icons.mark_email_unread_outlined),
                  label: Text('Revisar toda la obra ${g!.codigo} en Gmail'),
                ),
              ),
            if (g != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                child: g.terminado == null
                    ? OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: () => terminarGrupo(context, widget.s, g),
                        icon: const Icon(Icons.check),
                        label: const Text('Dar por terminado el proyecto'),
                      )
                    : OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: () => widget.s.saveGroup(g.copyWith(reabrir: true)),
                        icon: const Icon(Icons.undo),
                        label: Text('Terminado el ${_fechaCorta(g.terminado)} · Reabrir'),
                      ),
              ),
          ]),
        );
      },
    );
  }
}

/// Confirmación para dar por terminado un proyecto (no borra nada).
Future<void> terminarGrupo(BuildContext context, Store s, Group g) async {
  final abiertos = s.tasks.where((t) => t.groupId == g.id && !t.done).length;
  final ocs = OcStore.i.deObra(g.id);
  final sinPagar = ocs.where((o) => !o.pagada).length;
  final avisos = [
    if (abiertos > 0) '$abiertos pendiente${abiertos == 1 ? '' : 's'} abierto${abiertos == 1 ? '' : 's'}',
    if (sinPagar > 0) '$sinPagar OC sin pagar',
  ];
  final ok = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, sheetBottom(ctx, 20)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('¿Terminar ${g.titulo}?', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Text('Pasa a "Terminados" al final de la lista. Sus pendientes'
            '${ocs.isEmpty ? '' : ' y sus ${ocs.length} OC'} se conservan, y puedes reabrirlo cuando quieras.'),
        if (avisos.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFFDEBD3), borderRadius: BorderRadius.circular(10)),
            child: Text('Ojo: tiene ${avisos.join(' y ')}.', style: const TextStyle(color: Color(0xFF8A4A06))),
          ),
        ],
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar'))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Terminar'))),
        ]),
      ]),
    ),
  );
  if (ok != true) return;
  await s.saveGroup(g.copyWith(terminado: today()));
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${g.titulo} terminado'),
      action: SnackBarAction(label: 'Deshacer', onPressed: () => s.saveGroup(g.copyWith(reabrir: true))),
    ));
  }
}

/// Detalle de una OC: estado, PDF, Gmail y los correos tal cual llegaron.
class OcPage extends StatefulWidget {
  const OcPage({super.key, required this.s, required this.ocId});
  final Store s;
  final String ocId;
  @override
  State<OcPage> createState() => _OcPageState();
}

class _OcPageState extends State<OcPage> {
  List<Map<String, dynamic>>? correos;

  @override
  void initState() {
    super.initState();
    _correos();
  }

  Future<void> _correos() async {
    try {
      final r = await db.from('oc_correos').select('de,fecha,asunto,snippet').eq('oc_id', widget.ocId).order('fecha', ascending: false);
      if (mounted) setState(() => correos = r);
    } catch (_) {
      if (mounted) setState(() => correos = []);
    }
  }

  void _msg(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _pdf(Oc o) async {
    try {
      final url = await db.storage.from('oc-pdf').createSignedUrl(o.pdfPath!, 600);
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      _msg('No pude abrir el PDF.');
    }
  }

  Future<void> _eliminar(Oc o) async {
    final cs = Theme.of(context).colorScheme;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Eliminar la OC ${o.numero}?'),
        content: const Text('Deja de aparecer en la app, en la PC y en el chat. Aunque lleguen más correos de ella, no vuelve. '
            'Podrás deshacerlo unos segundos.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: cs.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    OcStore.i.eliminar([o]);
    messenger.showSnackBar(SnackBar(
      content: Text('OC ${o.numero} eliminada'),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(label: 'Deshacer', onPressed: () => OcStore.i.eliminar([o], restaurar: true)),
    ));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: OcStore.i,
        builder: (context, _) {
          final cs = Theme.of(context).colorScheme;
          final matches = OcStore.i.ocs.where((x) => x.id == widget.ocId);
          if (matches.isEmpty) return const Scaffold(body: Center(child: Text('Esta OC ya no existe.')));
          final o = matches.first;
          final g = widget.s.groupById(o.groupId);
          final obras = widget.s.groupsOf('w').where((x) => x.terminado == null || x.id == o.groupId).toList();
          return Scaffold(
            appBar: AppBar(title: Text('OC ${o.numero}'), actions: [
              PopupMenuButton<String>(
                onSelected: (_) => _eliminar(o),
                itemBuilder: (_) => [PopupMenuItem(value: 'del', child: Text('Eliminar OC', style: TextStyle(color: cs.error)))],
              ),
            ]),
            body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
              Text(o.proveedor ?? 'Proveedor sin leer', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text([
                if (o.importe.isNotEmpty) o.importe,
                if (o.fecha != null) 'del ${_fechaCorta(o.fecha)}',
                if (o.cotizacion != null) 'Cot. ${o.cotizacion}',
              ].join(' · '), style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: o.groupId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Obra', isDense: true),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Sin obra')),
                  for (final x in obras) DropdownMenuItem(value: x.id, child: Text(x.titulo, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => OcStore.i.asignar(o, v),
              ),
              if (g == null && o.proyectoTxt != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('En el correo dice: ${o.proyectoTxt}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ),
              const SizedBox(height: 20),
              Row(children: [
                const Text('Estado', style: TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                if (o.estadoManual != null)
                  TextButton(onPressed: () => OcStore.i.estado(o, null), child: const Text('Volver a lo de los correos')),
              ]),
              SegmentedButton<String>(
                segments: [for (final e in _estados.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                selected: {o.estado},
                showSelectedIcon: false,
                onSelectionChanged: (v) => OcStore.i.estado(o, v.first),
              ),
              const SizedBox(height: 6),
              Text(
                o.estadoManual != null
                    ? 'EDITADO POR TI'
                    : o.estadoAuto == null
                        ? 'Aún no hay correo de pedido o pago.'
                        : 'Según correo de Compras del ${_fechaCorta(o.estadoAutoAt)}. La entrega la marcas tú.',
                style: TextStyle(fontSize: 12, color: o.estadoManual != null ? cs.primary : cs.onSurfaceVariant,
                    fontWeight: o.estadoManual != null ? FontWeight.w700 : null),
              ),
              if (o.entrega == 'incompleta')
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Llegó incompleta. El detalle por material está en la PC.',
                      style: const TextStyle(color: Color(0xFF8A4A06))),
                ),
              const SizedBox(height: 18),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (o.pdfPath != null)
                  FilledButton.tonalIcon(onPressed: () => _pdf(o), icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('Ver PDF')),
                if (o.gmailThread != null)
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri.parse('https://mail.google.com/mail/u/0/#all/${o.gmailThread}'),
                        mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.mail_outline),
                    label: const Text('Abrir en Gmail'),
                  ),
                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      await OcStore.i.revisar(o.numero);
                      _msg('Listo. En menos de 10 minutos vuelvo a revisar la OC ${o.numero}.');
                    } catch (_) {
                      _msg('No se pudo pedir la revisión.');
                    }
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Volver a revisar esta OC'),
                ),
              ]),
              const SizedBox(height: 22),
              Text('Correos de esta OC', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              if (correos == null) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
              if (correos != null && correos!.isEmpty) Text('Sin correos.', style: TextStyle(color: cs.onSurfaceVariant)),
              for (final c in correos ?? const <Map<String, dynamic>>[])
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: .5), borderRadius: BorderRadius.circular(10)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: Text((c['de'] as String? ?? '').replaceAll(RegExp(r'\s*<.*>'), ''),
                            style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      Text(_fechaCorta(c['fecha'] as String?), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ]),
                    const SizedBox(height: 2),
                    Text(c['asunto'] as String? ?? '', style: const TextStyle(fontSize: 13)),
                    if ((c['snippet'] as String? ?? '').isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(c['snippet'] as String, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ],
                  ]),
                ),
            ]),
          );
        },
      );
}

/// OC que no se pudieron acomodar en una obra.
class SinObraPage extends StatelessWidget {
  const SinObraPage({super.key, required this.s});
  final Store s;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('OC sin obra')),
        body: ListenableBuilder(
          listenable: OcStore.i,
          builder: (context, _) {
            final l = OcStore.i.deObra(null);
            return ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text('Ni el PDF ni el correo traían el número de obra. Ábrelas para asignarlas.',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
              for (final o in l) OcTile(o: o, s: s),
            ]);
          },
        ),
      );
}
