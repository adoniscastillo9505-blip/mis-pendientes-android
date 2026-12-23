import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'model.dart';

/// Lo que ve el widget en su día principal (hoy, o mañana después de las 8 pm):
/// pendientes de ese día y lo que quedó sin hacer antes,
/// primero la lista sin hora y luego los que tienen horario.
List<Map<String, dynamic>> widgetItems(List<Task> tasks, List<Group> groups, String space) {
  final t = baseDay();
  final items = tasks
      .where((x) => x.space == space && x.date != null && (x.done ? x.date == t : x.date!.compareTo(t) <= 0))
      .toList();
  items.sort((a, b) {
    if (a.done != b.done) return a.done ? 1 : -1;
    final ha = a.time != null, hb = b.time != null;
    if (ha != hb) return ha ? 1 : -1;
    final oa = a.overdue(today()), ob = b.overdue(today());
    if (oa != ob) return oa ? -1 : 1;
    return sortTasks(a, b);
  });
  String? color(String? gid) {
    for (final g in groups) {
      if (g.id == gid) return g.color;
    }
    return null;
  }

  return items
      .take(60)
      .map((x) => {
            'id': x.id,
            't': x.title,
            'd': x.done,
            'h': x.time ?? '',
            'o': x.overdue(today()),
            'c': color(x.groupId) ?? '',
          })
      .toList();
}

/// Días que el widget puede mostrar con las flechas (además de hoy).
const widgetDiasAtras = 14, widgetDiasAdelante = 30;

/// Pendientes de un día concreto (no hoy) para el widget.
List<Map<String, dynamic>> widgetDayItems(List<Task> tasks, List<Group> groups, String space, String day) {
  final items = tasks.where((x) => x.space == space && x.date == day).toList()..sort(sortTasks);
  String? color(String? gid) {
    for (final g in groups) {
      if (g.id == gid) return g.color;
    }
    return null;
  }

  return items
      .take(40)
      .map((x) => {'id': x.id, 't': x.title, 'd': x.done, 'h': x.time ?? '', 'o': false, 'c': color(x.groupId) ?? ''})
      .toList();
}

Map<String, dynamic> _days(List<Task> tasks, List<Group> groups, String space) {
  final t = today(), base = baseDay();
  final m = <String, dynamic>{};
  for (var i = -widgetDiasAtras; i <= widgetDiasAdelante; i++) {
    final d = addD(t, i);
    if (d == base) continue;
    final it = widgetDayItems(tasks, groups, space, d);
    if (it.isNotEmpty) m[d] = it;
  }
  return m;
}

Future<void> pushWidget(List<Task> tasks, List<Group> groups) async {
  if (kIsWeb) return; // en la página web no hay widget
  try {
    final w = widgetItems(tasks, groups, 'w');
    final p = widgetItems(tasks, groups, 'p');
    await HomeWidget.saveWidgetData<String>('json_w', jsonEncode(w));
    await HomeWidget.saveWidgetData<String>('json_p', jsonEncode(p));
    await HomeWidget.saveWidgetData<String>('days_w', jsonEncode(_days(tasks, groups, 'w')));
    await HomeWidget.saveWidgetData<String>('days_p', jsonEncode(_days(tasks, groups, 'p')));
    await HomeWidget.saveWidgetData<String>('date', today());
    await HomeWidget.saveWidgetData<String>('base', baseDay());
    await HomeWidget.saveWidgetData<String>('synced_at', DateTime.now().millisecondsSinceEpoch.toString());
    await HomeWidget.updateWidget(qualifiedAndroidName: widgetAndroidName);
  } catch (_) {
    // Sin widget en pantalla o plataforma sin soporte: nada que hacer.
  }
}

/// Descarga lo necesario para el widget (hoy, atrasados, días cercanos y proyectos).
Future<void> refreshWidgetFromServer(SupabaseClient db) async {
  final t = today();
  final rows = await db
      .from('tasks')
      .select()
      .lte('date', addD(t, widgetDiasAdelante))
      .or('done.eq.false,date.gte.${addD(t, -widgetDiasAtras)}');
  final gs = await db.from('groups').select('id,name,space,color');
  await pushWidget(
    rows.map((r) => Task.fromJson(r)).toList(),
    gs.map((r) => Group.fromJson(r)).toList(),
  );
}

/// Se ejecuta en segundo plano cuando tocas el widget (sin abrir la app).
@pragma('vm:entry-point')
Future<void> widgetCallback(Uri? uri) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (uri == null) return;
  SupabaseClient db;
  try {
    db = Supabase.instance.client;
  } catch (_) {
    await Supabase.initialize(
      url: supabaseUrl,
      anonKey: supabaseAnonKey,
      authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
    );
    db = Supabase.instance.client;
  }
  if (db.auth.currentSession == null) return;
  if (uri.host == 'toggle') {
    final id = uri.queryParameters['id'];
    final done = uri.queryParameters['done'] == '1';
    if (id != null) {
      await db.from('tasks').update({'done': done}).eq('id', id);
    }
  }
  await refreshWidgetFromServer(db);
}
