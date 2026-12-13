# ADR-005 – Versões do app num repositório público só de binários

Status: Aceito (13/12/2026, escolha do Fabiano)

## Contexto

O Fabiano vai distribuir o app a alguns testadores e quer que o app se atualize sozinho (spec
0005). O repositório `playvs` é privado, num plano gratuito do GitHub: os Releases e os
artefatos do CI dele só abrem com login de quem tem acesso, e o GitHub Pages de repositório
privado exige plano pago. O app precisa baixar o manifesto e o .zip sem senha.

## Decisão

- As versões vão para os Releases de um repositório **público** separado,
  `fabianoheringer/playvs-releases`, que só tem um README, os .zip e os manifestos. O código
  continua privado.
- O CI do `playvs` publica lá com um token fine-grained (`PLAYVS_RELEASES_TOKEN`) que só tem
  "Contents: read and write" naquele repositório.
- O app procura em `releases/latest/download/playvs-update.json` desse repositório.

## Alternativas descartadas

- **Tornar o `playvs` público:** dispensa o token, mas expõe todo o código.
- **Bucket na nuvem (R2, S3):** mais uma conta e mais configuração para o Fabiano, sem ganho para
  poucos testadores.
- **Token de leitura embutido no app:** qualquer um que abrir o .exe tem acesso ao repositório.

## Consequências

- Duas configurações manuais uma vez: criar o repositório público e o segredo do token. O token
  expira; quando expirar, a publicação falha no CI e o Fabiano cria outro.
- Quem tem o token pode publicar um .exe para os testadores: risco aceito enquanto forem poucos
  (assinatura do manifesto na lista de espera).
- Trocar de hospedagem depois exige uma versão de transição que ainda leia o endereço antigo, ou
  um redirecionamento no manifesto antigo.
