// "Adicionar música" (spec 0012, E6): a biblioteca é única e fica na nuvem (site PlayTracks). Aqui o
// usuário entra na conta, escolhe uma música da biblioteca (baixada para o disco como cache, para tocar
// sem internet, já convertida para 48 kHz e sem o original) ou envia pastas do computador (convertidas,
// enviadas à nuvem e só então na setlist). Nunca com a música tocando (R17).
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../model/song_info.dart';
import '../model/store.dart';
import '../storage/cloud_storage.dart';
import '../storage/library_storage.dart';
import '../storage/site_session.dart';
import 'create_song_dialog.dart';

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

/// Título sem acento, caixa nem espaços repetidos: a comparação para achar música repetida.
String normalizeTitle(String v) {
  const from = 'àáâãäåèéêëìíîïòóôõöùúûüçñ';
  const to = 'aaaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in v.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Onde ficam as músicas baixadas (cache) e as pastas das músicas enviadas pelo computador.
String libraryCacheRoot(String dataDir) => p.join(dataDir, 'biblioteca');
String uploadedRoot(String dataDir) => p.join(libraryCacheRoot(dataDir), '_enviadas');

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
  final _search = TextEditingController();
  List<LibrarySong>? _songs;
  bool _busy = false;
  double? _progress;
  String? _message;
  bool _error = false;
  CancelToken? _cancel; // enquanto baixa ou envia
  bool _canCancel = false;

  CloudStorage get _storage => CloudStorage(deps.session, engine: widget.c.engine);

  @override
  void initState() {
    super.initState();
    if (deps.session.signedIn && !widget.c.isPlaying) _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _say(String m, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = m;
      _error = error;
      _busy = false;
      _progress = null;
      _cancel = null;
      _canCancel = false;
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
        _message = s.isEmpty ? 'A biblioteca está vazia. Use "Criar nova música" ou o site (playtracks.pages.dev).' : null;
        _error = false;
      });
    } on SiteException catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('Não consegui listar: $e', error: true);
    }
  }

  Future<void> _signOut() async {
    // A tela de entrada aparece por baixo; o que já foi baixado continua no disco.
    await deps.session.signOut();
    if (mounted) Navigator.pop(context);
  }

  void _cancelNow() {
    _cancel?.cancel();
    setState(() => _message = 'Cancelando...');
  }

  Future<void> _add(LibrarySong s) async {
    final dest = siteFolderFor(libraryCacheRoot(deps.dataDir), s.info);
    // Já está no app (esta mesma música da nuvem, em qualquer pasta): não adiciona de novo.
    final have = widget.c.songWithCloudId(s.info.id);
    if (have != null && !p.equals(have.folder, dest)) {
      if (widget.c.isInSetlist(have)) {
        _say('"${s.info.title}" já está na setlist.');
      } else {
        widget.c.addToSetlist(have);
        _say('"${s.info.title}" já estava no app: só entrou na setlist.');
      }
      return;
    }
    if (have != null && widget.c.isInSetlist(have)) {
      _say('"${s.info.title}" já está na setlist.');
      return;
    }
    // Outra música do app com o mesmo título e artista (que não veio desta da nuvem): não duplica.
    final like = have == null ? widget.c.songLike(s.info.title, s.info.artist, _norm) : null;
    if (like != null && !p.equals(like.folder, dest)) {
      _say('Já existe "${like.title}" no app (mesmo título e artista). Não adicionei de novo.', error: true);
      return;
    }
    final cancel = CancelToken();
    setState(() {
      _cancel = cancel;
      _canCancel = true;
      _busy = true;
      _progress = 0;
      _message = 'Baixando "${s.info.title}"...';
      _error = false;
    });
    try {
      final changed = await _storage.sync(s.info.id, dest, cancel: cancel, onProgress: (done, total) {
        if (mounted) setState(() => _progress = total == 0 ? 1 : done / total);
      });
      if (mounted) setState(() => _canCancel = false); // a conversão não para no meio
      final existing = widget.c.songInFolder(dest);
      if (!changed && existing != null) {
        widget.c.reloadChart(existing);
        widget.c.addToSetlist(existing);
        _say(_chartNote(_storage.lastChart, 'Pronto: "${s.info.title}" está na setlist.'));
        return;
      }
      if (mounted) setState(() => _message = 'Convertendo para 48 kHz e descartando o original...');
      final problems = await widget.c.addFolders([dest], discardOriginals: true);
      final added = widget.c.songInFolder(dest);
      if (added != null) {
        _storage.markImported(dest);
        widget.c.reloadChart(added);
      }
      _say(problems.isEmpty ? _chartNote(_storage.lastChart, 'Pronto: "${s.info.title}" está na setlist.') : 'Na setlist, mas: ${problems.join('; ')}', error: problems.isNotEmpty);
    } on SiteCancelled {
      _say('Download cancelado. O que já veio fica guardado para continuar depois.');
    } on SiteException catch (e) {
      _say('${e.message} O que já veio não é baixado de novo.', error: true);
    } catch (e) {
      _say('O download parou: $e. O que já veio não é baixado de novo.', error: true);
    }
  }

  String _chartNote(ChartSync r, String ok) => r == ChartSync.conflict
      ? '$ok Atenção: a cifra mudou na nuvem e aqui; ficou a daqui; ao salvar na Montagem ela vai para a nuvem.'
      : r == ChartSync.pulled
          ? '$ok Seções, cifra e letras vieram da nuvem.'
          : ok;

  String _norm(String v) => normalizeTitle(v);

  /// "Reduzir músicas da nuvem" (spec 0016, R6): troca os stems WAV por FLAC de 24 bits, sem perda,
  /// conferindo cada um antes de apagar o WAV.
  Future<void> _reduce() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reduzir músicas da nuvem'),
        content: const Text(
          'Cada stem em WAV vira FLAC de 24 bits (sem perda de qualidade). O WAV só é apagado depois de o FLAC ser conferido. '
          'Pode demorar e usa a internet; deixe o PlayTracks aberto até acabar.',
        ),
        actions: [
          TextButton(key: const Key('reduce-no'), onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(key: const Key('reduce-yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Reduzir')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final songs = [
      for (final s in _songs ?? const <LibrarySong>[])
        if (s.bytes > 0) s,
    ];
    final cancel = CancelToken();
    setState(() {
      _busy = true;
      _cancel = cancel;
      _canCancel = true;
      _progress = null;
      _error = false;
      _message = 'Reduzindo...';
    });
    final total = ReduceResult();
    try {
      for (var i = 0; i < songs.length; i++) {
        cancel.check();
        final s = songs[i];
        if (mounted) setState(() => _message = 'Reduzindo "${s.info.title}" (${i + 1} de ${songs.length})...');
        final r = await _storage.reduceSong(
          s.info.id,
          p.join(libraryCacheRoot(deps.dataDir), '_reduzir'),
          cancel: cancel,
          onProgress: (d, t) {
            if (mounted) setState(() => _progress = t == 0 ? null : d / t);
          },
        );
        total.converted += r.converted;
        total.bytesBefore += r.bytesBefore;
        total.bytesAfter += r.bytesAfter;
        total.problems.addAll([for (final x in r.problems) '${s.info.title}: $x']);
      }
    } on SiteCancelled {
      await _load();
      _say('Cancelado. O que já foi reduzido ficou (${total.converted} stems).');
      return;
    } on SiteException catch (e) {
      await _load();
      _say('${e.message} (${total.converted} stems reduzidos antes).', error: true);
      return;
    }
    await _load();
    _say(
      'Pronto: ${total.converted} stems em FLAC, de ${_size(total.bytesBefore)} para ${_size(total.bytesAfter)}.'
      '${total.problems.isEmpty ? '' : ' Ficaram como estavam: ${total.problems.join('; ')}'}',
      error: total.problems.isNotEmpty,
    );
  }

  /// "Criar nova música" (spec 0013): janela com os dados e os stems (arquivos, pasta ou .zip).
  Future<void> _create() async {
    final title = await showCreateSongDialog(
      context,
      c: widget.c,
      cloud: _storage,
      root: uploadedRoot(deps.dataDir),
      existing: [for (final s in _songs ?? const <LibrarySong>[]) (title: s.info.title, artist: s.info.artist)],
    );
    if (!mounted) return;
    await _load();
    if (title != null) _say('Criada e na setlist: "$title".');
  }

  bool _inSetlist(LibrarySong s) {
    final have = widget.c.songWithCloudId(s.info.id);
    return have != null && widget.c.isInSetlist(have);
  }

  List<LibrarySong> _filtered() {
    final q = _search.text.trim().toLowerCase();
    final all = _songs ?? const <LibrarySong>[];
    if (q.isEmpty) return all;
    return [
      for (final s in all)
        if ('${s.info.title} ${s.info.artist} ${s.info.genre} ${s.info.tags.join(' ')}'.toLowerCase().contains(q)) s
    ];
  }

  String _size(int b) => b >= 1e9 ? '${(b / 1e9).toStringAsFixed(2)} GB' : '${(b / 1e6).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final playing = widget.c.isPlaying;
    final signedIn = deps.session.signedIn;
    return AlertDialog(
      title: const Text('Adicionar música'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (playing)
              const Text('Pare a música antes: o PlayTracks não usa a rede com a música tocando.', key: Key('site-playing')),
            if (!playing && !signedIn)
              const Text('A sessão acabou. Feche esta janela e entre de novo na tela de entrada.', key: Key('site-expired')),
            if (!playing && signedIn) ...[
              Text('Conta: ${deps.session.email ?? ''}'),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: TextField(
                    key: const Key('site-search'),
                    controller: _search,
                    decoration: const InputDecoration(labelText: 'Buscar na biblioteca', prefixIcon: Icon(Icons.search)),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const Key('site-upload'),
                  onPressed: _busy ? null : _create,
                  icon: const Icon(Icons.add),
                  label: const Text('Criar nova música'),
                ),
              ]),
              for (final s in _filtered())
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
                    key: Key('site-add-${s.info.id}'),
                    onPressed: _busy || s.bytes == 0 || _inSetlist(s) ? null : () => _add(s),
                    child: Text(_inSetlist(s) ? 'Na setlist' : 'Adicionar'),
                  ),
                ),
              if (_progress != null) LinearProgressIndicator(key: const Key('site-progress'), value: _progress),
              if (_busy && _cancel != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const Key('site-cancel'),
                    onPressed: _canCancel ? _cancelNow : null,
                    icon: const Icon(Icons.close),
                    label: const Text('Cancelar'),
                  ),
                ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(_message!, key: const Key('site-message'), style: TextStyle(color: _error ? const Color(0xFFE5484D) : null)),
            ],
          ]),
        ),
      ),
      actions: [
        if (signedIn && !_busy && !playing)
          TextButton(key: const Key('site-reduce'), onPressed: _reduce, child: const Text('Reduzir músicas da nuvem')),
        if (signedIn && !_busy) TextButton(key: const Key('site-refresh'), onPressed: playing ? null : _load, child: const Text('Atualizar lista')),
        if (signedIn && !_busy) TextButton(key: const Key('site-logout'), onPressed: _signOut, child: const Text('Sair da conta')),
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Fechar')),
      ],
    );
  }
}
