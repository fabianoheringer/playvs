// Painel de letras da Montagem (spec 0009): campo grande no estilo do Holyrics à esquerda e a
// prévia do encaixe à direita. Nada muda até "Aplicar", que devolve a cifra nova ao rascunho.
import 'package:material_ui/material_ui.dart';

import '../model/chord_chart.dart';
import '../model/lyrics_text.dart';
import 'theme.dart';

class LyricsPanel extends StatefulWidget {
  const LyricsPanel({
    super.key,
    required this.chart,
    required this.songSeconds,
    required this.onApply,
    required this.onClose,
  });

  /// O rascunho da Montagem.
  final ChordChart chart;

  /// Duração do áudio, para o aviso de passar do fim (R6).
  final double songSeconds;

  /// "Aplicar": a cifra com a letra nova e quantas seções mudaram.
  final void Function(ChordChart next, int changed) onApply;

  /// "Compassos": volta à área de compassos.
  final VoidCallback onClose;

  @override
  State<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<LyricsPanel> {
  /// A letra da cifra como estava quando o campo foi preenchido.
  late String _base = writeLyrics(widget.chart);
  late final TextEditingController _text = TextEditingController(text: _base);
  bool _createMissing = false;

  /// A cifra mudou por fora (colar, guia, IA, mover seções) depois que a pessoa editou o campo.
  bool _stale = false;

  @override
  void didUpdateWidget(LyricsPanel old) {
    super.didUpdateWidget(old);
    final now = writeLyrics(widget.chart);
    if (now == _base) return;
    // Campo sem edição acompanha a cifra; editado, fica e a prévia avisa (a letra velha cairia
    // nas seções erradas).
    if (_text.text == _base) {
      _text.text = now;
    } else {
      _stale = true;
    }
    _base = now;
  }

  void _reload() => setState(() {
        _text.text = _base;
        _stale = false;
      });

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  LyricsPlan _plan() => planLyrics(widget.chart, parseLyrics(_text.text),
      createMissing: _createMissing, songSeconds: widget.songSeconds);

  void _apply() {
    final plan = _plan();
    if (!plan.applies) return;
    final next = applyLyrics(widget.chart, plan);
    final changed = plan.changes.where((c) => c.kind != FitKind.unchanged).length + plan.create.length;
    setState(() {
      _base = writeLyrics(next);
      _text.text = _base;
      _stale = false;
    });
    widget.onApply(next, changed);
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan();
    final changes = plan.changes.where((c) => c.kind != FitKind.unchanged).toList();
    return Material(
      color: PvColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: PvColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            flex: 3,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Letras', style: TextStyle(fontSize: 15, color: PvColors.textDim, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Expanded(
                child: TextField(
                  key: const Key('lyrics-field'),
                  controller: _text,
                  onChanged: (_) => setState(() {}),
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(fontSize: 16, height: 1.35),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: '[Verso 1]Primeira linha da letra\nSegunda linha\n\n[Refrão]\n...',
                  ),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '[Seção] abre a seção; cada linha vai para uma linha de compassos; - é linha sem letra; '
                '" / " junta duas linhas cantadas na mesma linha de compassos.',
                style: TextStyle(color: PvColors.textDim, fontSize: 12),
              ),
            ]),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 300,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Prévia', style: TextStyle(fontSize: 15, color: PvColors.textDim, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Expanded(
                child: ListView(key: const Key('lyrics-preview'), children: [
                  if (_stale)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text(
                          'A cifra mudou depois que você começou a editar: a letra pode cair na seção errada.',
                          key: Key('lyrics-stale'),
                          style: TextStyle(color: PvColors.warning),
                        ),
                        TextButton(
                          key: const Key('lyrics-reload'),
                          onPressed: _reload,
                          child: const Text('Recarregar a letra da cifra'),
                        ),
                      ]),
                    ),
                  if (!plan.hasBlocks)
                    const Text('Use [Nome da seção] antes da letra.', style: TextStyle(color: PvColors.warning)),
                  if (plan.hasBlocks && changes.isEmpty && plan.create.isEmpty)
                    const Text('Nada muda.', style: TextStyle(color: PvColors.textDim)),
                  for (final ch in changes)
                    Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(ch.describe())),
                  for (final b in plan.create)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('${b.name}: seção nova no fim, ${b.lines.isEmpty ? 1 : b.lines.length} × 4 compassos'),
                    ),
                  for (final m in plan.missing)
                    if (!_createMissing)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('$m: não existe na Estrutura', style: const TextStyle(color: PvColors.warning)),
                      ),
                  for (final w in plan.warnings)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(w, style: const TextStyle(color: PvColors.warning)),
                    ),
                ]),
              ),
              if (plan.missing.isNotEmpty)
                CheckboxListTile(
                  key: const Key('lyrics-create'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _createMissing,
                  onChanged: (v) => setState(() => _createMissing = v ?? false),
                  title: const Text('Criar no fim as seções que não existem'),
                ),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('lyrics-close'),
                    onPressed: widget.onClose,
                    child: const Text('Compassos'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    key: const Key('lyrics-apply'),
                    onPressed: plan.applies ? _apply : null,
                    child: const Text('Aplicar'),
                  ),
                ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}
