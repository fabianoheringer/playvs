// "Músicas do site" (spec 0012, E6): entra na conta do site PlayTracks, lista as músicas com stems
// e baixa a escolhida para o disco, já importando na setlist. Nunca com a música tocando (R17).
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../model/song_info.dart';
import '../model/store.dart';
import '../storage/cloud_storage.dart';
import '../storage/library_storage.dart';
import '../storage/site_session.dart';

/// O que a janela usa de fora; os testes trocam.
class SiteDeps {
  SiteDeps({SiteSession? session, String? dataDir})
      : dataDir = dataDir ?? defaultDataDir(),
        session = session ?? SiteSession(SiteTokenStore(dataDir ?? defaultDataDir()));
  final SiteSession session;
  final String dataDir;

  static SiteDeps instance = SiteDeps();
}

/// Nome de pasta seguro no Windows a partir do título.
String siteFolderName(String title) {
  final n = title.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_').trim().replaceAll(RegExp(r'[. ]+$'), '');
  return n.isEmpty ? 'musica' : n;
}

/// Pasta da música no disco: a mesma de um download anterior (mesmo id) ou uma livre.
String siteFolderFor(String root, SongInfo info) {
  final base = siteFolderName(info.title);
  for (var k = 1;; k++) {
    final dir = p.join(root, k == 1 ? base : '$base ($k)');
    if (!Directory(dir).existsSync()) return dir;
    try {
      if (readSongInfo(dir)?.id == info.id) return dir;
    } on FormatException {
      // pasta de outra coisa: tenta o próximo nome
    }
  }
}

Future<void> showSiteDialog(BuildContext context, ShowController c) =>
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => _SiteDialog(c));

class _SiteDialog extends StatefulWidget {
  const _SiteDialog(this.c);
  final ShowController c;
  @override
  State<_SiteDialog> createState() => _SiteDialogState();
}

class _SiteDialogState extends State<_SiteDialog> {
  final deps = SiteDeps.instance;
  final _email = TextEditingController();
  final _pass = TextEditingController();
  List<LibrarySong>? _songs;
  bool _busy = false;
  double? _progress;
  String? _message;
  bool _error = false;

  CloudStorage get _storage => CloudStorage(deps.session);

  @override
  void initState() {
    super.initState();
    if (deps.session.signedIn && !widget.c.isPlaying) _load();
  }

  @override
  void dispose() {
    _email.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _say(String m, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = m;
      _error = error;
      _busy = false;
      _progress = null;
    });
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final s = await _storage.listSongs();
      if (!mounted) return;
      setState(() {
        _songs = s;
        _busy = false;
        _message = s.isEmpty ? 'Nenhuma música na sua conta do site ainda.' : null;
        _error = false;
      });
    } on SiteException catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('Não consegui listar: $e', error: true);
    }
  }

  Future<void> _signIn() async {
    if (_email.text.trim().isEmpty || _pass.text.isEmpty) return;
    setState(() => _busy = true);
    try {
      await deps.session.signIn(_email.text, _pass.text);
      _pass.clear();
      await _load();
    } on SiteException catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('Não consegui entrar: $e', error: true);
    }
  }

  Future<void> _signOut() async {
    await deps.session.signOut();
    if (!mounted) return;
    setState(() {
      _songs = null;
      _message = 'Saiu da conta. O que já foi baixado continua no disco.';
      _error = false;
    });
  }

  Future<void> _download(LibrarySong s) async {
    final dest = siteFolderFor(p.join(deps.dataDir, 'musicas-do-site'), s.info);
    setState(() {
      _busy = true;
      _progress = 0;
      _message = 'Baixando "${s.info.title}"...';
      _error = false;
    });
    try {
      await _storage.download(s.info.id, dest, onProgress: (done, total) {
        if (mounted) setState(() => _progress = total == 0 ? 1 : done / total);
      });
      if (mounted) setState(() => _message = 'Importando e convertendo para 48 kHz...');
      final problems = await widget.c.addFolders([dest]);
      _say(problems.isEmpty ? 'Pronto: "${s.info.title}" está na setlist.' : 'Baixou, mas: ${problems.join('; ')}', error: problems.isNotEmpty);
    } on SiteException catch (e) {
      _say('${e.message} O que já veio não é baixado de novo.', error: true);
    } catch (e) {
      _say('O download parou: $e. O que já veio não é baixado de novo.', error: true);
    }
  }

  String _size(int b) => b >= 1e9 ? '${(b / 1e9).toStringAsFixed(2)} GB' : '${(b / 1e6).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final playing = widget.c.isPlaying;
    final signedIn = deps.session.signedIn;
    return AlertDialog(
      title: const Text('Músicas do site'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (playing)
              const Text('Pare a música antes: o PlayTracks não usa a rede com a música tocando.', key: Key('site-playing')),
            if (!playing && !signedIn) ...[
              const Text('Entre com a conta do site (playtracks.pages.dev). Quem cria as contas é o administrador.'),
              TextField(key: const Key('site-email'), controller: _email, decoration: const InputDecoration(labelText: 'E-mail')),
              TextField(
                key: const Key('site-pass'),
                controller: _pass,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Senha'),
                onSubmitted: (_) => _signIn(),
              ),
              const SizedBox(height: 8),
              FilledButton(key: const Key('site-login'), onPressed: _busy ? null : _signIn, child: const Text('Entrar')),
            ],
            if (!playing && signedIn) ...[
              Text('Conta: ${deps.session.email ?? ''}'),
              const SizedBox(height: 8),
              for (final s in _songs ?? const <LibrarySong>[])
                ListTile(
                  key: Key('site-song-${s.info.id}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.info.title),
                  subtitle: Text([
                    if (s.info.artist.isNotEmpty) s.info.artist,
                    if (s.info.originalKey.isNotEmpty) 'Tom ${s.info.originalKey}',
                    if (s.info.bpm != null) '${s.info.bpm!.round()} BPM',
                    s.bytes == 0 ? 'sem stems prontos no site (envie pelo navegador)' : _size(s.bytes),
                  ].join(' · ')),
                  trailing: OutlinedButton(
                    key: Key('site-download-${s.info.id}'),
                    onPressed: _busy || s.bytes == 0 ? null : () => _download(s),
                    child: const Text('Baixar'),
                  ),
                ),
              if (_progress != null) LinearProgressIndicator(key: const Key('site-progress'), value: _progress),
            ],
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(_message!, key: const Key('site-message'), style: TextStyle(color: _error ? const Color(0xFFE5484D) : null)),
            ],
          ]),
        ),
      ),
      actions: [
        if (signedIn && !_busy) TextButton(key: const Key('site-refresh'), onPressed: playing ? null : _load, child: const Text('Atualizar lista')),
        if (signedIn && !_busy) TextButton(key: const Key('site-logout'), onPressed: _signOut, child: const Text('Sair da conta')),
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Fechar')),
      ],
    );
  }
}
