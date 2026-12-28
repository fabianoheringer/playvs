// iOS: o caminho do contêiner do app (…/Data/Application/<UUID>/) pode mudar depois de uma
// atualização, e o app.json guarda caminhos absolutos. Troca o prefixo antigo pelo atual.
import 'dart:io';

final RegExp _containerPrefix = RegExp(r'^(.*/Data/Application/[0-9A-Fa-f-]{36})(/.*)?$');

/// Raiz atual do contêiner (HOME é a pasta tmp dele), ou null fora do iOS.
String? currentContainerRoot({Map<String, String>? env, bool? isIos}) {
  if (!(isIos ?? Platform.isIOS)) return null;
  final home = (env ?? Platform.environment)['HOME'];
  if (home == null) return null;
  final m = _containerPrefix.firstMatch(home);
  return m?.group(1);
}

/// Se [path] aponta para um contêiner antigo, devolve o mesmo caminho dentro do atual.
String rebaseContainerPath(String path, {String? root}) {
  final now = root ?? currentContainerRoot();
  if (now == null) return path;
  final m = _containerPrefix.firstMatch(path);
  if (m == null) return path;
  var rest = m.group(2) ?? '';
  // Versões antigas guardavam os dados em tmp/.playvs, que o iOS esvazia; hoje é Library/Application Support/playvs.
  if (rest.startsWith('/tmp/.playvs')) rest = '/Library/Application Support/playvs${rest.substring('/tmp/.playvs'.length)}';
  return '$now$rest';
}
