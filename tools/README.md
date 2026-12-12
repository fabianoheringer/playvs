# tools/

- `poc-cli/`: `playvs-poc`, a linha de comando da prova de conceito (spec 0002). Compila com
  `-DPLAYVS_WITH_JUCE=ON`. Hoje tem `devices`, `gen-stems`, `play` (toca a lista em repetição pelo
  ASIO ou WASAPI exclusivo e mostra os contadores a cada 10 s; com `--loopback-input 0` liga o
  teste de retorno), `latency` (mede a ida e volta pelo cabo 10 vezes, fecha, reabre e mede de
  novo) e `listen` (só escuta o tom piloto numa entrada, para a configuração C). Com
  `--log ARQUIVO.jsonl`, `play`, `latency` e `listen` gravam o log JSON Lines, e
  `playvs-poc report ARQUIVO.jsonl` gera `ARQUIVO.report.json` e `ARQUIVO.report.md`.
- `stem-gen/`: biblioteca sem JUCE que gera os stems sintéticos de teste (24 stems, 12 mono e
  12 estéreo, WAV de 24 bits a 48 kHz, bus da banda no máximo em -3 dBFS). O
  `playvs-poc gen-stems --out testes/stems --songs 3 --minutes 5` usa esta biblioteca, e o app
  de teste do iPad vai usar também. Os testes dela rodam no CI comum.
- `reference-model/`: modelo independente em Python que refaz a renderização de 30 s do
  critério A7, sem usar o código do motor, e compara com a saída dele. Roda no CTest, gerando
  a referência na hora em vez de guardar um arquivo no LFS.
