# ADR-008: aparelho de áudio do iPad sem JUCE

Status: aceito (15/12/2026)

## Contexto
No Windows o motor fala com o ASIO pela JUCE, que roda sua própria linha de mensagens. No iPad o
Flutter é dono da linha principal; a JUCE no iOS quer integrar o laço de eventos nativo, o que é
arriscado para um app Flutter e traz um módulo grande só para abrir uma saída.

## Decisão
`engine/device-ios`: `AVAudioSession` (48 kHz, buffer pedido) + `AudioUnit` RemoteIO, atrás da mesma
interface `Device`. O callback é uma função C que chama `deviceAudio`. A ponte vira biblioteca
estática (`app/native/build-ios.sh`), ligada ao app com `-force_load`; o Dart acha os `pvb_*` por
`DynamicLibrary.process()`. Linha do cliente: a `ThreadExecutor` comum. Sem entrada de áudio no
iPad (teste de retorno só no Windows).

## Alternativas
- JUCE `iOSAudio`: reaproveita código, mas traz o laço de mensagens da JUCE para dentro do Flutter.
- `AVAudioEngine`: mais alto nível, menos controle sobre o buffer e a latência.

## Consequências
Duas camadas de aparelho para manter (JUCE no Windows, RemoteIO no iPad). A validação real
(latência, 1 h sem buffer perdido) depende do iPad e da interface USB do Fabiano.
