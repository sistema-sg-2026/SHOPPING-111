# Migração de dados entre projetos Supabase

Use quando o painel mudar de projeto (ex.: do projeto compartilhado atual para um banco só do SG, ou do Supabase do Edgar para o do TI). **O projeto antigo não é alterado**: ele continua como plano B até o novo ser validado.

## O que migra e como

| Dado | Como | Observação |
|---|---|---|
| Estado do painel (`painel_sg_estado`) | `ferramentas/migrar_estado.html` (admin, no navegador) | É o dado principal. Inclui checklists, almoxarifado, equipe, equipamentos, cartas, OS, resíduos, fotos de apontamentos |
| Contas (`painel_sg_config`) | Cópia das linhas pelo responsável técnico, preservando os hashes bcrypt | Mantém as mesmas senhas; ninguém precisa de senha nova. Alternativa: recriar as contas com senha temporária |
| Auditoria e backups | Não migram | O projeto novo começa limpo; o antigo guarda o histórico até ser desativado |
| Sessões e falhas | Não migram | Todos precisam entrar de novo uma vez |
| Fotos (`painel_sg_fotos`) | Cópia de linhas, se houver | Hoje a tabela está vazia |

## Passo a passo

1. **Janela combinada** (horário sem uso do painel). Avise os supervisores.
2. **Backup:** no painel de origem, Minha conta → backup agora (admin). Anote o horário.
3. **Banco novo pronto:** migrations aplicadas e `tests/permissoes.sql` com 0 linhas.
4. **Contas:** copie `painel_sg_config` da origem para o destino (ou crie com `supabase/README.md`). Teste o login do admin no destino.
5. **Estado:** abra `ferramentas/migrar_estado.html`, informe origem e destino (URL, chave pública, usuário e senha do admin de cada um), clique em **1 Ler**, **2 Gravar** e **3 Conferir**. O resultado esperado é “CONFERE”.
6. **Validação:** abra o painel apontando para o projeto novo, entre com cada perfil e confira módulos e contagens.
7. **Troca:** publique o `index.html` com a URL e a chave do projeto novo. Quem estiver com a página aberta continua no projeto antigo até recarregar (a versão antiga do cliente pode gravar no antigo; por isso a janela curta).
8. **Observação:** mantenha o projeto antigo, sem alterá-lo, por pelo menos 1 semana. Só depois desative-o (e remova a função legada `_mig_sg`, se existir).

## Reversão

Se algo falhar antes do passo 7, nada mudou na produção. Depois do passo 7, a reversão é republicar o `index.html` anterior (commit anterior na `main`): o projeto antigo segue intacto, mas qualquer gravação feita só no novo precisa ser copiada de volta com a mesma ferramenta, invertendo origem e destino.
