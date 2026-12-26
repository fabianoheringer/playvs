# web/ – gerenciador web (spec 0012, ADR-009)

- `api/`: Cloudflare Worker (TypeScript) + D1. `npm test` e `npm run typecheck`.
- `site/`: página provisória (E0). O Flutter Web a substitui na E1/E2; o build vai para Cloudflare Pages.

## Ligar a Cloudflare (uma vez, pelo Fabiano)

1. dash.cloudflare.com → My Profile → API Tokens → Create Token, modelo "Edit Cloudflare Workers" (e acrescente Pages: Edit e D1: Edit). Copie o token.
2. Anote o Account ID (Workers & Pages, coluna da direita).
3. No GitHub: Settings → Secrets and variables → Actions → crie `CLOUDFLARE_API_TOKEN` e `CLOUDFLARE_ACCOUNT_ID`.
4. `npx wrangler d1 create playtracks` e cole o `database_id` em `web/api/wrangler.toml`.
5. (O projeto Pages é criado pelo próprio workflow; não precisa criar à mão.)
6. Rode o workflow "Web: publicar" (manual).
