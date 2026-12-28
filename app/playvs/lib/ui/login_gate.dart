// Entrada no app: sem sessão do PlayTracks, só a tela de login aparece. Só o primeiro acesso exige
// internet: a sessão fica guardada criptografada e o app abre e toca sem rede (uso de palco).
// O app fica montado por baixo (Offstage), então sair da conta não perde uma Montagem em edição.
import 'package:material_ui/material_ui.dart';

import '../storage/site_session.dart';

class LoginGate extends StatelessWidget {
  const LoginGate({super.key, required this.session, required this.child});
  final SiteSession session;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: session.signedInNotifier,
        builder: (context, signedIn, _) => Stack(children: [
          Offstage(offstage: !signedIn, child: TickerMode(enabled: signedIn, child: child)),
          if (!signedIn) Positioned.fill(child: LoginScreen(session: session)),
        ]),
      );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.session});
  final SiteSession session;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_busy || _email.text.trim().isEmpty || _pass.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.session.signIn(_email.text, _pass.text);
      _pass.clear();
    } on SiteException catch (e) {
      _fail(e.message);
    } catch (e) {
      _fail('Não consegui entrar: $e');
    }
  }

  void _fail(String m) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = m;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('PlayTracks', textAlign: TextAlign.center, style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                const Text(
                  'Entre com a sua conta para usar o app. Só este primeiro acesso precisa de internet: depois o app abre e toca sem rede. Quem cria as contas é o administrador.',
                  key: Key('login-info'),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const Key('login-email'),
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.username],
                  decoration: const InputDecoration(labelText: 'E-mail'),
                ),
                TextField(
                  key: const Key('login-pass'),
                  controller: _pass,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  decoration: const InputDecoration(labelText: 'Senha'),
                  onSubmitted: (_) => _signIn(),
                ),
                const SizedBox(height: 12),
                FilledButton(key: const Key('login-enter'), onPressed: _busy ? null : _signIn, child: Text(_busy ? 'Entrando...' : 'Entrar')),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, key: const Key('login-error'), style: const TextStyle(color: Color(0xFFE5484D))),
                ],
              ]),
            ),
          ),
        ),
      );
}
