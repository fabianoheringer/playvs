# ADR-007 – Instalador Inno Setup para instalar e atualizar o app no Windows

Status: Aceito (13/12/2026, pedido do Fabiano: "ja nao seria o caso de criar um instalador?")

## Contexto

Da 0.1.0 à 0.3.0 o app era distribuído em .zip e se atualizava abrindo um script PowerShell
(`instalar.ps1`) que esperava o app fechar e trocava os arquivos. No notebook do Fabiano a troca
0.2.0 → 0.3.0 não aconteceu: o app fechou, mas o PowerShell aberto sem console pelo Dart morreu
antes de rodar (só o evento 40961 no log do Windows, nenhum registro do script). Rodado à mão, o
script parava pedindo o `AppPid`. Além disso, testadores rodavam o app de dentro do .zip (pasta
temporária do WinRAR), onde a atualização não tem como funcionar.

## Decisão

- Cada versão publica um `playvs-setup-X.Y.Z.exe` feito com o Inno Setup 6
  (`app/installer/playvs.iss`), por usuário, sem administrador, em
  `%LOCALAPPDATA%\Programs\playvs`, com atalho no menu Iniciar e desinstalador.
- A atualização pelo app baixa esse instalador, confere tamanho e SHA-256, fecha o app e o roda
  com `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /DIR=<pasta do app>
  /LOG=<...>\instalar.log`. O instalador reabre o app no fim.
- O manifesto sobe para o formato 2 (campo `windows.installer` obrigatório). As versões 0.1.0 a
  0.3.0 recusam esse formato e mandam baixar à mão: a troca para a 0.3.1 é manual uma vez.
- O .zip continua publicado para quem prefere não instalar.
- O CI do Windows compila o instalador e testa uma instalação e uma desinstalação silenciosas
  (`app/installer/test_instalador.ps1`).

## Alternativas descartadas

- **Consertar o script PowerShell** (abrir com console, `Start-Process`): continua dependente de
  política de execução e antivírus, e sem atalho, desinstalador nem pasta fixa.
- **MSIX:** exige assinatura com certificado confiável para instalar fora da loja.
- **WiX / MSI:** mais pesado de manter; o Inno Setup resolve instalação por usuário e atualização
  silenciosa com um script curto e é instalável no CI pelo Chocolatey.

## Consequências

- O instalador não é assinado: o SmartScreen avisa na primeira instalação manual. Assinatura de
  código fica para quando houver mais testadores.
- Um passo a mais no CI do Windows (Inno Setup + teste de instalação), alguns segundos.
- Instalações em .zip antigas ficam onde estão; o testador passa a usar a pasta do instalador.
