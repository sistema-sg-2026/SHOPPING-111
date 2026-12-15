# Arquitetura

## Visão geral

```
Navegador (index.html)
   │  POST /rest/v1/rpc/sg_*   (chave pública + token de sessão)
   ▼
Supabase (PostgREST) ──► funções sg_* (SECURITY DEFINER) ──► tabelas painel_sg_* (RLS, sem acesso direto)
```

- **Front:** um arquivo, sem build. Bibliotecas por CDN com SRI: Chart.js, SheetJS (xlsx), three.js (mapa 3D).
- **Back:** só Postgres + PostgREST (API automática do Supabase). Não há servidor próprio, Edge Functions nem Supabase Auth.
- **Login próprio:** `sg_login(usuario, senha, codigo)` devolve um token `tk_…` (24 bytes aleatórios). O banco guarda só o SHA-256 do token. O token vale 30 dias, ou 14 dias sem uso, e fica em `localStorage` (`pgsg_tk`).

## Perfis

| Perfil | Chaves | Pode |
|---|---|---|
| `admin` | `admin`, `admin_b` | Tudo: grava o estado inteiro, cria usuários, backup/restauração, auditoria, purga, retenção |
| `supervisor` | `sup_e*` | Checklist do dia, estoque atual dos DMLs, ocorrências e comentários (o servidor aplica só esses campos) |
| `visitante` | `vis_*`, `acesso` | Só leitura |
| `entrada` | `entrada` | Não é um perfil: leva só à tela de cadastro de visitante |

O papel nunca vem do navegador: `sg_papel_de(chave)` o calcula no banco a partir da conta do token.

## Dados

| Tabela | Conteúdo |
|---|---|
| `painel_sg_estado` | **1 linha** (`id = 'principal'`) com todo o estado do app em JSON (`S`: checklists, almoxarifado, equipe, equipamentos, cartas, OS…) |
| `painel_sg_config` | Contas (bcrypt, flags `ativo`/`trocar`, campos de MFA) |
| `painel_sg_sessoes` | Sessões (hash do token) |
| `painel_sg_auditoria` | Logins, falhas, trocas de senha, backups, “zerar painel” (retenção de 365 dias) |
| `painel_sg_backups` | Snapshots do estado (no máximo 1 a cada 30 min; guarda os 60 mais recentes) |
| `painel_sg_falhas` | Rate limit por rede (8 falhas = 15 min de bloqueio) |
| `painel_sg_fotos` | Fotos de checklist (hoje vazia; fotos de auditoria ficam dentro do estado) |

## Pontos de atenção de design (para quem for evoluir)

- **Estado único em JSON.** Simples e rápido de evoluir, mas todos os módulos concorrem pela mesma linha. O admin grava `S` inteiro (“último a gravar vence”); `sg_gravar` protege os módulos que o cliente não enviar (`cartas, equipe, equip, dedet, event, audit, resid, almox, os, rs`) para que uma versão antiga em cache não apague dados. Num sistema definitivo, o caminho natural é uma tabela por módulo.
- **Nomes herdados:** em `sg_ler`, `sg_gravar` e `sg_foto_*` o parâmetro `p_senha` recebe o token, não a senha.
- **MFA (TOTP):** implementado no servidor, desligado por decisão do responsável. O administrador entra só com senha.
- **Autenticação própria:** cobre o protótipo. Em produção, avaliar SSO/Auth corporativo do shopping.
