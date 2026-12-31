// Versão do app (spec 0005). A fonte única é o `version:` do pubspec.yaml; um teste confere que
// esta constante é igual a ela (o Dart não lê o pubspec em execução).
const String appVersion = '0.23.10';

/// Commit do build, passado pelo CI com `--dart-define=PLAYVS_COMMIT=<sha curto>`.
const String appCommit = String.fromEnvironment('PLAYVS_COMMIT', defaultValue: 'local');

/// Manifesto da versão mais nova (ADR-005). Trocável no build com --dart-define.
const String updateManifestUrl = String.fromEnvironment(
  'PLAYVS_UPDATE_URL',
  defaultValue: 'https://github.com/fabianoheringer/playvs-releases/releases/latest/download/playvs-update.json',
);

/// Página das versões, para baixar o .zip à mão quando a atualização automática não dá.
const String releasesPageUrl = 'https://github.com/fabianoheringer/playvs-releases/releases/latest';
