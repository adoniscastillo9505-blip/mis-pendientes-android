import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'data.dart';
import 'model.dart';

const _contexto = '''Soy Adonis. Te escribo desde mi app de pendientes (Android).
Mis pendientes están en Supabase, proyecto "mis-pendientes" (project_id gvlzrdydgcbsitlcznmh). Si necesitas ver o cambiar algo, usa execute_sql del conector Supabase sobre public.tasks (title, notes, space 'w' Trabajo / 'p' Personal, group_id, date, time 'HH:MM', prio alta/media/baja, status todo/doing/waiting/done, done, recur none/daily/weekdays/weekly/monthly) y public.groups (id, name, space). En un insert usa user_id = (select id from auth.users order by created_at limit 1) e id = gen_random_uuid()::text. Para completar basta done = true. Confirma en una línea lo que cambies. Responde en español, directo.''';

String _line(Store s, Task t) {
  final g = s.groupById(t.groupId)?.name;
  return '- ${t.title}'
      '${t.date != null ? ' · ${t.date}' : ''}'
      '${t.time != null ? ' ${t.time}' : ''}'
      '${t.prio == 'alta' ? ' · alta' : ''}'
      '${t.status == 'waiting' ? ' · esperando respuesta' : ''}'
      '${g != null ? ' · $g' : ''}'
      ' [id ${t.id}]';
}

/// Resumen de lo de hoy para darle contexto a Claude.
String _hoy(Store s) {
  final td = today();
  final b = StringBuffer();
  for (final sp in ['w', 'p']) {
    final ts = s.tasks
        .where((t) => t.space == sp && !t.done && t.date != null && t.date!.compareTo(td) <= 0)
        .toList()
      ..sort(sortTasks);
    b.writeln(sp == 'w' ? 'TRABAJO (hoy y atrasados):' : 'PERSONAL (hoy y atrasados):');
    if (ts.isEmpty) b.writeln('- nada');
    for (final t in ts.take(25)) {
      b.writeln(_line(s, t));
    }
  }
  return b.toString();
}

final _ligaRe = RegExp(r'^https://claude\.ai/\S+');

Future<void> _launch(BuildContext context, Uri uri) async {
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo abrir Claude. ¿Tienes la app de Claude instalada?')));
  }
}

/// Pide (o cambia) la liga del proyecto "Pendientes". Devuelve true si quedó guardada.
Future<bool> pedirLigaProyecto(BuildContext context, Store s) async {
  final c = TextEditingController(text: s.claudeProject);
  String? err;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Tu proyecto de Claude'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Abre tu proyecto o chat "Pendientes" en claude.ai (en Proyectos o en Code), '
              'copia la liga de la barra del navegador o con "Compartir/Copiar enlace" y pégala aquí.'),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: 'https://claude.ai/…',
              errorText: err,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: 'Pegar',
                icon: const Icon(Icons.content_paste),
                onPressed: () async {
                  final d = await Clipboard.getData('text/plain');
                  if (d?.text != null) c.text = d!.text!.trim();
                },
              ),
            ),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              var txt = c.text.trim();
              if (txt.startsWith('claude.ai/')) txt = 'https://$txt';
              final m = _ligaRe.firstMatch(txt);
              if (m == null) {
                set(() => err = 'Debe ser una liga de claude.ai (empieza con https://claude.ai/)');
                return;
              }
              s.setUi(project: m.group(0));
              Navigator.pop(ctx, true);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

/// Copia el mensaje y abre el proyecto "Pendientes"; sin proyecto, abre un chat nuevo con el mensaje.
Future<void> _abrir(BuildContext context, Store s, String prompt) async {
  var full = prompt.length > 6000 ? prompt.substring(0, 6000) : prompt;
  if (s.claudeProject.isEmpty) {
    final saved = await pedirLigaProyecto(context, s);
    if (!context.mounted) return;
    if (!saved) {
      full = '$_contexto\n\n$full';
      await _launch(context, Uri.https('claude.ai', '/new', {'q': full.length > 6000 ? full.substring(0, 6000) : full}));
      return;
    }
  }
  await Clipboard.setData(ClipboardData(text: full));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
    duration: Duration(seconds: 6),
    content: Text('Mensaje copiado. En tu proyecto inicia un chat, mantén presionado → Pegar y envía.'),
  ));
  await _launch(context, Uri.parse(s.claudeProject));
}

/// Botón ✦: escribir a Claude con los pendientes de hoy como contexto.
Future<void> hablarConClaude(BuildContext context, Store s) {
  final c = TextEditingController();
  void enviar(BuildContext ctx, String txt) {
    if (txt.trim().isEmpty) return;
    Navigator.pop(ctx);
    _abrir(context, s, '${txt.trim()}\n\n(Mis pendientes de hoy, ${today()}:)\n${_hoy(s)}');
  }

  const ideas = [
    'Organiza mi día: dime por dónde empezar y qué puedo mover.',
    '¿Qué tengo atrasado y qué hago con eso?',
    'Revisa lo que está esperando respuesta y dime a quién darle seguimiento.',
    'Planea mi semana con lo que tengo pendiente.',
  ];
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, sheetBottom(ctx)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.auto_awesome, color: Theme.of(ctx).colorScheme.secondary),
          const SizedBox(width: 8),
          Text('Hablar con Claude', style: Theme.of(ctx).textTheme.titleLarge),
        ]),
        const SizedBox(height: 4),
        Text('Se abre tu proyecto Pendientes en Claude con tu mensaje copiado: inicia un chat, pega y envía.',
            style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        TextField(
          controller: c,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'Ej.: agrega revisar planos el viernes 10am, alta, proyecto Obra',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: () => enviar(ctx, c.text),
            icon: const Icon(Icons.send),
            label: const Text('Enviar a Claude'),
          ),
        ),
        const SizedBox(height: 8),
        for (final i in ideas)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.lightbulb_outline, size: 20),
            title: Text(i),
            onTap: () => enviar(ctx, i),
          ),
      ]),
    ),
  );
}

/// Desde el editor: preguntar a Claude sobre una tarea concreta.
Future<void> preguntarPorTarea(BuildContext context, Store s, Task t) => _abrir(
      context,
      s,
      'Hoy es ${today()}. Quiero ayuda con este pendiente:\n${_line(s, t)}'
      '${t.notes.isNotEmpty ? '\nNotas: ${t.notes}' : ''}\n\n'
      '¿Cómo lo resuelvo? Si conviene, divídelo en pasos y créalos como pendientes.',
    );
