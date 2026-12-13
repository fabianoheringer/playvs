// Stems sintéticas com acordes conhecidos (spec 0008, testes A1 a A8): teclado (6 harmônicos com
// ataque e queda), baixo (seno com 2º harmônico), bateria (ruído em pulsos) e voz (seno solto).
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Um acorde dentro de um compasso: notas MIDI do teclado, tempos e a nota do baixo (nula = a
/// fundamental, a primeira nota, duas oitavas abaixo).
class SynthChord {
  const SynthChord(this.notes, this.beats, {this.bass});
  final List<int> notes;
  final int beats;
  final int? bass;
}

const Map<String, List<int>> kTriads = {
  'C': [60, 64, 67], 'Cm': [60, 63, 67], 'D': [62, 66, 69], 'Dm': [62, 65, 69], 'E': [64, 68, 71],
  'Em': [64, 67, 71], 'F': [65, 69, 72], 'G': [67, 71, 74], 'A': [57, 61, 64], 'Am': [57, 60, 64],
  'B': [59, 63, 66], 'F#m': [66, 69, 73], 'G7': [67, 71, 74, 77], 'Am7': [57, 60, 64, 67],
  'C7M': [60, 64, 67, 71], 'A#': [58, 62, 65], 'Dm7': [62, 65, 69, 72],
};

SynthChord ch(String name, int beats, {int? bass}) => SynthChord(kTriads[name]!, beats, bass: bass);

class SynthSong {
  SynthSong(this.keys, this.bass, this.drums, this.voice, this.seconds);
  final Float32List keys, bass, drums, voice;
  final double seconds;
}

/// [bars]: cada compasso é uma lista de acordes cujos tempos somam [beatsPerBar]. Um acorde com
/// notas vazias é silêncio.
SynthSong synthSong(List<List<SynthChord>> bars,
    {required double bpm, int beatsPerBar = 4, double start = 1.0, double tail = 0.2, double extraWeak = 0}) {
  const rate = 48000;
  final beat = 60 / bpm;
  final seconds = start + bars.length * beatsPerBar * beat + tail;
  final n = (seconds * rate).ceil();
  final keys = Float32List(n), bass = Float32List(n), drums = Float32List(n), voice = Float32List(n);
  var b0 = 0;
  for (final bar in bars) {
    var at = 0;
    for (final c in bar) {
      final t0 = start + (b0 + at) * beat;
      final len = c.beats * beat;
      final i0 = (t0 * rate).round(), i1 = math.min(n, ((t0 + len) * rate).round());
      for (var k = 0; k < c.notes.length; k++) {
        final p = c.notes[k];
        final f = 440 * math.pow(2, (p - 69) / 12);
        // A 4ª nota (tétrade) pode vir mais fraca.
        final amp = (k == 3 ? math.pow(10, -extraWeak / 20) : 1.0) * 0.06;
        for (var i = i0; i < i1; i++) {
          final t = (i - i0) / rate;
          final env = math.min(1.0, t / 0.01) * math.exp(-0.8 * t);
          var v = 0.0;
          for (var h = 1; h <= 6; h++) {
            v += math.sin(2 * math.pi * h * f * i / rate) / h;
          }
          keys[i] += (amp * env * v);
        }
      }
      if (c.notes.isNotEmpty) {
        final bp = c.bass ?? (c.notes.first - 24);
        final f = 440 * math.pow(2, (bp - 69) / 12);
        for (var i = i0; i < i1; i++) {
          final t = (i - i0) / rate;
          final env = math.min(1.0, t / 0.005) * math.exp(-0.5 * t);
          bass[i] += 0.3 * env * (math.sin(2 * math.pi * f * i / rate) + 0.5 * math.sin(4 * math.pi * f * i / rate));
        }
      }
      at += c.beats;
    }
    b0 += beatsPerBar;
  }
  // Bateria: pulso de ruído a cada tempo; voz: uma nota fora dos acordes (D#5) o tempo todo.
  var x = 7;
  final totalBeats = bars.length * beatsPerBar;
  for (var j = 0; j < totalBeats; j++) {
    final i0 = ((start + j * beat) * rate).round();
    for (var i = i0; i < math.min(n, i0 + 4800); i++) {
      x = (1103515245 * x + 12345) % 2147483648;
      drums[i] += 0.6 * (x / 2147483648.0 - 0.5) * math.exp(-(i - i0) / 800);
    }
  }
  final fv = 440 * math.pow(2, (75 - 69) / 12);
  for (var i = (start * rate).round(); i < n - rate; i++) {
    voice[i] = 0.08 * math.sin(2 * math.pi * fv * i / rate);
  }
  return SynthSong(keys, bass, drums, voice, seconds);
}

/// WAV float de 32 bits, mono, 48 kHz.
void writeWavF32(String path, Float32List x, {int rate = 48000}) {
  final data = ByteData(x.length * 4);
  for (var i = 0; i < x.length; i++) {
    data.setFloat32(i * 4, x[i], Endian.little);
  }
  final h = ByteData(44);
  void tag(int o, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + data.lengthInBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 3, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * 4, Endian.little);
  h.setUint16(32, 4, Endian.little);
  h.setUint16(34, 32, Endian.little);
  tag(36, 'data');
  h.setUint32(40, data.lengthInBytes, Endian.little);
  File(path).writeAsBytesSync([...h.buffer.asUint8List(), ...data.buffer.asUint8List()]);
}
