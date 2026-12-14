// "Dados da música" (spec 0010): artista, gênero, tom original, BPM etc., gravados em
// playvs-song.json na pasta da música. O detectado (spec 0004, R19) entra como sugestão.
import 'package:material_ui/material_ui.dart';

import '../model/app_data.dart';
import '../model/song_info.dart';

/// Abre a janela; devolve true se gravou.
Future<bool> showSongInfoDialog(BuildContext context, Song song) async {
  SongInfo info;
  try {
    info = readSongInfo(song.folder) ??
        seedSongInfo(
          id: song.id,
          title: song.title,
          bpm: song.analysis?.bpm,
          key: song.analysis?.key,
          beatsPerBar: song.analysis?.beatsPerBar,
          durationSeconds: song.seconds,
        );
  } on FormatException catch (e) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Dados da música'),
        content: Text('Não consegui ler os dados desta música: ${e.message}'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
    return false;
  }
  if (!context.mounted) return false;
  final saved = await showDialog<bool>(context: context, builder: (context) => _SongInfoDialog(song, info));
  return saved ?? false;
}

class _SongInfoDialog extends StatefulWidget {
  const _SongInfoDialog(this.song, this.info);
  final Song song;
  final SongInfo info;

  @override
  State<_SongInfoDialog> createState() => _SongInfoDialogState();
}

class _SongInfoDialogState extends State<_SongInfoDialog> {
  late final Map<String, TextEditingController> _c = {
    'title': TextEditingController(text: widget.info.title),
    'artist': TextEditingController(text: widget.info.artist),
    'genre': TextEditingController(text: widget.info.genre),
    'key': TextEditingController(text: widget.info.originalKey),
    'bpm': TextEditingController(text: widget.info.bpm == null ? '' : _num(widget.info.bpm!)),
    'time': TextEditingController(text: widget.info.timeSignature),
    'language': TextEditingController(text: widget.info.language),
    'tags': TextEditingController(text: widget.info.tags.join(', ')),
    'notes': TextEditingController(text: widget.info.notes),
  };
  String? _error;

  static String _num(double v) => v == v.roundToDouble() ? v.round().toString() : v.toString();

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final bpmText = _c['bpm']!.text.trim().replaceAll(',', '.');
    final bpm = bpmText.isEmpty ? null : double.tryParse(bpmText);
    if (bpmText.isNotEmpty && (bpm == null || bpm <= 0 || bpm > 400)) {
      setState(() => _error = 'BPM deve ser um número entre 1 e 400.');
      return;
    }
    final i = widget.info
      ..title = _c['title']!.text.trim().isEmpty ? widget.song.title : _c['title']!.text.trim()
      ..artist = _c['artist']!.text.trim()
      ..genre = _c['genre']!.text.trim()
      ..originalKey = _c['key']!.text.trim()
      ..bpm = bpm
      ..timeSignature = _c['time']!.text.trim()
      ..language = _c['language']!.text.trim()
      ..tags = [for (final t in _c['tags']!.text.split(',')) if (t.trim().isNotEmpty) t.trim()]
      ..notes = _c['notes']!.text.trim();
    try {
      writeSongInfo(widget.song.folder, i);
    } catch (e) {
      setState(() => _error = 'Não consegui gravar: $e');
      return;
    }
    Navigator.pop(context, true);
  }

  Widget _field(String key, String label, {String hint = '', int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key('songinfo-$key'),
          controller: _c[key],
          minLines: lines,
          maxLines: lines,
          decoration: InputDecoration(labelText: label, helperText: hint.isEmpty ? null : hint),
        ),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Dados da música'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _field('title', 'Título'),
              _field('artist', 'Artista'),
              _field('genre', 'Gênero'),
              Row(children: [
                Expanded(child: _field('key', 'Tom original', hint: 'ex.: G, Am')),
                const SizedBox(width: 8),
                Expanded(child: _field('bpm', 'BPM')),
                const SizedBox(width: 8),
                Expanded(child: _field('time', 'Compasso', hint: 'ex.: 4/4')),
              ]),
              _field('language', 'Idioma'),
              _field('tags', 'Etiquetas', hint: 'separadas por vírgula'),
              _field('notes', 'Observações', lines: 3),
              if (_error != null)
                Text(_error!, key: const Key('songinfo-error'), style: const TextStyle(color: Color(0xFFE5484D))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(key: const Key('songinfo-save'), onPressed: _save, child: const Text('Salvar')),
        ],
      );
}
