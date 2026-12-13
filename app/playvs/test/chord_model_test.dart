// Porte do BTC contra o modelo original em PyTorch (spec 0008, R14/A12) e tempo (A14).
// Precisa dos pesos: PLAYVS_BTC_WEIGHTS aponta o btc-large-v1.bin (o CI converte do repositório
// do BTC com tools/btc-convert/fetch_and_convert.sh, mesmo SHA-256 do app). Sem ele, falha.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_cqt.dart';
import 'package:playvs/model/chord_model.dart';

import 'support/synth_chords.dart';

String weightsPath() {
  final p = Platform.environment['PLAYVS_BTC_WEIGHTS'];
  if (p == null || !File(p).existsSync()) {
    fail('PLAYVS_BTC_WEIGHTS não aponta para o btc-large-v1.bin');
  }
  return p;
}

Float32List b64f(String s) => Float32List.sublistView(base64Decode(s));

void main() {
  test('A12: logits do bloco iguais aos do PyTorch', () {
    final model = ChordModel.loadFile(weightsPath());
    final j = jsonDecode(File('test/fixtures/btc/model_block.json').readAsStringSync()) as Map<String, dynamic>;
    final input = b64f(j['input'] as String);
    final want = b64f(j['logits'] as String);
    final got = model.forward(input);
    var maxErr = 0.0;
    var same = 0;
    for (var f = 0; f < kBtcFrames; f++) {
      var ag = 0, aw = 0;
      for (var c = 0; c < kBtcClasses; c++) {
        final i = f * kBtcClasses + c;
        final e = (got[i] - want[i]).abs();
        if (e > maxErr) maxErr = e;
        if (got[i] > got[f * kBtcClasses + ag]) ag = c;
        if (want[i] > want[f * kBtcClasses + aw]) aw = c;
      }
      if (ag == aw) same++;
    }
    expect(maxErr, lessThan(1e-3));
    expect(same, kBtcFrames);
  });

  test('A14: tempo do modelo para 5 min de música', () {
    final model = ChordModel.loadFile(weightsPath());
    final input = Float32List(kBtcFrames * kBtcBins);
    for (var i = 0; i < input.length; i++) {
      input[i] = ((i * 7919) % 1000) / 500.0 - 1.0;
    }
    model.forward(input); // aquece o JIT
    final sw = Stopwatch()..start();
    const blocks = 5;
    for (var b = 0; b < blocks; b++) {
      model.forward(input);
    }
    final perBlock = sw.elapsedMilliseconds / blocks;
    // 5 min = 30 blocos de 10 s.
    final total = perBlock * 30 / 1000;
    // ignore: avoid_print
    print('BTC: ${perBlock.toStringAsFixed(1)} ms por bloco de 10 s, ${total.toStringAsFixed(2)} s para 5 min');
    expect(total, lessThan(12));
    // CQT: orçamento de 5 s para 5 min.
    final cqt = ChordCqt();
    final y = synthChords([
      [43, 55, 59, 62],
      [38, 50, 54, 57],
      [40, 52, 55, 59],
      [36, 48, 52, 55],
    ]);
    final blk = Float32List.sublistView(y, 0, kCqtBlockSamples);
    cqt.block(blk);
    final sw2 = Stopwatch()..start();
    cqt.block(blk);
    cqt.block(blk);
    final cqtTotal = sw2.elapsedMilliseconds / 2 * 30 / 1000;
    // ignore: avoid_print
    print('CQT: ${cqtTotal.toStringAsFixed(2)} s para 5 min');
    expect(cqtTotal, lessThan(5));
  });

  test('A12/R14: CQT igual ao do librosa e acordes iguais aos do BTC original', () {
    final model = ChordModel.loadFile(weightsPath());
    final cqt = ChordCqt();
    final refs = jsonDecode(File('test/fixtures/btc/synth_refs.json').readAsStringSync()) as Map<String, dynamic>;
    for (final MapEntry(key: name, value: r as Map<String, dynamic>) in refs.entries) {
      final chords = [for (final c in r['chords'] as List) [for (final p in c as List) p as int]];
      final y = synthChords(chords);
      final logs = <Float32List>[];
      for (var pos = 0; pos < y.length; pos += kCqtBlockSamples) {
        final blk = Float32List.sublistView(y, pos, math.min(y.length, pos + kCqtBlockSamples));
        final mag = cqt.block(blk);
        logs.add(Float32List.fromList([for (final v in mag) math.log(v + 1e-6)]));
      }
      // 1º bloco: erro do log no percentil 99.
      final want = b64f(r['logcqt_block0'] as String);
      final errs = [for (var i = 0; i < want.length; i++) (logs[0][i] - want[i]).abs()]..sort();
      final p99 = errs[(errs.length * 0.99).floor()];
      expect(p99, lessThan(0.05), reason: '$name: p99 $p99');
      // Acordes por quadro.
      final argmax = [for (final v in r['argmax'] as List) v as int];
      var same = 0, frame = 0;
      for (final l in logs) {
        final frames = l.length ~/ kBtcBins;
        for (var b0 = 0; b0 < frames; b0 += kBtcFrames) {
          final x = Float32List(kBtcFrames * kBtcBins);
          for (var i = 0; i < math.min(kBtcFrames, frames - b0) * kBtcBins; i++) {
            x[i] = (l[b0 * kBtcBins + i] - model.mean) / model.std;
          }
          final lg = model.forward(x);
          for (var f = 0; f < math.min(kBtcFrames, frames - b0); f++) {
            var best = 0;
            for (var c = 1; c < kBtcClasses; c++) {
              if (lg[f * kBtcClasses + c] > lg[f * kBtcClasses + best]) best = c;
            }
            if (frame < argmax.length && best == argmax[frame]) same++;
            frame++;
          }
        }
      }
      expect(frame, argmax.length, reason: name);
      expect(same / frame, greaterThanOrEqualTo(0.99), reason: '$name: $same de $frame');
    }
  });
}
