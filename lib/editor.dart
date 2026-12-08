import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'claude.dart';
import 'data.dart';
import 'model.dart';

String niceDate(String? d) {
  if (d == null) return 'Sin fecha';
  final t = today();
  if (d == t) return 'Hoy';
  if (d == addD(t, 1)) return 'Mañana';
  if (d == addD(t, -1)) return 'Ayer';
  return DateFormat("EEE d 'de' MMM", 'es').format(pd(d));
}

/// Hoja para crear o editar un pendiente.
Future<void> openEditor(BuildContext context, Store s, Task task, {bool isNew = false}) =>
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _Editor(store: s, original: task, isNew: isNew),
    );

class _Editor extends StatefulWidget {
  const _Editor({required this.store, required this.original, required this.isNew});
  final Store store;
  final Task original;
  final bool isNew;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late Task t = widget.original.copy();
  late final _title = TextEditingController(text: t.title);
  late final _notes = TextEditingController(text: t.notes);
  late bool _timed = t.time != null;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final r = await showDatePicker(
      context: context,
      initialDate: t.date != null ? pd(t.date!) : now,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 5),
    );
    if (r != null) setState(() => t.date = ymd(r));
  }

  Future<void> _pickTime() async {
    final p = (t.time ?? '09:00').split(':');
    final r = await showTimePicker(
        context: context, initialTime: TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])));
    if (r != null) {
      setState(() {
        t.time = '${r.hour.toString().padLeft(2, '0')}:${r.minute.toString().padLeft(2, '0')}';
        _timed = true;
      });
    }
  }

  Future<void> _save() async {
    t.title = _title.text.trim();
    if (t.title.isEmpty) return;
    t.notes = _notes.text.trim();
    if (!_timed) t.time = null;
    t.done = t.status == 'done';
    Navigator.pop(context);
    await widget.store.saveTask(t);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final gs = widget.store.groupsOf(t.space);
    final work = t.space == 'w';
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.isNew ? 'Nuevo pendiente' : 'Editar pendiente',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            autofocus: widget.isNew,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Qué hay que hacer', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'w', label: Text('Trabajo'), icon: Icon(Icons.work_outline)),
              ButtonSegment(value: 'p', label: Text('Personal'), icon: Icon(Icons.person_outline)),
            ],
            selected: {t.space},
            onSelectionChanged: (v) => setState(() {
              t.space = v.first;
              t.groupId = null;
            }),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            ActionChip(
              avatar: const Icon(Icons.event, size: 18),
              label: Text(niceDate(t.date)),
              onPressed: _pickDate,
            ),
            if (t.date != null)
              ActionChip(label: const Text('Quitar fecha'), onPressed: () => setState(() => t.date = null)),
            ActionChip(
              avatar: Icon(_timed ? Icons.schedule : Icons.more_time, size: 18),
              label: Text(_timed ? t.time! : 'Ponerle hora'),
              onPressed: _pickTime,
            ),
            if (_timed) ActionChip(label: const Text('Sin hora'), onPressed: () => setState(() => _timed = false)),
          ]),
          if (_timed) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              initialValue: [0, 5, 15, 30, 60, 120, 1440].contains(t.rem) ? t.rem : 15,
              decoration: const InputDecoration(labelText: 'Aviso', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 0, child: Text('Sin aviso')),
                DropdownMenuItem(value: 5, child: Text('5 min antes')),
                DropdownMenuItem(value: 15, child: Text('15 min antes')),
                DropdownMenuItem(value: 30, child: Text('30 min antes')),
                DropdownMenuItem(value: 60, child: Text('1 hora antes')),
                DropdownMenuItem(value: 120, child: Text('2 horas antes')),
                DropdownMenuItem(value: 1440, child: Text('1 día antes')),
              ],
              onChanged: (v) => t.rem = v ?? 15,
            ),
          ],
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String?>(
                initialValue: gs.any((g) => g.id == t.groupId) ? t.groupId : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: work ? 'Proyecto' : 'Lista', border: const OutlineInputBorder()),
                items: [
                  DropdownMenuItem(value: null, child: Text(work ? 'Sin proyecto' : 'Sin lista')),
                  for (final g in gs)
                    DropdownMenuItem(
                      value: g.id,
                      child: Row(children: [
                        CircleAvatar(radius: 5, backgroundColor: hexColor(g.color)),
                        const SizedBox(width: 8),
                        Flexible(child: Text(g.name, overflow: TextOverflow.ellipsis)),
                      ]),
                    ),
                ],
                onChanged: (v) => t.groupId = v,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: t.prio,
                decoration: const InputDecoration(labelText: 'Prioridad', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'alta', child: Text('Alta')),
                  DropdownMenuItem(value: 'media', child: Text('Media')),
                  DropdownMenuItem(value: 'baja', child: Text('Baja')),
                ],
                onChanged: (v) => t.prio = v ?? 'media',
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: t.st,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Estado', border: OutlineInputBorder()),
                items: [for (final (k, l) in statusList) DropdownMenuItem(value: k, child: Text(l))],
                onChanged: (v) => t.status = v ?? 'todo',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: t.recur,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Repetir', border: OutlineInputBorder()),
                items: [
                  for (final e in recurNames.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => t.recur = v ?? 'none',
              ),
            ),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Notas', border: OutlineInputBorder()),
          ),
          if (!widget.isNew) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: Icon(Icons.auto_awesome, color: cs.secondary),
                label: const Text('Preguntarle a Claude'),
                onPressed: () => preguntarPorTarea(context, widget.store, widget.original),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(children: [
            if (!widget.isNew)
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: cs.error),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Eliminar'),
                onPressed: () {
                  final messenger = ScaffoldMessenger.of(context);
                  Navigator.pop(context);
                  final old = widget.original;
                  widget.store.deleteTask(old);
                  messenger.showSnackBar(SnackBar(
                    content: Text('Eliminado: ${old.title}'),
                    action: SnackBarAction(label: 'Deshacer', onPressed: () => widget.store.saveTask(old)),
                  ));
                },
              ),
            const Spacer(),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
            const SizedBox(width: 8),
            FilledButton(onPressed: _save, child: const Text('Guardar')),
          ]),
        ]),
      ),
    );
  }
}
