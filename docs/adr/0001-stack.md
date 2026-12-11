# ADR-001 – Stack: motor C++ próprio, interface Flutter, JUCE só no dispositivo

Status: Aceito (11/12/2026, planejamento aprovado)

## Contexto

O app toca multitracks ao vivo e não pode falhar no meio da música. A primeira versão roda em
Windows e iPad (os aparelhos de teste de hoje); Android e Mac vêm depois. O caminho de áudio
precisa de ASIO no Windows e Core Audio no iOS, e a interface precisa servir toque e desktop.

## Decisão

- Motor de áudio próprio em C++20, o mesmo em todos os sistemas, com API em C.
- Camada de dispositivo fina: JUCE 9 (só módulos de áudio e MIDI) no Windows, macOS e iOS;
  Oboe direto no Android, quando chegar a vez dele. O núcleo do motor não inclui JUCE.
- Interface em Flutter, ligada ao motor por FFI (fase 3).
- Taxa interna fixa de 48 kHz.

## Alternativas descartadas

- Tudo em JUCE, inclusive telas: interface de toque mais lenta de evoluir.
- React Native: mesma ideia do Flutter, sem vantagem para o caso.
- Motor em Rust com cpal: menos bibliotecas prontas de tom, andamento e MIDI.

## Consequências

- Duas linguagens (C++ e Dart) e uma ponte com filas sem travas.
- Licenças a resolver antes de distribuir: JUCE (AGPLv3 ou comercial; Starter gratuita até
  US$ 20 mil de receita) e o contrato do SDK do ASIO com a Steinberg.
- Detalhes: documento "Arquitetura técnica do app de playback de multitracks".
