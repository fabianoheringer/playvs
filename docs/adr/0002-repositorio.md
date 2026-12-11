# ADR-002 – Repositório: monorepo privado no GitHub, com Actions e Git LFS

Status: Proposto (o repositório é criado quando o Fabiano disser sim)

## Contexto

Uma pessoa desenvolve, com o Claude Code como par. Motor, app e documentação mudam juntos.
Os testes de áudio precisam de arquivos binários pequenos de referência.

## Decisão

- Um repositório privado no GitHub chamado `playvs`, com motor, app, ferramentas e docs.
- GitHub Actions para o CI (Windows 2025, macOS 26, Ubuntu 24.04 para o ThreadSanitizer).
- Git LFS para `test-assets/` e arquivos de áudio (`.gitattributes`).
- Ramo `main` protegido: CI verde obrigatório e merge só pelo dono.
- Xcode Cloud para o build e a entrega do iPad pelo TestFlight (ver ADR-003).

## Alternativas descartadas

- Forgejo ou GitLab próprio: mais trabalho de manutenção sem ganho para uma pessoa.
- Repositórios separados para motor e app: uma mudança na API exigiria dois pull requests.

## Consequências

- Cota do LFS em conta pessoal: 10 GiB de armazenamento e 10 GiB de banda por mês. Por isso o
  conjunto grande de stems é gerado na máquina e só referências curtas entram no LFS.
- Minutos de macOS no Actions custam mais; o build do iPad fica no Xcode Cloud (25 h por mês
  incluídas no programa de desenvolvedor).
