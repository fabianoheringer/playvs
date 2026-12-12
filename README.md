# playvs

App de playback de multitracks para shows ao vivo. Monorepo com o motor de áudio em C++,
o app em Flutter (a partir da fase 3), as ferramentas e a documentação.

Estado: **fase 1, prova de conceito do motor**. Spec em
[`docs/specs/0002-prova-de-conceito-do-motor.md`](docs/specs/0002-prova-de-conceito-do-motor.md).

## Estrutura

```text
engine/        motor C++20 (núcleo sem JUCE, API em C, testes)
app/           app Flutter e ponte FFI (fase 3); app de teste do iPad na fase 1
tools/         playvs-poc (linha de comando da prova de conceito) e medidores
test-assets/   stems e referências de teste (Git LFS)
docs/specs/    specs numeradas
docs/adr/      decisões registradas
ci_scripts/    scripts do Xcode Cloud (ver o README da pasta)
CLAUDE.md      regras do projeto para o Claude Code
```

## Compilar e testar

Precisa de CMake 3.22 ou mais novo e de um compilador C++20 (Visual Studio 2022 ou 2026, Xcode
ou Clang). Com o Visual Studio 2026, o CMake precisa ser 4.2 ou mais novo.

```sh
cmake -S . -B build
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
```

O `playvs-poc`, que fala com a interface de áudio, precisa da JUCE e é opcional:

```sh
cmake -S . -B build-poc -DPLAYVS_WITH_JUCE=ON -DPLAYVS_BUILD_TESTS=OFF
cmake --build build-poc --config Release
```

No Windows ele já sai com ASIO, porque a JUCE 9 traz os cabeçalhos do ASIO.

| Opção do CMake | Padrão | O que faz |
| --- | --- | --- |
| `PLAYVS_BUILD_TESTS` | ON | Testes do motor (GoogleTest 1.18.0) |
| `PLAYVS_WITH_JUCE` | OFF | JUCE 9.0.7 e o `playvs-poc` |
| `PLAYVS_RTSAN` | OFF | RealtimeSanitizer (Clang/LLVM 20 ou mais novo) |
| `PLAYVS_TSAN` | OFF | ThreadSanitizer |

## Licenças a resolver antes de distribuir

- **JUCE:** AGPLv3 ou licença comercial (Starter gratuita até US$ 20 mil de receita).
- **ASIO (Steinberg):** o contrato da licença proprietária precisa estar assinado antes de
  qualquer distribuição fora do time, inclusive beta gratuito.

Os dois itens estão na checklist de licenças da fase 5.
