# Entrega ao TI do shopping

O TI ainda não definiu como quer receber o sistema. Este guia cobre os caminhos possíveis, do mais simples ao mais completo. Hoje o projeto está sob a conta do Edgar (responsável pelo protótipo); a transferência pode acontecer a qualquer momento depois.

## O que existe para entregar

| Item | Onde |
|---|---|
| Aplicativo | `index.html` (um arquivo) |
| Banco completo | `supabase/migrations/` (4 arquivos) + `supabase/tests/permissoes.sql` |
| Regras e decisões | `CLAUDE.md`, `docs/ARQUITETURA.md`, `docs/SEGURANCA.md` |
| Cópia de dados entre projetos | `ferramentas/migrar_estado.html`, `docs/MIGRACAO_DADOS.md` |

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
