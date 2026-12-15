# Segurança — modelo e regras

Este documento descreve **como a segurança foi desenhada** e as regras para não quebrá-la. Pendências e achados abertos ficam no relatório de auditoria (fora do repositório, que é público).

## Princípios

1. **Tabelas fechadas.** RLS ligado e nenhum privilégio para `anon`/`authenticated` nas tabelas `painel_sg_*`. O navegador não consegue fazer `select`/`insert` direto.
2. **Uma porta só: as funções `sg_*`.** São `SECURITY DEFINER` com `search_path` fixo (`public, extensions`), validam o token e o papel antes de qualquer ação.
3. **Servidor decide.** A tela esconde botões por conveniência; a regra real está nas funções (ex.: só `admin` restaura backup, só `admin` zera o painel, e “zerar” exige backup antes).
4. **Segredos fora do código.** Só a chave pública (`sb_publishable_…`) aparece no front. `service_role` e `sb_secret_` nunca entram no repositório.
5. **Defesa no front.** CSP restritiva (`default-src 'none'`, `connect-src` só para o Supabase), SRI nos scripts de CDN, escape de HTML e validação de data URL de imagens.

## Controles existentes

| Controle | Onde |
|---|---|
| Senhas com bcrypt (custo 8), mínimo 10 caracteres com letra e número, lista de senhas proibidas | `sg_cadastrar`, `sg_trocar_senha` |
| Bloqueio de 15 min após 8 falhas por rede | `sg_falha`, `sg_trava` |
| Senha temporária de uso único (`trocar = true`) | `sg_usuario_criar`, `sg_redefinir` |
| Sessão: token aleatório, só o hash no banco, 30 dias / 14 sem uso, máx. 10 por conta | `sg_login`, `sg_sessao` |
| Auditoria de logins, falhas, trocas, backups, “zerar” | `sg_aud`, `painel_sg_auditoria` |
| Backup automático e teste de restauração em área isolada | `sg_bk_auto`, `sg_backup_testar` |
| Retenção/LGPD: fotos > 180 dias e exclusões definitivas, só admin, com backup antes | `sg_retencao`, `sg_purgar_excluidos` |

## Regras ao mexer no banco

- Toda função nova para o navegador precisa de `grant execute … to anon` **explícito** (a migration 4 revoga o padrão) e deve entrar na lista de `supabase/tests/permissoes.sql`.
- Toda função `SECURITY DEFINER` precisa de `set search_path` fixo.
- Nunca criar policy ou `grant` de tabela para `anon`/`authenticated` nas `painel_sg_*`.
- Nunca colocar token, senha ou segredo dentro de função SQL ou migration. Existe uma função auxiliar antiga de migração entre projetos no banco atual que **não** foi versionada de propósito; ela deve ser removida do projeto antigo depois da migração.
- Rode `supabase/tests/permissoes.sql` depois de cada migration.

## Perfis de risco aceitos (decisões do responsável)

- MFA desligado para o administrador.
- Sessão persistente no navegador (`localStorage`); quem usa computador compartilhado deve clicar em **Sair**.
