// Tela Montagem da música (spec 0003, tela 5; spec 0004): gerar a cifra por arquivo, colada de um
// site (spec 0007) ou pela IA (spec 0008), ver e editar as seções, os acordes por compasso e a letra;
// salvar na pasta da música. O rascunho sobrevive à troca de tela (R26) e os acordes passam entre
// seções de mesmo nome (R31). O player de cima toca a música, mostra a linha do tempo com a onda e
// os compassos, vai para qualquer ponto, abre a seção clicada (R28) e marca seções no compasso
// ouvido (R20, R21, R23, R29).
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/show_controller.dart';
import '../model/synth_guide.dart' show isCountSection;
import '../model/app_data.dart';
import '../model/chord_chart.dart';
import '../model/song_info.dart';
import '../model/audio_analysis.dart' show TempoPlan;
import '../model/tempo_map.dart';
import '../model/guide_sections.dart';
import 'chord_audio_dialog.dart';
import 'chord_paste_dialog.dart';
import 'guide_sections_dialog.dart';
import 'synthetic_guide_dialog.dart';
import 'lyrics_panel.dart';
import '../storage/cloud_storage.dart';
import '../storage/site_session.dart';
import 'site_dialog.dart';
import 'song_info_dialog.dart';
import 'theme.dart';
import 'widgets/arrange_player.dart';

/// Nomes oferecidos ao marcar uma seção pelo player.
const kSectionNames = ['Intro', 'Verso', 'Pré-refrão', 'Refrão', 'Ponte', 'Solo', 'Instrumental', 'Final'];

/// Aviso ao sair da Montagem com alterações não salvas (spec 0004, R26): "Salvar" grava e sai,
/// "Sair sem salvar" sai e guarda o rascunho para depois, "Continuar editando" fica. Devolve se
/// pode sair.
Future<bool> confirmLeaveArrange(BuildContext context, ShowController c) async {
  final titles = [for (final id in c.arrangeDrafts.keys) c.data.songs[id]?.title ?? id];
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('unsaved-dialog'),
      title: const Text('Alterações não salvas'),
      content: Text(
        'A Montagem tem alterações que ainda não foram salvas'
        '${titles.length == 1 ? ' em "${titles.single}"' : ' em ${titles.length} músicas (${titles.join(', ')})'}.\n'
        'O Palco só mostra o que está salvo.',
      ),
      actions: [
        TextButton(
          key: const Key('unsaved-stay'),
          onPressed: () => Navigator.pop(context, 'stay'),
          child: const Text('Continuar editando'),
        ),
        TextButton(
          key: const Key('unsaved-leave'),
          onPressed: () => Navigator.pop(context, 'leave'),
          child: const Text('Sair sem salvar'),
        ),
        FilledButton(
          key: const Key('unsaved-save'),
          onPressed: () => Navigator.pop(context, 'save'),
          child: const Text('Salvar'),
        ),
      ],
    ),
  );
  switch (choice) {
    case 'leave':
      return true;
    case 'save':
      final errors = c.saveArrangeDrafts();
      if (errors.isEmpty) return true;
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Não salvei: ${errors.join('; ')}')));
      }
      return false;
    default:
      return false;
  }
}

class ArrangeScreen extends StatefulWidget {
  const ArrangeScreen({super.key, required this.c});
  final ShowController c;
  @override
  State<ArrangeScreen> createState() => _ArrangeScreenState();
}

class _ArrangeScreenState extends State<ArrangeScreen> {
  String? songId;
  ChordChart? draft;
  bool dirty = false;
  int section = 0;

  /// Compasso destacado na grade (contando todas as linhas da seção aberta), ou nulo (R28).
  int? selectedBar;
  final GlobalKey _selectedBarKey = GlobalKey();
  final GlobalKey _selectedSectionKey = GlobalKey();
  String? message;
  bool messageIsError = false;

  /// Nome da próxima seção marcada pelo player.
  String markName = 'Verso';

  ShowController get c => widget.c;

  /// Último compasso que a Estrutura acompanhou tocando (R32).
  int? _followBar;

  /// Última edição digitada no rascunho: o campo só segura o acompanhamento enquanto se digita.
  DateTime? _lastEdit;

  /// O painel de letras (spec 0009) está no lugar da área de compassos.
  bool lyricsMode = false;

  @override
  void initState() {
    super.initState();
    c.addListener(_follow);
  }

  @override
  void dispose() {
    c.removeListener(_follow);
    super.dispose();
  }

  /// Tocando, a Estrutura acompanha a seção e o compasso que se ouve (R32), menos enquanto a
  /// pessoa digita num campo, para não trocar a seção que ela edita.
  void _follow() {
    if (!mounted) return;
    final d = draft;
    if (d == null || !c.isPlaying || c.isSeeking) {
      _followBar = null;
      return;
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null && focus.mounted && (focus.widget is EditableText || focus.findAncestorStateOfType<EditableTextState>() != null)) {
      // No campo do painel de letras nada troca sob o cursor: acompanha mesmo digitando (spec 0009, R10).
      // Campo em foco sem digitar há alguns segundos (ficou focado ao dar play) não segura a Estrutura.
      final typing = _lastEdit != null && DateTime.now().difference(_lastEdit!) < const Duration(seconds: 3);
      if (typing && focus.findAncestorWidgetOfExactType<LyricsPanel>() == null) return;
    }
    final seconds = c.heardSeconds();
    final bar = (d.secondsToBeat(seconds) / d.beatsPerBar + 1e-9).floor();
    if (bar == _followBar) return;
    _followBar = bar;
    _jumped(seconds, follow: true);
  }

  int chartReloadsSeen = 0;

  void _sync(Song song) {
    final reloads = c.chartReloads[song.id] ?? 0;
    // A cifra veio da nuvem enquanto a Montagem estava aberta e sem alterações: mostra a nova.
    if (songId == song.id && (dirty || reloads == chartReloadsSeen)) return;
    songId = song.id;
    chartReloadsSeen = reloads;
    section = 0;
    lyricsMode = false;
    selectedBar = null;
    // Rascunho com alterações não salvas continua de onde parou (R26).
    final kept = c.arrangeDrafts[song.id];
    if (kept != null) {
      draft = kept;
      dirty = true;
      message = null;
      messageIsError = false;
      return;
    }
    final chart = c.chartFor(song);
    draft = chart == null ? null : (ChordChart.parse(chart.write())..tempoChanges = chart.tempoChanges);
    dirty = false;
    message = c.chartErrors[song.id];
    messageIsError = message != null;
  }

  void _edit(VoidCallback change) => setState(() {
        change();
        _lastEdit = DateTime.now();
        dirty = true;
        final id = songId;
        final d = draft;
        if (id != null && d != null) c.arrangeDrafts[id] = d;
      });

  /// "Descartar": volta ao que está no arquivo (R26).
  void _discard(Song song) {
    c.arrangeDrafts.remove(song.id);
    songId = null;
    setState(() => _sync(song));
    _say('Alterações descartadas.');
  }

  /// A música foi para [seconds] (clique na linha do tempo ou ±1 compasso): abre na Estrutura a
  /// seção daquele compasso e destaca o compasso (R28).
  void _jumped(double seconds, {bool follow = false}) {
    final d = draft;
    if (d == null) return;
    final bar = (d.secondsToBeat(seconds) / d.beatsPerBar + 1e-9).floor();
    final e = d.entryAtBar(bar);
    if (e < 0) return;
    final n = d.definitionOf(d.sections[e]).bars.length;
    setState(() {
      section = e;
      selectedBar = n == 0 ? null : (bar - d.barOfEntry(e)) % n;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // A seção aparece na Estrutura (R32): rola só se ela estiver fora da vista.
      final tile = _selectedSectionKey.currentContext;
      if (tile != null && tile.mounted) {
        const t = Duration(milliseconds: 150);
        Scrollable.ensureVisible(tile, duration: t, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
        Scrollable.ensureVisible(tile, duration: t, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
      }
      final ctx = _selectedBarKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      // Acompanhando a música, a grade só rola quando o compasso sai da vista.
      if (follow) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 150), alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      } else {
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 150), alignment: 0.3);
      }
    });
  }

  void _say(String? text, {bool error = false}) => setState(() {
        message = text;
        messageIsError = error;
      });

  Future<void> _upload(Song song) async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Cifra do playvs', extensions: ['txt']),
    ]);
    if (file == null) return;
    final text = await File(file.path).readAsString();
    final err = c.loadChartText(song, text);
    if (err != null) {
      _say('Cifra não carregada. $err', error: true);
      return;
    }
    c.arrangeDrafts.remove(song.id);
    songId = null;
    setState(() => _sync(song));
    _say('Cifra carregada e salva na pasta da música.');
  }

  void _save(Song song) {
    final d = draft;
    if (d == null) return;
    // Confere relendo o texto: o que vai para o disco é o que o Palco vai ler.
    try {
      ChordChart.parse(d.write());
    } on ChordChartError catch (e) {
      _say('Não salvei: $e', error: true);
      return;
    }
    final err = c.saveChart(song, d);
    if (err != null) {
      _say(err, error: true);
    } else {
      c.arrangeDrafts.remove(song.id);
      setState(() => dirty = false);
      _say('Salvo.');
      _cloudPush(song); // seções, cifra e letras também vão para a nuvem
    }
  }

  /// Depois de salvar, a cifra (seções, acordes, letras) também vai para a nuvem: vale a que foi
  /// salva por último, no app ou na web.
  Future<void> _cloudPush(Song song) async {
    final deps = SiteDeps.instance;
    if (!deps.session.signedIn) return;
    final info = c.infoOf(song);
    if (info == null) return;
    try {
      final r = await CloudStorage(deps.session).pushChart(song.folder, info.id);
      if (r == ChartSync.pushed) _say('Salvo e enviado para a nuvem.');
    } on SiteException catch (e) {
      _say('Salvo no computador; a nuvem não foi atualizada: ${e.message}', error: true);
    } catch (e) {
      _say('Salvo no computador; a nuvem não foi atualizada: $e', error: true);
    }
  }

  /// BPM, compasso e mudanças de BPM valem na hora (sem "Salvar"); também vão para a nuvem, para
  /// os outros aparelhos receberem.
  Future<void> _cloudPushTiming(Song song) async {
    final deps = SiteDeps.instance;
    if (!deps.session.signedIn) return;
    try {
      if (await CloudStorage(deps.session).pushTiming(song.folder)) _say('BPM e compasso enviados para a nuvem.');
    } on SiteException catch (e) {
      _say('BPM salvo neste aparelho; a nuvem não foi atualizada: ${e.message}', error: true);
    } catch (e) {
      _say('BPM salvo neste aparelho; a nuvem não foi atualizada: $e', error: true);
    }
  }

  /// Seções sugeridas pela stem guia (spec 0006): a pessoa revisa no diálogo e o resultado
  /// substitui as seções do rascunho, que só vai para o disco ao salvar.
  Future<void> _suggestFromGuide(Song song, ChordChart d) async {
    c.unifyTiming(song, d); // BPM e compasso: os dados da música mandam
    final got = await showGuideSectionsDialog(context, song, d);
    if (got == null || !mounted) return;
    // Início pela pré-contagem da guia (R10), arredondado ao milissegundo.
    final start = (got.startSeconds * 1000).round() / 1000;
    final bars = totalBars(song.seconds, bpm: d.bpm, beatsPerBar: d.beatsPerBar, startSeconds: start);
    final next = applySuggestions(d, got.rows, songBars: bars)..startSeconds = start;
    _edit(() {
      draft = next;
      section = 0;
    });
    _say('${next.sections.length} seções aplicadas pela guia. Confira e salve.');
  }

  /// Acordes sugeridos pelo áudio das stems (spec 0008): a pessoa revisa no diálogo e o resultado
  /// entra no rascunho, que só vai para o disco ao salvar.
  Future<void> _suggestChords(Song song, {int? onlySection}) async {
    final playing = ValueNotifier<bool>(c.isPlaying);
    void listen() => playing.value = c.isPlaying;
    c.addListener(listen);
    try {
      final next = await showChordAudioDialog(context, song, draft, playing: playing, onlySection: onlySection, onListen: (s) async {
        await c.seekCurrent(s);
        if (!c.isPlaying) await c.play();
      });
      if (next == null || !mounted) return;
      c.unifyTiming(song, next);
      final created = draft == null;
      _edit(() {
        draft = next;
        if (onlySection == null) section = 0;
      });
      if (onlySection != null) {
        _say('Acordes da seção aplicados. Confira e salve.');
        return;
      }
      _say(created ? 'Cifra criada com os acordes do áudio. Confira e salve.' : 'Acordes do áudio aplicados. Confira e salve.');
    } finally {
      c.removeListener(listen);
      playing.dispose();
    }
  }

  /// Cifra colada de um site ou pelo link (spec 0007): BPM, compasso e início ficam os da cifra
  /// aberta (ou os detectados); seções, acordes e letra trocam só no rascunho até salvar.
  Future<void> _paste(Song song) async {
    final d = draft;
    final a = song.analysis;
    // BPM e compasso: só dos dados da música (ou do detectado, se os dados ainda estão vazios).
    final base = _fromAnalysis(song);
    final info = c.infoOf(song);
    final defaults = PasteDefaults(
        bpm: d?.bpm ?? info?.bpm ?? a?.bpm,
        beatsPerBar: d?.beatsPerBar ?? base.beatsPerBar,
        beatUnit: d?.beatUnit ?? base.beatUnit,
        startSeconds: d?.startSeconds ?? (a?.startSeconds == null ? 0 : (a!.startSeconds! * 1000).round() / 1000),
        sectionCount: d?.sections.length ?? 0);
    final chart = await showChordPasteDialog(context, defaults);
    if (chart == null || !mounted) return;
    // O tom da cifra colada só entra se a cifra aberta não tinha um.
    if (d?.key != null && chart.key == null) chart.key = d!.key;
    c.setSongTiming(song, bpm: chart.bpm, timeSignature: '${chart.beatsPerBar}/${chart.beatUnit}', onlyIfEmpty: true);
    c.unifyTiming(song, chart);
    _edit(() {
      draft = chart;
      section = 0;
    });
    _say('${chart.sections.length} seções coladas. Confira e salve.');
  }

  /// "Gerar cifras" (R30): do arquivo, colada de um site (spec 0007) ou pela IA, que ouve as stems
  /// (spec 0008). A opção indisponível fica desligada, com o motivo no tooltip.
  Widget _generateMenu(Song song, ChordChart? d) {
    final pasteWhy = c.isPlaying ? 'Pare a música para colar a cifra' : null;
    final aiWhy = chordAudioProblem(song, d, playing: c.isPlaying);
    Widget item(String key, IconData icon, String label, String tip, VoidCallback? onPressed) => Tooltip(
          message: tip,
          child: MenuItemButton(
            key: Key(key),
            leadingIcon: Icon(icon),
            onPressed: onPressed,
            child: Text(label),
          ),
        );
    return MenuAnchor(
      menuChildren: [
        item('arrange-upload', Icons.upload_file, 'Do arquivo', 'Abrir um arquivo de cifra (.cifra.txt)', () => _upload(song)),
        item('arrange-paste', Icons.content_paste, 'Colar do site',
            pasteWhy ?? 'Cifra copiada do Cifra Club ou de outro site', pasteWhy == null ? () => _paste(song) : null),
        item('arrange-chords-audio', Icons.auto_awesome, 'Gerar com IA',
            aiWhy ?? 'Ouve as stems e sugere os acordes da música toda, para você corrigir',
            aiWhy == null ? () => _suggestChords(song) : null),
      ],
      builder: (context, menu, _) => OutlinedButton.icon(
        key: const Key('arrange-generate'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.library_music),
        label: const Row(mainAxisSize: MainAxisSize.min, children: [Text('Gerar cifras'), Icon(Icons.arrow_drop_down)]),
      ),
    );
  }

  Future<String?> _ask(String title, String initial, {String hint = ''}) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(helperText: hint),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, ctl.text), child: const Text('OK')),
        ],
      ),
    );
  }

  /// Cifra nova com o que foi detectado nos WAVs (BPM, tom, compasso, início), sem seções.
  ChordChart _fromAnalysis(Song song) {
    final a = song.analysis;
    // Os dados da música (BPM e compasso) valem mais que o detectado.
    final info = readSongInfo(song.folder);
    final ts = RegExp(r'^(\d+)/(\d+)$').firstMatch(info?.timeSignature ?? '');
    return ChordChart(
      bpm: info?.bpm?.toDouble() ?? a?.bpm ?? 120,
      key: a?.key,
      beatsPerBar: ts != null ? int.parse(ts.group(1)!) : a?.beatsPerBar ?? 4,
      beatUnit: ts != null ? int.parse(ts.group(2)!) : 4,
      startSeconds: a?.startSeconds ?? 0,
    );
  }

  /// "Marcar seção aqui": a seção começa no compasso mais perto do instante ouvido.
  void _mark(Song song, double seconds) {
    final d = draft ?? _fromAnalysis(song);
    final bar = d.barNearest(seconds);
    try {
      final i = d.startSectionAt(bar, markName);
      _edit(() {
        draft = d;
        section = i;
        selectedBar = null;
      });
      _say('"$markName" começa no compasso ${bar + 1}, em ${formatPrecise(d.barStartSeconds(bar))} '
          '(ouvido em ${formatPrecise(seconds)}).');
      // Sugere o nome seguinte da lista para a próxima marcação.
      final k = kSectionNames.indexOf(markName);
      if (k >= 0 && k + 1 < kSectionNames.length) setState(() => markName = kSectionNames[k + 1]);
    } on ChordChartError catch (e) {
      _say('Não marquei: ${e.message}', error: true);
    }
  }

  /// "Contagem aqui" / "Tirar Contagem" (spec 0020, R3b).
  void _toggleCount(ChordChart d, double seconds) {
    try {
      if (d.hasCountSection) {
        final n = d.removeCountSection();
        _edit(() {
          section = 0;
          selectedBar = null;
        });
        _say('Tirei a Contagem ($n compassos): o início da música voltou para ${formatPrecise(d.startSeconds)}.');
      } else {
        final n = d.addCountSection(seconds);
        _edit(() {
          section = 0;
          selectedBar = null;
        });
        _say('Contagem de $n compassos criada: a música começa em ${formatPrecise(d.startSeconds)} e as seções seguem no mesmo ponto do áudio. Salve para valer.');
      }
    } on ChordChartError catch (e) {
      _say('Não mexi na Contagem: ${e.message}', error: true);
    }
  }

  /// "Tirar marca aqui": a seção que começa no compasso ouvido volta a ser parte da anterior.
  void _unmark(ChordChart d, double seconds) {
    final bar = d.barNearest(seconds);
    try {
      final i = d.removeSectionStartAt(bar);
      _edit(() {
        section = i;
        selectedBar = null;
      });
      _say('Tirei a marca do compasso ${bar + 1}: ele voltou para a seção anterior.');
    } on ChordChartError catch (e) {
      _say('Não tirei: ${e.message}', error: true);
    }
  }

  void _setStart(Song song, double seconds) {
    final d = draft ?? _fromAnalysis(song);
    _edit(() {
      draft = d;
      d.startSeconds = (seconds * 1000).round() / 1000;
    });
    _say('O 1º compasso começa em ${formatPrecise(d.startSeconds)}.');
  }

  /// Aplica o andamento por trechos achado pelo click (spec 0014): BPM do começo e mudanças.
  void _useTempoPlan(Song song, ChordChart d, TempoPlan plan) {
    c.setSongTiming(song, bpm: plan.bpm);
    c.setTempoChanges(song, plan.changes);
    _cloudPushTiming(song);
    final got = c.chartFor(song);
    setState(() {
      d.bpm = plan.bpm;
      d.tempoChanges = got?.tempoChanges ?? plan.changes;
    });
    _say('BPM ${formatBpm(plan.bpm)} e ${plan.changes.length} mudança(s) aplicados.');
  }

  void _useDetected(Song song) {
    final a = song.analysis;
    final d = draft;
    if (a == null || d == null) return;
    c.setSongTiming(song, bpm: a.bpm, timeSignature: a.beatsPerBar == null ? null : '${a.beatsPerBar}/4');
    _cloudPushTiming(song);
    _edit(() {
      if (a.bpm != null) d.bpm = a.bpm!;
      if (a.key != null) d.key = a.key;
      if (a.beatsPerBar != null) {
        d.beatsPerBar = a.beatsPerBar!;
        d.beatUnit = 4;
      }
      if (a.startSeconds != null) d.startSeconds = (a.startSeconds! * 1000).round() / 1000;
    });
    _say('BPM, tom, compasso e início trocados pelo detectado.');
  }

  /// Clique numa seção da Estrutura: abre a seção e, com o aparelho aberto, leva o cursor ao 1º
  /// compasso dela, tocando ou parado (R28).
  void _openSection(ChordChart d, int i) {
    setState(() {
      section = i;
      selectedBar = null;
    });
    if (!c.isOpen) return;
    final bar = d.barOfEntry(i);
    final seconds = d.barStartSeconds(bar).clamp(0, double.infinity).toDouble();
    _followBar = bar;
    if (d.definitionOf(d.sections[i]).bars.isNotEmpty) setState(() => selectedBar = 0);
    c.seekCurrent(seconds);
  }

  Future<void> _playFromSection(ChordChart d, int entry) async {
    await c.seekCurrent(d.barStartSeconds(d.barOfEntry(entry)).clamp(0, double.infinity).toDouble());
    if (!c.isPlaying) await c.play();
  }

  /// Cópia solta (sem "%"): mudar o compasso de origem depois não muda a cópia.
  static Bar _copyBar(Bar b) => b.copy()..repeatPrevious = false;

  /// Interpreta o texto de um compasso ("Em C", "C:3 D:1", "-") com o compasso da cifra.
  Bar? _parseBar(String text, ChordChart d) {
    try {
      final t = text.trim();
      final one = ChordChart.parse('bpm: 60\ncompasso: ${d.beatsPerBar}/${d.beatUnit}\n[x]\n| ${t.isEmpty ? '-' : t} |');
      return one.sections.first.lines.first.bars.first;
    } on ChordChartError catch (e) {
      _say('Compasso inválido: ${e.message}', error: true);
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = c.currentSong;
    if (song == null) {
      return const Center(child: Text('Escolha uma música na setlist.', style: TextStyle(fontSize: 20)));
    }
    _sync(song);
    final d = draft;
    final idx = c.currentIndex;
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Largo (notebook): título e botões na mesma linha. Estreito (iPad): os botões vão para uma
        // segunda linha, em vez de sair da tela (o Sincronizar ficava cortado).
        LayoutBuilder(builder: (context, box) {
          final actions = <Widget>[
          _generateMenu(song, d),
            IconButton(
              key: const Key('arrange-song-info'),
              tooltip: 'Dados da música (artista, gênero, tom, BPM...)',
              icon: const Icon(Icons.info_outline),
              onPressed: () async {
                if (await showSongInfoDialog(context, song) && mounted) _say('Dados da música salvos.');
              },
            ),
            Tooltip(
              message: 'Letra da música inteira, por seção',
              child: OutlinedButton.icon(
                key: const Key('arrange-lyrics'),
                onPressed: () => setState(() {
                  draft ??= _fromAnalysis(song); // BPM e compasso vêm dos dados da música
                  lyricsMode = !lyricsMode;
                }),
                icon: Icon(lyricsMode ? Icons.grid_view : Icons.lyrics),
                label: Text(lyricsMode ? 'Compassos' : 'Letras'),
              ),
            ),
            Tooltip(
              message: guideStemOf(song) == null
                  ? 'Esta música não tem stem guia'
                  : c.isPlaying
                          ? 'Pare a música para analisar'
                          : 'Seções pela guia: acha as falas (Intro, Verso, Refrão...) e propõe as seções',
              child: OutlinedButton.icon(
                key: const Key('arrange-guide-sections'),
                onPressed: guideStemOf(song) == null || c.isPlaying ? null : () => _suggestFromGuide(song, d ?? _fromAnalysis(song)),
                icon: const Icon(Icons.record_voice_over),
                label: const Text('Seções'),
              ),
            ),
            Tooltip(
              message: c.isPlaying
                  ? 'Pare a música para criar a guia sintética'
                  : 'Guia sintética: uma voz fala o nome de cada seção um compasso antes dela',
              child: OutlinedButton.icon(
                key: const Key('arrange-synthetic-guide'),
                onPressed: () => showSyntheticGuideDialog(context, c, song, d ?? _fromAnalysis(song)),
                icon: const Icon(Icons.campaign),
                label: const Text('Guia sintética'),
              ),
            ),
            if (dirty) ...[
              Tooltip(
                message: 'Voltar ao que está salvo no arquivo',
                child: TextButton(
                  key: const Key('arrange-discard'),
                  onPressed: () => _discard(song),
                  child: const Text('Descartar'),
                ),
              ),
            ],
            FilledButton.icon(
              key: const Key('arrange-save'),
              onPressed: d != null && dirty ? () => _save(song) : null,
              icon: const Icon(Icons.save),
              label: const Text('Salvar'),
            ),
          ];
          if (box.maxWidth >= 1300) {
            return Row(children: [
              Expanded(
                child: Text('Montagem: ${song.title}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              ),
              if (dirty)
                const Flexible(
                  child: Text('alterações não salvas  ',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: PvColors.warning)),
                ),
              for (final w in actions) ...[w, const SizedBox(width: 8)],
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
      Expanded(
        child: Text('Montagem: ${song.title}',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      ),
      if (dirty)
        const Flexible(
          child: Text('alterações não salvas  ',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: PvColors.warning)),
        ),
    ]),
            Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
          ]);
        }),
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(message!,
                key: const Key('arrange-message'),
                style: TextStyle(color: messageIsError ? PvColors.error : PvColors.accent)),
          ),
        const SizedBox(height: 8),
        ArrangePlayer(
          c: c,
          // Sem cifra, a grade vem do detectado (BPM, compasso e início).
          chart: d ?? (song.analysis?.bpm != null ? _fromAnalysis(song) : null),
          onMark: (t) => _mark(song, t),
          onSetStart: (t) => _setStart(song, t),
          onSetEnd: (t) async {
            final msg = await c.setSongEnd(song, t);
            if (mounted) _say(msg);
          },
          onJump: _jumped,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              const Text('Próxima seção marcada:  ', style: TextStyle(color: PvColors.textDim)),
              for (final n in kSectionNames)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: ChoiceChip(
                    key: Key('arrange-mark-name-$n'),
                    label: Text(n),
                    selected: markName == n,
                    onSelected: (_) => setState(() => markName = n),
                  ),
                ),
              if (d != null)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message: d.hasCountSection
                        ? 'Tira a seção Contagem e devolve o início da música para onde estava'
                        : 'Cria a seção Contagem do ponto ouvido até o 1º compasso: a música passa a tocar dali e a guia sintética conta nela',
                    child: OutlinedButton.icon(
                      key: const Key('arrange-count-section'),
                      onPressed: () => _toggleCount(d, c.heardSeconds()),
                      icon: const Icon(Icons.timer_outlined),
                      label: Text(d.hasCountSection ? 'Tirar Contagem' : 'Contagem aqui'),
                    ),
                  ),
                ),
              if (d != null)
                Tooltip(
                  message: 'Tira a marca de início da seção que começa no compasso ouvido: ela volta para a anterior',
                  child: OutlinedButton.icon(
                    key: const Key('arrange-unmark'),
                    onPressed: () => _unmark(d, c.heardSeconds()),
                    icon: const Icon(Icons.flag_outlined),
                    label: const Text('Tirar marca aqui'),
                  ),
                ),
            ]),
          ),
        ),
        Expanded(
          child: d == null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Esta música não tem cifra.', style: TextStyle(fontSize: 20)),
                    const SizedBox(height: 8),
                    const Text(
                        'Carregue um arquivo .cifra.txt, cole a cifra de um site, comece uma em branco ou toque a música e marque as seções.',
                        style: TextStyle(color: PvColors.textDim)),
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('arrange-new'),
                      onPressed: () => _edit(() {
                        draft = _fromAnalysis(song)
                          ..sections.add(Section('Intro', lines: [
                            ChordLine([for (var i = 0; i < 4; i++) Bar([ChordSlot(null)])])
                          ]));
                      }),
                      child: const Text('Começar cifra em branco'),
                    ),
                  ]),
                )
              : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(width: 250, child: _sections(d)),
                  const SizedBox(width: 10),
                  if (lyricsMode)
                    Expanded(
                      child: LyricsPanel(
                        key: ValueKey('lyrics-${song.id}'),
                        chart: d,
                        songSeconds: song.seconds,
                        onApply: (next, n) {
                          _edit(() => draft = next);
                          _say(n == 1 ? 'Letra aplicada em 1 seção. Confira e salve.' : 'Letra aplicada em $n seções. Confira e salve.');
                        },
                        onClose: () => setState(() => lyricsMode = false),
                      ),
                    )
                  else ...[
                    Expanded(child: _grid(d, idx)),
                    const SizedBox(width: 10),
                    SizedBox(width: 230, child: _header(d, song)),
                  ],
                ]),
        ),
      ]),
    );
  }

  // Material (e não Container) para a tinta dos ListTile aparecer.
  Widget _box(Widget child) => Material(
        color: PvColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: PvColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: const EdgeInsets.all(10), child: child),
      );

  Widget _sections(ChordChart d) {
    if (section >= d.sections.length) section = d.sections.isEmpty ? 0 : d.sections.length - 1;
    return _box(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Estrutura', style: TextStyle(fontSize: 15, color: PvColors.textDim, fontWeight: FontWeight.w700)),
      Expanded(
        // Coluna, não lista preguiçosa: a seção acompanhada precisa existir para rolar até ela (R32).
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < d.sections.length; i++)
            KeyedSubtree(
              key: i == section ? _selectedSectionKey : null,
              child: ListTile(
              key: Key('arrange-section-$i'),
              dense: true,
              selected: i == section,
              selectedTileColor: PvColors.surfaceHigh,
              title: Text('${d.sections[i].name}${d.sections[i].repeat > 1 ? ' ×${d.sections[i].repeat}' : ''}',
                  style: const TextStyle(fontSize: 16)),
              subtitle: Text(d.sections[i].isReference
                  ? 'repete a primeira'
                  : '${d.definitionOf(d.sections[i]).bars.length} compassos'),
              onTap: () => _openSection(d, i),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  key: Key('arrange-up-$i'),
                  visualDensity: VisualDensity.compact,
                  onPressed: i == 0
                      ? null
                      : () => _edit(() {
                            final s = d.sections.removeAt(i);
                            d.sections.insert(i - 1, s);
                            section = i - 1;
                          }),
                  icon: const Icon(Icons.arrow_upward, size: 18),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: i + 1 >= d.sections.length
                      ? null
                      : () => _edit(() {
                            final s = d.sections.removeAt(i);
                            d.sections.insert(i + 1, s);
                            section = i + 1;
                          }),
                  icon: const Icon(Icons.arrow_downward, size: 18),
                ),
              ]),
            )),
        ])),
      ),
      Wrap(spacing: 6, children: [
        TextButton(
          onPressed: () async {
            final name = await _ask('Nova seção', 'Verso ${d.sections.length + 1}',
                hint: 'Com o nome de uma seção que já existe, ela repete aquela.');
            if (name == null || name.trim().isEmpty) return;
            _edit(() {
              final exists = d.sections.any((s) => s.name == name.trim() && !s.isReference);
              d.sections.add(Section(name.trim(),
                  lines: exists
                      ? null
                      : [
                          ChordLine([for (var i = 0; i < d.beatsPerBar.clamp(1, 4); i++) Bar([ChordSlot(null)])])
                        ]));
              section = d.sections.length - 1;
            });
          },
          child: const Text('+ Seção'),
        ),
        if (d.sections.isNotEmpty) ...[
          TextButton(
            onPressed: () async {
              final s = d.sections[section];
              final v = await _ask('Repetições de ${s.name}', '${s.repeat}');
              final n = int.tryParse(v ?? '');
              if (n != null && n >= 1 && n <= 99) _edit(() => s.repeat = n);
            },
            child: const Text('Repetir'),
          ),
          TextButton(
            key: const Key('arrange-rename'),
            onPressed: () async {
              final i = section;
              final v = await _ask('Nome da seção', d.sections[i].name);
              if (v != null && v.trim().isNotEmpty && i < d.sections.length) {
                _edit(() => d.renameSection(i, v.trim()));
              }
            },
            child: const Text('Renomear'),
          ),
          TextButton(
            onPressed: () {
              if (section == 0 && d.hasCountSection) return _toggleCount(d, 0);
              _edit(() {
                d.sections.removeAt(section);
                selectedBar = null;
              });
            },
            child: const Text('Tirar', style: TextStyle(color: PvColors.error)),
          ),
        ],
      ]),
    ]));
  }

  Widget _grid(ChordChart d, int setlistIndex) {
    if (d.sections.isEmpty) return _box(const Center(child: Text('Sem seções.')));
    final entry = d.sections[section];
    final def = d.definitionOf(entry);
    final transpose = c.transposeOf(setlistIndex);
    final dayKey = c.dayKey(setlistIndex);
    final firstOfLine = <int>[];
    var counted = 0;
    for (final l in def.lines) {
      firstOfLine.add(counted);
      counted += l.bars.length;
    }
    return _box(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Text(entry.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(width: 12),
        if (transpose != 0)
          Text('mostrando no tom do dia ($dayKey); grava no tom original',
              style: const TextStyle(color: PvColors.textDim)),
        const Spacer(),
        Flexible(
          flex: 4,
          child: Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: [
        TextButton.icon(
          key: const Key('arrange-play-section'),
          onPressed: c.isOpen ? () => _playFromSection(d, section) : null,
          icon: const Icon(Icons.play_arrow, size: 18),
          label: const Text('Tocar desta seção'),
        ),
        Builder(builder: (_) {
          final song = c.currentSong;
          final why = song == null ? 'Abra uma música' : chordAudioProblem(song, d, playing: c.isPlaying);
          return Tooltip(
            message: why ?? 'Ouve as stems e escreve os acordes só desta seção (troca os que já estão)',
            child: TextButton.icon(
              key: const Key('arrange-detect-section'),
              onPressed: why == null ? () => _suggestChords(song!, onlySection: section) : null,
              icon: const Icon(Icons.graphic_eq, size: 18),
              label: const Text('Detectar acordes'),
            ),
          );
        }),
        if (d.sameNamedCount(section) > 0)
          Tooltip(
            message: 'Copia os acordes desta seção para as outras "${entry.name}" (a letra delas fica)',
            child: TextButton.icon(
              key: const Key('arrange-copy-same-name'),
              onPressed: () {
                var n = 0;
                _edit(() => n = d.copyChordsToSameNamed(section));
                _say(n == 1 ? 'Acordes copiados para a outra "${entry.name}".' : 'Acordes copiados para as outras $n "${entry.name}".');
              },
              icon: const Icon(Icons.copy_all, size: 18),
              label: const Text('Copiar para as outras'),
            ),
          ),
        if (entry.isReference)
          TextButton(
            onPressed: () => _edit(() {
              entry.lines = [
                for (final l in def.lines) ChordLine([for (final b in l.bars) b.copy()], lyric: l.lyric)
              ];
              entry.leadLyric = def.leadLyric;
            }),
            child: const Text('Editar separada da primeira'),
          ),
          ]),
        ),
      ]),
      if (entry.isReference)
        Text('Repete os acordes e a letra da primeira "${entry.name}". Editar aqui muda as duas.',
            style: const TextStyle(color: PvColors.textDim)),
      const SizedBox(height: 8),
      Expanded(
        child: ListView(children: [
          for (var li = 0; li < def.lines.length; li++) ...[
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (var bi = 0; bi < def.lines[li].bars.length; bi++)
                Builder(builder: (_) {
                  final flat = firstOfLine[li] + bi;
                  final selected = flat == selectedBar;
                  return KeyedSubtree(
                    key: selected ? _selectedBarKey : null,
                    child: _BarCell(
                      key: Key('arrange-bar-$li-$bi'),
                      selectedKey: selected ? Key('arrange-bar-selected-$li-$bi') : null,
                      bar: def.lines[li].bars[bi],
                      beatsPerBar: d.beatsPerBar,
                      transpose: transpose,
                      dayKey: dayKey,
                      onTap: () async {
                        // A seção desta grade, mesmo que a Estrutura acompanhe a música com o diálogo aberto (R32).
                        final sec = section;
                        setState(() => selectedBar = flat);
                        final b = def.lines[li].bars[bi];
                        final cur = b.slots.map((s) => s.format()).join(' ');
                        final v = await _ask('Compasso ${bi + 1}', cur == '-' ? '' : cur,
                            hint: 'Acordes separados por espaço; C:3 D:1 dá os tempos; - é sem acorde.');
                        if (v == null) return;
                        final parsed = _parseBar(v, d);
                        if (parsed == null) return;
                        var others = 0;
                        _edit(() => others = d.setBarChords(sec, flat, parsed));
                        if (others > 0) {
                          _say(others == 1
                              ? 'Também mudou na outra "${entry.name}".'
                              : 'Também mudou nas $others outras "${entry.name}".');
                        }
                      },
                    ),
                  );
                }),
              IconButton(
                tooltip: 'Mais um compasso',
                visualDensity: VisualDensity.compact,
                onPressed: () => _edit(() => def.lines[li].bars.add(Bar([ChordSlot(null)]))),
                icon: const Icon(Icons.add_box_outlined),
              ),
              IconButton(
                key: Key('arrange-repeat-bar-$li'),
                tooltip: 'Mais um compasso com os acordes do anterior',
                visualDensity: VisualDensity.compact,
                onPressed: () => _edit(() => def.lines[li].bars.add(_copyBar(def.lines[li].bars.last))),
                icon: const Icon(Icons.repeat),
              ),
              if (def.lines[li].bars.length > 1)
                IconButton(
                  tooltip: 'Tirar o último compasso',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _edit(() {
                    def.lines[li].bars.removeLast();
                    selectedBar = null;
                  }),
                  icon: const Icon(Icons.indeterminate_check_box_outlined),
                ),
              if (def.lines.length > 1)
                IconButton(
                  key: Key('arrange-remove-line-$li'),
                  tooltip: 'Tirar esta linha de compassos (com a letra dela)',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _edit(() {
                    def.lines.removeAt(li);
                    selectedBar = null;
                  }),
                  icon: const Icon(Icons.delete_outline, color: PvColors.error),
                ),
            ]),
            Padding(
              // Chave pela linha: sem ela, ao trocar de seção o campo guardava a letra da anterior.
              key: ObjectKey(def.lines[li]),
              padding: const EdgeInsets.only(top: 4, bottom: 12),
              child: TextFormField(
                key: Key('arrange-lyric-$li'),
                initialValue: def.lines[li].lyric ?? '',
                maxLines: null,
                decoration: const InputDecoration(isDense: true, hintText: 'Letra desta linha (opcional)'),
                onChanged: (v) => _edit(() => def.lines[li].lyric = v.trim().isEmpty ? null : v),
              ),
            ),
          ],
          Wrap(spacing: 8, children: [
            TextButton.icon(
              key: const Key('arrange-new-line'),
              onPressed: () => _edit(() {
                if (entry.isReference) return;
                def.lines.add(ChordLine([for (var i = 0; i < 4; i++) Bar([ChordSlot(null)])]));
              }),
              icon: const Icon(Icons.playlist_add),
              label: const Text('Nova linha de compassos'),
            ),
            TextButton.icon(
              key: const Key('arrange-new-line-repeat'),
              onPressed: def.lines.isEmpty || entry.isReference
                  ? null
                  : () => _edit(() => def.lines.add(ChordLine([for (final b in def.lines.last.bars) _copyBar(b)]))),
              icon: const Icon(Icons.repeat),
              label: const Text('Nova linha repetindo os acordes da anterior'),
            ),
          ]),
        ]),
      ),
    ]));
  }

  /// "Mudar BPM aqui" (spec 0014): vale do compasso selecionado (ou do 1º da seção) em diante.
  Future<void> _changeTempoHere(ChordChart d) async {
    final song = c.currentSong;
    if (song == null || d.sections.isEmpty) return;
    final bar = d.barOfEntry(section) + (selectedBar ?? 0);
    if (bar < 1) {
      _say('No 1º compasso vale o BPM da música: use a linha "BPM" em Tempo e tom.', error: true);
      return;
    }
    final now = d.bpmAtBeat(bar * d.beatsPerBar.toDouble());
    final v = double.tryParse((await _ask('BPM a partir do compasso ${bar + 1}', formatBpm(now),
                hint: 'Vale deste compasso em diante, até a próxima mudança.') ??
            '')
        .replaceAll(',', '.'));
    if (v == null || !validTempoBpm(v)) return;
    if (v == now) {
      _say('Já é esse BPM neste ponto.', error: true);
      return;
    }
    c.setTempoChanges(song, [...d.tempoChanges.where((x) => x.bar != bar), TempoChange(bar, v)]);
    _cloudPushTiming(song);
    setState(() => d.tempoChanges = c.chartFor(song)?.tempoChanges ?? d.tempoChanges);
    _say('A partir do compasso ${bar + 1}: ${formatBpm(now)} → ${formatBpm(v)} BPM.');
  }

  Widget _header(ChordChart d, Song song) {
    Widget row(String label, String value, Future<void> Function() onEdit) => ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(label, style: const TextStyle(color: PvColors.textDim)),
          subtitle: Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: PvColors.text)),
          trailing: const Icon(Icons.edit, size: 18),
          onTap: onEdit,
        );
    final t = d.timeline();
    return _box(ListView(children: [
      const Text('Tempo e tom', style: TextStyle(fontSize: 15, color: PvColors.textDim, fontWeight: FontWeight.w700)),
      row('Tom original', d.key ?? 'sem tom', () async {
        final v = await _ask('Tom original', d.key ?? '', hint: 'Ex.: G, Bb, F#m. Vazio = sem tom.');
        if (v == null) return;
        final k = v.trim();
        if (k.isEmpty || RegExp(r'^[A-G](#|b)?m?$').hasMatch(k)) {
          _edit(() => d.key = k.isEmpty ? null : k);
        } else {
          _say('Tom inválido: $k', error: true);
        }
      }),
      // BPM e compasso moram nos dados da música: editar aqui grava lá (vale para o Palco e tudo mais).
      row('BPM', formatBpm(d.bpm), () async {
        final v = double.tryParse((await _ask('BPM', formatBpm(d.bpm)) ?? '').replaceAll(',', '.'));
        if (v != null && v >= 20 && v <= 400) {
          c.setSongTiming(song, bpm: v);
          _cloudPushTiming(song);
          setState(() => d.bpm = v);
        }
      }),
      for (final ch in d.tempoChanges)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text('A partir do compasso ${ch.bar + 1}', style: const TextStyle(color: PvColors.textDim)),
          subtitle: Text('${formatBpm(ch.bpm)} BPM',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: PvColors.text)),
          trailing: IconButton(
            key: Key('arrange-tempo-remove-${ch.bar}'),
            tooltip: 'Voltar ao BPM de antes',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () {
              c.setTempoChanges(song, [...d.tempoChanges.where((x) => x.bar != ch.bar)]);
              _cloudPushTiming(song);
              setState(() => d.tempoChanges = c.chartFor(song)?.tempoChanges ?? const []);
            },
          ),
        ),
      row('Compasso', '${d.beatsPerBar}/${d.beatUnit}', () async {
        final v = await _ask('Compasso', '${d.beatsPerBar}/${d.beatUnit}', hint: 'N/4 ou N/8');
        final m = RegExp(r'^(\d+)\s*/\s*(4|8)$').firstMatch(v?.trim() ?? '');
        if (m != null) {
          final n = int.parse(m.group(1)!).clamp(1, 16);
          c.setSongTiming(song, timeSignature: '$n/${m.group(2)}');
          _cloudPushTiming(song);
          setState(() {
            d.beatsPerBar = n;
            d.beatUnit = int.parse(m.group(2)!);
          });
        }
      }),
      row(
          'Início do 1º compasso',
          '${d.startSeconds} s'
              '${t.sections.length > 1 && isCountSection(t.sections.first.name) ? '  ·  seção "Contagem": a música toca a partir daqui' : ''}',
          () async {
        final v = double.tryParse((await _ask('Segundos até o primeiro compasso', '${d.startSeconds}') ?? '')
            .replaceAll(',', '.'));
        if (v != null && v >= 0) _edit(() => d.startSeconds = v);
      }),
      const Divider(),
      _detected(d, song),
      const Divider(),
      Text('${t.sections.length} seções tocadas, ${(t.totalBeats / d.beatsPerBar).round()} compassos, '
          '${((d.beatToSeconds(t.totalBeats) - d.startSeconds) / 60).toStringAsFixed(1)} min',
          style: const TextStyle(color: PvColors.textDim)),
      ListTile(
        key: const Key('arrange-tempo'),
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: const Text('Mudar BPM daqui em diante', style: TextStyle(color: PvColors.textDim)),
        subtitle: const Text('No compasso marcado (ou no 1º da seção)'),
        trailing: const Icon(Icons.speed, size: 18),
        onTap: d.sections.isEmpty ? null : () => _changeTempoHere(d),
      ),
    ]));
  }
}

extension on _ArrangeScreenState {
  Widget _detected(ChordChart d, Song song) {
    final a = song.analysis;
    final busy = c.analyzingSongId == song.id;
    final parts = <String>[
      if (a?.bpm != null) '${formatBpm(a!.bpm!)} BPM${a.tempoVaries ? ' (varia)' : ''}${a.bpmSource == 'nome' ? ' (pelo nome)' : ''}',
      if (a?.key != null) 'tom ${a!.key}${a.keySource == 'nome' ? ' (pelo nome)' : ''}',
      if (a?.beatsPerBar != null) '${a!.beatsPerBar}/4',
      if (a?.startSeconds != null) 'início ${formatPrecise(a!.startSeconds!)}',
    ];
    final differs = a != null &&
        ((a.bpm != null && a.bpm != d.bpm) ||
            (a.key != null && a.key != d.key) ||
            (a.beatsPerBar != null && a.beatsPerBar != d.beatsPerBar) ||
            (a.startSeconds != null && ((a.startSeconds! * 1000).round() / 1000) != d.startSeconds));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Detectado nos WAVs', style: TextStyle(color: PvColors.textDim)),
      Text(
        busy
            ? 'detectando...'
            : a == null
                ? 'ainda não detectado'
                : parts.isEmpty
                    ? (a.note ?? 'nada detectado')
                    : parts.join(' · '),
        key: const Key('arrange-detected'),
        style: const TextStyle(fontSize: 15),
      ),
      if (a?.note != null && parts.isNotEmpty)
        Text(a!.note!, style: const TextStyle(color: PvColors.textDim, fontSize: 12)),
      if (a?.tempoPlan != null)
        Text(
          'O andamento muda: ${formatBpm(a!.tempoPlan!.bpm)} BPM, '
          '${[for (final ch in a.tempoPlan!.changes) '${formatBpm(ch.bpm)} no compasso ${ch.bar + 1}'].join(', ')}',
          key: const Key('arrange-tempo-plan'),
          style: const TextStyle(fontSize: 13),
        ),
      Wrap(spacing: 4, children: [
        if (a?.tempoPlan != null &&
            (a!.tempoPlan!.bpm != d.bpm || a.tempoPlan!.changes.toString() != d.tempoChanges.toString()))
          TextButton(
            key: const Key('arrange-use-tempo-plan'),
            onPressed: () => _useTempoPlan(song, d, a.tempoPlan!),
            child: const Text('Aplicar mudanças de BPM'),
          ),
        if (differs)
          TextButton(
            key: const Key('arrange-use-detected'),
            onPressed: () => _useDetected(song),
            child: const Text('Usar o detectado'),
          ),
        TextButton(
          key: const Key('arrange-detect'),
          onPressed: busy || c.isPlaying ? null : () => c.analyzeSong(song),
          child: const Text('Detectar de novo'),
        ),
      ]),
    ]);
  }
}

class _BarCell extends StatelessWidget {
  const _BarCell({
    super.key,
    required this.bar,
    required this.beatsPerBar,
    required this.transpose,
    required this.dayKey,
    required this.onTap,
    this.selectedKey,
  });

  /// Com chave, o compasso está destacado (R28).
  final Key? selectedKey;
  final Bar bar;
  final int beatsPerBar;
  final int transpose;
  final String? dayKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lengths = bar.beatLengths(beatsPerBar);
    return InkWell(
      onTap: onTap,
      child: Container(
        key: selectedKey,
        width: 150,
        height: 56,
        decoration: BoxDecoration(
          color: PvColors.surfaceHigh,
          borderRadius: BorderRadius.circular(8),
          border: selectedKey != null
              ? Border.all(color: PvColors.accent, width: 2)
              : Border.all(color: PvColors.line),
        ),
        child: Row(children: [
          for (var i = 0; i < bar.slots.length; i++)
            Expanded(
              flex: (lengths[i] * 100).round().clamp(1, 100000),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: i == 0 ? null : const Border(left: BorderSide(color: PvColors.line)),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      bar.slots[i].chord == null
                          ? '—'
                          : (transpose == 0
                              ? bar.slots[i].chord!
                              : transposeChord(bar.slots[i].chord!, transpose, targetKey: dayKey)),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
