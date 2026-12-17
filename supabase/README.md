# Banco de dados do Painel de Serviços Gerais

Postgres no Supabase. Tudo que o app precisa está nestes arquivos, para aplicar **em ordem**:

| # | Arquivo | Conteúdo |
|---|---|---|
| 1 | `20261215000001_sg_tabelas.sql` | Extensão `pgcrypto`, 7 tabelas `painel_sg_*`, constraints, índice, RLS |
| 2 | `20261215000002_sg_funcoes_internas.sql` | 15 funções auxiliares (sessão, auditoria, rate limit, backup, TOTP) |
| 3 | `20261215000003_sg_funcoes_publicas.sql` | 25 funções RPC chamadas pelo navegador |
| 4 | `20261215000004_sg_permissoes.sql` | Revoga tudo e libera só as 25 RPCs para `anon`; função `ping` |
| 5 | `20261215000005_sg_gravar_preserva_fx.sql` | `sg_gravar` também preserva o módulo `fx` |
| 6 | `20261216000001_sg_perfis_e_permissoes.sql` | Perfil como coluna (admin, supervisor, operacional, visitante), módulos e matriz de permissão (Fase 2, etapa A) |
| 7 | `20261216000002_sg_rbac_usuarios_auditoria.sql` | RBAC no servidor (leitura/gravação por módulo e por usuário), bloqueio de conta, auditoria imutável e RPCs `sg_adm_*` (Fase 2, etapa B) |
| 8 | `20261216000003_sg_separacao_auditor_admin.sql` | Auditor gerencia acessos por convite (código de uso único); administrador sem usuários e senhas; seed do primeiro auditor em `supabase/seed/` |

Estes arquivos espelham o banco real em 15/12/2026 (gerados do catálogo do Postgres, somente leitura). Não contêm dados nem segredos.

## Criar o banco do zero

1. Crie um projeto Supabase novo (região próxima; no Brasil, `sa-east-1`).
2. Aplique os 4 arquivos em ordem (SQL Editor, `supabase db push` ou `apply_migration`).
3. Rode `tests/permissoes.sql`: as 6 consultas devem devolver **0 linhas**.
4. Crie as contas iniciais (abaixo).
5. No `index.html`, troque a URL e a chave pública do projeto (ver `docs/ENTREGA_TI.md`).

## Contas iniciais

As contas ficam em `painel_sg_config`. A senha é guardada com bcrypt e comparada **sem diferenciar maiúsculas**. `trocar = true` obriga a troca no primeiro acesso. Troque os valores entre `<>` antes de rodar e **não guarde esse SQL com senhas reais**:

```sql
-- administrador
insert into public.painel_sg_config (chave, hash, usuario, trocar, ativo)
values ('admin', extensions.crypt(lower('<SENHA_TEMPORARIA_ADMIN>'), extensions.gen_salt('bf', 8)), 'admin', true, true);

-- porta de cadastro (a pessoa que souber este usuário/senha cria a própria conta de visitante)
insert into public.painel_sg_config (chave, hash, usuario, trocar, ativo)
values ('entrada', extensions.crypt(lower('<SENHA_ENTRADA>'), extensions.gen_salt('bf', 8)), '<USUARIO_ENTRADA>', false, true);
```

Supervisores usam chaves `sup_e<id>` (o `<id>` é o identificador do encarregado no app). Visitantes são criados pelo admin na tela Minha conta (`sg_usuario_criar`). Depois do primeiro login do admin, o estado do painel é criado na primeira gravação.

## Mudanças futuras

Crie um arquivo novo com o próximo número (`2026MMDDHHMMSS_descricao.sql`). Não edite os 4 baselines. Se criar uma função para o navegador, **ela precisa de um `grant execute ... to anon` explícito** e deve entrar na lista do teste `permissoes.sql`.
