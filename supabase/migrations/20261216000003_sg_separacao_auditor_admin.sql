-- Painel de Serviços Gerais — Migration 8 (Fase 2, etapa C): separação de funções entre auditor e administrador
--
-- Regra (decisão do responsável pelo sistema, 17/12/2026):
--   * AUDITOR: vê todos os módulos (somente leitura), a trilha de auditoria e GERENCIA os acessos:
--     convida novos usuários e escolhe o que cada um poderá usar, muda perfil/módulos, desbloqueia,
--     encerra sessões, ativa/desativa e redefine senha.
--   * ADMINISTRADOR: acesso total aos módulos e à trilha, mas NÃO gerencia usuários, acessos nem senhas.
--   * Novo usuário: o auditor gera um CÓDIGO DE CONVITE (uso único, 7 dias) com perfil e módulos. A pessoa
--     entra pela tela de cadastro, informa o código e cria o próprio usuário e a própria senha; o auditor
--     nunca vê a senha. O código não é senha: só vale uma vez e para criar a conta.
--   * Limite conhecido: quem tem o código poderia usá-lo antes da pessoa; por isso ele é de uso único, expira
--     e o uso fica na auditoria (usuario_criado, com a rede de origem).
--   * Primeiro auditor: criado fora do painel (supabase/seed/criar_primeiro_auditor.sql, executado pelo TI).
--
-- Idempotente. Aplicar com backup antes, depois das migrations 6 e 7.

set check_function_bodies = off;

-- 1) nível efetivo: admin sem 'usuarios'; auditor lê tudo e gerencia usuários ----------------------
create or replace function public.sg_nivel_u(p_chave text, p_modulo text) returns text
 language sql stable security definer set search_path to 'public', 'extensions' as $$
  select coalesce((
    select case
      when c.papel = 'admin'   then case when p_modulo = 'usuarios' then 'nenhum' else 'editar' end
      when c.papel = 'auditor' then case when p_modulo = 'usuarios' then 'editar' else 'ver' end
      else coalesce(
        (select u.nivel from public.painel_sg_perm_usuario u where u.chave = c.chave and u.modulo = p_modulo),
        (select m.nivel from public.painel_sg_permissoes m where m.papel = c.papel and m.modulo = p_modulo),
        'nenhum') end
    from public.painel_sg_config c
    where c.chave = p_chave and c.ativo and c.papel in ('admin','supervisor','operacional','visitante','auditor')), 'nenhum') $$;

update public.painel_sg_permissoes set nivel = 'ver' where papel = 'auditor';
update public.painel_sg_permissoes set nivel = 'nenhum' where papel = 'admin' and modulo = 'usuarios';

-- 2) convites -----------------------------------------------------------------------------------
create table if not exists public.painel_sg_convites (
  id          bigserial primary key,
  codigo_hash text not null unique,
  papel       text not null check (papel in ('admin','supervisor','operacional','visitante','auditor')),
  quem        text,
  perm        jsonb not null default '{}'::jsonb,
  obs         text,
  criado_por  text not null,
  criado      timestamptz not null default now(),
  expira      timestamptz not null,
  cancelado   boolean not null default false,
  usado_por   text,
  usado_em    timestamptz
);
alter table public.painel_sg_convites enable row level security;
revoke all on table public.painel_sg_convites from public, anon, authenticated;
revoke all on sequence public.painel_sg_convites_id_seq from public, anon, authenticated;

-- 3) gestão de acessos: só o auditor ---------------------------------------------------------------
create or replace function public.sg_usuarios(p_tk text) returns jsonb
 language plpgsql stable security definer set search_path to 'public', 'extensions' as $$
begin
  if public.sg_papel(p_tk) is distinct from 'auditor' then return null; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('chave',c.chave,'usuario',c.usuario,'papel',public.sg_papel_de(c.chave),'ativo',c.ativo,'trocar',c.trocar,'mfa',c.mfa_ok,
    'ultimo',(select max(t) from public.painel_sg_auditoria a where a.chave = c.chave and a.acao in ('login','login_ok'))) order by c.usuario),'[]'::jsonb) from public.painel_sg_config c);
end $$;

create or replace function public.sg_usuario_status(p_tk text, p_chave text, p_ativo boolean) returns boolean
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk);
begin
  if public.sg_papel_de(k) is distinct from 'auditor' or p_chave is null or p_chave = k or p_ativo is null then return false; end if;
  if not p_ativo and public.sg_papel_de(p_chave) = 'auditor' and (select count(*) from public.painel_sg_config where ativo and papel = 'auditor' and chave <> p_chave) < 1 then return false; end if;
  update public.painel_sg_config set ativo = p_ativo where chave = p_chave;
  if not found then return false; end if;
  if not p_ativo then delete from public.painel_sg_sessoes where chave = p_chave; end if;
  perform public.sg_aud(k, case when p_ativo then 'usuario_ativado' else 'usuario_desativado' end, p_chave, 'usuarios');
  return true;
end $$;

create or replace function public.sg_redefinir(p_tk text, p_chave text, p_nova text default null) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); t text;
begin
  if public.sg_papel_de(k) is distinct from 'auditor' or (public.sg_papel_de(p_chave) is null and p_chave <> 'entrada') or p_chave = k or not exists (select 1 from public.painel_sg_config where chave = p_chave) then return jsonb_build_object('ok',false); end if;
  t := encode(gen_random_bytes(5),'hex') || 'x' || floor(random()*90+10)::int;
  update public.painel_sg_config set hash = crypt(t, gen_salt('bf',8)), trocar = true, ativo = true, falhas = 0, ult_falha = null, bloq_ate = null where chave = p_chave;
  delete from public.painel_sg_sessoes where chave = p_chave;
  perform public.sg_aud(k,'senha_resetada',p_chave,'usuarios');
  return jsonb_build_object('ok',true,'temp',t);
end $$;

create or replace function public.sg_adm_usuarios(p_tk text) returns jsonb
 language plpgsql stable security definer set search_path to 'public', 'extensions' as $$
begin
  if public.sg_papel(p_tk) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  return jsonb_build_object('ok',true,
    'modulos', (select coalesce(jsonb_agg(jsonb_build_object('modulo',modulo,'nome',nome) order by modulo),'[]'::jsonb) from public.painel_sg_modulos where modulo <> 'usuarios'),
    'matriz',  (select coalesce(jsonb_object_agg(papel, mm),'{}'::jsonb) from (select papel, jsonb_object_agg(modulo, nivel) mm from public.painel_sg_permissoes group by papel) z),
    'usuarios',(select coalesce(jsonb_agg(jsonb_build_object('chave',c.chave,'usuario',c.usuario,'papel',c.papel,'ativo',c.ativo,'trocar',c.trocar,
        'bloqueado', c.bloq_ate is not null and c.bloq_ate > now(), 'bloq_ate',c.bloq_ate,'falhas',c.falhas,
        'ultimo',(select max(t) from public.painel_sg_auditoria a where a.chave = c.chave and a.acao in ('login','login_ok')),
        'sessoes',(select count(*) from public.painel_sg_sessoes s where s.chave = c.chave and s.expira > now() and s.ult > now() - interval '14 days'),
        'perm',(select coalesce(jsonb_object_agg(u.modulo,u.nivel),'{}'::jsonb) from public.painel_sg_perm_usuario u where u.chave = c.chave)) order by c.usuario),'[]'::jsonb)
      from public.painel_sg_config c where c.chave <> 'entrada'));
end $$;

create or replace function public.sg_adm_permissoes(p_tk text, p_chave text, p_perm jsonb) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); e record; d text := ''; antes text;
begin
  if public.sg_papel_de(k) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  if jsonb_typeof(p_perm) is distinct from 'object' or not exists (select 1 from public.painel_sg_config where chave = p_chave and papel in ('supervisor','operacional','visitante')) then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  for e in select key, value from jsonb_each(p_perm) loop
    if e.key = 'usuarios' or not exists (select 1 from public.painel_sg_modulos where modulo = e.key) then return jsonb_build_object('ok',false,'erro','modulo'); end if;
    if jsonb_typeof(e.value) not in ('string','null') or (jsonb_typeof(e.value) = 'string' and (e.value #>> '{}') not in ('nenhum','ver','editar')) then return jsonb_build_object('ok',false,'erro','nivel'); end if;
  end loop;
  for e in select key, value from jsonb_each(p_perm) loop
    antes := public.sg_nivel_u(p_chave, e.key);
    if jsonb_typeof(e.value) = 'null' then delete from public.painel_sg_perm_usuario where chave = p_chave and modulo = e.key;
    else insert into public.painel_sg_perm_usuario(chave,modulo,nivel) values (p_chave, e.key, e.value #>> '{}')
         on conflict (chave,modulo) do update set nivel = excluded.nivel; end if;
    if antes is distinct from public.sg_nivel_u(p_chave, e.key) then d := d || e.key || ' ' || antes || '->' || public.sg_nivel_u(p_chave, e.key) || '; '; end if;
  end loop;
  if d <> '' then
    delete from public.painel_sg_sessoes where chave = p_chave;   -- vale já no próximo acesso
    perform public.sg_aud(k,'permissao_alterada', left(p_chave || ': ' || d, 300),'usuarios');
  end if;
  return jsonb_build_object('ok',true);
end $$;

create or replace function public.sg_adm_desbloquear(p_tk text, p_chave text) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk);
begin
  if public.sg_papel_de(k) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  update public.painel_sg_config set falhas = 0, ult_falha = null, bloq_ate = null where chave = p_chave and chave <> 'entrada';
  if not found then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  perform public.sg_aud(k,'usuario_desbloqueado',p_chave,'usuarios');
  return jsonb_build_object('ok',true);
end $$;

create or replace function public.sg_adm_encerrar(p_tk text, p_chave text) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); n int;
begin
  if public.sg_papel_de(k) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  if p_chave is null or p_chave = k or not exists (select 1 from public.painel_sg_config where chave = p_chave) then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  delete from public.painel_sg_sessoes where chave = p_chave; get diagnostics n = row_count;
  perform public.sg_aud(k,'sessao_encerrada',p_chave || ' (' || n || ' sessão)','usuarios');
  return jsonb_build_object('ok',true,'n',n);
end $$;

-- troca de perfil de um usuário existente (a criação é só por convite)
create or replace function public.sg_adm_usuario_salvar(p_tk text, p_chave text, p_usuario text, p_papel text, p_quem text default null) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); antes text;
begin
  if public.sg_papel_de(k) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  if coalesce(p_chave,'') = '' then return jsonb_build_object('ok',false,'erro','use_convite'); end if;
  if p_papel is null or p_papel not in ('admin','supervisor','operacional','visitante','auditor') then return jsonb_build_object('ok',false,'erro','perfil'); end if;
  select papel into antes from public.painel_sg_config where chave = p_chave and chave <> 'entrada';
  if not found or p_chave = k then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  if antes = 'auditor' and p_papel <> 'auditor' and (select count(*) from public.painel_sg_config where ativo and papel = 'auditor' and chave <> p_chave) < 1 then return jsonb_build_object('ok',false,'erro','ultimo_admin'); end if;
  if antes = 'admin' and p_papel <> 'admin' and (select count(*) from public.painel_sg_config where ativo and papel = 'admin' and chave <> p_chave) < 1 then return jsonb_build_object('ok',false,'erro','ultimo_admin'); end if;
  if antes is distinct from p_papel then
    update public.painel_sg_config set papel = p_papel where chave = p_chave;
    delete from public.painel_sg_sessoes where chave = p_chave;
    perform public.sg_aud(k,'permissao_alterada', p_chave || ': perfil ' || coalesce(antes,'?') || ' -> ' || p_papel,'usuarios');
  end if;
  return jsonb_build_object('ok',true,'chave',p_chave);
end $$;

create or replace function public.sg_usuario_criar(p_tk text, p_usuario text) returns jsonb
 language sql security definer set search_path to 'public', 'extensions' as $$
  select jsonb_build_object('ok',false,'erro','use_convite') $$;

-- convite: o auditor escolhe perfil e módulos; a pessoa cria o próprio usuário e senha com o código
create or replace function public.sg_aud_convite_criar(p_tk text, p_papel text, p_quem text, p_perm jsonb, p_obs text) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); cod text; e record; id bigint;
begin
  if public.sg_papel_de(k) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  if p_papel is null or p_papel not in ('admin','supervisor','operacional','visitante','auditor') then return jsonb_build_object('ok',false,'erro','perfil'); end if;
  if p_papel = 'supervisor' and coalesce(p_quem,'') !~ '^e[0-9]{1,3}$' then return jsonb_build_object('ok',false,'erro','encarregado'); end if;
  p_perm := coalesce(p_perm,'{}'::jsonb);
  if jsonb_typeof(p_perm) <> 'object' then return jsonb_build_object('ok',false,'erro','nivel'); end if;
  for e in select key, value from jsonb_each(p_perm) loop
    if e.key = 'usuarios' or not exists (select 1 from public.painel_sg_modulos where modulo = e.key)
       or jsonb_typeof(e.value) <> 'string' or (e.value #>> '{}') not in ('nenhum','ver','editar') then return jsonb_build_object('ok',false,'erro','modulo'); end if;
  end loop;
  if p_papel in ('admin','auditor') then p_perm := '{}'::jsonb; end if;
  if (select count(*) from public.painel_sg_convites where usado_em is null and not cancelado and expira > now()) >= 50 then return jsonb_build_object('ok',false,'erro','limite'); end if;
  cod := upper(encode(gen_random_bytes(6),'hex'));
  insert into public.painel_sg_convites(codigo_hash,papel,quem,perm,obs,criado_por,expira)
  values (encode(digest(cod,'sha256'),'hex'), p_papel, case when p_papel='supervisor' then p_quem end, p_perm, left(btrim(coalesce(p_obs,'')),80), k, now() + interval '7 days') returning painel_sg_convites.id into id;
  perform public.sg_aud(k,'convite_criado','convite #'||id||' ('||p_papel||')','usuarios');
  return jsonb_build_object('ok',true,'id',id,'codigo',cod);
end $$;

create or replace function public.sg_aud_convites(p_tk text) returns jsonb
 language plpgsql stable security definer set search_path to 'public', 'extensions' as $$
begin
  if public.sg_papel(p_tk) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  return jsonb_build_object('ok',true,'convites',(select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'papel',v.papel,'obs',v.obs,'criado',v.criado,'expira',v.expira,
     'status',case when v.usado_em is not null then 'usado' when v.cancelado then 'cancelado' when v.expira <= now() then 'expirado' else 'pendente' end,
     'perm',v.perm,'usado_em',v.usado_em) order by v.id desc),'[]'::jsonb) from (select * from public.painel_sg_convites order by id desc limit 60) v));
end $$;

create or replace function public.sg_aud_convite_cancelar(p_tk text, p_id bigint) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk);
begin
  if public.sg_papel_de(k) is distinct from 'auditor' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  update public.painel_sg_convites set cancelado = true where id = p_id and usado_em is null and not cancelado;
  if not found then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  perform public.sg_aud(k,'convite_cancelado','convite #'||p_id,'usuarios');
  return jsonb_build_object('ok',true);
end $$;

-- cadastro: com código de convite a conta nasce com o perfil e os módulos escolhidos pelo auditor;
-- sem código continua como antes (visitante, pela porta "entrada")
drop function if exists public.sg_cadastrar(text, text, text, text);
create or replace function public.sg_cadastrar(p_eu text, p_es text, p_usuario text, p_senha text, p_codigo text default null) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare e public.painel_sg_config%rowtype; u text := lower(btrim(coalesce(p_usuario,''))); n text := lower(btrim(coalesce(p_senha,''))); achou boolean;
        cv public.painel_sg_convites%rowtype; cod text := upper(regexp_replace(coalesce(p_codigo,''),'[^A-Za-z0-9]','','g')); nk text; v_papel text := 'visitante'; pe record;
begin
  if public.sg_trava() then return jsonb_build_object('ok',false,'erro','bloqueado'); end if;
  select * into e from public.painel_sg_config where chave = 'entrada' and lower(usuario) = lower(btrim(coalesce(p_eu,''))); achou := found;
  if not achou then perform crypt(coalesce(p_es,''), gen_salt('bf',8)); end if;
  if not achou or not e.ativo or length(coalesce(p_es,'')) > 128 or e.hash <> crypt(lower(btrim(coalesce(p_es,''))), e.hash) then
    perform public.sg_falha(); return jsonb_build_object('ok',false,'erro','entrada');
  end if;
  if cod <> '' then
    select * into cv from public.painel_sg_convites where codigo_hash = encode(digest(cod,'sha256'),'hex') and usado_em is null and not cancelado and expira > now() for update;
    if not found then perform public.sg_falha(); return jsonb_build_object('ok',false,'erro','codigo'); end if;
    v_papel := cv.papel;
  end if;
  if u !~ '^[a-z0-9._-]{3,20}$' or u in ('admin','administrador','entrada','visitante','root','supervisor','auditor') then return jsonb_build_object('ok',false,'erro','usuario'); end if;
  if exists (select 1 from public.painel_sg_config where lower(usuario) = u) then return jsonb_build_object('ok',false,'erro','existe'); end if;
  if length(n) < 10 or length(n) > 100 or n !~ '[a-z]' or n !~ '[0-9]' or n = u or n in ('shop2020','admim123','admin123','teresina123','senha12345','1234567890','a123456789') then return jsonb_build_object('ok',false,'erro','fraca'); end if;
  if cod = '' and ((select count(*) from public.painel_sg_auditoria where acao = 'cadastro' and ip = public.sg_ip() and t > now() - interval '1 hour') >= 5 or (select count(*) from public.painel_sg_config) >= 80) then return jsonb_build_object('ok',false,'erro','limite'); end if;
  nk := case when cod = '' or v_papel = 'visitante' then 'vis_'||u
             when v_papel = 'supervisor' and cv.quem is not null and not exists (select 1 from public.painel_sg_config where chave = 'sup_'||cv.quem) then 'sup_'||cv.quem
             else 'u_'||u end;
  if exists (select 1 from public.painel_sg_config where chave = nk) then return jsonb_build_object('ok',false,'erro','existe'); end if;
  insert into public.painel_sg_config(chave,hash,usuario,trocar,ativo,papel) values (nk, crypt(n, gen_salt('bf',8)), u, false, true, v_papel);
  if cod <> '' then
    for pe in select key, value #>> '{}' as nivel from jsonb_each(cv.perm) loop
      insert into public.painel_sg_perm_usuario(chave,modulo,nivel) values (nk, pe.key, pe.nivel) on conflict (chave,modulo) do update set nivel = excluded.nivel;
    end loop;
    update public.painel_sg_convites set usado_por = nk, usado_em = now() where id = cv.id;
    perform public.sg_aud(nk,'usuario_criado','convite #'||cv.id||' ('||v_papel||')','usuarios');
  else
    perform public.sg_aud(nk,'cadastro',u);
  end if;
  delete from public.painel_sg_falhas where chave = public.sg_ip();
  return public.sg_sessao(nk);
end $$;

-- 4) permissões --------------------------------------------------------------------------------
revoke all on function public.sg_aud_convite_criar(text,text,text,jsonb,text), public.sg_aud_convites(text), public.sg_aud_convite_cancelar(text,bigint) from public, anon, authenticated;
grant execute on function public.sg_aud_convite_criar(text,text,text,jsonb,text), public.sg_aud_convites(text), public.sg_aud_convite_cancelar(text,bigint) to anon;
revoke all on function public.sg_cadastrar(text,text,text,text,text) from public, anon, authenticated;
grant execute on function public.sg_cadastrar(text,text,text,text,text) to anon;
grant execute on function public.sg_usuarios(text), public.sg_usuario_status(text,text,boolean), public.sg_redefinir(text,text,text), public.sg_usuario_criar(text,text),
  public.sg_adm_usuario_salvar(text,text,text,text,text) to anon;
