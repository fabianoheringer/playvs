# Regras do projeto playvs para o Claude Code

Leia isto antes de qualquer mudança. Se uma regra atrapalhar, proponha a mudança no `CLAUDE.md`
num pull request; não a ignore.

## Como o trabalho anda

1. Nada começa sem spec aprovada em `docs/specs/`. Se a tarefa não tem spec, pare e diga isso.
2. Os critérios de aceite viram testes que falham **antes** do código.
3. Um ramo curto por item; pull request pequeno, com "Antes" e "Depois" na descrição.
4. CI verde em Windows, mais RealtimeSanitizer e ThreadSanitizer (no Linux), antes do merge. O macOS
   saiu do CI em 13/12/2026 para caber nos minutos grátis do GitHub; volta quando o Fabiano pedir o
   build do Mac.
5. Nada é mergeado sem a aprovação do Fabiano. Depois que ele aprova o pull request, o Claude
   faz o merge (squash), com o CI verde e sem mudança desde a revisão. Nunca force push no `main`.
6. Todo defeito corrigido ganha um teste que o reproduz.
7. Ideia nova no meio da fase vai para a lista de espera (issue com o rótulo `depois`), não para o código.
8. Decisão difícil de desfazer vira ADR em `docs/adr/` (contexto, decisão, alternativas, consequências).

## Regras do motor (`engine/`)

- C++20. O núcleo **não inclui JUCE**; a JUCE fica só na camada de dispositivo e em `tools/`.
- A API pública é C (`engine/include/playvs/engine.h`). Toda struct começa com `struct_size`,
  enums dentro de structs são `int32_t`, e mudar layout exige atualizar os `static_assert`
  de `engine/tests/abi_test.cpp` e `c_header_check.c`.
- Taxa interna fixa de 48 kHz; nada de conversão de taxa durante a execução.
- Funções `pv_*` só de uma linha do cliente. O callback nunca chama a API.
- Matemática igual entre compiladores: `/fp:precise` e `-ffp-contract=off` (já no CMake),
  ganhos em `double` fora do callback, soma sempre na mesma ordem.
- Caminho do callback marcado com `PV_REALTIME`.

### Checklist de tempo real (todo PR que toca o motor)

- [ ] Nenhuma alocação ou liberação de memória no callback (nem `std::vector::push_back`, `std::string`, `std::function` que aloque, exceções).
- [ ] Nenhuma trava, espera, `sleep` ou chamada de sistema que possa bloquear.
- [ ] Nenhuma leitura de disco, log em arquivo ou chamada para a interface.
- [ ] Comandos chegam por fila sem travas e são aplicados no carimbo de amostra.
- [ ] Buffers alocados e preenchidos com zero fora do callback; FTZ/DAZ ligados no callback.
- [ ] Tempo do callback medido e dentro do orçamento nos testes.
- [ ] Revisão linha a linha do caminho do callback, inclusive o que o sanitizador não alcança (callbacks da JUCE no ASIO e no iOS).

## Checklist da revisão de spec

- Todo requisito tem um critério de aceite mensurável.
- Está claro o que roda no callback de áudio e o que roda fora.
- Os casos de erro do palco estão cobertos: cabo solto, disco lento, arquivo corrompido, aparelho sem energia.
- Nada depende de internet durante o show.
- Mudança no formato `.playvs` sobe o campo `format` e mantém a leitura dos pacotes antigos.
- O fora do escopo está escrito.

A revisão de spec e a de código rodam numa sessão nova do Claude Code, que recebe só a spec
ou o diff, sem a conversa em que aquilo foi escrito.

## Arquivos de áudio

- Áudio de teste vai para `test-assets/` pelo Git LFS (`.gitattributes` já cobre). A cota é de
  10 GiB de armazenamento e 10 GiB de banda por mês: só arquivos pequenos (referências de 30 s).
- O conjunto grande de stems sintéticos é gerado na máquina pelo `playvs-poc gen-stems` e
  nunca entra no repositório.
- Nada de música com direitos autorais no repositório.

## Comandos

```sh
cmake -S . -B build && cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
```
