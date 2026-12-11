# ci_scripts/

Scripts do Xcode Cloud. O Xcode Cloud procura a pasta `ci_scripts` **ao lado do projeto ou
workspace do Xcode**, então os scripts de verdade vão morar em `app/<app>/ios/ci_scripts/`
quando o app de teste existir (rota 1 do ADR-003). Esta pasta guarda os modelos.

Modelo de `ci_post_clone.sh` para o app Flutter:

```sh
#!/bin/sh
set -e
cd "$CI_PRIMARY_REPOSITORY_PATH"
git clone https://github.com/flutter/flutter.git --depth 1 -b stable "$HOME/flutter"
export PATH="$PATH:$HOME/flutter/bin"
flutter precache --ios
cd app/<app>
flutter pub get
HOMEBREW_NO_AUTO_UPDATE=1 brew install cocoapods
cd ios && pod install
```
