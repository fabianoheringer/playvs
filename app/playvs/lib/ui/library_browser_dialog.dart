// "Biblioteca" (spec 0010, R9 e R14a): lista as músicas do Dropbox, baixa para o aparelho (nunca
// toca da nuvem) e adiciona ao setlist. Sem login, pede o código de acesso (PTK1...).
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../model/store.dart';
import '../storage/access_code.dart';
import '../storage/library_storage.dart';
import 'library_dialog.dart' show LibraryDeps;
import 'theme.dart';

Future<void> showLibraryBrowser(BuildContext context, ShowController c) =>
    showDialog<void>(context: context, builder: (_) => _LibraryBrowser(c));

/// Pasta local da música baixada: dados/biblioteca/id.
String libraryDownloadDir(String songId) =>
    p.join(defaultDataDir(), 'biblioteca', songId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_'));

String _size(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
    : '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';

class _LibraryBrowser extends StatefulWidget {
  const _LibraryBrowser(this.c);
  final ShowController c;
  @override
  State<_LibraryBrowser> createState() => _LibraryBrowserState();
}

class _LibraryBrowserState extends State<_LibraryBrowser> {
  final deps = LibraryDeps.instance;
  final _code = TextEditingController();
  List<LibrarySong>? songs;
  String? _message;
  bool _error = false;
  bool _busy = false;
  String? _downloading;
  double? _progress;

  @override
  void initState() {
    super.initState();
    if (deps.session.signedIn) _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _say(String m, {bool error = false}) => setState(() {
        _message = m;
        _error = error;
        _busy = false;
        _downloading = null;
        _progress = null;
      });

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final list = await deps.storage(deps.session).listSongs();
      if (!mounted) return;
      setState(() {
        songs = list;
        _busy = false;
        if (list.isEmpty) {
          _message = 'A biblioteca está vazia. Envie uma música pelo Windows.';
          _error = false;
        }
      });
    } catch (e) {
      if (mounted) _say('Não consegui ler a biblioteca: $e', error: true);
    }
  }

  Future<void> _signIn() async {
    final code = decodeAccessCode(_code.text);
    if (code == null) {
      _say('Código inválido. Cole o código inteiro, começando com PTK1.', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await deps.session.signInWithCode(code);
      _code.clear();
      await _load();
    } catch (e) {
      if (mounted) _say('Não consegui entrar: $e', error: true);
    }
  }

  Future<void> _download(LibrarySong s) async {
    if (widget.c.isPlaying) {
      _say('Pare a música antes de baixar.', error: true);
      return;
    }
    final dest = libraryDownloadDir(s.info.id);
    setState(() {
      _downloading = s.info.id;
      _progress = 0;
      _message = null;
    });
    try {
      await deps.storage(deps.session).download(s.info.id, dest, onProgress: (done, total) {
        if (mounted && total > 0) setState(() => _progress = done / total);
      });
      final problems = await widget.c.addFolders([dest]);
      _say(problems.isEmpty ? '${s.info.title.isEmpty ? s.info.id : s.info.title}: baixada e adicionada ao setlist.' : problems.join('; '),
          error: problems.isNotEmpty);
    } catch (e) {
      if (mounted) _say('Não consegui baixar: $e', error: true);
    }
  }

  bool _have(LibrarySong s) {
    final dest = libraryDownloadDir(s.info.id);
    return widget.c.data.songs.values.any((x) => p.equals(x.folder, dest));
  }

  void _signOut() {
    deps.session.signOut();
    setState(() {
      songs = null;
      _message = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = deps.session.signedIn;
    return AlertDialog(
      title: const Text('Biblioteca (Dropbox)'),
      content: SizedBox(
        width: 640,
        height: 420,
        child: signedIn ? _list() : _login(),
      ),
      actions: [
        if (signedIn) TextButton(key: const Key('browser-signout'), onPressed: _busy ? null : _signOut, child: const Text('Sair do Dropbox')),
        if (signedIn) TextButton(key: const Key('browser-refresh'), onPressed: _busy ? null : _load, child: const Text('Atualizar')),
        TextButton(key: const Key('browser-close'), onPressed: () => Navigator.pop(context), child: const Text('Fechar')),
      ],
    );
  }

  Widget _login() => SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Cole o código de acesso que o dono da biblioteca gerou no Windows (começa com PTK1.). Só é preciso uma vez.'),
          const SizedBox(height: 10),
          TextField(
            key: const Key('browser-code'),
            controller: _code,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Código de acesso'),
          ),
          const SizedBox(height: 10),
          FilledButton(key: const Key('browser-signin'), onPressed: _busy ? null : _signIn, child: const Text('Entrar')),
          if (_message != null) ...[
            const SizedBox(height: 10),
            Text(_message!, style: TextStyle(color: _error ? PvColors.warning : PvColors.textDim)),
          ],
        ]),
      );

  Widget _list() {
    final list = songs;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_busy && list == null) const LinearProgressIndicator(),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(_message!, style: TextStyle(color: _error ? PvColors.warning : PvColors.textDim)),
        ),
      Expanded(
        child: ListView(children: [
          for (final s in list ?? const <LibrarySong>[])
            ListTile(
              key: Key('browser-song-${s.info.id}'),
              title: Text(s.info.title.isEmpty ? s.info.id : s.info.title),
              subtitle: Text([
                if (s.info.artist.isNotEmpty) s.info.artist,
                if (s.info.originalKey.isNotEmpty) s.info.originalKey,
                if (s.info.bpm != null) '${s.info.bpm} BPM',
                _size(s.bytes),
              ].join(' · ')),
              trailing: _downloading == s.info.id
                  ? SizedBox(width: 120, child: LinearProgressIndicator(value: _progress))
                  : FilledButton(
                      key: Key('browser-get-${s.info.id}'),
                      onPressed: _busy || _downloading != null ? null : () => _download(s),
                      child: Text(_have(s) ? 'Baixar de novo' : 'Baixar e adicionar'),
                    ),
            ),
        ]),
      ),
    ]);
  }
}
