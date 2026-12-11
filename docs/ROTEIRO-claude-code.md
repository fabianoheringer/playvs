# Roteiro para continuar no Claude Code na sua máquina

Este esqueleto foi preparado fora da sua máquina. Use estes passos numa sessão do Claude Code
no Windows, dentro da pasta onde você copiou o `playvs`.

## 1. Pré-requisitos (uma vez)

- Git e Git LFS (`git lfs install`).
- CMake 3.22 ou mais novo e Visual Studio 2022 com "Desenvolvimento para desktop com C++".
- GitHub CLI (`gh auth login`), só se for você quem cria o repositório.
- Driver ASIO da Behringer para a UMC202HD.

## 2. Primeiro build e testes

Peça ao Claude Code, com estas palavras:

> Leia o CLAUDE.md e a spec docs/specs/0002-prova-de-conceito-do-motor.md. Compile com
> `cmake -S . -B build`, rode `ctest --test-dir build -C Release --output-on-failure` e me diga
> se os 13 testes passaram. Depois compile o playvs-poc com `-DPLAYVS_WITH_JUCE=ON` e rode
> `playvs-poc devices` com a UMC202HD ligada.

O esperado: 13 testes passando, e o `devices` mostrando o tipo ASIO com a UMC202HD,
2 saídas e 2 entradas.

## 3. Repositório no GitHub

Se o repositório ainda não existir e você quiser criar por aqui:

```sh
git init -b main
git add .
git commit -m "Esqueleto do monorepo e spec 0002"
gh repo create playvs --private --source . --push
```

Depois, no GitHub, proteja o `main` (CI verde obrigatório, sem push direto).

## 4. Revisão da spec numa sessão nova

Abra uma sessão nova do Claude Code, sem esta conversa, e peça:

> Revise docs/specs/0002-prova-de-conceito-do-motor.md com o checklist da revisão de spec e o
> checklist de tempo real do CLAUDE.md. Liste furos por prioridade, sem editar nada.

Se nada grave aparecer, mude o status da spec para Aprovada num pull request.

## 5. Próximos itens da fase 1, um pull request cada

1. Leitor de WAV (16, 24 e 32 float) e o `gen-stems`, com os testes de A16.
2. Linha de disco com buffers de 2 s e a lista de músicas (A6).
3. Ganho por stem com rampa de 64 amostras e o modelo de referência em Python (A7).
4. Camada de dispositivo JUCE com ASIO, medição de CPU e contadores (A1, A4).
5. Teste de retorno e `listen` (A1, A3).
6. Log JSON Lines e `report` (A14).
