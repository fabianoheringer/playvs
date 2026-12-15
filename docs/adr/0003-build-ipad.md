# ADR-003 – Como o app de teste do iPad é compilado

Status: Aceito em 15/12/2026 (rota 2, sem Mac, com a chave da API do App Store Connect)

## Contexto

O Fabiano tem conta Apple Developer e usa o Xcode Cloud, mas trabalha em Windows. O Xcode Cloud
só cria o **primeiro** fluxo de build a partir do Xcode num Mac; depois disso tudo se edita no
App Store Connect pela web. O planejamento dizia que o iPad não precisava de Mac: isso só vale
para a rota 2 abaixo, e este ADR corrige o plano.

## Opções

1. **Com um Mac uma vez (recomendada):** app de teste em Flutter mínimo (o `flutter create` gera
   o projeto do Xcode em qualquer sistema e ele vai commitado). O motor entra como pacote FFI
   (`package_ffi` com build hooks) que só chama a API em C; a ponte definitiva continua na
   fase 3. O Xcode Cloud compila e entrega pelo TestFlight. Os scripts ficam em
   `app/<app>/ios/ci_scripts/`, ao lado do projeto do Xcode, porque é lá que o Xcode Cloud procura.
2. **Sem Mac:** app de teste JUCE gerado pelo CMake (gerador Xcode, que só existe em macOS)
   num executor macOS do GitHub Actions, assinado e enviado ao TestFlight com uma chave da API
   do App Store Connect.

## Decisão

Rota 2, adaptada: sem Mac. O app é o mesmo Flutter do Windows (`app/playvs/ios/`, gerado por
`flutter create`, só iPad, paisagem, iOS 16 ou mais novo). O GitHub Actions em `macos-15` compila em
todo pull request que toque o app ou o motor (`ios.yml`, job "iOS compila") e, por pedido (`workflow_dispatch`),
arquiva com assinatura automática pela chave da API do App Store Connect e envia ao TestFlight. O Xcode Cloud só cria
o primeiro fluxo de um app dentro do Xcode (documentação da Apple), por isso não serve sem Mac. O repositório é
público, então os minutos do macOS são grátis. Segredos: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`; variável:
`APPLE_TEAM_ID`. O motor C++ entra no iOS numa etapa seguinte (CoreAudio, biblioteca estática); até lá o app do
iPad abre em modo de demonstração.

## Consequências

- Rota 1: um dia de Mac emprestado; o app de teste já nasce no caminho do produto.
- Rota 2: nenhum Mac, mas a chave da API e os certificados ficam em segredos do GitHub, e o app
  de teste é descartado na fase 3.
