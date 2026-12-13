// Cifra de sites (spec 0007): a pessoa cola o texto copiado do site, ou o link da página do Cifra
// Club; a prévia mostra as seções, os compassos e a letra, deixa escolher acordes por compasso e o
// nome, e só "Aplicar" devolve a cifra nova para o rascunho da Montagem.
import 'package:material_ui/material_ui.dart';

import '../model/chord_chart.dart';
import '../model/chord_link.dart';
import '../model/chord_paste.dart';
import 'theme.dart';

/// O que vem da cifra aberta ou do detectado (R8).
class PasteDefaults {
  const PasteDefaults({this.bpm, this.beatsPerBar = 4, this.beatUnit = 4, this.startSeconds = 0, this.sectionCount = 0});
  final double? bpm;
  final int beatsPerBar;
  final int beatUnit;
  final double startSeconds;

  /// Seções da cifra atual: com alguma, "Aplicar" pede confirmação (R9).
  final int sectionCount;
}

/// Abre o diálogo; devolve a cifra nova, ou nulo se cancelou.
Future<ChordChart?> showChordPasteDialog(BuildContext context, PasteDefaults defaults) =>
    showDialog<ChordChart>(context: context, builder: (_) => _PasteDialog(defaults));

class _PasteDialog extends StatefulWidget {
  const _PasteDialog(this.defaults);
  final PasteDefaults defaults;
  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final text = TextEditingController();
  final bpmText = TextEditingController();
  PastedChart? parsed;
  String? source; // "Título · Artista" da página do link
  String? error;
  bool loading = false;
  bool alreadySounding = false;
  final perBar = <int, int>{};
  final names = <int, TextEditingController>{};

  PasteDefaults get d => widget.defaults;

  @override
  void dispose() {
    text.dispose();
    bpmText.dispose();
    for (final c in names.values) {
      c.dispose();
    }
    super.dispose();
  }

  double? get bpm {
    if (d.bpm != null) return d.bpm;
    final v = double.tryParse(bpmText.text.trim().replaceAll(',', '.'));
    return v != null && v >= 20 && v <= 400 ? v : null;
  }

  Future<void> _read() async {
    final t = text.text.trim();
    setState(() {
      error = null;
      parsed = null;
      source = null;
    });
    if (t.isEmpty) return;
    try {
      PastedChart p;
      if (looksLikeLink(t)) {
        final url = Uri.tryParse(t);
        if (url == null || url.host.isEmpty) throw ChordLinkError('Link inválido');
        final problem = chordLinkProblem(url);
        if (problem != null) throw ChordLinkError(problem);
        setState(() => loading = true);
        final page = extractChordText(await chordPageFetcher(url));
        p = parsePastedChart(page.text);
        source = [page.title, page.artist].whereType<String>().join(' · ');
      } else {
        p = parsePastedChart(t);
      }
      if (!mounted) return;
      for (final c in names.values) {
        c.dispose();
      }
      names.clear();
      perBar.clear();
      setState(() {
        parsed = p;
        alreadySounding = false;
        for (var i = 0; i < p.sections.length; i++) {
          names[i] = TextEditingController(text: p.sections[i].name);
        }
      });
    } on ChordLinkError catch (e) {
      final m = e.message.contains('copie e cole') ? e.message : '${e.message}; copie e cole o texto da cifra';
      if (mounted) setState(() => error = m);
    } on PasteError catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Map<int, String> get _names => {for (final e in names.entries) e.key: e.value.text.trim().isEmpty ? '?' : e.value.text.trim()};

  ChordChart _chart(PastedChart p, double bpm) => p.toChart(
        bpm: bpm,
        beatsPerBar: d.beatsPerBar,
        beatUnit: d.beatUnit,
        startSeconds: d.startSeconds,
        chordsPerBar: perBar,
        names: _names,
        alreadySounding: alreadySounding,
      );

  Future<void> _apply() async {
    final p = parsed;
    final b = bpm;
    if (p == null || b == null) return;
    final chart = _chart(p, b);
    if (d.sectionCount > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Trocar a cifra?'),
          content: Text('As ${d.sectionCount} seções atuais, com os acordes e a letra, dão lugar às '
              '${chart.sections.length} da cifra colada. Até salvar, dá para desfazer saindo sem salvar.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
            FilledButton(key: const Key('paste-confirm'), onPressed: () => Navigator.pop(context, true), child: const Text('Trocar')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    Navigator.pop(context, chart);
  }

  @override
  Widget build(BuildContext context) {
    final p = parsed;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 1100,
        height: 640,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Colar cifra de site', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('Cole a cifra copiada do site (Cifra Club ou outro), ou o link da página dela no Cifra Club.',
                style: TextStyle(color: PvColors.textDim)),
            const SizedBox(height: 10),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(
                  width: 380,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(
                      child: TextField(
                        key: const Key('paste-text'),
                        controller: text,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                        decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'https://www.cifraclub.com.br/...'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      key: const Key('paste-read'),
                      onPressed: loading ? null : _read,
                      icon: const Icon(Icons.auto_fix_high),
                      label: Text(loading ? 'Baixando...' : 'Ler cifra'),
                    ),
                  ]),
                ),
                const SizedBox(width: 12),
                Expanded(child: _preview(p)),
              ]),
            ),
            const SizedBox(height: 10),
            Row(children: [
              if (p != null && d.bpm == null) ...[
                SizedBox(
                  width: 120,
                  child: TextField(
                    key: const Key('paste-bpm'),
                    controller: bpmText,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'BPM', isDense: true),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                const Text('Esta música ainda não tem BPM.', style: TextStyle(color: PvColors.warning)),
              ],
              const Spacer(),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('paste-apply'),
                onPressed: p != null && bpm != null ? _apply : null,
                child: const Text('Aplicar'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _preview(PastedChart? p) {
    if (error != null) {
      return Align(
        alignment: Alignment.topLeft,
        child: Text(error!, key: const Key('paste-error'), style: const TextStyle(color: PvColors.error, fontSize: 15)),
      );
    }
    if (loading) return const Center(child: CircularProgressIndicator());
    if (p == null) {
      return const Center(child: Text('A prévia aparece aqui.', style: TextStyle(color: PvColors.textDim)));
    }
    final chart = _chart(p, bpm ?? 120);
    final choices = chordsPerBarChoices(d.beatsPerBar);
    // Seções do site para as da cifra: a que ficou vazia não entra.
    final shown = <int, Section?>{};
    var k = 0;
    for (var i = 0; i < p.sections.length; i++) {
      shown[i] = p.dropped(i, names: _names) ? null : chart.sections[k++];
    }
    return ListView(children: [
      if (source != null && source!.isNotEmpty)
        Text(source!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      Text('Tom ${chart.key ?? 'não informado'} · ${chart.sections.length} seções · '
          '${chart.totalBars} compassos (1 acorde por compasso, ajuste por seção)'),
      for (final w in p.warnings) Text(w, style: const TextStyle(color: PvColors.warning)),
      if (p.transposes)
        SwitchListTile(
          key: const Key('paste-sounding'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Os acordes já estão no tom que soa (não subir)'),
          value: alreadySounding,
          onChanged: (v) => setState(() => alreadySounding = v),
        ),
      if (p.ignored.isNotEmpty)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('${p.ignored.length} linhas ignoradas', style: const TextStyle(color: PvColors.textDim)),
          children: [
            for (final l in p.ignored)
              Align(alignment: Alignment.centerLeft, child: Text(l, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
          ],
        ),
      const SizedBox(height: 6),
      for (var i = 0; i < p.sections.length; i++)
        Container(
          key: Key('paste-section-$i'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: PvColors.surfaceHigh, borderRadius: BorderRadius.circular(6)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 4, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(
                width: 180,
                child: TextField(
                  key: Key('paste-name-$i'),
                  controller: names[i],
                  decoration: const InputDecoration(isDense: true),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (p.sections[i].heading != null && p.sections[i].heading != names[i]!.text)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text('no site: ${p.sections[i].heading}', style: const TextStyle(color: PvColors.textDim, fontSize: 12)),
                ),
              if (p.sections[i].lines.isNotEmpty) ...[
                const Text('   acordes por compasso ', style: TextStyle(color: PvColors.textDim, fontSize: 12)),
                for (final n in choices)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: ChoiceChip(
                      key: Key('paste-per-bar-$i-$n'),
                      label: Text('$n'),
                      selected: (perBar[i] ?? 1) == n,
                      onSelected: (_) => setState(() => perBar[i] = n),
                    ),
                  ),
              ],
            ]),
            const SizedBox(height: 4),
            ..._sectionLines(shown[i], chart),
          ]),
        ),
    ]);
  }

  List<Widget> _sectionLines(Section? s, ChordChart chart) {
    if (s == null) return const [Text('vazia: fica de fora', style: TextStyle(color: PvColors.textDim))];
    final def = chart.definitionOf(s);
    final out = <Widget>[];
    if (s.repeat > 1) out.add(Text('toca ${s.repeat} vezes', style: const TextStyle(color: PvColors.textDim)));
    if (s.isReference) return [...out, const Text('repete a primeira vez', style: TextStyle(color: PvColors.textDim))];
    if (def.leadLyric != null) out.add(Text(def.leadLyric!, style: const TextStyle(color: PvColors.textDim)));
    for (final line in def.lines) {
      out.add(Text('| ${line.bars.map((b) => b.slots.map((x) => x.format()).join(' ')).join(' | ')} |',
          style: const TextStyle(fontFamily: 'monospace', color: PvColors.chordNext)));
      if (line.lyric != null) out.add(Text(line.lyric!));
    }
    return out;
  }
}
