# Painel de Serviços Gerais — Teresina Shopping

Painel web (um único `index.html`, JavaScript puro, sem build) para o setor de Serviços Gerais: checklists de limpeza por dia, estoque dos DMLs, almoxarifado, equipe, equipamentos, dedetização e cartas, OS/preventivas e BI. Os dados ficam em um banco **Supabase (Postgres)** acessado só por funções RPC.

> **Estado:** protótipo em uso, desenvolvido por Edgar (estágio) para demonstrar a ideia e ser entregue ao TI do shopping. Este repositório foi organizado para ser entregue em qualquer um dos caminhos descritos em [`docs/ENTREGA_TI.md`](docs/ENTREGA_TI.md).

## Estrutura

| Caminho | O que é |
|---|---|
| `index.html` | O aplicativo inteiro (HTML + CSS + JS + 4 imagens embutidas) |
| `CLAUDE.md` | Decisões de arquitetura/segurança e histórico (lido pelo Claude Code) |
| `supabase/migrations/` | Banco completo versionado: tabelas, 40 funções e permissões (4 arquivos, em ordem) |
| `supabase/tests/permissoes.sql` | Teste de permissões; deve devolver 0 linhas |
| `supabase/README.md` | Como criar o banco do zero |
| `docs/ARQUITETURA.md` | Como o sistema funciona (perfis, fluxo, estado) |
| `docs/SEGURANCA.md` | Modelo de segurança e regras para mexer no banco |
| `docs/ENTREGA_TI.md` | Opções e passos para o TI assumir o sistema |
| `docs/MIGRACAO_DADOS.md` | Como mover os dados de um projeto Supabase para outro |
| `ferramentas/migrar_estado.html` | Página usada uma vez para copiar o estado entre projetos |

## Como funciona, em uma frase

O navegador chama funções `sg_*` do Supabase com um token de sessão; as tabelas não têm nenhum acesso direto. Quem decide o que cada perfil (admin, supervisor, visitante) pode fazer é o banco, não a tela.

## Regras para alterar

1. Nunca grave direto na `main`: trabalhe em branch e abra Pull Request (a `main` publica no GitHub Pages).
2. Toda mudança no banco vira um arquivo novo em `supabase/migrations/` (nome `AAAAMMDDHHMMSS_descricao.sql`), nunca só no SQL Editor.
3. Depois de qualquer migration, rode `supabase/tests/permissoes.sql` (0 linhas = OK).
4. Nenhuma senha, token ou chave secreta (`service_role`, `sb_secret_`) no repositório. A chave `sb_publishable_` é pública por natureza.
5. Antes de mexer em produção, gere um backup pela tela Minha conta (admin).
