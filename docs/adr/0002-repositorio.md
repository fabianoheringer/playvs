# ADR-002 – Repositório: monorepo privado no GitHub, com Actions e Git LFS

Status: Aceito (12/12/2026; repositório criado em fabianoheringer/playvs)

## Contexto

Uma pessoa desenvolve, com o Claude Code como par. Motor, app e documentação mudam juntos.
Os testes de áudio precisam de arquivos binários pequenos de referência.

## Decisão

- Um repositório privado no GitHub chamado `playvs`, com motor, app, ferramentas e docs.
- GitHub Actions para o CI (Windows 2025, macOS 26, Ubuntu 24.04 para o ThreadSanitizer).
- Git LFS para `test-assets/` e arquivos de áudio (`.gitattributes`).
- Ramo `main` protegido: CI verde obrigatório e merge só depois da aprovação do dono.
- Xcode Cloud para o build e a entrega do iPad pelo TestFlight (ver ADR-003).

## Alternativas descartadas

- Forgejo ou GitLab próprio: mais trabalho de manutenção sem ganho para uma pessoa.
- Repositórios separados para motor e app: uma mudança na API exigiria dois pull requests.

## Consequências

- Cota do LFS em conta pessoal: 10 GiB de armazenamento e 10 GiB de banda por mês. Por isso o
  conjunto grande de stems é gerado na máquina e só referências curtas entram no LFS.
- A proteção de ramo do GitHub não está disponível para repositório privado no plano gratuito
  (a API responde 403 pedindo o GitHub Pro). Enquanto o plano não mudar, quem protege o `main`
  é a regra do `CLAUDE.md`: CI verde e aprovação do Fabiano antes do merge, e nunca force push.
- Minutos de macOS no Actions custam mais; o build do iPad fica no Xcode Cloud (25 h por mês
  incluídas no programa de desenvolvedor).
