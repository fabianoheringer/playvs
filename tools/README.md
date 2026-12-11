# tools/

- `poc-cli/`: `playvs-poc`, a linha de comando da prova de conceito (spec 0002). Compila com
  `-DPLAYVS_WITH_JUCE=ON`. Hoje tem só `devices`; `gen-stems`, `play`, `latency`, `listen` e
  `report` entram conforme a fase 1 avança.
- `reference-model/` (a criar): modelo independente em Python que gera a referência de 30 s do
  critério A7, sem usar o código do motor.
