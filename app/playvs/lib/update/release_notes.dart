// Notas de versão (spec 0005): o NOTAS-DE-VERSAO.md embutido no app e as notas do manifesto.
import 'semver.dart';

class ReleaseNote {
  ReleaseNote({required this.version, required this.date, required this.items});

  factory ReleaseNote.fromJson(Map<String, dynamic> j) => ReleaseNote(
        version: SemVer.parse(j['version'] as String),
        date: (j['date'] ?? '') as String,
        items: [for (final i in (j['items'] as List? ?? const [])) '$i'],
      );

  final SemVer version;
  final String date;
  final List<String> items;

  Map<String, dynamic> toJson() => {'version': '$version', 'date': date, 'items': items};
}

final RegExp _heading = RegExp(r'^##\s+v?(\d+\.\d+\.\d+)\s*(?:[–—-]\s*(.*))?$');

/// Lê o NOTAS-DE-VERSAO.md: "## 0.2.0 – 20/12/2026" e itens "- texto" (linhas seguintes com
/// recuo continuam o item). Devolve da versão mais nova para a mais antiga.
List<ReleaseNote> parseReleaseNotes(String markdown) {
  final notes = <ReleaseNote>[];
  ReleaseNote? cur;
  for (final raw in markdown.split(RegExp(r'\r?\n'))) {
    final line = raw.trimRight();
    final h = _heading.firstMatch(line.trim());
    if (h != null) {
      cur = ReleaseNote(version: SemVer.parse(h[1]!), date: (h[2] ?? '').trim(), items: []);
      notes.add(cur);
      continue;
    }
    if (cur == null) continue;
    if (line.startsWith('#')) {
      cur = null; // outro título: fim da versão
      continue;
    }
    final t = line.trim();
    if (t.startsWith('- ') || t.startsWith('* ')) {
      cur.items.add(t.substring(2).trim());
    } else if (t.isNotEmpty && cur.items.isNotEmpty && raw.startsWith(' ')) {
      cur.items[cur.items.length - 1] = '${cur.items.last} $t';
    }
  }
  notes.sort((a, b) => b.version.compareTo(a.version));
  return notes;
}

/// Notas das versões depois de [after] até [upTo] (inclusive), da mais nova para a mais antiga.
List<ReleaseNote> notesBetween(List<ReleaseNote> notes, {required SemVer after, SemVer? upTo}) => [
      for (final n in notes)
        if (n.version > after && (upTo == null || n.version <= upTo)) n
    ];
