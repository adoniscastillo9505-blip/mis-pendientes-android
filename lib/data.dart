import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'model.dart';
import 'widget_sync.dart';

SupabaseClient get db => Supabase.instance.client;

final _rnd = Random.secure();
String newId() {
  const c = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(20, (_) => c[_rnd.nextInt(c.length)]).join();
}

/// Estado de la app: tareas y proyectos en vivo desde Supabase.
class Store extends ChangeNotifier {
  List<Task> tasks = [];
  List<Group> groups = [];
  bool ready = false;
  String? error;

  // Vista recordada entre dispositivos (tabla user_config).
  String space = 'w';
  String view = 'hoy';
  String calMode = 'semana';
  String claudeProject = ''; // liga del proyecto "Pendientes" en Claude
  Map<String, dynamic> _ui = {};

  StreamSubscription? _ts, _gs, _cs;
  Timer? _uiTimer, _wTimer;
  bool _gotT = false, _gotG = false;

  void start() {
    _ts = db.from('tasks').stream(primaryKey: ['id']).listen((rows) {
      tasks = rows.map(Task.fromJson).toList();
      _gotT = true;
      _changed();
    }, onError: _err);
    _gs = db.from('groups').stream(primaryKey: ['id']).listen((rows) {
      groups = rows.map(Group.fromJson).toList()
        ..sort((a, b) => (a.createdAt ?? DateTime(2000)).compareTo(b.createdAt ?? DateTime(2000)));
      _gotG = true;
      _changed();
    }, onError: _err);
    _loadUi();
  }

  void _err(Object e) {
    error = 'Sin conexión con el servidor. Lo que ves puede no estar al día.';
    notifyListeners();
  }

  void _changed() {
    ready = _gotT && _gotG;
    error = null;
    notifyListeners();
    _wTimer?.cancel();
    _wTimer = Timer(const Duration(milliseconds: 400), () => pushWidget(tasks, groups));
  }

  Future<void> _loadUi() async {
    try {
      final r = await db.from('user_config').select('ui').maybeSingle();
      final ui = (r?['ui'] as Map?)?.cast<String, dynamic>() ?? {};
      _ui = ui;
      if (ui['space'] is String) space = ui['space'];
      if (ui['view'] is String && const ['hoy', 'calendario', 'proyectos'].contains(ui['view'])) view = ui['view'];
      if (ui['cal'] is String) calMode = ui['cal'];
      if (ui['claude_project'] is String) claudeProject = ui['claude_project'];
      notifyListeners();
    } catch (_) {}
  }

  void setUi({String? space, String? view, String? cal, String? project}) {
    if (project != null) claudeProject = project;
    if (space != null) this.space = space;
    if (view != null) this.view = view;
    if (cal != null) calMode = cal;
    notifyListeners();
    _uiTimer?.cancel();
    _uiTimer = Timer(const Duration(milliseconds: 1200), () async {
      _ui = {..._ui, 'space': this.space, 'view': this.view, 'cal': calMode, 'claude_project': claudeProject};
      try {
        await db.from('user_config').upsert({
          'user_id': db.auth.currentUser!.id,
          'ui': _ui,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
      } catch (_) {}
    });
  }

  List<Group> groupsOf([String? sp]) => groups.where((g) => g.space == (sp ?? space)).toList();
  Group? groupById(String? id) {
    for (final g in groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  Task? taskById(String id) {
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  // ----- Selección múltiple -----
  final Set<String> selected = {};
  bool get selecting => selected.isNotEmpty;
  void toggleSel(String id) {
    if (!selected.remove(id)) selected.add(id);
    notifyListeners();
  }

  void selectAll(Iterable<String> ids) {
    selected.addAll(ids);
    notifyListeners();
  }

  void clearSel() {
    if (selected.isEmpty) return;
    selected.clear();
    notifyListeners();
  }

  /// Cambia la fecha de varias tareas de golpe. Devuelve las fechas anteriores (para deshacer).
  Future<Map<String, String?>> moveTasks(Iterable<String> ids, String? date) async {
    final list = ids.toList();
    final prev = <String, String?>{};
    for (final t in tasks) {
      if (list.contains(t.id)) {
        prev[t.id] = t.date;
        t.date = date;
      }
    }
    notifyListeners();
    try {
      await db.from('tasks').update({'date': date}).inFilter('id', list);
    } catch (e) {
      _err(e);
    }
    return prev;
  }

  Future<void> restoreDates(Map<String, String?> prev) async {
    final byDate = <String?, List<String>>{};
    prev.forEach((id, d) => (byDate[d] ??= []).add(id));
    for (final e in byDate.entries) {
      await moveTasks(e.value, e.key);
    }
  }

  Future<void> completeMany(Iterable<String> ids) async {
    final list = ids.toList();
    for (final t in tasks) {
      if (list.contains(t.id)) {
        t.done = true;
        t.status = 'done';
      }
    }
    notifyListeners();
    try {
      await db.from('tasks').update({'done': true}).inFilter('id', list);
    } catch (e) {
      _err(e);
    }
  }

  // ----- Escritura (optimista: se ve al instante y luego se guarda) -----

  Future<void> saveTask(Task t) async {
    if (t.time != null && t.time!.isEmpty) t.time = null;
    if (t.date != null && t.date!.isEmpty) t.date = null;
    if (t.recur != 'none' && t.date == null) t.date = today();
    final i = tasks.indexWhere((x) => x.id == t.id);
    if (i >= 0) {
      tasks[i] = t;
    } else {
      tasks.add(t);
    }
    notifyListeners();
    try {
      await db.from('tasks').upsert(t.toRow());
    } catch (e) {
      _err(e);
    }
  }

  Future<void> setDone(Task t, bool on) async {
    final n = t.copy()
      ..done = on
      ..status = on ? 'done' : (t.status == 'done' ? 'todo' : t.status);
    final i = tasks.indexWhere((x) => x.id == t.id);
    if (i >= 0) tasks[i] = n;
    notifyListeners();
    try {
      await db.from('tasks').update({'done': on, if (!on) 'status': n.status}).eq('id', t.id);
    } catch (e) {
      _err(e);
    }
  }

  Future<void> setStatus(Task t, String st) async {
    final n = t.copy()
      ..status = st
      ..done = st == 'done';
    final i = tasks.indexWhere((x) => x.id == t.id);
    if (i >= 0) tasks[i] = n;
    notifyListeners();
    try {
      await db.from('tasks').update({'status': st, 'done': st == 'done'}).eq('id', t.id);
    } catch (e) {
      _err(e);
    }
  }

  Future<void> deleteTask(Task t) async {
    tasks.removeWhere((x) => x.id == t.id);
    notifyListeners();
    try {
      await db.from('tasks').delete().eq('id', t.id);
    } catch (e) {
      _err(e);
    }
  }

  Future<void> saveGroup(Group g) async {
    final i = groups.indexWhere((x) => x.id == g.id);
    if (i >= 0) {
      groups[i] = g;
    } else {
      groups.add(g);
    }
    notifyListeners();
    try {
      await db.from('groups').upsert(g.toRow());
    } catch (e) {
      _err(e);
    }
  }

  /// Borra el proyecto o lista y sus tareas. Devuelve lo borrado para deshacer.
  Future<(Group, List<Task>)> deleteGroup(Group g) async {
    final ts = tasks.where((t) => t.groupId == g.id).toList();
    groups.removeWhere((x) => x.id == g.id);
    tasks.removeWhere((t) => t.groupId == g.id);
    notifyListeners();
    try {
      await db.from('groups').delete().eq('id', g.id); // las tareas caen en cascada
    } catch (e) {
      _err(e);
    }
    return (g, ts);
  }

  Future<void> restoreGroup(Group g, List<Task> ts) async {
    await saveGroup(g);
    if (ts.isEmpty) return;
    tasks.addAll(ts);
    notifyListeners();
    try {
      await db.from('tasks').upsert(ts.map((t) => {...t.toRow(), 'status': t.status}).toList());
    } catch (e) {
      _err(e);
    }
  }

  @override
  void dispose() {
    _ts?.cancel();
    _gs?.cancel();
    _cs?.cancel();
    _uiTimer?.cancel();
    _wTimer?.cancel();
    super.dispose();
  }
}
