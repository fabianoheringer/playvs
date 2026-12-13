// Medida da A10 da spec 0008: compara os acordes propostos com uma cifra conferida, tempo a
// tempo, pela fundamental e maior/menor (inversões e tétrades não contam; "-" só acerta "-").
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_data.dart';
import 'chord_audio.dart';
import 'chord_chart.dart';
import 'chord_model.dart';
import 'chord_suggest.dart';
import 'chord_weights.dart' show chordWeightsPath;
import 'importer.dart' show roleForFile, busForRole;

/// Classe de um acorde para a comparação: "0" (C maior), "9m" (Lá menor), "-" sem acorde.
String chordClass(String? chord) {
  if (chord == null) return '-';
  final slash = chord.indexOf('/');
  final base = slash < 0 ? chord : chord.substring(0, slash);
  final rootLen = base.length > 1 && (base[1] == '#' || base[1] == 'b') ? 2 : 1;
  final root = noteIndex(base.substring(0, rootLen));
  if (root == null) return '?';
  final rest = base.substring(rootLen);
  final minor = (rest.startsWith('m') && !rest.startsWith('maj')) || rest.startsWith('°') || rest.startsWith('dim');
  return '$root${minor ? 'm' : ''}';
}

class ChordComparison {
  ChordComparison(this.beats, this.correctBeats, this.wrongBars, this.wrongFlagged, this.rightBars, this.rightFlagged);
  final int beats, correctBeats, wrongBars, wrongFlagged, rightBars, rightFlagged;
  double get beatAccuracy => beats == 0 ? 0 : correctBeats / beats;
  double get wrongFlaggedShare => wrongBars == 0 ? 1 : wrongFlagged / wrongBars;
  double get rightFlaggedShare => rightBars == 0 ? 0 : rightFlagged / rightBars;

  /// Meta da A10: 80% dos tempos, metade dos errados marcados e no máximo 20% dos certos.
  bool get passes => beatAccuracy >= 0.8 && wrongFlaggedShare >= 0.5 && rightFlaggedShare <= 0.2;
}

/// Acorde de cada tempo da música inteira, pela cifra.
List<String?> beatsOfChart(ChordChart chart) {
  final out = <String?>[];
  for (final c in chart.timeline().chords) {
    for (var k = 0; k < c.beats.round(); k++) {
      out.add(c.chord);
    }
  }
  return out;
}

ChordComparison compareChords(ChordChart reference, ChordProposal proposal) {
  final want = beatsOfChart(reference);
  final bpb = proposal.grid.beatsPerBar;
  var beats = 0, correct = 0, wrongBars = 0, wrongFlagged = 0, rightBars = 0, rightFlagged = 0;
  for (final s in proposal.sections) {
    for (var b = 0; b < s.bars.length; b++) {
      final bar = s.bars[b];
      final lens = Bar(bar.slots).beatLengths(bpb);
      final got = <String?>[];
      for (var i = 0; i < bar.slots.length; i++) {
        for (var k = 0; k < lens[i].round(); k++) {
          got.add(bar.slots[i].chord);
        }
      }
      var allRight = true;
      for (var k = 0; k < bpb; k++) {
        final j = (s.startBar + b) * bpb + k;
        if (j >= want.length) break;
        beats++;
        if (k < got.length && chordClass(got[k]) == chordClass(want[j])) {
          correct++;
        } else {
          allRight = false;
        }
      }
      if (allRight) {
        rightBars++;
        if (bar.uncertain) rightFlagged++;
      } else {
        wrongBars++;
        if (bar.uncertain) wrongFlagged++;
      }
    }
  }
  return ChordComparison(beats, correct, wrongBars, wrongFlagged, rightBars, rightFlagged);
}

/// `playvs.exe --comparar-acordes <pasta>`: analisa as stems da pasta com a grade da
/// `playvs.cifra.txt` dela, compara e grava `playvs-acordes-comparacao.txt` na pasta (A10).
/// Precisa dos pesos já baixados pelo app. Devolve o texto do relatório.
String compareSongFolder(String folder, {String? weights}) {
  final chartFile = File(p.join(folder, 'playvs.cifra.txt'));
  final reference = ChordChart.parse(chartFile.readAsStringSync());
  final converted = Directory(p.join(folder, 'playvs-48k'));
  final wavs = <String>[
    for (final f in Directory(folder).listSync().whereType<File>())
      if (f.path.toLowerCase().endsWith('.wav')) f.path,
    if (converted.existsSync())
      for (final f in converted.listSync().whereType<File>())
        if (f.path.toLowerCase().endsWith('.wav')) f.path,
  ];
  final stems = [
    for (final w in wavs)
      StemInfo(id: p.basenameWithoutExtension(w), file: w, role: roleForFile(w), bus: busForRole(roleForFile(w))),
  ];
  final song = Song(id: 'comparar', title: p.basename(folder), folder: folder, manifestPath: '', stems: stems);
  final sw = Stopwatch()..start();
  final model = ChordModel.loadFile(weights ?? chordWeightsPathForCompare());
  final fr = analyzeChordAudio(chordStemsOf(song), model);
  final grid = ChordGrid(bpm: reference.bpm, beatsPerBar: reference.beatsPerBar, startSeconds: reference.startSeconds);
  final pr = suggestChords(fr, grid, chart: reference, key: reference.key);
  final secs = sw.elapsedMilliseconds / 1000;
  final cmp = compareChords(reference, pr);
  String pct(double v) => '${(v * 100).toStringAsFixed(1)}%';
  final report = StringBuffer()
    ..writeln('Acordes pelo áudio x cifra conferida (spec 0008, A10): ${p.basename(folder)}')
    ..writeln('Versão do algoritmo: $kChordAudioVersion')
    ..writeln('Tempos certos (fundamental e maior/menor): ${cmp.correctBeats} de ${cmp.beats} (${pct(cmp.beatAccuracy)}), meta 80%')
    ..writeln('Compassos errados marcados como incertos: ${cmp.wrongFlagged} de ${cmp.wrongBars} (${pct(cmp.wrongFlaggedShare)}), meta 50%')
    ..writeln('Compassos certos marcados como incertos: ${cmp.rightFlagged} de ${cmp.rightBars} (${pct(cmp.rightFlaggedShare)}), meta até 20%')
    ..writeln('Tempo da análise: ${secs.toStringAsFixed(1)} s para ${fr.durationSeconds.toStringAsFixed(0)} s de música')
    ..writeln(cmp.passes ? 'Resultado: passa' : 'Resultado: não passa')
    ..writeln()
    ..writeln('Compasso a compasso (cifra | proposta):');
  final want = beatsOfChart(reference);
  for (final s in pr.sections) {
    for (var b = 0; b < s.bars.length; b++) {
      final bar = s.startBar + b;
      final ref = want.skip(bar * grid.beatsPerBar).take(grid.beatsPerBar).map((c) => c ?? '-').join(' ');
      report.writeln('${bar + 1}\t${s.name}\t$ref\t| ${s.bars[b].format()}${s.bars[b].uncertain ? ' ?' : ''}');
    }
  }
  for (final w in fr.warnings) {
    report.writeln('Aviso: $w');
  }
  final text = report.toString();
  File(p.join(folder, 'playvs-acordes-comparacao.txt')).writeAsStringSync(text);
  return text;
}

String chordWeightsPathForCompare() {
  final env = Platform.environment['PLAYVS_BTC_WEIGHTS'];
  return env != null && env.isNotEmpty ? env : chordWeightsPath();
}
