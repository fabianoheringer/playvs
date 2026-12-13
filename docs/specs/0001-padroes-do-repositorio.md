# 0001 – Padrões do repositório

Status: Rascunho
Fase: 0
Relacionadas: ADR-001, ADR-002, `CLAUDE.md`

## Objetivo

Definir a estrutura, o build, o estilo e as regras do motor, para toda sessão do Claude Code
trabalhar do mesmo jeito.

## Fora do escopo

Formato `.playvs` (fase 2), contrato da ponte FFI (fase 3).

## Requisitos

- R1 (obrigatório): estrutura de pastas do `README.md`.
- R2 (obrigatório): CMake 3.22 ou mais novo; `cmake -S . -B build && ctest` funciona em Windows,
  macOS e Linux sem passos manuais.
- R3 (obrigatório): avisos como erro (`/W4 /WX` no MSVC; `-Wall -Wextra -Wpedantic -Werror` no
  Clang e GCC) e matemática de ponto flutuante igual entre compiladores.
- R4 (obrigatório): CI em todo pull request: Windows (MSVC), RealtimeSanitizer (LLVM 20) e
  ThreadSanitizer, os dois no Linux. O macOS (Apple Clang) saiu em 13/12/2026 para caber nos
  minutos grátis do GitHub (um minuto de macOS conta como 10); volta com o build do Mac.
- R5 (obrigatório): áudio no Git LFS; nada de stems grandes ou música com direitos no repositório.
- R6 (obrigatório): as regras do motor e os checklists ficam no `CLAUDE.md`.

## Critérios de aceite

- A1 (R2, R3, R4): o CI passa nas quatro tarefas num pull request vazio.
- A2 (R5): `git lfs ls-files` lista os arquivos de `test-assets/` que forem de áudio.
- A3 (R6): uma sessão nova do Claude Code, lendo só o `CLAUDE.md`, recusa começar código sem spec.

## Perguntas abertas

Nenhuma.
