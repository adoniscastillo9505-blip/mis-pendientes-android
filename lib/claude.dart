import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data.dart';
import 'model.dart';

/// Conversación en curso (se conserva mientras la app esté abierta).
final List<({String role, String text})> _chat = [];

String _line(Store s, Task t) {
  final g = s.groupById(t.groupId)?.name;
  return '"${t.title}"'
      '${t.date != null ? ' · ${t.date}' : ''}'
      '${t.time != null ? ' ${t.time}' : ''}'
      '${g != null ? ' · $g' : ''}'
      ' [id ${t.id}]';
}

/// Botón ✦: chat con Claude dentro de la app.
Future<void> hablarConClaude(BuildContext context, Store s, {String? inicial}) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(inicial: inicial)));

/// Desde el editor: preguntar a Claude sobre una tarea concreta.
Future<void> preguntarPorTarea(BuildContext context, Store s, Task t) => hablarConClaude(
      context,
      s,
      inicial: 'Ayúdame con este pendiente: ${_line(s, t)}'
          '${t.notes.isNotEmpty ? '\nNotas: ${t.notes}' : ''}\n'
          '¿Cómo lo resuelvo? Si conviene, divídelo en pasos y créalos como pendientes.',
    );

class ChatPage extends StatefulWidget {
  final String? inicial;
  const ChatPage({super.key, this.inicial});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _c = TextEditingController();
  final _scroll = ScrollController();
  bool _busy = false;
  String? _error;

  // Voz: dictado y modo conversación (escucha → envía → lee la respuesta → vuelve a escuchar).
  final _stt = SpeechToText();
  final _tts = FlutterTts();
  bool _sttListo = false;
  String? _locale;
  bool _escuchando = false;
  bool _voz = false; // modo conversación
  bool _hablando = false;

  static const _ideas = [
    'Organiza mi día: ¿por dónde empiezo y qué puedo mover?',
    '¿Qué tengo atrasado y qué hago con eso?',
    '¿A quién le doy seguimiento de lo que está esperando respuesta?',
    'Pasa lo que no terminé hoy a mañana.',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.inicial != null) _c.text = widget.inicial!;
  }

  Future<bool> _prepararVoz() async {
    if (_sttListo) return true;
    _sttListo = await _stt.initialize(
      onStatus: (st) {
        if ((st == 'done' || st == 'notListening') && mounted) setState(() => _escuchando = false);
      },
      onError: (e) {
        if (mounted) setState(() => _escuchando = false);
      },
    );
    if (_sttListo) {
      try {
        final ls = await _stt.locales();
        String norm(String x) => x.replaceAll('-', '_').toLowerCase();
        _locale = (ls.where((l) => norm(l.localeId) == 'es_mx').firstOrNull ??
                ls.where((l) => norm(l.localeId).startsWith('es')).firstOrNull)
            ?.localeId;
      } catch (_) {}
      await _tts.setLanguage('es-MX');
      await _tts.setSpeechRate(0.55);
      await _tts.awaitSpeakCompletion(true);
    }
    return _sttListo;
  }

  Future<void> _escuchar() async {
    if (_busy) return;
    if (_escuchando) {
      await _stt.stop();
      return;
    }
    if (!await _prepararVoz()) {
      setState(() {
        _voz = false;
        _error = 'No pude usar el micrófono. Revisa el permiso de micrófono de la app.';
      });
      return;
    }
    await _tts.stop();
    setState(() {
      _escuchando = true;
      _hablando = false;
      _error = null;
    });
    await _stt.listen(
      localeId: _locale,
      listenFor: const Duration(seconds: 60),
      pauseFor: const Duration(seconds: 3),
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.dictation,
      ),
      onResult: (r) {
        if (!mounted) return;
        setState(() => _c.text = r.recognizedWords);
        if (r.finalResult && _voz && r.recognizedWords.trim().isNotEmpty) _enviar();
      },
    );
  }

  Future<void> _hablar(String t) async {
    final limpio = t.replaceAll(RegExp(r'[*#_`>\[\]]'), '').replaceAll(RegExp(r'\(id [^)]*\)'), '');
    setState(() => _hablando = true);
    await _tts.speak(limpio);
    if (mounted) setState(() => _hablando = false);
  }

  Future<void> _modoVoz() async {
    if (_voz) {
      await _stt.stop();
      await _tts.stop();
      setState(() {
        _voz = false;
        _escuchando = false;
        _hablando = false;
      });
      return;
    }
    setState(() => _voz = true);
    await _escuchar();
  }

  @override
  void dispose() {
    _stt.stop();
    _tts.stop();
    _c.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _bajar() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        }
      });

  void _fallo(String t, String msg) {
    if (!mounted) return;
    setState(() {
      if (_chat.isNotEmpty && _chat.last.role == 'user') _chat.removeLast();
      _c.text = t;
      _error = msg;
    });
  }

  Future<void> _enviar([String? txt]) async {
    final t = (txt ?? _c.text).trim();
    if (t.isEmpty || _busy) return;
    setState(() {
      _chat.add((role: 'user', text: t));
      _c.clear();
      _busy = true;
      _error = null;
    });
    _bajar();
    try {
      final res = await db.functions.invoke('claude-chat', body: {
        'messages': [
          for (final m in _chat) {'role': m.role, 'content': m.text}
        ],
      });
      final data = res.data;
      final r = data is Map ? (data['text'] ?? data['error'])?.toString() : null;
      _chat.add((role: 'assistant', text: r ?? 'Sin respuesta.'));
      if (_voz && mounted && r != null) {
        setState(() => _busy = false);
        _bajar();
        await _hablar(r);
        if (_voz && mounted && !_escuchando) await _escuchar();
      }
    } on FunctionException catch (e) {
      final d = e.details;
      _fallo(t, d is Map && d['error'] != null ? d['error'].toString() : 'Error ${e.status}. Inténtalo de nuevo.');
    } catch (_) {
      _fallo(t, 'Sin conexión. Inténtalo de nuevo.');
    } finally {
      if (mounted) setState(() => _busy = false);
      _bajar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [Icon(Icons.auto_awesome), SizedBox(width: 8), Text('Claude')]),
        actions: [
          IconButton(
            tooltip: _voz ? 'Terminar conversación por voz' : 'Hablar con Claude (conversación por voz)',
            icon: Icon(_voz ? Icons.headset_off : Icons.headset_mic),
            color: _voz ? cs.primary : null,
            onPressed: _modoVoz,
          ),
          if (_chat.isNotEmpty)
            IconButton(
              tooltip: 'Chat nuevo',
              icon: const Icon(Icons.add_comment_outlined),
              onPressed: _busy ? null : () => setState(() => _chat.clear()),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: _chat.isEmpty
                ? ListView(padding: const EdgeInsets.all(16), children: [
                    Text(
                        'Pregúntame o pídeme cambios: crear, completar o mover pendientes. '
                        'Veo tus pendientes de hoy y la memoria compartida.',
                        style: TextStyle(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 12),
                    for (final i in _ideas)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.lightbulb_outline, size: 20),
                        title: Text(i),
                        onTap: () => _enviar(i),
                      ),
                  ])
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    itemCount: _chat.length + (_busy ? 1 : 0),
                    itemBuilder: (_, i) {
                      if (i == _chat.length) {
                        return const Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                          ),
                        );
                      }
                      final m = _chat[i];
                      final yo = m.role == 'user';
                      return Align(
                        alignment: yo ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .82),
                          decoration: BoxDecoration(
                            color: yo ? cs.primary : cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: SelectableText(m.text,
                              style: TextStyle(color: yo ? cs.onPrimary : cs.onSurface, height: 1.3)),
                        ),
                      );
                    },
                  ),
          ),
          if (_voz)
            Container(
              width: double.infinity,
              color: cs.primaryContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(children: [
                Icon(_escuchando ? Icons.mic : (_hablando ? Icons.volume_up : Icons.hourglass_top),
                    color: cs.onPrimaryContainer, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _escuchando
                        ? 'Te escucho…'
                        : _hablando
                            ? 'Hablando… (toca el micrófono para interrumpir)'
                            : _busy
                                ? 'Pensando…'
                                : 'Toca el micrófono para hablar',
                    style: TextStyle(color: cs.onPrimaryContainer),
                  ),
                ),
              ]),
            ),
          if (_error != null)
            Container(
              width: double.infinity,
              color: cs.errorContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(_error!, style: TextStyle(color: cs.onErrorContainer)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: TextField(
                  controller: _c,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Escríbele a Claude…',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Dictar',
                onPressed: _busy ? null : _escuchar,
                icon: Icon(_escuchando ? Icons.stop_circle : Icons.mic),
                color: _escuchando ? cs.error : cs.primary,
              ),
              IconButton.filled(
                onPressed: _busy ? null : () => _enviar(),
                icon: const Icon(Icons.send),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
