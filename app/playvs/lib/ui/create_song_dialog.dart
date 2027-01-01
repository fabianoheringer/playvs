// "Criar nova música" (spec 0013): dados da música e stems (arquivos, pasta ou .zip) numa janela só.
// Ao criar: copia/extrai, converte para 48 kHz, envia à nuvem e põe na setlist. Com Cancelar.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../model/song_info.dart';
import '../model/zip_import.dart';
import '../storage/cloud_storage.dart';
import '../storage/create_song.dart';
import '../storage/site_session.dart';
import '../storage/uuid.dart';

typedef PickFiles = Future<List<String>> Function();
typedef PickDir = Future<String?> Function();

Future<List<String>> _defaultPickFiles() async => [
      for (final f in await openFiles(acceptedTypeGroups: const [
        XTypeGroup(label: 'Áudio (WAV, MP3, FLAC) e ZIP', extensions: ['wav', 'mp3', 'flac', 'zip'])
      ]))
        f.path
    ];

/// Devolve o título da música criada, ou nulo se a pessoa fechou sem criar.
Future<String?> showCreateSongDialog(
  BuildContext context, {
  required ShowController c,
  required CloudStorage cloud,
  required String root,
  required Iterable<({String title, String artist})> existing,
  PickFiles? pickFiles,
  PickDir? pickDir,
}) =>
    showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreateSongDialog(
          c: c, cloud: cloud, root: root, existing: existing, pickFiles: pickFiles ?? _defaultPickFiles, pickDir: pickDir ?? getDirectoryPath),
    );

class CreateSongDialog extends StatefulWidget {
  const CreateSongDialog(
      {super.key, required this.c, required this.cloud, required this.root, required this.existing, required this.pickFiles, required this.pickDir});
  final ShowController c;
  final CloudStorage cloud;
  final String root;
  final Iterable<({String title, String artist})> existing;
  final PickFiles pickFiles;
  final PickDir pickDir;
  @override
  State<CreateSongDialog> createState() => _CreateSongDialogState();
}

class _CreateSongDialogState extends State<CreateSongDialog> {
  final _id = newUuid(); // o mesmo em novas tentativas: retoma sem reenviar
  final _f = {
    for (final k in ['title', 'artist', 'genre', 'key', 'bpm', 'time', 'language', 'tags', 'notes']) k: TextEditingController(),
  };
  final _stems = <StemSource>[];
  bool _busy = false;
  double? _progress;
  String? _message;
  bool _error = false;
  CancelToken? _cancel;

  @override
  void initState() {
    super.initState();
    _f['time']!.text = '4/4';
  }

  @override
  void dispose() {
    for (final t in _f.values) {
      t.dispose();
    }
    super.dispose();
  }

  void _say(String m, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = m;
      _error = error;
    });
  }

  void _addStem(StemSource s) {
    if (_stems.any((x) => x.name.toLowerCase() == s.name.toLowerCase())) return;
    _stems.add(s);
  }

  Future<void> _addFiles() async {
    final paths = await widget.pickFiles();
    final notes = <String>[];
    for (final path in paths) {
      try {
        if (p.extension(path).toLowerCase() == '.zip') {
          final scan = scanZip(path);
          for (final z in scan.stems) {
            _addStem(StemSource(name: z.name, size: z.size, kind: z.kind, zip: path, entry: z.entry));
          }
          notes.add('${p.basename(path)}: ${scan.stems.length} stems${scan.ignored.isEmpty ? '' : ', ${scan.ignored.length} arquivos ignorados'}');
        } else if (isAudioName(path)) {
          final n = p.basename(path);
          _addStem(StemSource(name: n, size: File(path).lengthSync(), kind: suggestKind(n), file: path));
        } else {
          notes.add('${p.basename(path)}: só WAV, MP3, FLAC e ZIP');
        }
      } on ZipImportError catch (e) {
        notes.add(e.message);
      }
    }
    if (mounted) setState(() => _message = notes.isEmpty ? null : notes.join(' · '));
    if (_f['title']!.text.trim().isEmpty && paths.isNotEmpty) {
      _f['title']!.text = p.basenameWithoutExtension(paths.first).replaceAll(RegExp(r'\s*[-_]?\s*(multitrack|stems?)$', caseSensitive: false), '');
      if (mounted) setState(() {});
    }
  }

  Future<void> _addFolder() async {
    final dir = await widget.pickDir();
    if (dir == null) return;
    for (final f in Directory(dir).listSync().whereType<File>()) {
      if (!isAudioName(f.path)) continue;
      final n = p.basename(f.path);
      _addStem(StemSource(name: n, size: f.lengthSync(), kind: suggestKind(n), file: f.path));
    }
    if (_f['title']!.text.trim().isEmpty) _f['title']!.text = p.basename(dir);
    if (mounted) setState(() {});
  }

  SongInfo? _info() {
    final bpmText = _f['bpm']!.text.trim().replaceAll(',', '.');
    final bpm = bpmText.isEmpty ? null : double.tryParse(bpmText);
    if (bpmText.isNotEmpty && (bpm == null || bpm < 20 || bpm > 400)) {
      _say('BPM de 20 a 400.', error: true);
      return null;
    }
    final ts = _f['time']!.text.trim();
    if (ts.isNotEmpty && !RegExp(r'^\d{1,2}\s*/\s*(4|8)$').hasMatch(ts)) {
      _say('Compasso como 4/4, 3/4 ou 6/8.', error: true);
      return null;
    }
    return SongInfo(
      id: _id,
      title: _f['title']!.text.trim(),
      artist: _f['artist']!.text.trim(),
      genre: _f['genre']!.text.trim(),
      originalKey: _f['key']!.text.trim(),
      bpm: bpm,
      timeSignature: ts.replaceAll(' ', ''),
      language: _f['language']!.text.trim(),
      tags: [for (final t in _f['tags']!.text.split(',')) if (t.trim().isNotEmpty) t.trim()],
      notes: _f['notes']!.text.trim(),
    );
  }

  Future<void> _create() async {
    final info = _info();
    if (info == null) return;
    final cancel = CancelToken();
    setState(() {
      _busy = true;
      _cancel = cancel;
      _progress = null;
      _error = false;
      _message = null;
    });
    try {
      await createSong(
        c: widget.c,
        cloud: widget.cloud,
        root: widget.root,
        info: info,
        stems: _stems,
        existing: widget.existing,
        cancel: cancel,
        onPercent: (v) {
          if (mounted) setState(() => _progress = v);
        },
      );
      if (mounted) Navigator.pop(context, info.title);
    } on SiteCancelled {
      setState(() => _busy = false);
      _say('Cancelado. Criar de novo continua de onde parou, sem reenviar o que já subiu.');
    } on CreateSongException catch (e) {
      setState(() => _busy = false);
      _say(e.message, error: true);
    } on ZipImportError catch (e) {
      setState(() => _busy = false);
      _say(e.message, error: true);
    } on SiteException catch (e) {
      setState(() => _busy = false);
      _say('${e.message} Criar de novo continua de onde parou.', error: true);
    } catch (e) {
      setState(() => _busy = false);
      _say('Não consegui criar: $e', error: true);
    }
  }

  String _size(int b) => b >= 1e9 ? '${(b / 1e9).toStringAsFixed(2)} GB' : '${(b / 1e6).toStringAsFixed(1)} MB';

  Widget _field(String k, String label, {double? width, int maxLines = 1}) => SizedBox(
        width: width,
        child: TextField(key: Key('create-$k'), controller: _f[k], enabled: !_busy, maxLines: maxLines, decoration: InputDecoration(labelText: label, isDense: true)),
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Criar nova música'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            _field('title', 'Título *'),
            const SizedBox(height: 6),
            Wrap(spacing: 10, runSpacing: 6, children: [
              _field('artist', 'Artista', width: 250),
              _field('genre', 'Gênero', width: 150),
              _field('key', 'Tom (ex.: G, Am)', width: 120),
              _field('bpm', 'BPM', width: 80),
              _field('time', 'Compasso', width: 90),
              _field('language', 'Idioma', width: 110),
              _field('tags', 'Tags (separadas por vírgula)', width: 250),
            ]),
            const SizedBox(height: 6),
            _field('notes', 'Observações'),
            const SizedBox(height: 12),
            Row(children: [
              const Text('Stems', style: TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              OutlinedButton.icon(
                key: const Key('create-add-files'),
                onPressed: _busy ? null : _addFiles,
                icon: const Icon(Icons.audio_file),
                label: const Text('Arquivos ou .zip'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('create-add-folder'),
                onPressed: _busy ? null : _addFolder,
                icon: const Icon(Icons.folder_open),
                label: const Text('Pasta'),
              ),
            ]),
            if (_stems.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Nenhum stem ainda. Aceita WAV, MP3, FLAC e .zip com os stems dentro.')),
            for (var i = 0; i < _stems.length; i++)
              Row(key: Key('create-stem-$i'), children: [
                Expanded(child: Text(_stems[i].name, overflow: TextOverflow.ellipsis)),
                Text(_size(_stems[i].size)),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  key: Key('create-kind-$i'),
                  value: _stems[i].kind,
                  onChanged: _busy ? null : (v) => setState(() => _stems[i].kind = v ?? 'banda'),
                  items: const [
                    DropdownMenuItem(value: 'banda', child: Text('Banda')),
                    DropdownMenuItem(value: 'click', child: Text('Click')),
                    DropdownMenuItem(value: 'guia', child: Text('Guia')),
                  ],
                ),
                IconButton(
                  key: Key('create-remove-$i'),
                  tooltip: 'Tirar',
                  onPressed: _busy ? null : () => setState(() => _stems.removeAt(i)),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ]),
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Criando a música... ${((_progress ?? 0) * 100).floor()}%', key: const Key('create-percent')),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(key: const Key('create-progress'), value: _progress ?? 0),
                ]),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_message!, key: const Key('create-message'), style: TextStyle(color: _error ? const Color(0xFFE5484D) : null)),
              ),
          ]),
        ),
      ),
      actions: [
        if (_busy) TextButton(key: const Key('create-cancel'), onPressed: () => _cancel?.cancel(), child: const Text('Cancelar')),
        if (!_busy) TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fechar')),
        FilledButton(key: const Key('create-submit'), onPressed: _busy ? null : _create, child: const Text('Criar música')),
      ],
    );
  }
}
