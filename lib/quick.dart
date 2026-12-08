import 'model.dart';

String norm(String s) {
  const from = 'áéíóúüñÁÉÍÓÚÜÑ';
  const to = 'aeiouunAEIOUUN';
  final b = StringBuffer();
  for (final c in s.split('')) {
    final i = from.indexOf(c);
    b.write(i >= 0 ? to[i] : c);
  }
  return b.toString().toLowerCase();
}

class Quick {
  String title = '';
  String? date;
  String? time;
  String prio = 'media';
  String recur = 'none';
  String? groupId;
}

String _pad(int n) => n.toString().padLeft(2, '0');

/// Entrada rápida: "Llamar a Juan mañana 4pm !alta #obra cada semana".
Quick parseQuick(String txt, String? baseDate, List<Group> groups) {
  final t = Quick()..date = baseDate;
  var s = ' ${txt.trim()} ';
  String rep(RegExp re, String Function(Match m) f) => s = s.replaceFirstMapped(re, f);

  rep(RegExp(r'\s!(alta|media|baja)(?=\s)', caseSensitive: false), (m) {
    t.prio = m[1]!.toLowerCase();
    return ' ';
  });
  rep(RegExp(r'\s#(\S+)(?=\s)'), (m) {
    final k = norm(m[1]!);
    for (final g in groups) {
      if (norm(g.name).replaceAll(' ', '').contains(k)) {
        t.groupId = g.id;
        return ' ';
      }
    }
    return m[0]!;
  });
  rep(RegExp(r'\s(cada dia|cada día|diario|diariamente)(?=\s)', caseSensitive: false), (m) {
    t.recur = 'daily';
    return ' ';
  });
  rep(RegExp(r'\s(lunes a viernes|entre semana)(?=\s)', caseSensitive: false), (m) {
    t.recur = 'weekdays';
    return ' ';
  });
  rep(RegExp(r'\s(cada semana|semanal)(?=\s)', caseSensitive: false), (m) {
    t.recur = 'weekly';
    return ' ';
  });
  rep(RegExp(r'\s(cada mes|mensual)(?=\s)', caseSensitive: false), (m) {
    t.recur = 'monthly';
    return ' ';
  });
  rep(RegExp(r'\s(?:a las\s)?(\d{1,2})(?::(\d{2}))?\s?(am|pm)(?=\s)', caseSensitive: false), (m) {
    final h = int.parse(m[1]!) % 12 + (m[3]!.toLowerCase() == 'pm' ? 12 : 0);
    t.time = '${_pad(h)}:${m[2] ?? '00'}';
    return ' ';
  });
  if (t.time == null) {
    rep(RegExp(r'\s(?:a las\s)?([01]?\d|2[0-3]):([0-5]\d)(?=\s)'), (m) {
      t.time = '${_pad(int.parse(m[1]!))}:${m[2]}';
      return ' ';
    });
  }
  rep(RegExp(r'\s(pasado mañana|pasado manana)(?=\s)', caseSensitive: false), (m) {
    t.date = addD(today(), 2);
    return ' ';
  });
  rep(RegExp(r'\s(mañana|manana)(?=\s)', caseSensitive: false), (m) {
    t.date = addD(today(), 1);
    return ' ';
  });
  rep(RegExp(r'\shoy(?=\s)', caseSensitive: false), (m) {
    t.date = today();
    return ' ';
  });
  rep(
      RegExp(r'\s(?:el\s)?(lunes|martes|miércoles|miercoles|jueves|viernes|sábado|sabado|domingo)(?=\s)',
          caseSensitive: false), (m) {
    final i = dias.map(norm).toList().indexOf(norm(m[1]!));
    var x = addD(today(), 1);
    while (pd(x).weekday % 7 != i) {
      x = addD(x, 1);
    }
    t.date = x;
    return ' ';
  });
  rep(RegExp(r'\s(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?(?=\s)'), (m) {
    final y = m[3];
    var yy = y != null ? (int.parse(y) < 100 ? 2000 + int.parse(y) : int.parse(y)) : DateTime.now().year;
    var x = ymd(DateTime(yy, int.parse(m[2]!), int.parse(m[1]!)));
    if (y == null && x.compareTo(today()) < 0) x = ymd(DateTime(yy + 1, int.parse(m[2]!), int.parse(m[1]!)));
    t.date = x;
    return ' ';
  });
  t.title = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.recur != 'none' && t.date == null) t.date = today();
  return t;
}
