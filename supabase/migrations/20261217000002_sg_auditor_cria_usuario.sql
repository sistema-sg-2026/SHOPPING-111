-- Painel de Serviços Gerais — Migration 10 (Fase 2, etapa E): auditor cria o acesso manualmente
--
-- Decisão do responsável (17/12/2026): além do convite, o AUDITOR pode criar o usuário e uma senha
-- TEMPORÁRIA manualmente (a mesma senha temporária pode ser usada para várias pessoas, cada uma com o seu usuário).
-- No primeiro acesso a pessoa é obrigada a trocar a senha (e pode trocar o usuário): `trocar = true`.
-- A senha temporária não é guardada em claro nem devolvida: quem a define é o auditor.
-- Idempotente. Aplicar depois da migration 9.

set check_function_bodies = off;

create or replace function public.sg_aud_usuario_criar(p_tk text, p_usuario text, p_senha text, p_papel text, p_quem text, p_perm jsonb) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); u text := lower(btrim(coalesce(p_usuario,''))); nk text; e record;
begin
  if public.sg_papel_de(k) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  if p_papel is null or p_papel not in ('admin','supervisor','operacional','visitante','auditor') then return jsonb_build_object('ok',false,'erro','perfil'); end if;
  if p_papel = 'supervisor' and coalesce(p_quem,'') !~ '^e[0-9]{1,3}$' then return jsonb_build_object('ok',false,'erro','encarregado'); end if;
  if u !~ '^[a-z0-9._-]{3,20}$' or u in ('entrada','root') then return jsonb_build_object('ok',false,'erro','nome'); end if;
  if length(coalesce(p_senha,'')) < 6 or length(p_senha) > 100 then return jsonb_build_object('ok',false,'erro','senha_temp'); end if;
  p_perm := coalesce(p_perm,'{}'::jsonb);
  if jsonb_typeof(p_perm) <> 'object' then return jsonb_build_object('ok',false,'erro','nivel'); end if;
  for e in select key, value from jsonb_each(p_perm) loop
    if e.key = 'usuarios' or not exists (select 1 from public.painel_sg_modulos where modulo = e.key)
       or jsonb_typeof(e.value) <> 'string' or (e.value #>> '{}') not in ('nenhum','ver','editar') then return jsonb_build_object('ok',false,'erro','modulo'); end if;
  end loop;
  if exists (select 1 from public.painel_sg_config where lower(usuario) = u) then return jsonb_build_object('ok',false,'erro','existe'); end if;
  if (select count(*) from public.painel_sg_config) >= 80 then return jsonb_build_object('ok',false,'erro','limite'); end if;
  if p_papel = 'supervisor' and not exists (select 1 from public.painel_sg_config where chave = 'sup_'||p_quem) then nk := 'sup_' || p_quem;
  elsif p_papel = 'visitante' then nk := 'vis_' || u;
  elsif p_papel = 'auditor' then nk := 'aud_' || u;
  else nk := 'u_' || u; end if;
  if exists (select 1 from public.painel_sg_config where chave = nk) then return jsonb_build_object('ok',false,'erro','existe'); end if;
  insert into public.painel_sg_config(chave,hash,usuario,trocar,ativo,papel) values (nk, crypt(lower(btrim(p_senha)), gen_salt('bf',8)), u, true, true, p_papel);
  if p_papel not in ('admin','auditor') then
    for e in select key, value #>> '{}' as nivel from jsonb_each(p_perm) loop
      insert into public.painel_sg_perm_usuario(chave,modulo,nivel) values (nk, e.key, e.nivel) on conflict (chave,modulo) do update set nivel = excluded.nivel;
    end loop;
  end if;
  perform public.sg_aud(k,'usuario_criado',u || ' (' || p_papel || ', senha temporária)','usuarios');
  return jsonb_build_object('ok',true,'chave',nk,'usuario',u);
end $$;

revoke all on function public.sg_aud_usuario_criar(text,text,text,text,text,jsonb) from public, anon, authenticated;
grant execute on function public.sg_aud_usuario_criar(text,text,text,text,text,jsonb) to anon;
