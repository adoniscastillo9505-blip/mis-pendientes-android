import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'model.dart';
import 'widget_sync.dart';

SupabaseClient get db => Supabase.instance.client;

final _rnd = Random.secure();
String newId() {
  const c = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(20, (_) => c[_rnd.nextInt(c.length)]).join();
}

Map<String, dynamic> _taskMap(Task t) => {
      ...t.toRow(),
      'waiting_since': t.waitingSince,
      'created_at': t.createdAt?.toIso8601String(),
    };
Map<String, dynamic> _groupMap(Group g) => {
      ...g.toRow(),
      'created_at': g.createdAt?.toIso8601String(),
      'codigo': g.codigo,
      'cliente': g.cliente,
      'propuesta': g.propuesta,
    };

/// Estado de la app: tareas y proyectos en vivo desde Supabase.
/// Funciona sin conexión: guarda una copia en el teléfono y una cola de cambios
/// que se sube sola en cuanto vuelve la conexión.
class Store extends ChangeNotifier with WidgetsBindingObserver {
  List<Task> tasks = [];
  List<Group> groups = [];
  bool ready = false;
  String? error;

  // Vista recordada entre dispositivos (tabla user_config).
  String space = 'w';
  String view = 'hoy';
  String calMode = 'semana';
  String claudeProject = '';
  Map<String, dynamic> _ui = {};

  StreamSubscription? _ts, _gs, _cs;
  Timer? _uiTimer, _wTimer, _saveTimer, _retry;
  bool _gotT = false, _gotG = false;

  // ----- Copia local y cola de cambios pendientes -----
  SharedPreferences? _prefs;
  String _uid = '';
  List<Map<String, dynamic>> _serverTasks = [], _serverGroups = [];
  final List<Map<String, dynamic>> _outbox = [];
  bool _offline = false, _streamsDown = false, _flushing = false;

  int get pending => _outbox.length;
  bool get offline => _offline || _streamsDown;

  String get _kCache => 'cache_v1_$_uid';
  String get _kOutbox => 'outbox_v1_$_uid';

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    _uid = db.auth.currentUser?.id ?? '';
    try {
      _prefs = await SharedPreferences.getInstance();
      final c = _prefs!.getString(_kCache);
      if (c != null) {
        final j = jsonDecode(c) as Map<String, dynamic>;
        _serverTasks = (j['tasks'] as List).cast<Map<String, dynamic>>();
        _serverGroups = (j['groups'] as List).cast<Map<String, dynamic>>();
      }
      final o = _prefs!.getString(_kOutbox);
      if (o != null) _outbox.addAll((jsonDecode(o) as List).cast<Map<String, dynamic>>());
      if (c != null) {
        _rebuild();
        ready = true;
        _status();
        notifyListeners();
      }
    } catch (_) {}
    _listen();
    _loadUi();
    _retry = Timer.periodic(const Duration(seconds: 20), (_) => _reconnect());
    _flush();
  }

  void _listen() {
    _ts?.cancel();
    _gs?.cancel();
    _ts = db.from('tasks').stream(primaryKey: ['id']).listen((rows) {
      _serverTasks = rows;
      _gotT = true;
      _fromServer();
    }, onError: _err);
    _gs = db.from('groups').stream(primaryKey: ['id']).listen((rows) {
      _serverGroups = rows;
      _gotG = true;
      _fromServer();
    }, onError: _err);
  }

  void _reconnect() {
    if (_outbox.isNotEmpty) _flush();
    if (_streamsDown) {
      _streamsDown = false;
      _listen();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st == AppLifecycleState.resumed) {
      _flush();
      _streamsDown = false;
      _listen(); // vuelve a traer todo, por si cambió algo mientras la app estaba en segundo plano
    }
  }

  void _err(Object e) {
    _streamsDown = true;
    _status();
    notifyListeners();
  }

  void _fromServer() {
    _streamsDown = false;
    if (!(_gotT && _gotG) && !ready) return;
    ready = true;
    _rebuild();
    _status();
    _local(save: true);
  }

  void _status() {
    if (offline) {
      error = _outbox.isEmpty
          ? 'Sin conexión. Estás viendo lo guardado en el teléfono.'
          : 'Sin conexión. ${_outbox.length} ${_outbox.length == 1 ? 'cambio se subirá' : 'cambios se subirán'} cuando vuelva la conexión.';
    } else {
      error = null;
    }
  }

  /// Lo del servidor + los cambios que aún no se suben.
  void _rebuild() {
    final ts = {for (final r in _serverTasks) r['id'] as String: Map<String, dynamic>.from(r)};
    final gs = {for (final r in _serverGroups) r['id'] as String: Map<String, dynamic>.from(r)};
    for (final op in _outbox) {
      final m = op['tb'] == 'tasks' ? ts : gs;
      switch (op['t']) {
        case 'upsert':
          for (final r in (op['rows'] as List).cast<Map<String, dynamic>>()) {
            m[r['id'] as String] = {...?m[r['id']], ...r};
          }
        case 'update':
          final set = (op['set'] as Map).cast<String, dynamic>();
          for (final id in (op['ids'] as List).cast<String>()) {
            if (m[id] != null) m[id] = {...m[id]!, ...set};
          }
        case 'delete':
          for (final id in (op['ids'] as List).cast<String>()) {
            m.remove(id);
            if (op['tb'] == 'groups') ts.removeWhere((_, t) => t['group_id'] == id);
          }
      }
    }
    tasks = ts.values.map(Task.fromJson).toList();
    groups = gs.values.map(Group.fromJson).toList()
      ..sort((a, b) => (a.createdAt ?? DateTime(2100)).compareTo(b.createdAt ?? DateTime(2100)));
  }

  /// Avisar a la pantalla, guardar la copia local y refrescar el widget.
  void _local({bool save = true}) {
    notifyListeners();
    _wTimer?.cancel();
    _wTimer = Timer(const Duration(milliseconds: 400), () => pushWidget(tasks, groups));
    if (save) {
      _saveTimer?.cancel();
      _saveTimer = Timer(const Duration(milliseconds: 600), () {
        _prefs?.setString(_kCache, jsonEncode({
          'tasks': tasks.map(_taskMap).toList(),
          'groups': groups.map(_groupMap).toList(),
        }));
      });
    }
  }

  /// Encola un cambio, lo aplica en pantalla y trata de subirlo.
  void _queue(Map<String, dynamic> op) {
    _outbox.add(op);
    _prefs?.setString(_kOutbox, jsonEncode(_outbox));
    _rebuild();
    _status();
    _local();
    _flush();
  }

  Future<void> _flush() async {
    if (_flushing || _outbox.isEmpty) return;
    _flushing = true;
    final estabaOffline = _offline;
    try {
      while (_outbox.isNotEmpty) {
        final op = _outbox.first;
        try {
          await _send(op).timeout(const Duration(seconds: 15));
          _offline = false;
        } on PostgrestException catch (_) {
          // El servidor lo rechazó (no es falta de conexión): se descarta para no trabar la cola.
        } catch (_) {
          _offline = true;
          break;
        }
        _outbox.removeAt(0);
        _prefs?.setString(_kOutbox, jsonEncode(_outbox));
        // Lo que se ve ya incluye este cambio: tomarlo como base hasta que llegue lo del servidor.
        _serverTasks = tasks.map(_taskMap).toList();
        _serverGroups = groups.map(_groupMap).toList();
      }
    } finally {
      _flushing = false;
      if (_outbox.isEmpty && (_streamsDown || (estabaOffline && !_offline))) {
        _streamsDown = false;
        _listen();
      }
      _status();
      notifyListeners();
    }
  }

  Future<void> _send(Map<String, dynamic> op) async {
    final tb = op['tb'] as String;
    final ids = (op['ids'] as List?)?.cast<String>();
    switch (op['t']) {
      case 'upsert':
        await db.from(tb).upsert((op['rows'] as List).cast<Map<String, dynamic>>());
      case 'update':
        await db.from(tb).update((op['set'] as Map).cast<String, dynamic>()).inFilter('id', ids!);
      case 'delete':
        await db.from(tb).delete().inFilter('id', ids!);
    }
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

  // ----- Escritura: se ve al instante, se guarda en el teléfono y se sube cuando hay conexión -----

  /// Cambia la fecha de varias tareas de golpe. Devuelve las fechas anteriores (para deshacer).
  Future<Map<String, String?>> moveTasks(Iterable<String> ids, String? date) async {
    final list = ids.toList();
    final prev = <String, String?>{for (final t in tasks) if (list.contains(t.id)) t.id: t.date};
    if (list.isEmpty) return prev;
    _queue({'t': 'update', 'tb': 'tasks', 'ids': list, 'set': {'date': date}});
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
    if (list.isEmpty) return;
    _queue({'t': 'update', 'tb': 'tasks', 'ids': list, 'set': {'done': true, 'status': 'done'}});
  }

  Future<void> saveTask(Task t) async {
    if (t.time != null && t.time!.isEmpty) t.time = null;
    if (t.date != null && t.date!.isEmpty) t.date = null;
    if (t.recur != 'none' && t.date == null) t.date = today();
    _queue({'t': 'upsert', 'tb': 'tasks', 'rows': [t.toRow()]});
  }

  Future<void> setDone(Task t, bool on) async {
    final st = on ? 'done' : (t.status == 'done' ? 'todo' : t.status);
    _queue({'t': 'update', 'tb': 'tasks', 'ids': [t.id], 'set': {'done': on, 'status': st}});
  }

  Future<void> setStatus(Task t, String st) async {
    _queue({'t': 'update', 'tb': 'tasks', 'ids': [t.id], 'set': {'status': st, 'done': st == 'done'}});
  }

  Future<void> deleteTask(Task t) async {
    _queue({'t': 'delete', 'tb': 'tasks', 'ids': [t.id]});
  }

  Future<void> saveGroup(Group g) async {
    _queue({'t': 'upsert', 'tb': 'groups', 'rows': [g.toRow()]});
  }

  /// Borra el proyecto o lista y sus tareas. Devuelve lo borrado para deshacer.
  Future<(Group, List<Task>)> deleteGroup(Group g) async {
    final ts = tasks.where((t) => t.groupId == g.id).toList();
    _queue({'t': 'delete', 'tb': 'groups', 'ids': [g.id]}); // las tareas caen en cascada
    return (g, ts);
  }

  Future<void> restoreGroup(Group g, List<Task> ts) async {
    await saveGroup(g);
    if (ts.isEmpty) return;
    _queue({'t': 'upsert', 'tb': 'tasks', 'rows': ts.map((t) => t.toRow()).toList()});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ts?.cancel();
    _gs?.cancel();
    _cs?.cancel();
    _uiTimer?.cancel();
    _wTimer?.cancel();
    _saveTimer?.cancel();
    _retry?.cancel();
    super.dispose();
  }
}
