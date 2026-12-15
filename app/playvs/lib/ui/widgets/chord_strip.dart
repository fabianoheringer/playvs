// Faixa de cifra do Palco (spec 0004, R7): os acordes andam da direita para a esquerda; o atual
// fica sobre a linha do agora, destacado, e os próximos aparecem depois dele. A janela mostra
// 3 compassos à frente, então o próximo acorde aparece pelo menos 1 compasso antes de entrar.
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/chord_chart.dart';
import '../theme.dart';

/// O que a faixa mostra num instante. Separado do desenho para os testes (A5).
class ChordStripState {
  ChordStripState({
    required this.beat,
    required this.current,
    required this.next,
    required this.beatsToNext,
    required this.section,
    required this.lyric,
  });

  /// Posição em tempos desde o primeiro compasso (negativa na contagem antes dele).
  final double beat;
  final TimedChord? current;
  final TimedChord? next;
  final double beatsToNext;
  final TimedSection? section;
  final String? lyric;

  static ChordStripState at(ChordChart chart, ChordTimeline t, double seconds) {
    final beat = chart.secondsToBeat(seconds);
    TimedChord? current;
    TimedChord? next;
    for (var i = 0; i < t.chords.length; i++) {
      final c = t.chords[i];
      if (beat >= c.startBeat - 1e-9 && beat < c.endBeat - 1e-9) {
        current = c;
        // O próximo é o primeiro com nome diferente do atual (acorde repetido não conta).
        for (var k = i + 1; k < t.chords.length; k++) {
          if (t.chords[k].chord != c.chord) {
            next = t.chords[k];
            break;
          }
        }
        break;
      }
      if (c.startBeat > beat) {
        next = c;
        break;
      }
    }
    TimedSection? section;
    for (final s in t.sections) {
      if (beat >= s.startBeat && beat < s.endBeat) section = s;
    }
    String? lyric;
    for (final l in t.lyrics) {
      // Só vale a letra da seção atual: seção sem letra (intro, instrumental) não mostra nada.
      if (section != null && l.startBeat >= section.startBeat - 1e-9 && l.startBeat <= beat + 1e-9) lyric = l.text;
    }
    return ChordStripState(
      beat: beat,
      current: current,
      next: next,
      beatsToNext: next == null ? double.infinity : next.startBeat - beat,
      section: section,
      lyric: lyric,
    );
  }
}

/// Nome do acorde para mostrar, com a transposição do dia.
String chordLabel(String? chord, int transpose, String? dayKey) {
  if (chord == null) return '—';
  if (transpose == 0) return chord;
  return transposeChord(chord, transpose, targetKey: dayKey);
}

class ChordStrip extends StatefulWidget {
  const ChordStrip({
    super.key,
    required this.chart,
    required this.positionSeconds,
    required this.playing,
    this.transpose = 0,
    this.dayKey,
    this.barsAhead = 3,
    this.framed = true,
    this.showLyric = false,
  });

  final ChordChart? chart;

  /// Lida a cada quadro enquanto toca.
  final double Function() positionSeconds;
  final bool playing;
  final int transpose;
  final String? dayKey;
  final int barsAhead;

  /// Com moldura própria; dentro do painel com abas do Palco vai sem (R24).
  final bool framed;

  /// Mostra a linha da letra atual embaixo dos acordes.
  final bool showLyric;

  @override
  State<ChordStrip> createState() => _ChordStripState();
}

class _ChordStripState extends State<ChordStrip> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => setState(() {}));
  ChordTimeline? _timeline;
  ChordChart? _timelineOf;

  @override
  void initState() {
    super.initState();
    if (widget.playing) _ticker.start();
  }

  @override
  void didUpdateWidget(ChordStrip old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_ticker.isActive) _ticker.start();
    if (!widget.playing && _ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chart = widget.chart;
    Widget frame(Widget child) => widget.framed ? _Frame(child: child) : child;
    if (chart == null) {
      return frame(const Center(child: Text('Sem cifra', style: TextStyle(fontSize: 22, color: PvColors.textDim))));
    }
    if (!identical(_timelineOf, chart)) {
      _timeline = chart.timeline();
      _timelineOf = chart;
    }
    final t = _timeline!;
    final state = ChordStripState.at(chart, t, widget.positionSeconds());
    final nextLabel = state.next == null ? null : chordLabel(state.next!.chord, widget.transpose, widget.dayKey);
    final beatsLeft = state.beatsToNext.isFinite ? state.beatsToNext.ceil() : null;
    return frame(
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
          child: Row(children: [
            Expanded(
              child: Text(state.section?.name ?? (state.beat < 0 ? 'Antes do primeiro compasso' : 'Fim'),
                  key: const Key('chord-section'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, color: PvColors.textDim, fontWeight: FontWeight.w600)),
            ),
            if (nextLabel != null)
              Text.rich(
                TextSpan(children: [
                  const TextSpan(text: 'Próximo: ', style: TextStyle(color: PvColors.textDim)),
                  TextSpan(
                      text: nextLabel,
                      style: const TextStyle(color: PvColors.chordNext, fontWeight: FontWeight.w700)),
                  TextSpan(
                      text: beatsLeft == null ? '' : '  em $beatsLeft ${beatsLeft == 1 ? 'tempo' : 'tempos'}',
                      style: const TextStyle(color: PvColors.textDim)),
                ]),
                key: const Key('chord-next'),
                style: const TextStyle(fontSize: 17),
              ),
          ]),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => _ChordLane(
              timeline: t,
              state: state,
              beatsPerBar: chart.beatsPerBar,
              barsAhead: widget.barsAhead,
              width: box.maxWidth,
              transpose: widget.transpose,
              dayKey: widget.dayKey,
            ),
          ),
        ),
        if (widget.showLyric)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
            child: Text(state.lyric ?? '',
                key: const Key('stage-lyric'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
          ),
      ]),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: PvColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: PvColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
}

/// Os blocos de acordes posicionados pela posição em tempos; a linha do agora fica a 18% da largura.
class _ChordLane extends StatelessWidget {
  const _ChordLane({
    required this.timeline,
    required this.state,
    required this.beatsPerBar,
    required this.barsAhead,
    required this.width,
    required this.transpose,
    required this.dayKey,
  });

  final ChordTimeline timeline;
  final ChordStripState state;
  final int beatsPerBar;
  final int barsAhead;
  final double width;
  final int transpose;
  final String? dayKey;

  @override
  Widget build(BuildContext context) {
    const nowFraction = 0.18;
    final nowX = width * nowFraction;
    final beatsVisible = beatsPerBar * barsAhead;
    final pxPerBeat = (width - nowX) / beatsVisible;
    final children = <Widget>[];
    for (final c in timeline.chords) {
      final left = nowX + (c.startBeat - state.beat) * pxPerBeat;
      final w = c.beats * pxPerBeat;
      if (left > width || left + w < 0) continue;
      final isNow = identical(c, state.current);
      final isNext = identical(c, state.next);
      final barStart = (c.startBeat % beatsPerBar).abs() < 1e-9;
      children.add(Positioned(
        left: left,
        top: 6,
        bottom: 6,
        width: w,
        child: Container(
          key: isNow ? const Key('chord-now') : null,
          margin: const EdgeInsets.only(right: 3),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: isNow ? PvColors.chordNow.withValues(alpha: 0.22) : PvColors.surfaceHigh,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isNow ? PvColors.chordNow : PvColors.line, width: isNow ? 2 : 1),
          ),
          foregroundDecoration: barStart
              ? const BoxDecoration(border: Border(left: BorderSide(color: PvColors.textDim, width: 3)))
              : null,
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              chordLabel(c.chord, transpose, dayKey),
              style: TextStyle(
                fontSize: isNow ? 34 : 26,
                fontWeight: isNow ? FontWeight.w800 : FontWeight.w600,
                color: isNow ? PvColors.text : (isNext ? PvColors.chordNext : PvColors.textDim),
              ),
            ),
          ),
        ),
      ));
    }
    children.add(Positioned(
      left: nowX - 1.5,
      top: 0,
      bottom: 0,
      width: 3,
      child: const ColoredBox(color: PvColors.chordNow),
    ));
    return Stack(clipBehavior: Clip.hardEdge, children: children);
  }
}
