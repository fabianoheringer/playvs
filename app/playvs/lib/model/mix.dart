// Ganho efetivo de cada stem (spec 0004, Design, Mix): ganho de entrada (knob) + fader, mudo e solo. Solo vale só entre os
// stems da banda; click e guia seguem só o próprio mudo.
import 'app_data.dart';

const double kSilenceDb = -120;

/// Faixa do knob de ganho de entrada (R35).
const double kTrimMinDb = -12;
const double kTrimMaxDb = 24;

/// [duckDb] é a queda do Solo Click: vale para a banda e a guia, nunca para o click (nem o pad).
/// [allDb] é uma queda geral (fade do Pad e Click): vale para todos os stems.
Map<String, double> effectiveGains(Song song, {double duckDb = 0, double allDb = 0}) {
  final silentGuides = inactiveGuideIds(song);
  final bandSolo = song.stems.any((s) => !s.isClickBus && song.mixOf(s.id).solo);
  return {
    for (final s in song.stems)
      s.id: () {
        final m = song.mixOf(s.id);
        if (m.mute || silentGuides.contains(s.id)) return kSilenceDb;
        if (!s.isClickBus && bandSolo && !m.solo) return kSilenceDb;
        var g = m.trimDb + m.gainDb;
        if (duckDb < 0 && (!s.isClickBus || s.role == 'guide')) g += duckDb;
        if (allDb < 0) g += allDb;
        return g < 0 && (duckDb < 0 || allDb < 0) ? g.clamp(kSilenceDb, 24.0) : g;
      }()
  };
}

/// Id da stem da guia sintética (spec 0020).
const String kSyntheticGuideId = 'guia-sintetica';

/// Guias que ficam mudas porque a outra está ativa: com a sintética na música, só uma das duas toca.
Set<String> inactiveGuideIds(Song song) {
  final guides = [for (final s in song.stems) if (s.role == 'guide') s.id];
  if (!guides.contains(kSyntheticGuideId) || guides.length < 2) return const {};
  return song.syntheticGuideActive
      ? {for (final g in guides) if (g != kSyntheticGuideId) g}
      : {kSyntheticGuideId};
}
