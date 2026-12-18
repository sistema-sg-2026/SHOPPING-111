-- Teste de permissões do banco do Painel de Serviços Gerais.
-- Rode no SQL Editor (ou via CLI) DEPOIS das migrations. Cada consulta deve devolver 0 linhas.
-- Só leitura: não altera nada.

-- 1) Nenhuma tabela painel_sg_* pode ter privilégio para anon/authenticated
select 'tabela com privilégio indevido' as problema, table_name, grantee, privilege_type
from information_schema.role_table_grants
where table_schema = 'public' and table_name like 'painel\_sg\_%'
  and grantee in ('anon', 'authenticated', 'PUBLIC');

-- 2) Todas as tabelas painel_sg_* precisam ter RLS ligado
select 'tabela sem RLS' as problema, c.relname
from pg_class c
where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
  and c.relname like 'painel\_sg\_%' and not c.relrowsecurity;

-- 3) anon só pode executar as RPCs esperadas (25 + 6 de administração) + ping (nenhuma a mais)
select 'função executável por anon fora da lista' as problema, p.proname
from pg_proc p
where p.pronamespace = 'public'::regnamespace
  and has_function_privilege('anon', p.oid, 'execute')
  and p.proname not in (
    'sg_login','sg_cadastrar','sg_retomar','sg_sair','sg_trocar_senha','sg_usuarios',
    'sg_usuario_criar','sg_usuario_status','sg_redefinir','sg_mfa_iniciar','sg_mfa_confirmar',
    'sg_mfa_resetar','sg_ler','sg_gravar','sg_foto_gravar','sg_foto_ler','sg_foto_apagar',
    'sg_auditar','sg_auditoria_ler','sg_backup_agora','sg_backup_listar','sg_backup_testar',
    'sg_backup_restaurar','sg_purgar_excluidos','sg_retencao','ping',
    'sg_adm_usuarios','sg_adm_usuario_salvar','sg_adm_permissoes','sg_adm_desbloquear','sg_adm_encerrar','sg_adm_auditoria','sg_aud_convite_criar','sg_aud_convites','sg_aud_convite_cancelar','sg_aud_usuario_criar','sg_qr_validar','sg_aud_usuario_excluir');

-- 4) authenticated não deve executar nenhuma função sg_*
select 'função sg_* executável por authenticated' as problema, p.proname
from pg_proc p
where p.pronamespace = 'public'::regnamespace and p.proname like 'sg\_%'
  and has_function_privilege('authenticated', p.oid, 'execute');

-- 5) Toda função SECURITY DEFINER precisa ter search_path fixo
select 'SECURITY DEFINER sem search_path' as problema, p.proname
from pg_proc p
where p.pronamespace = 'public'::regnamespace and p.prosecdef
  and (p.proconfig is null or not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'));

-- 6) Não pode existir a função legada de migração
select 'função legada _mig_sg presente' as problema, p.proname
from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = '_mig_sg';
