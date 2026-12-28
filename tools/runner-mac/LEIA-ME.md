# Runner de iOS no Mac mini (passo a passo)

Objetivo: o Mac mini executa os jobs de iOS do playvs (compila e TestFlight) em vez dos servidores do GitHub.
Quem instala **não precisa de conta no GitHub nem conhecer o projeto**. Tempo: ~30 min (mais o download do Xcode).

## Para o Fabiano (antes de enviar)

1. Gere o token: https://github.com/fabianoheringer/playvs/settings/actions/runners/new → escolha **macOS** e copie o valor depois de `--token` (ou: `gh api -X POST repos/fabianoheringer/playvs/actions/runners/registration-token -q .token`).
   O token **vale 1 hora**: gere só quando a pessoa estiver pronta, e mande por canal privado.
2. Proteção do repositório público (obrigatório, faça **antes** de o runner ficar online):
   Settings → Actions → General → *Fork pull request workflows from outside collaborators* → **Require approval for all outside collaborators**.
   Conferir também: *Workflow permissions* = Read repository contents.
3. Depois que o runner aparecer "Idle", avisar o Claude: só então mudamos o `ios.yml` (trecho abaixo).

## Para quem instala o Mac

Requisitos: Mac com Apple Silicon (ou Intel recente), macOS atual, internet cabeada de preferência, ~60 GB livres.

1. Crie um usuário **comum** (não administrador) chamado `runner` (Ajustes → Usuários e Grupos) e entre nele. Para os passos com `sudo`, o script pede a senha de um administrador; se o usuário for comum, rode o passo 4 como administrador (ou deixe o `runner` como administrador, mas sem mais nada pessoal no Mac).
2. Instale o **Xcode 26 ou mais novo** (App Store ou https://developer.apple.com/download/applications/), abra uma vez e aceite os termos.
3. Copie a pasta `tools/runner-mac` (este arquivo e `instalar.sh`) para o Mac. Abra o Terminal nela.
4. Rode (troque pelo token recebido):
   ```sh
   ./instalar.sh COLE_O_TOKEN_AQUI
   ```
   O script confere o Xcode, instala Homebrew/git/cmake/cocoapods, baixa e registra o runner com o rótulo `playvs-ios`, instala como serviço e desliga o repouso.
5. Em Ajustes do Sistema: **Usuários e Grupos → Login automático** para o usuário `runner` (o serviço sobe depois do login). Opcional: ativar Login Remoto (SSH).
6. Confirmar com o Fabiano que o runner aparece **Idle** na lista de runners do GitHub. Pronto.

Manutenção: o serviço reinicia sozinho após queda de energia (`autorestart`). Atualizações de Xcode/macOS: avisar o Fabiano antes.
Remover: o Fabiano gera um token de remoção e você roda `./instalar.sh --remover TOKEN`.

## Segurança (repositório público)

- Um PR de terceiros executaria código no Mac. Por isso: aprovação obrigatória para colaboradores externos (acima) **e** o job só usa o Mac em PR do próprio repositório (condição no workflow, abaixo).
- Os segredos do TestFlight (`ASC_*`) só vão para o job `workflow_dispatch`, que só quem tem escrita no repo dispara.
- Use usuário dedicado, sem iCloud/e-mail pessoal nele. O runner nunca deve ser registrado em outro repositório.

## Trecho do workflow (aplicar só depois do runner online; o Claude faz)

Mantém os runners hospedados como alternativa: a variável `IOS_RUNNER` do repositório (Settings → Variables) escolhe. Sem ela, continua `macos-15`.

```yaml
runs-on: ${{ vars.IOS_RUNNER && fromJSON(vars.IOS_RUNNER) || 'macos-15' }}   # IOS_RUNNER = ["self-hosted","playvs-ios"]
# no job de PR (compila), exigir o mesmo repositório quando for self-hosted:
if: github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name == github.repository
```

Obs.: o job de TestFlight procura `/Applications/Xcode_26*.app`; o script aceita também `Xcode.app`, então o workflow precisará aceitar os dois nomes no mesmo PR.
