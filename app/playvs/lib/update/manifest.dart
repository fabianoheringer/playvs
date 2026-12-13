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

/// Um arquivo para baixar: endereço, SHA-256 e tamanho.
class UpdateFile {
  UpdateFile({required this.url, required this.sha256, required this.size});

  factory UpdateFile.fromJson(Object? j, String what, UrlPolicy policy) {
    if (j is! Map<String, dynamic>) throw FormatException('manifesto sem $what');
    final url = Uri.tryParse('${j['url']}');
    if (url == null || !policy(url)) throw FormatException('endereço de download recusado: ${j['url']}');
    final sha = '${j['sha256']}'.toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) throw FormatException('sha256 inválido no manifesto ($what)');
    final size = j['size'];
    if (size is! int || size <= 0) throw FormatException('tamanho inválido no manifesto ($what)');
    return UpdateFile(url: url, sha256: sha, size: size);
  }

  final Uri url;
  final String sha256;
  final int size;

  /// Nome do arquivo no fim do endereço.
  String get fileName => url.pathSegments.isEmpty ? 'download' : url.pathSegments.last;
}

class UpdateManifest {
  UpdateManifest({
    required this.version,
    required this.date,
    required this.commit,
    required this.installer,
    required this.zip,
    required this.notes,
  });

  /// 2 desde a 0.3.1: o app atualiza pelo instalador (Inno Setup, ADR-007). As versões com
  /// formato 1 (0.1.0 a 0.3.0) recusam o 2 e pedem o download à mão, o que é o certo: o
  /// atualizador delas não funciona.
  static const int currentFormat = 2;

  /// Lê e confere o manifesto; [FormatException] com o motivo se algo estiver errado.
  factory UpdateManifest.fromJson(Object? json, {UrlPolicy policy = githubOnly}) {
    if (json is! Map<String, dynamic>) throw const FormatException('manifesto não é um objeto JSON');
    final format = json['format'];
    if (format is! num) throw const FormatException('manifesto sem "format"');
    if (format > currentFormat) {
      throw FormatException('formato de atualização $format é mais novo que este app; baixe o instalador à mão');
    }
    if (format < currentFormat) throw FormatException('manifesto antigo (formato $format), sem instalador');
    final version = SemVer.tryParse(json['version'] as String?);
    if (version == null) throw FormatException('versão inválida no manifesto: ${json['version']}');
    final win = json['windows'];
    if (win is! Map<String, dynamic>) throw const FormatException('manifesto sem o pacote "windows"');
    final installer = UpdateFile.fromJson(win['installer'], 'o instalador', policy);
    UpdateFile? zip;
    if (win['url'] != null) zip = UpdateFile.fromJson(win, 'o .zip', policy);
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
      installer: installer,
      zip: zip,
      notes: notes,
    );
  }

  final SemVer version;
  final String date;
  final String commit;

  /// playvs-setup-X.Y.Z.exe: o que o app baixa e roda em modo silencioso.
  final UpdateFile installer;

  /// O .zip sem instalação (só informativo para o app).
  final UpdateFile? zip;
  final List<ReleaseNote> notes;

  int get size => installer.size;
}
