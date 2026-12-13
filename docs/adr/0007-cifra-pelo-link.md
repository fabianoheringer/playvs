# ADR-007 – Ler a cifra de sites pelo link colado

Status: Revogado em 13/12/2026: na 0.4.0 o Cifra Club respondeu 403 ao app (recusa pedidos de
programas). Disfarçar o app de navegador seria contornar o bloqueio, então o Fabiano pediu tirar o
link ("remove o link então, deixa só pra colar"); a 0.4.1 só aceita a cifra colada e não usa a
rede. Antes: Aceito (13/12/2026). O Fabiano escolheu, num cartão, colar o texto e também o link, e
leu o aviso legal do Cifra Club: "não menciona nada sobre isso, pode utilizar".

## Contexto

A spec 0007 traz cifras de sites como o Cifra Club para a Montagem. Os sites de cifra não têm
API pública. Ler a página pelo link exige interpretar o HTML do site, coisa que ele não oferece
como serviço, e o conteúdo (arranjos e letras) tem direitos. O aviso legal do Cifra Club recusa
acesso automático e não pôde ser lido da sessão do Claude; o Fabiano leu. O app já usa a rede uma vez, para
baixar o modelo do Whisper (ADR-006), mas de um repositório que distribui o arquivo para isso.

## Decisão

- **Colar o texto** é o caminho principal e sempre funciona, sem rede.
- **O link** é um atalho opcional: só a página que a pessoa colou, baixada uma vez no notebook
  dela, na Montagem, sem login nem cookies, com limites de tempo e tamanho (spec 0007, R11 e R12).
  É o mesmo acesso que o navegador da pessoa faria, para uso dela.
- **Sem busca** dentro do app e sem acesso em massa.
- A cifra e a letra ficam só no `.cifra.txt` da pessoa; nada disso entra no repositório.
- Só o Cifra Club por enquanto (o Letras tem só a letra). Se os termos de uso passarem a proibir
  acesso por programa, o link sai e fica só o colar.

## Alternativas descartadas

- **Busca dentro do app:** muitas requisições automáticas ao site e o caminho mais exposto aos
  termos de uso; quebra junto com o layout.
- **Só colar:** mais seguro, mas o Fabiano quis o atalho do link.
- **Serviço próprio que guarda cifras:** redistribuiria conteúdo com direitos.

## Consequências

- Cada host lido tem um extrator pequeno que quebra quando o site muda; a mensagem de erro
  sempre manda copiar e colar.
- Primeira vez que o app lê conteúdo de um site de terceiros; uma reclamação do site tira o
  link numa versão nova sem afetar o resto.
