import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'claude.dart';
import 'data.dart';
import 'editor.dart';
import 'model.dart';
import 'oc.dart';
import 'quick.dart';

const _views = ['hoy', 'calendario', 'proyectos'];

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final s = Store();
  StreamSubscription? _clicks;
  String? _openId; // tarea tocada en el widget, se abre cuando cargan los datos

  @override
  void initState() {
    super.initState();
    s.start();
    if (!kIsWeb) {
      HomeWidget.initiallyLaunchedFromHomeWidget().then(_fromWidget);
      _clicks = HomeWidget.widgetClicked.listen(_fromWidget);
    }
  }

  /// Toques en el widget que abren la app.
  void _fromWidget(Uri? uri) {
    if (uri == null || !mounted) return;
    final sp = uri.queryParameters['space'];
    if (sp == 'w' || sp == 'p') s.setUi(space: sp);
    if (uri.host == 'add') {
      s.setUi(view: 'hoy');
      WidgetsBinding.instance.addPostFrameCallback((_) => quickAdd(context, s, date: today()));
    } else if (uri.host == 'open') {
      s.setUi(view: 'hoy');
      _openId = uri.queryParameters['id'];
      _tryOpen();
    }
  }

  void _tryOpen() {
    if (_openId == null || !s.ready) return;
    final t = s.taskById(_openId!);
    _openId = null;
    if (t != null) WidgetsBinding.instance.addPostFrameCallback((_) => openEditor(context, s, t));
  }

  @override
  void dispose() {
    _clicks?.cancel();
    s.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final cs = Theme.of(context).colorScheme;
          final work = s.space == 'w';
          final accent = work ? cs.primary : cs.secondary;
          final idx = _views.indexOf(s.view).clamp(0, 2);
          _tryOpen();
          return PopScope(
            canPop: !s.selecting,
            onPopInvokedWithResult: (did, _) {
              if (!did) s.clearSel();
            },
            child: Scaffold(
            appBar: s.selecting ? selectionBar(context, s) : AppBar(
              titleSpacing: 12,
              title: Row(children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: cs.error, borderRadius: BorderRadius.circular(9)),
                  child: const Icon(Icons.check_rounded, color: Colors.white, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      selectedBackgroundColor: accent,
                      selectedForegroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    segments: const [
                      ButtonSegment(value: 'w', label: Text('Trabajo')),
                      ButtonSegment(value: 'p', label: Text('Personal')),
                    ],
                    selected: {s.space},
                    onSelectionChanged: (v) => s.setUi(space: v.first),
                  ),
                ),
              ]),
              actions: [
                IconButton(
                  tooltip: 'Hablar con Claude',
                  icon: Icon(Icons.auto_awesome, color: cs.secondary),
                  onPressed: () => hablarConClaude(context, s),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'out') await Supabase.instance.client.auth.signOut();
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      enabled: false,
                      child: Text(Supabase.instance.client.auth.currentUser?.email ?? '',
                          style: const TextStyle(fontSize: 13)),
                    ),
                    const PopupMenuItem(value: 'out', child: Text('Cerrar sesión')),
                  ],
                ),
              ],
            ),
            body: Column(children: [
              if (s.error != null)
                MaterialBanner(content: Text(s.error!), actions: const [SizedBox()]),
              Expanded(
                child: !s.ready
                    ? const Center(child: CircularProgressIndicator())
                    : switch (idx) {
                        0 => TodayView(s: s),
                        1 => CalendarView(s: s),
                        _ => GroupsView(s: s),
                      },
              ),
            ]),
            floatingActionButton: idx == 2
                ? null
                : FloatingActionButton(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    onPressed: () => quickAdd(context, s, date: idx == 0 ? today() : null),
                    child: const Icon(Icons.add),
                  ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: idx,
              indicatorColor: accent.withValues(alpha: .18),
              onDestinationSelected: (i) {
                s.clearSel();
                s.setUi(view: _views[i]);
              },
              destinations: [
                const NavigationDestination(icon: Icon(Icons.today_outlined), selectedIcon: Icon(Icons.today), label: 'Hoy'),
                const NavigationDestination(
                    icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Calendario'),
                NavigationDestination(
                    icon: const Icon(Icons.folder_outlined),
                    selectedIcon: const Icon(Icons.folder),
                    label: work ? 'Proyectos' : 'Listas'),
              ],
            ),
          ));
        },
      );
}

// ---------------------------------------------------------------- selección múltiple

AppBar selectionBar(BuildContext context, Store s) {
  final n = s.selected.length;
  return AppBar(
    leading: IconButton(tooltip: 'Cancelar', icon: const Icon(Icons.close), onPressed: s.clearSel),
    title: Text('$n seleccionado${n == 1 ? '' : 's'}'),
    actions: [
      IconButton(
        tooltip: 'Seleccionar pendientes de hoy',
        icon: const Icon(Icons.select_all),
        onPressed: () => s.selectAll(pendingToday(s).map((t) => t.id)),
      ),
      IconButton(
        tooltip: 'Marcar como hechos',
        icon: const Icon(Icons.done_all),
        onPressed: () async {
          final ids = s.selected.toList();
          s.clearSel();
          await s.completeMany(ids);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${ids.length} marcados como hechos')));
          }
        },
      ),
      IconButton(
        tooltip: 'Mover a otra fecha',
        icon: const Icon(Icons.event_repeat),
        onPressed: () => moveSelected(context, s),
      ),
    ],
  );
}

/// Pendientes del día principal y atrasados (sin hacer) del espacio actual.
List<Task> pendingToday(Store s) {
  final td = baseDay();
  return s.tasks
      .where((t) => t.space == s.space && !t.done && t.date != null && t.date!.compareTo(td) <= 0)
      .toList();
}

Future<void> moveSelected(BuildContext context, Store s) async {
  final td = today();
  var lunes = addD(td, 1);
  while (pd(lunes).weekday != DateTime.monday) {
    lunes = addD(lunes, 1);
  }
  final ids = s.selected.toList();
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: sheetBottom(ctx, 8)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Mover ${ids.length} pendiente${ids.length == 1 ? '' : 's'} a…',
            style: Theme.of(ctx).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final (v, l, ic) in [
          (td, 'Hoy', Icons.today),
          (addD(td, 1), 'Mañana', Icons.wb_sunny_outlined),
          (addD(td, 2), 'Pasado mañana', Icons.event),
          (lunes, 'El lunes (${pd(lunes).day}/${pd(lunes).month})', Icons.next_week_outlined),
          ('pick', 'Elegir fecha…', Icons.calendar_month),
          ('none', 'Quitar fecha', Icons.event_busy),
        ])
          ListTile(leading: Icon(ic), title: Text(l), onTap: () => Navigator.pop(ctx, v)),
      ]),
    ),
  );
  if (choice == null || !context.mounted) return;
  String? date = choice;
  if (choice == 'none') date = null;
  if (choice == 'pick') {
    final now = DateTime.now();
    final r = await showDatePicker(
        context: context, initialDate: now, firstDate: DateTime(now.year - 1), lastDate: DateTime(now.year + 5));
    if (r == null || !context.mounted) return;
    date = ymd(r);
  }
  s.clearSel();
  final prev = await s.moveTasks(ids, date);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text('${ids.length} movido${ids.length == 1 ? '' : 's'} a ${date == null ? 'sin fecha' : niceDate(date)}'),
    duration: const Duration(seconds: 6),
    action: SnackBarAction(label: 'Deshacer', onPressed: () => s.restoreDates(prev)),
  ));
}

// ---------------------------------------------------------------- entrada rápida

Future<void> quickAdd(BuildContext context, Store s, {String? date, String? groupId, String status = 'todo'}) {
  final c = TextEditingController();
  Task build() {
    final q = parseQuick(c.text, date, s.groupsOf());
    return Task(
      id: newId(),
      title: q.title,
      space: s.space,
      date: q.date,
      time: q.time,
      prio: q.prio,
      recur: q.recur,
      groupId: q.groupId ?? groupId,
      status: status,
    );
  }

  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, sheetBottom(ctx)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: s.space == 'w' ? 'Nuevo pendiente de trabajo' : 'Nuevo pendiente personal',
            helperText: 'Puedes escribir: mañana 4pm !alta #proyecto cada semana',
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) {
            final t = build();
            if (t.title.isEmpty) return;
            s.saveTask(t);
            c.clear();
          },
        ),
        const SizedBox(height: 8),
        Row(children: [
          TextButton(
            onPressed: () {
              final t = build();
              Navigator.pop(ctx);
              openEditor(context, s, t, isNew: true);
            },
            child: const Text('Más opciones'),
          ),
          const Spacer(),
          FilledButton(
            onPressed: () {
              final t = build();
              if (t.title.isEmpty) return;
              s.saveTask(t);
              Navigator.pop(ctx);
            },
            child: const Text('Agregar'),
          ),
        ]),
      ]),
    ),
  );
}

// ---------------------------------------------------------------- fila de tarea

class TaskTile extends StatelessWidget {
  const TaskTile(
      {super.key, required this.s, required this.t, this.showDate = false, this.showTime = true, this.selectable = true});
  final Store s;
  final Task t;
  final bool showDate, showTime, selectable;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final g = s.groupById(t.groupId);
    final td = today();
    final meta = <InlineSpan>[];
    void add(String txt, [Color? c]) {
      if (meta.isNotEmpty) meta.add(const TextSpan(text: '  ·  '));
      meta.add(TextSpan(text: txt, style: c != null ? TextStyle(color: c, fontWeight: FontWeight.w600) : null));
    }

    if (t.overdue(td)) {
      add('${niceDate(t.date)} (atrasada)', cs.error);
    } else if (showDate && t.date != null) {
      add(niceDate(t.date));
    }
    if (showTime && t.time != null) add(t.time!);
    if (g != null) {
      meta.add(WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: EdgeInsets.only(left: meta.isEmpty ? 0 : 0, right: 4),
          child: CircleAvatar(radius: 4, backgroundColor: hexColor(g.color)),
        ),
      ));
      meta.add(TextSpan(text: g.name));
    }
    if (t.prio == 'alta' && !t.done) add('alta', cs.error);
    if (t.recur != 'none') add('↻ ${recurNames[t.recur]!.toLowerCase()}');
    if (t.status == 'waiting' && t.waitingSince != null && !t.done) {
      add('esperando ${dayDiff(t.waitingSince!, td)} d', cs.secondary);
    }

    final sel = selectable && s.selected.contains(t.id);
    return ListTile(
      selected: sel,
      selectedTileColor: cs.primary.withValues(alpha: .12),
      contentPadding: const EdgeInsets.only(left: 4, right: 12),
      onLongPress: selectable ? () => s.toggleSel(t.id) : null,
      leading: Checkbox(
        value: t.done,
        shape: const CircleBorder(),
        activeColor: t.space == 'w' ? cs.primary : cs.secondary,
        onChanged: (v) {
          s.setDone(t, v ?? false);
          if (v == true) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(
                content: Text('Hecho: ${t.title}'),
                duration: const Duration(seconds: 3),
                action: SnackBarAction(label: 'Deshacer', onPressed: () => s.setDone(t, false)),
              ));
          }
        },
      ),
      title: Text(
        t.title,
        style: TextStyle(
          decoration: t.done ? TextDecoration.lineThrough : null,
          color: t.done ? cs.onSurfaceVariant : null,
        ),
      ),
      subtitle: meta.isEmpty
          ? null
          : Text.rich(TextSpan(children: meta), style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
      onTap: () => selectable && s.selecting ? s.toggleSel(t.id) : openEditor(context, s, t),
    );
  }
}

Widget sectionTitle(BuildContext context, String txt, {Color? color, Widget? trailing}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 12, 4),
      child: Row(children: [
        Expanded(
          child: Text(txt.toUpperCase(),
              style: TextStyle(
                  fontSize: 12,
                  letterSpacing: .8,
                  fontWeight: FontWeight.w700,
                  color: color ?? Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
        if (trailing != null) trailing,
      ]),
    );

Widget emptyNote(BuildContext context, String txt) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      child: Text(txt, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
    );

// ---------------------------------------------------------------- Hoy

class TodayView extends StatefulWidget {
  const TodayView({super.key, required this.s});
  final Store s;
  @override
  State<TodayView> createState() => _TodayViewState();
}

class _TodayViewState extends State<TodayView> {
  final _add = TextEditingController();
  String? _dia; // null = día principal (hoy, o mañana después de las 8 pm)

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final cs = Theme.of(context).colorScheme;
    final hoy = today();
    final base = baseDay();
    final td = _dia ?? base; // día que se está viendo
    final esHoy = td == base; // vista principal: incluye lo que quedó atrasado
    final despuesDe8 = base != hoy;
    final off = dayDiff(hoy, td);
    final titulo = off == 0
        ? 'Hoy'
        : off == -1
            ? 'Ayer'
            : off == 1
                ? 'Mañana'
                : (() {
                    final x = DateFormat("EEE d MMM", 'es').format(pd(td)).replaceAll('.', '');
                    return '${x[0].toUpperCase()}${x.substring(1)}';
                  })();
    void ir(int n) => setState(() {
          final d = addD(td, n);
          _dia = d == base ? null : d;
        });
    final mine = s.tasks.where((t) => t.space == s.space).toList();
    final overdue = esHoy ? (mine.where((t) => t.overdue(td)).toList()..sort(sortTasks)) : <Task>[];
    final todays = mine.where((t) => t.date == td).toList()..sort(sortTasks);
    final check = todays.where((t) => t.time == null).toList();
    final timed = todays.where((t) => t.time != null).toList();
    final waiting = esHoy && s.space == 'w'
        ? (mine.where((t) => t.status == 'waiting' && !t.done && t.date != td && !t.overdue(td)).toList()
          ..sort((a, b) => (a.waitingSince ?? '').compareTo(b.waitingSince ?? '')))
        : <Task>[];
    final pending = todays.where((t) => !t.done).length + overdue.length;
    final head = DateFormat("EEEE d 'de' MMMM", 'es').format(pd(td));

    return GestureDetector(
      // Deslizar a los lados también cambia de día.
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v.abs() > 300) ir(v < 0 ? 1 : -1);
      },
      child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 16, 0),
        child: Row(children: [
          IconButton(tooltip: 'Día anterior', icon: const Icon(Icons.chevron_left), onPressed: () => ir(-1)),
          GestureDetector(
            onTap: esHoy ? null : () => setState(() => _dia = null),
            child: Text(titulo,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          IconButton(tooltip: 'Día siguiente', icon: const Icon(Icons.chevron_right), onPressed: () => ir(1)),
          const Spacer(),
          if (!esHoy)
            TextButton(
                onPressed: () => setState(() => _dia = null),
                child: Text(despuesDe8 ? 'Ir a mañana' : 'Ir a hoy')),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Text(
          '${head[0].toUpperCase()}${head.substring(1)} · ${pending == 0 ? 'todo al día' : '$pending pendiente${pending == 1 ? '' : 's'}'}',
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
      ),
      if (overdue.isNotEmpty) ...[
        sectionTitle(context, despuesDe8 && esHoy ? 'Quedaron pendientes' : 'Atrasados', color: cs.error),
        for (final t in overdue) TaskTile(s: s, t: t),
      ],
      sectionTitle(context, 'Por hacer',
          trailing: pending == 0
              ? null
              : TextButton.icon(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  icon: const Icon(Icons.event_repeat, size: 18),
                  label: const Text('Mover varios'),
                  onPressed: () => s.selectAll(esHoy
                      ? pendingToday(s).map((t) => t.id)
                      : todays.where((t) => !t.done).map((t) => t.id)),
                )),
      if (s.selecting)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text('Toca para quitar o agregar. Luego usa el botón de calendario arriba.',
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: TextField(
          controller: _add,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.add),
            hintText: 'Agregar a ${titulo.toLowerCase()}',
            border: const UnderlineInputBorder(),
          ),
          onSubmitted: (txt) {
            final q = parseQuick(txt, td, s.groupsOf());
            if (q.title.isEmpty) return;
            s.saveTask(Task(
              id: newId(),
              title: q.title,
              space: s.space,
              date: q.date,
              time: q.time,
              prio: q.prio,
              recur: q.recur,
              groupId: q.groupId,
            ));
            _add.clear();
          },
        ),
      ),
      if (check.isEmpty) emptyNote(context, off == 0 ? 'Nada en la lista de hoy.' : 'Nada para este día.'),
      for (final t in check) TaskTile(s: s, t: t),
      if (timed.isNotEmpty) ...[
        sectionTitle(context, 'Con horario'),
        for (final t in timed) TaskTile(s: s, t: t),
      ],
      if (waiting.isNotEmpty) ...[
        sectionTitle(context, 'Esperando respuesta', color: cs.secondary),
        for (final t in waiting) TaskTile(s: s, t: t, showDate: true),
      ],
    ]),
    );
  }
}

// ---------------------------------------------------------------- Calendario

class CalendarView extends StatefulWidget {
  const CalendarView({super.key, required this.s});
  final Store s;
  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  String sel = today();

  String _weekStart(String d) {
    final x = pd(d);
    return addD(d, -((x.weekday + 6) % 7)); // lunes
  }

  void _move(int dir) {
    setState(() {
      if (widget.s.calMode == 'semana') {
        sel = addD(sel, 7 * dir);
      } else {
        final x = pd(sel);
        sel = ymd(DateTime(x.year, x.month + dir, 1));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final cs = Theme.of(context).colorScheme;
    final accent = s.space == 'w' ? cs.primary : cs.secondary;
    final td = today();
    final mine = s.tasks.where((t) => t.space == s.space && t.date != null).toList();
    final byDay = <String, List<Task>>{};
    for (final t in mine) {
      (byDay[t.date!] ??= []).add(t);
    }
    final week = s.calMode == 'semana';
    final x = pd(sel);
    final title = week
        ? () {
            final a = pd(_weekStart(sel)), b = pd(addD(_weekStart(sel), 6));
            return a.month == b.month
                ? '${a.day}–${b.day} de ${meses[a.month - 1]}'
                : '${a.day} ${meses[a.month - 1].substring(0, 3)} – ${b.day} ${meses[b.month - 1].substring(0, 3)}';
          }()
        : '${meses[x.month - 1][0].toUpperCase()}${meses[x.month - 1].substring(1)} ${x.year}';

    Widget dayCell(String d, {bool dim = false, bool big = false}) {
      final n = (byDay[d] ?? []).where((t) => !t.done).length;
      final isSel = d == sel, isToday = d == td;
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => sel = d),
        child: Container(
          margin: const EdgeInsets.all(2),
          padding: EdgeInsets.symmetric(vertical: big ? 8 : 4),
          decoration: BoxDecoration(
            color: isSel ? accent : (isToday ? accent.withValues(alpha: .12) : null),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (big)
              Text(DateFormat('EEE', 'es').format(pd(d)).substring(0, 2).toUpperCase(),
                  style: TextStyle(fontSize: 11, color: isSel ? Colors.white70 : cs.onSurfaceVariant)),
            Text('${pd(d).day}',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: isSel ? Colors.white : (dim ? cs.outline : null),
                )),
            const SizedBox(height: 2),
            SizedBox(
              height: 6,
              child: n == 0
                  ? null
                  : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      for (var i = 0; i < (n > 3 ? 3 : n); i++)
                        Container(
                          width: 5,
                          height: 5,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                              color: isSel ? Colors.white : accent, shape: BoxShape.circle),
                        ),
                    ]),
            ),
          ]),
        ),
      );
    }

    Widget grid;
    if (week) {
      final ws = _weekStart(sel);
      grid = Row(children: [for (var i = 0; i < 7; i++) Expanded(child: dayCell(addD(ws, i), big: true))]);
    } else {
      final first = ymd(DateTime(x.year, x.month, 1));
      final start = _weekStart(first);
      final rows = <Widget>[
        Row(children: [
          for (final d in const ['L', 'M', 'M', 'J', 'V', 'S', 'D'])
            Expanded(
                child: Center(
                    child: Text(d, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)))),
        ]),
      ];
      var d = start;
      for (var r = 0; r < 6; r++) {
        if (r > 3 && pd(d).month != x.month) break;
        final cells = <Widget>[];
        for (var i = 0; i < 7; i++) {
          cells.add(Expanded(child: dayCell(d, dim: pd(d).month != x.month)));
          d = addD(d, 1);
        }
        rows.add(Row(children: cells));
      }
      grid = Column(children: rows);
    }

    final list = (byDay[sel] ?? [])..sort(sortTasks);
    return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Row(children: [
          IconButton(onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
          Expanded(
              child: Text(title,
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
          IconButton(onPressed: () => _move(1), icon: const Icon(Icons.chevron_right)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          SegmentedButton<String>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: 'semana', label: Text('Semana')),
              ButtonSegment(value: 'mes', label: Text('Mes')),
            ],
            selected: {s.calMode},
            onSelectionChanged: (v) => s.setUi(cal: v.first),
          ),
          const Spacer(),
          TextButton(onPressed: () => setState(() => sel = td), child: const Text('Hoy')),
        ]),
      ),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), child: grid),
      const Divider(height: 1),
      sectionTitle(context, niceDate(sel) == 'Hoy' ? 'Hoy' : DateFormat("EEEE d 'de' MMMM", 'es').format(pd(sel)),
          trailing: IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add),
            onPressed: () => quickAdd(context, s, date: sel),
          )),
      if (list.isEmpty) emptyNote(context, 'Sin pendientes este día.'),
      for (final t in list) TaskTile(s: s, t: t),
    ]);
  }
}

// ---------------------------------------------------------------- Proyectos / listas

class GroupsView extends StatelessWidget {
  const GroupsView({super.key, required this.s});
  final Store s;

  @override
  Widget build(BuildContext context) {
    final work = s.space == 'w';
    if (work) OcStore.i.cargarSiHaceFalta();
    return ListenableBuilder(
      listenable: OcStore.i,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final all = s.groupsOf();
        final gs = all.where((g) => g.terminado == null).toList();
        final term = all.where((g) => g.terminado != null).toList()
          ..sort((a, b) => b.terminado!.compareTo(a.terminado!));
        // Obras con código primero, de la más nueva a la más vieja.
        gs.sort((a, b) {
          if ((a.codigo == null) != (b.codigo == null)) return a.codigo == null ? 1 : -1;
          if (a.codigo != null) return b.codigo!.compareTo(a.codigo!);
          return 0;
        });
        final loose = s.tasks.where((t) => t.space == s.space && t.groupId == null && !t.done).length;
        final sinObra = work ? OcStore.i.deObra(null) : <Oc>[];
        return RefreshIndicator(
          onRefresh: OcStore.i.load,
          child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(children: [
                Expanded(
                  child: Text(work ? 'Proyectos' : 'Listas',
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => editGroup(context, s, null),
                  icon: const Icon(Icons.add),
                  label: Text(work ? 'Proyecto' : 'Lista'),
                ),
              ]),
            ),
            if (all.isEmpty) emptyNote(context, work ? 'Aún no tienes proyectos.' : 'Aún no tienes listas.'),
            for (final g in gs)
              Builder(builder: (context) {
                final ts = s.tasks.where((t) => t.groupId == g.id).toList();
                final done = ts.where((t) => t.done).length;
                final open = ts.length - done;
                final ocs = resumenOcs(OcStore.i.deObra(g.id));
                final sub = [if (g.cliente != null) g.cliente!, if (g.propuesta != null) g.propuesta!].join(' · ');
                return Card(
                  margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: ListTile(
                    leading: CircleAvatar(backgroundColor: hexColor(g.color), radius: 8),
                    title: Text(g.titulo, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (sub.isNotEmpty) Text(sub, style: const TextStyle(fontSize: 12)),
                      Text('$open pendiente${open == 1 ? '' : 's'} · $done hecho${done == 1 ? '' : 's'}'),
                      if (ocs.isNotEmpty) Text(ocs, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: ts.isEmpty ? 0 : done / ts.length,
                          minHeight: 5,
                          color: hexColor(g.color),
                          backgroundColor: cs.surfaceContainerHighest,
                        ),
                      ),
                    ]),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GroupPage(s: s, groupId: g.id))),
                  ),
                );
              }),
            if (loose > 0)
              Card(
                margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: ListTile(
                  leading: Icon(Icons.inbox_outlined, color: cs.onSurfaceVariant),
                  title: Text(work ? 'Sin proyecto' : 'Sin lista'),
                  subtitle: Text('$loose pendiente${loose == 1 ? '' : 's'}'),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GroupPage(s: s, groupId: null))),
                ),
              ),
            if (sinObra.isNotEmpty)
              Card(
                margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: ListTile(
                  leading: Icon(Icons.receipt_long_outlined, color: cs.onSurfaceVariant),
                  title: const Text('OC sin obra'),
                  subtitle: Text('${sinObra.length} por asignar'),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SinObraPage(s: s))),
                ),
              ),
            if (term.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Theme(
                  data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    title: Text('${work ? 'Terminados' : 'Terminadas'} · ${term.length}',
                        style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
                    children: [
                      for (final g in term)
                        ListTile(
                          leading: Icon(Icons.check, color: cs.onSurfaceVariant),
                          title: Text(g.titulo, style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
                          subtitle: Text([
                            if (OcStore.i.deObra(g.id).isNotEmpty) '${OcStore.i.deObra(g.id).length} OC',
                            'terminado ${g.terminado}',
                          ].join(' · ')),
                          trailing: OutlinedButton(
                            onPressed: () => s.saveGroup(g.copyWith(reabrir: true)),
                            child: const Text('Reabrir'),
                          ),
                          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GroupPage(s: s, groupId: g.id))),
                        ),
                    ],
                  ),
                ),
              ),
          ]),
        );
      },
    );
  }
}

Future<void> editGroup(BuildContext context, Store s, Group? g) async {
  final work = s.space == 'w';
  final c = TextEditingController(text: g?.name ?? '');
  var color = g?.color ?? groupColors[s.groupsOf().length % groupColors.length];
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(g == null ? (work ? 'Nuevo proyecto' : 'Nueva lista') : 'Editar'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: c,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nombre'),
            onSubmitted: (_) => Navigator.pop(ctx, true),
          ),
          const SizedBox(height: 16),
          Wrap(spacing: 8, children: [
            for (final h in groupColors)
              GestureDetector(
                onTap: () => set(() => color = h),
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: hexColor(h),
                  child: color == h ? const Icon(Icons.check, color: Colors.white, size: 18) : null,
                ),
              ),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
        ],
      ),
    ),
  );
  final name = c.text.trim();
  if (ok != true || name.isEmpty) return;
  await s.saveGroup(g == null
      ? Group(id: newId(), name: name, space: s.space, color: color)
      : g.copyWith(name: name, color: color));
}

class GroupPage extends StatelessWidget {
  const GroupPage({super.key, required this.s, required this.groupId});
  final Store s;
  final String? groupId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([s, OcStore.i]),
        builder: (context, _) {
          final cs = Theme.of(context).colorScheme;
          final g = s.groupById(groupId);
          if (groupId != null && g == null) {
            return const Scaffold(body: Center(child: Text('Este proyecto ya no existe.')));
          }
          final space = g?.space ?? s.space;
          final work = space == 'w';
          final ts = s.tasks.where((t) => t.space == space && t.groupId == groupId).toList()..sort(sortTasks);
          final name = g?.titulo ?? (work ? 'Sin proyecto' : 'Sin lista');
          // Una obra (con código o con OC) muestra dos pestañas: OC y Pendientes.
          final nOc = OcStore.i.deObra(groupId).length;
          final obra = work && g != null && (g.codigo != null || nOc > 0);
          final open = ts.where((t) => !t.done).length;
          final page = Scaffold(
            appBar: AppBar(
              title: Row(children: [
                if (g != null) ...[CircleAvatar(radius: 7, backgroundColor: hexColor(g.color)), const SizedBox(width: 10)],
                Flexible(child: Text(name, overflow: TextOverflow.ellipsis)),
              ]),
              bottom: obra ? TabBar(tabs: [Tab(text: 'OC ($nOc)'), Tab(text: 'Pendientes ($open)')]) : null,
              actions: [
                if (g != null)
                  PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'edit') editGroup(context, s, g);
                      if (v == 'fin') terminarGrupo(context, s, g);
                      if (v == 'reabrir') s.saveGroup(g.copyWith(reabrir: true));
                      if (v == 'del') {
                        final yes = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(work ? '¿Eliminar el proyecto?' : '¿Eliminar la lista?'),
                            content: Text('Se borran "${g.name}", sus ${ts.length} tareas'
                            '${nOc > 0 ? ' y sus $nOc OC' : ''}. Podrás deshacerlo unos segundos.'),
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
                        if (yes != true || !context.mounted) return;
                        final messenger = ScaffoldMessenger.of(context);
                        Navigator.pop(context);
                        final (gg, old) = await s.deleteGroup(g);
                        OcStore.i.quitarDeObra(gg.id);
                        messenger.showSnackBar(SnackBar(
                          content: Text('Eliminado: ${gg.name}${old.isEmpty ? '' : ' y ${old.length} tareas'}'),
                          duration: const Duration(seconds: 6),
                          action: SnackBarAction(
                            label: 'Deshacer',
                            onPressed: () async {
                              await s.restoreGroup(gg, old);
                              // la base devuelve las OC al volver el proyecto; se recargan en cuanto se guarde
                              Future.delayed(const Duration(seconds: 3), OcStore.i.load);
                            },
                          ),
                        ));
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Cambiar nombre o color')),
                      g.terminado == null
                          ? const PopupMenuItem(value: 'fin', child: Text('Dar por terminado'))
                          : const PopupMenuItem(value: 'reabrir', child: Text('Reabrir')),
                      PopupMenuItem(
                        value: 'del',
                        child: Text(work ? 'Eliminar proyecto' : 'Eliminar lista', style: TextStyle(color: cs.error)),
                      ),
                    ],
                  ),
              ],
            ),
            floatingActionButton: FloatingActionButton(
              backgroundColor: work ? cs.primary : cs.secondary,
              foregroundColor: Colors.white,
              onPressed: () => quickAdd(context, s, groupId: groupId),
              child: const Icon(Icons.add),
            ),
            body: !obra
                ? (work ? _Kanban(s: s, tasks: ts, groupId: groupId) : _List(s: s, tasks: ts))
                : TabBarView(children: [
                    ObraOcs(s: s, g: g),
                    _Kanban(s: s, tasks: ts, groupId: groupId),
                  ]),
          );
          return obra ? DefaultTabController(length: 2, child: page) : page;
        },
      );
}

class _List extends StatelessWidget {
  const _List({required this.s, required this.tasks});
  final Store s;
  final List<Task> tasks;
  @override
  Widget build(BuildContext context) {
    final open = tasks.where((t) => !t.done).toList();
    final done = tasks.where((t) => t.done).toList();
    return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
      if (open.isEmpty) emptyNote(context, 'Nada pendiente aquí.'),
      for (final t in open) TaskTile(s: s, t: t, showDate: true, selectable: false),
      if (done.isNotEmpty) ...[
        sectionTitle(context, 'Hechos (${done.length})'),
        for (final t in done) TaskTile(s: s, t: t, showDate: true, selectable: false),
      ],
    ]);
  }
}

/// Tablero por estado; en el teléfono las columnas se deslizan de lado.
class _Kanban extends StatelessWidget {
  const _Kanban({required this.s, required this.tasks, required this.groupId});
  final Store s;
  final List<Task> tasks;
  final String? groupId;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final w = MediaQuery.of(context).size.width;
    final colW = w < 600 ? w * .84 : 300.0;
    final colColors = [cs.primary, cs.tertiary, cs.secondary, Colors.green];
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
      children: [
        for (var i = 0; i < statusList.length; i++)
          Builder(builder: (context) {
            final (k, label) = statusList[i];
            final items = tasks.where((t) => t.st == k).toList();
            return DragTarget<Task>(
              onWillAcceptWithDetails: (d) => d.data.st != k,
              onAcceptWithDetails: (d) => s.setStatus(d.data, k),
              builder: (context, cand, _) => Container(
                width: colW,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: cand.isNotEmpty ? colColors[i].withValues(alpha: .10) : cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 6, 6),
                    child: Row(children: [
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: colColors[i], shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Expanded(child: Text('$label (${items.length})', style: const TextStyle(fontWeight: FontWeight.w600))),
                      if (k != 'done')
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.add, size: 20),
                          onPressed: () => quickAdd(context, s, groupId: groupId, status: k),
                        ),
                    ]),
                  ),
                  Expanded(
                    child: ListView(padding: const EdgeInsets.fromLTRB(6, 0, 6, 8), children: [
                      for (final t in items)
                        LongPressDraggable<Task>(
                          data: t,
                          feedback: Material(
                            elevation: 6,
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                                width: colW - 20,
                                child: Padding(padding: const EdgeInsets.all(14), child: Text(t.title))),
                          ),
                          childWhenDragging: Opacity(opacity: .3, child: _card(context, t)),
                          child: _card(context, t),
                        ),
                    ]),
                  ),
                ]),
              ),
            );
          }),
      ],
    );
  }

  Widget _card(BuildContext context, Task t) => Card(
        margin: const EdgeInsets.symmetric(vertical: 3),
        child: Column(children: [
          TaskTile(s: s, t: t, showDate: true, selectable: false),
          // Mover de columna sin arrastrar
          Align(
            alignment: Alignment.centerRight,
            child: PopupMenuButton<String>(
              tooltip: 'Mover a',
              icon: const Icon(Icons.swap_horiz, size: 18),
              onSelected: (k) => s.setStatus(t, k),
              itemBuilder: (_) => [
                for (final (k, l) in statusList)
                  if (k != t.st) PopupMenuItem(value: k, child: Text('Mover a: $l')),
              ],
            ),
          ),
        ]),
      );
}
