// Manifesto da versão nova (spec 0005, "Onde as versões ficam").
import 'release_notes.dart';
import 'semver.dart';

/// Hosts de onde o app aceita baixar (R7). O "latest/download" do GitHub redireciona para os
/// dois domínios de arquivos.
const Set<String> kUpdateHosts = {
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
};

/// Regra de endereço: só HTTPS e só dos hosts do GitHub. Os testes trocam por um servidor local.
typedef UrlPolicy = bool Function(Uri url);

bool githubOnly(Uri u) => u.scheme == 'https' && kUpdateHosts.contains(u.host.toLowerCase());

class UpdateManifest {
  UpdateManifest({
    required this.version,
    required this.date,
    required this.commit,
    required this.url,
    required this.sha256,
    required this.size,
    required this.notes,
  });

  static const int currentFormat = 1;

  /// Lê e confere o manifesto; [FormatException] com o motivo se algo estiver errado.
  factory UpdateManifest.fromJson(Object? json, {UrlPolicy policy = githubOnly}) {
    if (json is! Map<String, dynamic>) throw const FormatException('manifesto não é um objeto JSON');
    final format = json['format'];
    if (format is! num) throw const FormatException('manifesto sem "format"');
    if (format > currentFormat) {
      throw FormatException('formato de atualização $format é mais novo que este app; baixe o .zip à mão');
    }
    final version = SemVer.tryParse(json['version'] as String?);
    if (version == null) throw FormatException('versão inválida no manifesto: ${json['version']}');
    final win = json['windows'];
    if (win is! Map<String, dynamic>) throw const FormatException('manifesto sem o pacote "windows"');
    final url = Uri.tryParse('${win['url']}');
    if (url == null || !policy(url)) throw FormatException('endereço de download recusado: ${win['url']}');
    final sha = '${win['sha256']}'.toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) throw const FormatException('sha256 inválido no manifesto');
    final size = win['size'];
    if (size is! int || size <= 0) throw const FormatException('tamanho inválido no manifesto');
    final notes = <ReleaseNote>[];
    for (final n in (json['notes'] as List? ?? const [])) {
      try {
        notes.add(ReleaseNote.fromJson(n as Map<String, dynamic>));
      } catch (_) {
        // Nota malformada não impede a atualização.
      }
    }
    notes.sort((a, b) => b.version.compareTo(a.version));
    return UpdateManifest(
      version: version,
      date: '${json['date'] ?? ''}',
      commit: '${json['commit'] ?? ''}',
      url: url,
      sha256: sha,
      size: size,
      notes: notes,
    );
  }

  final SemVer version;
  final String date;
  final String commit;
  final Uri url;
  final String sha256;
  final int size;
  final List<ReleaseNote> notes;
}
