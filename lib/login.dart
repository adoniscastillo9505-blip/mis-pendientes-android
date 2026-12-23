import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false, _signup = false;
  String? _msg;

  Future<void> _go() async {
    final auth = Supabase.instance.client.auth;
    final email = _email.text.trim(), pass = _pass.text;
    if (email.isEmpty || pass.length < 6) {
      setState(() => _msg = 'Escribe tu correo y una contraseña de al menos 6 caracteres.');
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      if (_signup) {
        final r = await auth.signUp(email: email, password: pass);
        if (r.session == null) {
          _msg = 'Te mandamos un correo para confirmar la cuenta. Ábrelo y luego entra aquí.';
          _signup = false;
        }
      } else {
        await auth.signInWithPassword(email: email, password: pass);
      }
    } on AuthException catch (e) {
      _msg = e.message.contains('Invalid login')
          ? 'Correo o contraseña incorrectos.'
          : e.message.contains('not confirmed')
              ? 'Falta confirmar tu correo: revisa tu bandeja de entrada.'
              : e.message;
    } catch (_) {
      _msg = 'No hay conexión. Inténtalo de nuevo.';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: cs.error, borderRadius: BorderRadius.circular(18)),
                    child: const Icon(Icons.check_rounded, color: Colors.white, size: 40),
                  ),
                ),
                const SizedBox(height: 16),
                Text('Mis Pendientes',
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 6),
                Text(_signup ? 'Crea tu cuenta' : 'Entra con tu cuenta',
                    textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 24),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(labelText: 'Correo', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pass,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => _go(),
                  decoration: const InputDecoration(labelText: 'Contraseña', border: OutlineInputBorder()),
                ),
                if (_msg != null) ...[
                  const SizedBox(height: 12),
                  Text(_msg!, style: TextStyle(color: cs.error)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _go,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(_signup ? 'Crear cuenta' : 'Entrar'),
                ),
                if (!kIsWeb) // en la página web solo se entra con la cuenta que ya existe
                TextButton(
                  onPressed: _busy ? null : () => setState(() => _signup = !_signup),
                  child: Text(_signup ? 'Ya tengo cuenta' : 'Crear cuenta nueva'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
