-- Migration 16 (18/12/2026):
--  1) A trilha de auditoria (e a lista de acessos) passa a ser SÓ do auditor; o administrador não vê mais.
--  2) Excluir conta permanentemente: só o auditor, confirmando com a PRÓPRIA senha (evita exclusão sem querer).
--     Remove a conta, permissões individuais e sessões. Os registros da trilha ficam (a exclusão é registrada
--     com o nome do usuário no detalhe). Não exclui a si mesmo, a conta `entrada` nem o último auditor/admin ativo.
set check_function_bodies = off;

do $$ begin
  -- a função original aceitava admin e auditor: reescreve só a regra de acesso
  execute replace(pg_get_functiondef('public.sg_adm_auditoria(text,text,text,text,text,text,integer)'::regprocedure),
    $a$if public.sg_papel(p_tk) not in ('admin','auditor') or public.sg_papel(p_tk) is null then$a$,
    $b$if public.sg_papel(p_tk) is distinct from 'auditor' then$b$);
end $$;

create or replace function public.sg_aud_usuario_excluir(p_tk text, p_chave text, p_senha text) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); h text; alvo record;
begin
  if public.sg_papel_de(k) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  select hash into h from public.painel_sg_config where chave = k;
  if coalesce(p_senha,'') = '' or h is null or crypt(lower(p_senha), h) <> h then
    perform public.sg_aud(k,'exclusao_senha_errada', left(coalesce(p_chave,''),80),'usuarios');
    return jsonb_build_object('ok',false,'erro','senha');
  end if;
  select chave, usuario, papel, ativo into alvo from public.painel_sg_config where chave = p_chave;
  if not found or p_chave = k or p_chave = 'entrada' then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  if alvo.ativo and alvo.papel in ('auditor','admin') and
     (select count(*) from public.painel_sg_config where ativo and papel = alvo.papel and chave <> p_chave) < 1
  then return jsonb_build_object('ok',false,'erro','ultimo_admin'); end if;
  perform public.sg_aud(k,'usuario_excluido', alvo.usuario || ' (' || coalesce(alvo.papel,'sem perfil') || ') chave ' || alvo.chave,'usuarios');
  delete from public.painel_sg_sessoes where chave = p_chave;
  delete from public.painel_sg_perm_usuario where chave = p_chave;
  delete from public.painel_sg_config where chave = p_chave;
  return jsonb_build_object('ok',true);
end $$;
revoke all on function public.sg_aud_usuario_excluir(text,text,text) from public, anon, authenticated;
grant execute on function public.sg_aud_usuario_excluir(text,text,text) to anon;
