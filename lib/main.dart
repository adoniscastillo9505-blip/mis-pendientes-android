import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'home.dart';
import 'login.dart';
import 'widget_sync.dart';

const cWork = Color(0xFF1D4ED8); // azul
const cPers = Color(0xFF7C3AED); // morado
const cRed = Color(0xFFDC2626); // rojo

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('es');
  await Supabase.initialize(
    url: supabaseUrl,
    anonKey: supabaseAnonKey,
    authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
  );
  if (!kIsWeb) await HomeWidget.registerInteractivityCallback(widgetCallback); // el widget solo existe en Android
  runApp(const App());
}

ThemeData _theme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: cWork,
    brightness: b,
    primary: dark ? const Color(0xFF60A5FA) : cWork,
    secondary: dark ? const Color(0xFFA78BFA) : cPers,
    error: dark ? const Color(0xFFF87171) : cRed,
    surface: dark ? const Color(0xFF111827) : Colors.white,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: dark ? const Color(0xFF0B1120) : const Color(0xFFF6F7FB),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF0B1120) : const Color(0xFFF6F7FB),
      surfaceTintColor: Colors.transparent,
    ),
  );
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Pendientes',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        locale: const Locale('es', 'MX'),
        supportedLocales: const [Locale('es', 'MX'), Locale('es')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        // En una pantalla ancha (navegador de la PC) la app se ve como columna centrada.
        builder: (context, child) => !kIsWeb
            ? child!
            : ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: child)),
              ),
        home: const AuthGate(),
      );
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<AuthState>(
        stream: Supabase.instance.client.auth.onAuthStateChange,
        builder: (context, snap) {
          final session = Supabase.instance.client.auth.currentSession;
          return session == null ? const LoginPage() : const HomePage();
        },
      );
}
