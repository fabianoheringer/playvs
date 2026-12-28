// Mudanças de BPM no meio da música (spec 0014). A âncora é o compasso (a partir de 0): o BPM novo
// vale do começo desse compasso em diante. O BPM inicial continua sendo o `bpm` dos dados da música.

class TempoChange {
  const TempoChange(this.bar, this.bpm);
  factory TempoChange.fromJson(Map<String, dynamic> j) =>
      TempoChange((j['bar'] as num).toInt(), (j['bpm'] as num).toDouble());

  final int bar;
  final double bpm;

  Map<String, dynamic> toJson() => {'bar': bar, 'bpm': bpm};

  @override
  bool operator ==(Object other) => other is TempoChange && other.bar == bar && other.bpm == bpm;
  @override
  int get hashCode => Object.hash(bar, bpm);
  @override
  String toString() => 'TempoChange($bar, $bpm)';
}

bool validTempoBpm(double bpm) => bpm.isFinite && bpm >= 20 && bpm <= 400;

/// Ordena por compasso, descarta o inválido (compasso < 1, BPM fora de 20 a 400) e, no mesmo
/// compasso, fica com a última. Uma mudança para o mesmo BPM do trecho anterior também sai.
List<TempoChange> normalizeTempoChanges(Iterable<TempoChange> raw, double initialBpm) {
  final byBar = <int, TempoChange>{};
  for (final c in raw) {
    if (c.bar >= 1 && validTempoBpm(c.bpm)) byBar[c.bar] = c;
  }
  final bars = byBar.keys.toList()..sort();
  final out = <TempoChange>[];
  var previous = initialBpm;
  for (final b in bars) {
    final c = byBar[b]!;
    if (c.bpm == previous) continue;
    out.add(c);
    previous = c.bpm;
  }
  return out;
}

/// Lê a lista dos dados da música; entrada malformada é ignorada (nunca lança).
List<TempoChange> tempoChangesFromJson(Object? raw) {
  if (raw is! List) return const [];
  final out = <TempoChange>[];
  for (final e in raw) {
    try {
      if (e is Map<String, dynamic>) out.add(TempoChange.fromJson(e));
    } catch (_) {}
  }
  return out;
}
