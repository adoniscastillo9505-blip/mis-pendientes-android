import 'package:flutter/material.dart';

/// Fecha local como 'yyyy-MM-dd'.
String ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime pd(String s) {
  final p = s.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

String today() => ymd(DateTime.now());

/// Hora a partir de la cual "Hoy" pasa a mostrar el día siguiente.
const horaCambioDia = 20;

/// Día principal que muestran la pantalla Hoy y el widget: hoy, o mañana después de las 8 pm.
String baseDay() {
  final n = DateTime.now();
  return n.hour >= horaCambioDia ? addD(ymd(n), 1) : ymd(n);
}
String addD(String d, int n) {
  final x = pd(d);
  return ymd(DateTime(x.year, x.month, x.day + n));
}

int dayDiff(String a, String b) => pd(b).difference(pd(a)).inDays;

const dias = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'];
const meses = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto',
  'septiembre', 'octubre', 'noviembre', 'diciembre'
];

const prioOrder = {'alta': 0, 'media': 1, 'baja': 2};
const statusList = [
  ('todo', 'Por hacer'),
  ('doing', 'En curso'),
  ('waiting', 'Esperando respuesta'),
  ('done', 'Hecho'),
];
const recurNames = {
  'none': 'No se repite',
  'daily': 'Cada día',
  'weekdays': 'Lunes a viernes',
  'weekly': 'Cada semana',
  'monthly': 'Cada mes',
};
const groupColors = [
  '#1d4ed8', '#7c3aed', '#dc2626', '#0ea5e9', '#db2777', '#4338ca', '#475569'
];

Color hexColor(String h) {
  final v = int.tryParse(h.replaceFirst('#', ''), radix: 16) ?? 0x1d4ed8;
  return Color(0xFF000000 | v);
}

class Task {
  String id;
  String title;
  String notes;
  String space; // 'w' trabajo, 'p' personal
  String? groupId;
  String? date; // yyyy-MM-dd
  String? time; // HH:MM
  int rem;
  String prio;
  String status;
  bool done;
  String? waitingSince;
  String recur;
  bool spawned;
  DateTime? createdAt;

  Task({
    required this.id,
    required this.title,
    this.notes = '',
    this.space = 'w',
    this.groupId,
    this.date,
    this.time,
    this.rem = 15,
    this.prio = 'media',
    this.status = 'todo',
    this.done = false,
    this.waitingSince,
    this.recur = 'none',
    this.spawned = false,
    this.createdAt,
  });

  factory Task.fromJson(Map<String, dynamic> j) => Task(
        id: j['id'] as String,
        title: (j['title'] ?? '') as String,
        notes: (j['notes'] ?? '') as String,
        space: (j['space'] ?? 'w') as String,
        groupId: j['group_id'] as String?,
        date: j['date'] as String?,
        time: (j['time'] as String?)?.isEmpty == true ? null : j['time'] as String?,
        rem: (j['rem'] ?? 15) as int,
        prio: (j['prio'] ?? 'media') as String,
        status: (j['status'] ?? 'todo') as String,
        done: (j['done'] ?? false) as bool,
        waitingSince: j['waiting_since'] as String?,
        recur: (j['recur'] ?? 'none') as String,
        spawned: (j['spawned'] ?? false) as bool,
        createdAt: DateTime.tryParse((j['created_at'] ?? '') as String),
      );

  /// Columnas editables (lo demás lo pone la base de datos).
  Map<String, dynamic> toRow() => {
        'id': id,
        'title': title,
        'notes': notes,
        'space': space,
        'group_id': groupId,
        'date': date,
        'time': time,
        'rem': rem,
        'prio': prio,
        'status': status,
        'done': done,
        'recur': recur,
        'spawned': spawned,
      };

  Task copy() => Task.fromJson({
        ...toRow(),
        'waiting_since': waitingSince,
        'created_at': createdAt?.toIso8601String(),
      });

  String get st => done ? 'done' : status;
  bool overdue(String t) => !done && date != null && date!.compareTo(t) < 0;
}

class Group {
  String id;
  String name;
  String space;
  String color;
  DateTime? createdAt;
  // Obras: código O00xx, cliente Cxxxx, propuesta Pxx (las pone el lector de OC).
  String? codigo, cliente, propuesta;
  String? terminado; // fecha en que se dio por terminado; null = activo
  Group({
    required this.id,
    required this.name,
    this.space = 'w',
    this.color = '#1d4ed8',
    this.createdAt,
    this.codigo,
    this.cliente,
    this.propuesta,
    this.terminado,
  });

  factory Group.fromJson(Map<String, dynamic> j) => Group(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        space: (j['space'] ?? 'w') as String,
        color: (j['color'] ?? '#1d4ed8') as String,
        createdAt: DateTime.tryParse((j['created_at'] ?? '') as String),
        codigo: j['codigo'] as String?,
        cliente: j['cliente'] as String?,
        propuesta: j['propuesta'] as String?,
        terminado: j['terminado'] as String?,
      );
  Map<String, dynamic> toRow() => {'id': id, 'name': name, 'space': space, 'color': color, 'terminado': terminado};

  Group copyWith({String? name, String? color, String? terminado, bool reabrir = false}) => Group(
        id: id,
        name: name ?? this.name,
        space: space,
        color: color ?? this.color,
        createdAt: createdAt,
        codigo: codigo,
        cliente: cliente,
        propuesta: propuesta,
        terminado: reabrir ? null : (terminado ?? this.terminado),
      );

  /// "O0059 · Transportes Lock" para obras; el nombre para lo demás.
  String get titulo => codigo == null ? name : '$codigo · $name';
}

int sortTasks(Task a, Task b) {
  if (a.done != b.done) return a.done ? 1 : -1;
  final ta = a.time ?? '', tb = b.time ?? '';
  if (ta != tb) {
    if (ta.isEmpty) return 1;
    if (tb.isEmpty) return -1;
    return ta.compareTo(tb);
  }
  final pa = prioOrder[a.prio] ?? 1, pb = prioOrder[b.prio] ?? 1;
  if (pa != pb) return pa - pb;
  return (a.createdAt ?? DateTime(2000)).compareTo(b.createdAt ?? DateTime(2000));
}

/// Margen inferior para hojas y diálogos: teclado o barra de navegación del sistema.
double sheetBottom(BuildContext c, [double extra = 16]) {
  final m = MediaQuery.of(c);
  final kb = m.viewInsets.bottom, nav = m.viewPadding.bottom;
  return (kb > nav ? kb : nav) + extra;
}
