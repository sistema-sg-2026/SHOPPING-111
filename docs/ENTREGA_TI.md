# Entrega ao TI do shopping

O TI ainda não definiu como quer receber o sistema. Este guia cobre os caminhos possíveis, do mais simples ao mais completo. Hoje o projeto está sob a conta do Edgar (responsável pelo protótipo); a transferência pode acontecer a qualquer momento depois.

## O que existe para entregar

| Item | Onde |
|---|---|
| Aplicativo | `index.html` (um arquivo) |
| Banco completo | `supabase/migrations/` (4 arquivos) + `supabase/tests/permissoes.sql` |
| Regras e decisões | `CLAUDE.md`, `docs/ARQUITETURA.md`, `docs/SEGURANCA.md` |
| Cópia de dados entre projetos | `ferramentas/migrar_estado.html`, `docs/MIGRACAO_DADOS.md` |

## Situação atual da hospedagem (23/12/2026)
- **Site (tela do painel):** publicado no Cloudflare (Workers com arquivos estáticos), projeto `shopping-111` (endereço `https://shopping-111.sgteresinashopping.workers.dev`; o subdomínio é da conta Cloudflare e pode ser trocado em Workers & Pages > Account details; um domínio próprio do shopping pode ser ligado em Settings > Domains & Routes), ligado ao repositório GitHub `sistema-sg-2026/SHOPPING-111`, branch `main`. Cada atualização na `main` publica sozinha (1 a 2 minutos). Não há etapa de build. A configuração está em `wrangler.jsonc`; o que NÃO vai ao site está em `.assetsignore` (docs, supabase, ferramentas, CLAUDE.md, README.md).
- **Site antigo:** GitHub Pages (`https://sistema-sg-2026.github.io/SHOPPING-111/`) continua no ar em paralelo, por enquanto. Os dois usam o mesmo banco; nada de dados mora no Cloudflare.
- **Dados:** Supabase, projeto `sg-teresina-shopping`. Usuários, senhas (protegidas), checklists, fotos, auditoria e backups ficam ali. Senhas, login aberto e fila offline de cada aparelho não passam de um endereço para o outro: cada pessoa entra de novo no endereço novo.
- **Quem paga e é dono:** o Supabase deve ir para uma organização da TI (Settings > General > Transfer project: o endereço e as chaves não mudam). Cloudflare e GitHub: convidar a TI como membro (não compartilhar senha) e ativar verificação em duas etapas.
- **Ao trocar de endereço:** conferir os QR impressos (apontam para o endereço antigo; hoje a exigência de QR está desligada), reinstalar o aplicativo nos celulares e avisar as supervisoras para entrar de novo.
- **Só desligar o GitHub Pages** depois de alguns dias de uso sem problemas no endereço novo.

## Caminho A — Manter como está (Supabase + GitHub Pages), trocando o dono

1. O TI cria a conta/organização Supabase do shopping e um projeto novo.
2. Aplica as 4 migrations e roda o teste de permissões (`supabase/README.md`).
3. Cria as contas iniciais e copia os dados (`docs/MIGRACAO_DADOS.md`).
4. No `index.html`, troca a URL do projeto e a chave pública (2 lugares com a URL, 1 com a chave: ver abaixo) e publica.
5. Transfere o repositório GitHub para a organização do shopping e o torna **privado**. Atenção: GitHub Pages em repositório privado depende do plano; se não houver, hospedar o `index.html` em qualquer servidor web estático do shopping.

**Pontos exatos a trocar no `index.html`** (procurar por `supabase.co`): a URL no `<meta http-equiv="Content-Security-Policy">` (`connect-src`) e as constantes `SB_RPC` e `SB_KEY`.

## Caminho B — Servidor do próprio shopping, mantendo o Supabase

Igual ao A, mas hospedando o `index.html` em domínio do shopping (sugerido no `CLAUDE.md`: subdomínio). Vantagem: cabeçalhos HSTS e SSO no mesmo domínio. O banco continua no Supabase (nuvem ou auto-hospedado).

## Caminho C — Postgres próprio, sem Supabase

As funções são `plpgsql` e funcionam em qualquer Postgres 15+ com `pgcrypto`. O que depende do Supabase é a **API REST automática** (PostgREST) que expõe as funções em `/rest/v1/rpc/*`. O TI pode:
- rodar PostgREST na frente do Postgres deles (mesma API, o `index.html` quase não muda; ajustar os papéis `anon`), ou
- criar uma API própria que chame as mesmas funções SQL.

## Caminho D — Reimplementação

Recomendado só se o shopping quiser integrar com os sistemas corporativos. As regras de negócio (perfis, validações, proteção de módulos, backup) estão nas funções SQL e no `CLAUDE.md`; o modelo de dados em tabelas por módulo (em vez de um JSON) seria o primeiro passo.

## Checklist de aceite (qualquer caminho)

- [ ] `supabase/tests/permissoes.sql` devolve 0 linhas no ambiente novo
- [ ] Login de admin, supervisor e visitante funcionando
- [ ] Gravar, recarregar a página e ver o dado persistido
- [ ] Backup manual e teste de restauração em Minha conta
- [ ] Nenhuma senha ou chave secreta no repositório
- [ ] Repositório privado e dono definido
- [ ] Senhas temporárias trocadas, MFA discutido com a segurança do TI
