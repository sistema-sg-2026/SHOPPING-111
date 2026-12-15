-- Painel de Serviços Gerais — Migration 4/4: permissões
-- Reproduz as permissões do banco em 15/12/2026:
--   * tabelas painel_sg_*: nenhum privilégio para anon/authenticated (RLS sem policies);
--   * funções internas: sem EXECUTE para anon/authenticated;
--   * as 25 funções RPC do navegador: EXECUTE só para anon (a chave pública do projeto).
-- Depois de aplicar, rode supabase/tests/permissoes.sql — deve devolver 0 linhas.

-- tabelas e sequências ----------------------------------------------------
revoke all on table
  public.painel_sg_config, public.painel_sg_estado, public.painel_sg_fotos,
  public.painel_sg_falhas, public.painel_sg_sessoes, public.painel_sg_auditoria,
  public.painel_sg_backups
from public, anon, authenticated;

revoke all on sequence public.painel_sg_auditoria_id_seq, public.painel_sg_backups_id_seq
from public, anon, authenticated;

-- funções: começa fechando tudo e abre só as RPCs do navegador ------------
revoke all on all functions in schema public from public, anon, authenticated;

grant execute on function
  public.sg_login(text, text, text),
  public.sg_cadastrar(text, text, text, text),
  public.sg_retomar(text),
  public.sg_sair(text),
  public.sg_trocar_senha(text, text, text, text),
  public.sg_usuarios(text),
  public.sg_usuario_criar(text, text),
  public.sg_usuario_status(text, text, boolean),
  public.sg_redefinir(text, text, text),
  public.sg_mfa_iniciar(text),
  public.sg_mfa_confirmar(text, text),
  public.sg_mfa_resetar(text, text),
  public.sg_ler(text),
  public.sg_gravar(text, jsonb),
  public.sg_foto_gravar(text, text, text, integer, text),
  public.sg_foto_ler(text, text, text, integer),
  public.sg_foto_apagar(text, text, text, integer),
  public.sg_auditar(text, text, text),
  public.sg_auditoria_ler(text, integer),
  public.sg_backup_agora(text),
  public.sg_backup_listar(text),
  public.sg_backup_testar(text, bigint),
  public.sg_backup_restaurar(text, bigint),
  public.sg_purgar_excluidos(text),
  public.sg_retencao(text, integer)
to anon;

-- ping: usado só pelo keepalive (evita pausa do plano grátis) --------------
create or replace function public.ping()
 returns integer
 language sql
 stable security invoker
 set search_path to ''
as $$ select 1 $$;

revoke all on function public.ping() from public;
grant execute on function public.ping() to anon, authenticated;
