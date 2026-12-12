// Ganho efetivo de cada stem (spec 0004, Design, Mix): fader, mudo e solo. Solo vale só entre os
// stems da banda; click e guia seguem só o próprio mudo.
import 'app_data.dart';

const double kSilenceDb = -120;

Map<String, double> effectiveGains(Song song) {
  final bandSolo = song.stems.any((s) => !s.isClickBus && song.mixOf(s.id).solo);
  return {
    for (final s in song.stems)
      s.id: () {
        final m = song.mixOf(s.id);
        if (m.mute) return kSilenceDb;
        if (!s.isClickBus && bandSolo && !m.solo) return kSilenceDb;
        return m.gainDb;
      }()
  };
}
