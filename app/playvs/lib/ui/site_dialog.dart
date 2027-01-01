// "Adicionar música" (spec 0012, E6): a biblioteca é única e fica na nuvem (site PlayTracks). Aqui o
// usuário entra na conta, escolhe uma música da biblioteca (baixada para o disco como cache, para tocar
// sem internet, já convertida para 48 kHz e sem o original) ou envia pastas do computador (convertidas,
// enviadas à nuvem e só então na setlist). Nunca com a música tocando (R17).
import 'dart:async';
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

  /// Downloads em segundo plano: continuam com a janela fechada.
  final SiteDownloads downloads = SiteDownloads();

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

/// Parte da barra que vale o download; o resto é a preparação da música.
const kDownloadShare = 0.7;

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
    deps.downloads.addListener(_refresh);
    if (deps.session.signedIn && !widget.c.isPlaying) _load();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    deps.downloads.removeListener(_refresh);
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
    if (deps.downloads.full) {
      _say('Já há ${SiteDownloads.maxParallel} downloads em andamento. Espere um terminar.');
      return;
    }
    setState(() {
      _message = null;
      _error = false;
    });
    final r = await deps.downloads.start(s, widget.c, _storage, dest);
    if (r != null && mounted) _say(r.text, error: r.error);
  }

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

  /// Já está no app (baixada antes): o cartão fica desativado para não baixar de novo.
  bool _inApp(LibrarySong s) => widget.c.songWithCloudId(s.info.id) != null;

  List<LibrarySong> _filtered() {
    final q = _search.text.trim().toLowerCase();
    final all = _songs ?? const <LibrarySong>[];
    if (q.isEmpty) return all;
    return [
      for (final s in all)
        if ('${s.info.title} ${s.info.artist} ${s.info.genre} ${s.info.tags.join(' ')}'.toLowerCase().contains(q)) s
    ];
  }

  Widget _card(LibrarySong s) {
    final done = _inApp(s);
    final dl = deps.downloads.active[s.info.id];
    final off = done || s.bytes == 0 || dl != null;
    final sub = [
      if (s.info.artist.isNotEmpty) s.info.artist,
      if (s.info.originalKey.isNotEmpty) 'Tom ${s.info.originalKey}',
      if (s.info.bpm != null) '${s.info.bpm!.round()} BPM',
    ].join(' · ');
    return Opacity(
      opacity: off ? 0.5 : 1,
      child: SizedBox(
        width: 190,
        child: Card(
          key: Key('site-song-${s.info.id}'),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key('site-add-${s.info.id}'),
            onTap: _busy || off || deps.downloads.full ? null : () => _add(s),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: Container(
                    color: const Color(0x22888888),
                    alignment: Alignment.center,
                    child: Stack(alignment: Alignment.center, children: [
                      const Icon(Icons.album, size: 64),
                      if (done) const Positioned(right: 4, top: 4, child: Icon(Icons.check_circle, key: Key('site-done'))),
                    ]),
                  ),
                ),
                const SizedBox(height: 6),
                Text(s.info.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (dl != null) LinearProgressIndicator(key: Key('site-progress-${s.info.id}'), value: dl.progress),
                Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                Text(dl != null ? 'Baixando... ${(dl.progress * 100).floor()}%' : done ? 'Já adicionada' : s.bytes == 0 ? 'Sem stems prontos no site' : _size(s.bytes), style: const TextStyle(fontSize: 12)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  String _size(int b) => b >= 1e9 ? '${(b / 1e9).toStringAsFixed(2)} GB' : '${(b / 1e6).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final playing = widget.c.isPlaying;
    final signedIn = deps.session.signedIn;
    return AlertDialog(
      title: const Text('Adicionar música'),
      content: SizedBox(
        width: 660,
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
              const SizedBox(height: 8),
              Wrap(spacing: 10, runSpacing: 10, children: [for (final s in _filtered()) _card(s)]),
              const SizedBox(height: 8),
              for (final e in deps.downloads.active.entries)
                Row(children: [
                  Expanded(child: Text('Baixando "${e.value.title}"... ${(e.value.progress * 100).floor()}%', key: Key('site-percent-${e.key}'))),
                  TextButton(key: Key('site-cancel-${e.key}'), onPressed: e.value.canCancel ? e.value.cancel.cancel : null, child: const Text('Cancelar')),
                ]),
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

/// Downloads da biblioteca em segundo plano (até [maxParallel] ao mesmo tempo). O download roda em
/// paralelo; a preparação (conversão para 48 kHz) entra na setlist uma música por vez. Com a música
/// tocando, tudo é cancelado (R17: sem rede no show); o que já veio fica no cache.
class SiteDownload {
  SiteDownload(this.title) : cancel = CancelToken();
  final String title;
  final CancelToken cancel;
  double progress = 0;
  bool canCancel = true;
}

String chartNote(ChartSync r, String ok) => r == ChartSync.conflict
    ? '$ok Atenção: a cifra mudou na nuvem e aqui; ficou a daqui; ao salvar na Montagem ela vai para a nuvem.'
    : r == ChartSync.pulled
        ? '$ok Seções, cifra e letras vieram da nuvem.'
        : ok;

class SiteDownloads extends ChangeNotifier {
  static const maxParallel = 4;
  final Map<String, SiteDownload> active = {};
  Future<void> _prepare = Future.value();
  ShowController? _watching;

  bool get full => active.length >= maxParallel;

  void _onController() {
    if (_watching?.isPlaying == true) {
      for (final d in active.values) {
        d.cancel.cancel();
      }
    }
  }

  /// Baixa e põe na setlist. Devolve a mensagem final (ou null se já estava em andamento).
  Future<({String text, bool error})?> start(LibrarySong s, ShowController c, CloudStorage storage, String dest) async {
    final id = s.info.id;
    if (active.containsKey(id) || full) return null;
    final d = SiteDownload(s.info.title);
    active[id] = d;
    if (_watching != c) {
      _watching?.removeListener(_onController);
      _watching = c..addListener(_onController);
    }
    notifyListeners();
    final title = s.info.title;
    try {
      final changed = await storage.sync(id, dest, cancel: d.cancel, onProgress: (done, total) {
        d.progress = (total == 0 ? 1 : done / total) * kDownloadShare;
        notifyListeners();
      });
      d.canCancel = false; // a conversão não para no meio
      d.progress = kDownloadShare;
      notifyListeners();
      final chart = storage.lastChart;
      final existing = c.songInFolder(dest);
      if (!changed && existing != null) {
        c.reloadChart(existing);
        c.addToSetlist(existing);
        return (text: chartNote(chart, 'Pronto: "$title" está na setlist.'), error: false);
      }
      // Uma preparação por vez (o motor e a setlist são compartilhados).
      final turn = _prepare;
      final done = Completer<void>();
      _prepare = done.future;
      await turn;
      try {
        void onImport() {
          d.progress = kDownloadShare + (1 - kDownloadShare) * c.importProgress;
          notifyListeners();
        }

        c.addListener(onImport);
        final List<String> problems;
        try {
          problems = await c.addFolders([dest], discardOriginals: true);
        } finally {
          c.removeListener(onImport);
        }
        final added = c.songInFolder(dest);
        if (added != null) {
          storage.markImported(dest);
          c.reloadChart(added);
        }
        return problems.isEmpty
            ? (text: chartNote(chart, 'Pronto: "$title" está na setlist.'), error: false)
            : (text: 'Na setlist, mas: ${problems.join('; ')}', error: true);
      } finally {
        done.complete();
      }
    } on SiteCancelled {
      return (text: 'Download de "$title" cancelado. O que já veio fica guardado para continuar depois.', error: false);
    } on SiteException catch (e) {
      return (text: '"$title": ${e.message} O que já veio não é baixado de novo.', error: true);
    } catch (e) {
      return (text: 'O download de "$title" parou: $e. O que já veio não é baixado de novo.', error: true);
    } finally {
      active.remove(id);
      notifyListeners();
    }
  }
}
