// iOS: o caminho do contêiner do app (…/Data/Application/<UUID>/) pode mudar depois de uma
// atualização, e o app.json guarda caminhos absolutos. Troca o prefixo antigo pelo atual.
import 'dart:io';

final RegExp _containerPrefix = RegExp(r'^(.*/Data/Application/[0-9A-Fa-f-]{36})(/.*)?$');

/// Raiz atual do contêiner (HOME é a pasta tmp dele), ou null fora do iOS.
String? currentContainerRoot({Map<String, String>? env, bool? isIos, String? systemTmp}) {
  if (!(isIos ?? Platform.isIOS)) return null;
  // No iPad o HOME vem nulo (visto na 0.23.5): a pasta tmp do contêiner é Directory.systemTemp.
  final home = (env ?? Platform.environment)['HOME'] ?? systemTmp ?? (env == null ? Directory.systemTemp.path : null);
  if (home == null) return null;
  final m = _containerPrefix.firstMatch(home);
  if (m != null) return m.group(1);
  // HOME num formato que não conhecemos: o contêiner é o HOME sem o "/tmp" do fim.
  final h = home.endsWith('/') ? home.substring(0, home.length - 1) : home;
  return h.endsWith('/tmp') ? h.substring(0, h.length - 4) : h;
}

/// Se [path] aponta para um contêiner antigo, devolve o mesmo caminho dentro do atual.
String rebaseContainerPath(String path, {String? root, String? dataDir}) {
  final now = root ?? currentContainerRoot();
  final byRoot = _rebaseByRoot(path, now);
  if (File(byRoot).existsSync() || Directory(byRoot).existsSync()) return byRoot;
  // O prefixo do contêiner não bateu (ou o arquivo não está lá): procura pelo que vem depois de
  // ".../Application Support/playvs/" dentro da pasta de dados de agora. Só no iOS.
  final data = dataDir ?? (Platform.isIOS ? _currentDataDir() : null);
  if (data != null) {
    const marker = '/Application Support/playvs/';
    final i = path.indexOf(marker);
    if (i >= 0) {
      final alt = '$data/${path.substring(i + marker.length)}';
      if (File(alt).existsSync() || Directory(alt).existsSync()) return alt;
    }
  }
  return byRoot;
}

String _rebaseByRoot(String path, String? now) {
  if (now == null) return path;
  final m = _containerPrefix.firstMatch(path);
  if (m == null) return path;
  var rest = m.group(2) ?? '';
  // Versões antigas guardavam os dados em tmp/.playvs, que o iOS esvazia; hoje é Library/Application Support/playvs.
  if (rest.startsWith('/tmp/.playvs')) rest = '/Library/Application Support/playvs${rest.substring('/tmp/.playvs'.length)}';
  return '$now$rest';
}

String? _currentDataDir() {
  final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
  final i = home.lastIndexOf('/tmp');
  final base = i > 0 && home.endsWith('/tmp') ? home.substring(0, i) : home;
  return '$base/Library/Application Support/playvs';
}

/// Nota sobre o contêiner (iOS): guarda o do momento em dataDir/container-anterior.txt e devolve
/// "mudou: A → B" se for diferente do da abertura anterior, "igual (X)" se não, ou null fora do iOS.
/// É diagnóstico: o aviso de pasta sumida depois de atualizar o app só se explica com isto.
String? noteContainerChange(String dataDir, {String? root}) {
  final now = root ?? currentContainerRoot();
  if (now == null) return null;
  final home = Platform.environment['HOME'] ?? 'HOME nulo; tmp ${Directory.systemTemp.path}';
  String short(String r) => r.length > 8 ? r.substring(r.length - 8) : r;
  final f = File('$dataDir${Platform.pathSeparator}container-anterior.txt');
  String? before;
  try {
    if (f.existsSync()) before = f.readAsStringSync().trim();
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(now, flush: true);
  } catch (_) {}
  final tail = ' · HOME …${home.length > 40 ? home.substring(home.length - 40) : home}';
  if (before == null || before.isEmpty) return 'primeira vez medido (${short(now)})$tail';
  return (before == now ? 'igual (${short(now)})' : 'MUDOU: ${short(before)} → ${short(now)}') + tail;
}

/// Resultado de [noteContainerChange] desta abertura do app (mostrado em Saídas).
String? containerNote;
