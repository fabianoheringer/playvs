// Ganho efetivo de cada stem (spec 0004, Design, Mix): ganho de entrada (knob) + fader, mudo e solo. Solo vale só entre os
// stems da banda; click e guia seguem só o próprio mudo.
import 'app_data.dart';

const double kSilenceDb = -120;

/// Faixa do knob de ganho de entrada (R35).
const double kTrimMinDb = -12;
const double kTrimMaxDb = 24;

/// [duckDb] é a queda do Solo Click: vale para a banda e a guia, nunca para o click (nem o pad).
Map<String, double> effectiveGains(Song song, {double duckDb = 0}) {
  final bandSolo = song.stems.any((s) => !s.isClickBus && song.mixOf(s.id).solo);
  return {
    for (final s in song.stems)
      s.id: () {
        final m = song.mixOf(s.id);
        if (m.mute) return kSilenceDb;
        if (!s.isClickBus && bandSolo && !m.solo) return kSilenceDb;
        final g = m.trimDb + m.gainDb;
        if (duckDb < 0 && (!s.isClickBus || s.role == 'guide')) return (g + duckDb).clamp(kSilenceDb, 24.0);
        return g;
      }()
  };
}
