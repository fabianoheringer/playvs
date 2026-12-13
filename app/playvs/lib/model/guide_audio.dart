// Leitura da stem guia para a análise das seções (spec 0006): WAV de 48 kHz (o que o app toca)
// ou de 16 kHz, PCM de 16/24/32 bits ou float de 32 bits, mono ou com vários canais; sai em mono
// a 16 kHz, a taxa do Whisper.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'guide_sections.dart';

class GuideAudioError implements Exception {
  GuideAudioError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Filtro passa-baixa para descer de 48 kHz para 16 kHz sem dobra (seno janelado, corte em
/// 7,2 kHz, 63 coeficientes, janela de Blackman).
final Float64List _lowpass = () {
  const taps = 63;
  const fc = 7200 / 48000;
  final h = Float64List(taps);
  var sum = 0.0;
  for (var i = 0; i < taps; i++) {
    final m = i - (taps - 1) / 2;
    final sinc = m == 0 ? 2 * fc : math.sin(2 * math.pi * fc * m) / (math.pi * m);
    final w = 0.42 - 0.5 * math.cos(2 * math.pi * i / (taps - 1)) + 0.08 * math.cos(4 * math.pi * i / (taps - 1));
    h[i] = sinc * w;
    sum += h[i];
  }
  for (var i = 0; i < taps; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// Lê o WAV em [path] e devolve mono a 16 kHz.
Float32List readGuideMono16k(String path) {
  final raf = File(path).openSync();
  try {
    Uint8List read(int n) {
      final b = raf.readSync(n);
      if (b.length < n) throw GuideAudioError('WAV cortado: $path');
      return b;
    }

    final head = ByteData.sublistView(read(12));
    if (String.fromCharCodes(Uint8List.sublistView(head, 0, 4)) != 'RIFF' ||
        String.fromCharCodes(Uint8List.sublistView(head, 8, 12)) != 'WAVE') {
      throw GuideAudioError('não é um WAV: $path');
    }
    int? format, channels, rate, bits;
    var dataStart = -1, dataLength = 0;
    final fileLength = raf.lengthSync();
    while (raf.positionSync() + 8 <= fileLength) {
      final ch = ByteData.sublistView(read(8));
      final id = String.fromCharCodes(Uint8List.sublistView(ch, 0, 4));
      final size = ch.getUint32(4, Endian.little);
      final next = raf.positionSync() + size + (size & 1);
      if (id == 'fmt ') {
        final f = ByteData.sublistView(read(math.min(size, 40)));
        format = f.getUint16(0, Endian.little);
        channels = f.getUint16(2, Endian.little);
        rate = f.getUint32(4, Endian.little);
        bits = f.getUint16(14, Endian.little);
        if (format == 0xFFFE && size >= 26) format = f.getUint16(24, Endian.little);
      } else if (id == 'data') {
        dataStart = raf.positionSync();
        dataLength = math.min(size, fileLength - dataStart);
        break;
      }
      raf.setPositionSync(next);
    }
    if (format == null || channels == null || rate == null || bits == null || dataStart < 0) {
      throw GuideAudioError('WAV sem fmt ou data: $path');
    }
    final pcm = format == 1 && (bits == 16 || bits == 24 || bits == 32);
    final float = format == 3 && bits == 32;
    if (!pcm && !float) throw GuideAudioError('formato de WAV não suportado ($format, $bits bits): $path');
    if (rate != 48000 && rate != 16000) throw GuideAudioError('a guia precisa estar em 48 kHz (está em $rate Hz)');
    if (channels < 1) throw GuideAudioError('WAV sem canais: $path');

    final bytesPerFrame = channels * bits ~/ 8;
    final frames = dataLength ~/ bytesPerFrame;
    final mono = Float32List(frames);
    raf.setPositionSync(dataStart);
    const block = 65536;
    var done = 0;
    while (done < frames) {
      final n = math.min(block, frames - done);
      final bytes = read(n * bytesPerFrame);
      final d = ByteData.sublistView(bytes);
      for (var i = 0; i < n; i++) {
        var sum = 0.0;
        for (var c = 0; c < channels; c++) {
          final o = (i * channels + c) * bits ~/ 8;
          if (float) {
            sum += d.getFloat32(o, Endian.little);
          } else if (bits == 16) {
            sum += d.getInt16(o, Endian.little) / 32768.0;
          } else if (bits == 24) {
            final v = bytes[o] | (bytes[o + 1] << 8) | (bytes[o + 2] << 16);
            sum += (v >= 0x800000 ? v - 0x1000000 : v) / 8388608.0;
          } else {
            sum += d.getInt32(o, Endian.little) / 2147483648.0;
          }
        }
        mono[done + i] = sum / channels;
      }
      done += n;
    }
    return rate == 16000 ? mono : downsample48to16(mono);
  } finally {
    raf.closeSync();
  }
}

/// 48 kHz para 16 kHz: passa-baixa e uma amostra a cada três.
Float32List downsample48to16(Float32List x) {
  final h = _lowpass;
  final half = h.length ~/ 2;
  final out = Float32List(x.length ~/ 3);
  for (var j = 0; j < out.length; j++) {
    final center = j * 3;
    var acc = 0.0;
    for (var k = 0; k < h.length; k++) {
      final i = center + k - half;
      if (i >= 0 && i < x.length) acc += h[k] * x[i];
    }
    out[j] = acc;
  }
  return out;
}

/// Duração em segundos de um áudio a 16 kHz.
double guideSeconds(Float32List mono16k) => mono16k.length / kGuideRate;
