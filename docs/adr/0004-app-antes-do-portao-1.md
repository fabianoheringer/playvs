# ADR-004 – App funcional antes do Portão 1

Status: Aceito (12/12/2026, pedido do Fabiano)

## Contexto

O planejamento dizia que nenhuma tela seria construída antes do Portão 1 (spec 0002 aprovada no
hardware). Em 12/12/2026 a configuração A estava quase toda validada na UMC202HD: latência medida
pelo cabo, 3 min sem falhas e o teste de 4 h (A1, rodada b) com 0 atrasos, 0 falhas de disco,
0 cortes, CPU p99,9 de 2,7% e memória estável. A única falha real de áudio coincidiu com tarefas
agendadas do Windows (CEIP Consolidator e CertificateServicesClient), fora do motor. O Fabiano
considera o A1 aprovado, exceto por essa questão do Windows, e pediu o app funcional para testes
reais, com os testes de hardware refeitos depois.

## Decisão

- Construir já a primeira versão do app (spec 0004), com áudio de verdade pelo motor existente,
  só no Windows. O Portão 1 continua aberto: A1 a A5, A9 a A13 e A17 serão refeitos no hardware,
  agora também com o app aberto.
- A interface é Flutter (ADR-001). A ponte com o motor é uma biblioteca nativa `playvs_bridge`
  (DLL) com API em C, chamada pelo Dart por FFI. Ela é provisória: o contrato definitivo da
  ponte continua sendo da fase 3.
- A ponte faz todas as chamadas `pv_*` numa só linha, a linha de mensagens da JUCE, que a camada
  de dispositivo (`engine/device-juce`) cria e mantém. A ponte em si não inclui a JUCE.
- O formato `.playvs` não existe ainda: o app usa a pasta de WAVs com o manifesto da spec 0002 e
  guarda os dados de palco (tom, BPM, cifra, mix) num arquivo próprio do app.

## Alternativas descartadas

- **Esperar o Portão 1:** atrasa o retorno de uso real, que é o que mais falta agora.
- **Telas em JUCE dentro do `tools/`:** mais rápido de ligar ao motor, mas seria jogado fora na
  fase 3 (ADR-001).
- **Protótipo clicável sem áudio:** já existe (canvas da spec 0003) e não serve para teste real.

## Consequências

- Uma falha encontrada no app pode ser do motor ou da ponte: o relatório do `playvs-poc` segue
  como a medida de referência, e o app grava o mesmo log JSON Lines.
- O mapa de tempo, as seções e a cifra ficam num formato provisório do app (spec 0004). A
  spec do formato v1 (fase 2) decide como eles entram no `.playvs`.
- Se o Portão 1 reprovar no hardware, o app fica como está e a correção do motor vem antes de
  qualquer tela nova; se a causa for a própria ponte ou o Flutter, a ponte vira um processo
  separado de áudio.
- Salto de seção e loop ficam de fora até o motor saber mudar de posição dentro da música.
