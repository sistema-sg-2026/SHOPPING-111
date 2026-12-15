-- Painel de Serviços Gerais — Migration 3/4: funções PÚBLICAS (RPC)
-- As 25 funções chamadas pelo navegador via /rest/v1/rpc/*. São SECURITY DEFINER e a
-- ÚNICA porta de entrada aos dados: cada uma valida o token e o papel no servidor.
-- Baseline do estado do banco em 15/12/2026.
--
-- Atenção (nomes): nas funções `sg_ler`, `sg_gravar` e `sg_foto_*` o parâmetro `p_senha`
-- recebe o TOKEN de sessão, não a senha. O nome é herdado; renomear exige mudar o front.

set check_function_bodies = off;

-- ===== Sessão e contas =============================================================

CREATE OR REPLACE FUNCTION public.sg_login(p_usuario text, p_senha text, p_codigo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare c public.painel_sg_config%rowtype; u text := lower(btrim(coalesce(p_usuario,''))); cod text := regexp_replace(coalesce(p_codigo,''),'\s','','g'); st bigint := floor(extract(epoch from now())/30); i int; okc boolean := false; tk text; achou boolean;
begin
  if public.sg_trava() then return jsonb_build_object('ok',false,'erro','bloqueado'); end if;
  if p_senha is null or length(p_senha) > 128 or length(u) > 40 then perform public.sg_falha(); return jsonb_build_object('ok',false,'erro','credenciais'); end if;
  select * into c from public.painel_sg_config where lower(usuario) = u; achou := found;
  if not achou then perform crypt(p_senha, gen_salt('bf',8)); end if;
  if not achou or not c.ativo or c.hash <> crypt(lower(btrim(p_senha)), c.hash) then
    perform public.sg_falha(); perform public.sg_aud(case when achou then c.chave end,'login_falha','usuario '||left(regexp_replace(u,'[^a-z0-9._-]','?','g'),40));
    return jsonb_build_object('ok',false,'erro','credenciais');
  end if;
  if c.chave = 'entrada' then
    delete from public.painel_sg_falhas where chave = public.sg_ip();
    return jsonb_build_object('ok',true,'cadastro',true);
  end if;
  if c.mfa_ok then
    if cod = '' then return jsonb_build_object('ok',false,'erro','codigo','mfa',true); end if;
    if cod ~ '^[0-9]{6}$' then
      for i in -1..1 loop
        if st + i > c.mfa_ultimo and public.sg_totp(c.mfa_secret, st + i) = cod then okc := true; update public.painel_sg_config set mfa_ultimo = st + i where chave = c.chave; exit; end if;
      end loop;
    end if;
    if not okc then perform public.sg_falha(); perform public.sg_aud(c.chave,'login_falha','codigo MFA invalido'); return jsonb_build_object('ok',false,'erro','codigo','mfa',true); end if;
  end if;
  delete from public.painel_sg_falhas where chave = public.sg_ip();
  delete from public.painel_sg_sessoes where expira < now() or ult < now() - interval '14 days';
  delete from public.painel_sg_sessoes where chave = c.chave and token_hash not in (select token_hash from public.painel_sg_sessoes where chave = c.chave order by criado desc limit 9);
  tk := 'tk_' || encode(gen_random_bytes(24),'hex');
  insert into public.painel_sg_sessoes(token_hash,chave,expira) values (encode(digest(tk,'sha256'),'hex'), c.chave, now() + interval '30 days');
  perform public.sg_aud(c.chave,'login', case when c.trocar then 'senha temporaria' end);
  return jsonb_build_object('ok',true,'token',tk,'chave',c.chave,'usuario',c.usuario,'papel',public.sg_papel_de(c.chave),'quem',case when c.chave like 'sup\_e%' then substr(c.chave,5) end,'trocar',c.trocar,'mfa_ok',c.mfa_ok,'mfa_pendente',false);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_cadastrar(p_eu text, p_es text, p_usuario text, p_senha text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare e public.painel_sg_config%rowtype; u text := lower(btrim(coalesce(p_usuario,''))); n text := lower(btrim(coalesce(p_senha,''))); achou boolean;
begin
  if public.sg_trava() then return jsonb_build_object('ok',false,'erro','bloqueado'); end if;
  select * into e from public.painel_sg_config where chave = 'entrada' and lower(usuario) = lower(btrim(coalesce(p_eu,''))); achou := found;
  if not achou then perform crypt(coalesce(p_es,''), gen_salt('bf',8)); end if;
  if not achou or not e.ativo or length(coalesce(p_es,'')) > 128 or e.hash <> crypt(lower(btrim(coalesce(p_es,''))), e.hash) then
    perform public.sg_falha(); return jsonb_build_object('ok',false,'erro','entrada');
  end if;
  if u !~ '^[a-z0-9._-]{3,20}$' or u in ('admin','administrador','entrada','visitante','root','supervisor') then return jsonb_build_object('ok',false,'erro','usuario'); end if;
  if exists (select 1 from public.painel_sg_config where lower(usuario) = u) then return jsonb_build_object('ok',false,'erro','existe'); end if;
  if length(n) < 10 or length(n) > 100 or n !~ '[a-z]' or n !~ '[0-9]' or n = u or n in ('shop2020','admim123','admin123','teresina123','senha12345','1234567890','a123456789') then return jsonb_build_object('ok',false,'erro','fraca'); end if;
  if (select count(*) from public.painel_sg_auditoria where acao = 'cadastro' and ip = public.sg_ip() and t > now() - interval '1 hour') >= 5 or (select count(*) from public.painel_sg_config) >= 80 then return jsonb_build_object('ok',false,'erro','limite'); end if;
  insert into public.painel_sg_config(chave,hash,usuario,trocar,ativo) values ('vis_'||u, crypt(n, gen_salt('bf',8)), u, false, true);
  perform public.sg_aud('vis_'||u,'cadastro',u);
  delete from public.painel_sg_falhas where chave = public.sg_ip();
  return public.sg_sessao('vis_'||u);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_retomar(p_tk text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text; c public.painel_sg_config%rowtype;
begin
  if public.sg_trava() then return jsonb_build_object('ok',false); end if;
  k := public.sg_chave(p_tk, true);
  if k is null then return jsonb_build_object('ok',false); end if;
  select * into c from public.painel_sg_config where chave = k;
  update public.painel_sg_sessoes set ult = now() where token_hash = encode(digest(p_tk,'sha256'),'hex');
  return jsonb_build_object('ok',true,'token',p_tk,'chave',c.chave,'usuario',c.usuario,'papel',public.sg_papel_de(c.chave),'quem',case when c.chave like 'sup\_e%' then substr(c.chave,5) end,'trocar',c.trocar,'mfa_ok',false,'mfa_pendente',false);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_sair(p_tk text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk, true);
begin
  delete from public.painel_sg_sessoes where token_hash = encode(digest(coalesce(p_tk,''),'sha256'),'hex');
  if k is not null then perform public.sg_aud(k,'sair'); end if;
  return true;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_trocar_senha(p_tk text, p_atual text, p_nova text, p_usuario text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk, true); n text := lower(btrim(coalesce(p_nova,''))); u text := nullif(lower(btrim(coalesce(p_usuario,''))),''); cur text;
begin
  if k is null then return jsonb_build_object('ok',false,'erro','sessao'); end if;
  if public.sg_trava() then return jsonb_build_object('ok',false,'erro','bloqueado'); end if;
  select lower(usuario) into cur from public.painel_sg_config where chave = k;
  if not exists (select 1 from public.painel_sg_config where chave = k and hash = crypt(lower(btrim(coalesce(p_atual,''))), hash)) then
    perform public.sg_falha(); perform public.sg_aud(k,'troca_senha_falha','senha atual errada'); return jsonb_build_object('ok',false,'erro','atual');
  end if;
  if u is not null and u <> cur then
    if public.sg_papel_de(k) = 'admin' or u !~ '^[a-z0-9._-]{3,20}$' or u in ('admin','administrador','entrada','visitante','root','supervisor') then return jsonb_build_object('ok',false,'erro','usuario'); end if;
    if exists (select 1 from public.painel_sg_config where lower(usuario) = u) then return jsonb_build_object('ok',false,'erro','existe'); end if;
  end if;
  if length(n) < 10 or length(n) > 100 or n !~ '[a-z]' or n !~ '[0-9]' then return jsonb_build_object('ok',false,'erro','fraca'); end if;
  if n = lower(btrim(p_atual)) or n in ('shop2020','admim123','admin123','teresina123','senha12345','1234567890','a123456789') or n = coalesce(u,cur) then return jsonb_build_object('ok',false,'erro','fraca'); end if;
  update public.painel_sg_config set hash = crypt(n, gen_salt('bf',8)), trocar = false, usuario = case when u is not null and u <> cur then u else usuario end where chave = k;
  delete from public.painel_sg_sessoes where chave = k and token_hash <> encode(digest(p_tk,'sha256'),'hex');
  perform public.sg_aud(k,'troca_senha', case when u is not null and u <> cur then 'usuario alterado' end);
  return jsonb_build_object('ok',true);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_usuarios(p_tk text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if public.sg_papel(p_tk) is distinct from 'admin' then return null; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('chave',c.chave,'usuario',c.usuario,'papel',public.sg_papel_de(c.chave),'ativo',c.ativo,'trocar',c.trocar,'mfa',c.mfa_ok,
    'ultimo',(select max(t) from public.painel_sg_auditoria a where a.chave = c.chave and a.acao = 'login')) order by c.usuario),'[]'::jsonb) from public.painel_sg_config c);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_usuario_criar(p_tk text, p_usuario text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk); u text := lower(btrim(coalesce(p_usuario,''))); t text;
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return jsonb_build_object('ok',false); end if;
  if u !~ '^[a-z0-9._-]{3,20}$' then return jsonb_build_object('ok',false,'erro','nome'); end if;
  if exists (select 1 from public.painel_sg_config where lower(usuario) = u) then return jsonb_build_object('ok',false,'erro','existe'); end if;
  if (select count(*) from public.painel_sg_config) >= 60 then return jsonb_build_object('ok',false,'erro','limite'); end if;
  t := encode(gen_random_bytes(5),'hex') || 'x' || floor(random()*90+10)::int;
  insert into public.painel_sg_config(chave,hash,usuario,trocar,ativo) values ('vis_'||u, crypt(t, gen_salt('bf',8)), u, true, true);
  perform public.sg_aud(k,'usuario_criado',u);
  return jsonb_build_object('ok',true,'usuario',u,'temp',t);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_usuario_status(p_tk text, p_chave text, p_ativo boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk);
begin
  if public.sg_papel_de(k) is distinct from 'admin' or p_chave is null or p_chave = k or p_ativo is null then return false; end if;
  if not p_ativo and public.sg_papel_de(p_chave) = 'admin' and (select count(*) from public.painel_sg_config where ativo and chave in ('admin','admin_b') and chave <> p_chave) < 1 then return false; end if;
  update public.painel_sg_config set ativo = p_ativo where chave = p_chave;
  if not p_ativo then delete from public.painel_sg_sessoes where chave = p_chave; end if;
  perform public.sg_aud(k, case when p_ativo then 'usuario_ativado' else 'usuario_bloqueado' end, p_chave);
  return found;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_redefinir(p_tk text, p_chave text, p_nova text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk); t text;
begin
  if public.sg_papel_de(k) is distinct from 'admin' or (public.sg_papel_de(p_chave) is null and p_chave <> 'entrada') or p_chave = k or not exists (select 1 from public.painel_sg_config where chave = p_chave) then return jsonb_build_object('ok',false); end if;
  t := encode(gen_random_bytes(5),'hex') || 'x' || floor(random()*90+10)::int;
  update public.painel_sg_config set hash = crypt(t, gen_salt('bf',8)), trocar = true, ativo = true where chave = p_chave;
  delete from public.painel_sg_sessoes where chave = p_chave;
  perform public.sg_aud(k,'senha_redefinida',p_chave);
  return jsonb_build_object('ok',true,'temp',t);
end $function$;

-- ===== MFA (código existe; exigência desligada por decisão do responsável) ============

CREATE OR REPLACE FUNCTION public.sg_mfa_iniciar(p_tk text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk); s bytea;
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return jsonb_build_object('ok',false); end if;
  if exists (select 1 from public.painel_sg_config where chave = k and mfa_ok) then return jsonb_build_object('ok',false,'erro','ja_ativo'); end if;
  s := gen_random_bytes(20);
  update public.painel_sg_config set mfa_secret = s, mfa_ok = false where chave = k;
  return jsonb_build_object('ok',true,'segredo',public.sg_b32(s),'uri','otpauth://totp/Teresina%20Shopping%20SG:'||k||'?secret='||public.sg_b32(s)||'&issuer=Teresina%20Shopping%20SG');
end $function$;

CREATE OR REPLACE FUNCTION public.sg_mfa_confirmar(p_tk text, p_codigo text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk); c public.painel_sg_config%rowtype; st bigint := floor(extract(epoch from now())/30); i int; cod text := regexp_replace(coalesce(p_codigo,''),'\s','','g');
begin
  if public.sg_papel_de(k) is distinct from 'admin' or public.sg_trava() then return false; end if;
  select * into c from public.painel_sg_config where chave = k;
  if c.mfa_secret is null or c.mfa_ok or cod !~ '^[0-9]{6}$' then return false; end if;
  for i in -1..1 loop
    if public.sg_totp(c.mfa_secret, st + i) = cod then update public.painel_sg_config set mfa_ok = true, mfa_ultimo = st + i where chave = k; perform public.sg_aud(k,'mfa_ativado'); return true; end if;
  end loop;
  perform public.sg_falha(); return false;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_mfa_resetar(p_tk text, p_chave text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk);
begin
  if public.sg_papel_de(k) is distinct from 'admin' or p_chave is null or p_chave = k or public.sg_papel_de(p_chave) is distinct from 'admin' then return false; end if;
  update public.painel_sg_config set mfa_secret = null, mfa_ok = false, mfa_ultimo = 0 where chave = p_chave;
  delete from public.painel_sg_sessoes where chave = p_chave;
  perform public.sg_aud(k,'mfa_resetado',p_chave); return true;
end $function$;

-- ===== Estado do painel ================================================================

CREATE OR REPLACE FUNCTION public.sg_ler(p_senha text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare v_papel text := sg_porta(p_senha); v_dados jsonb;
begin
  if v_papel is null then return jsonb_build_object('ok', false); end if;
  select dados into v_dados from painel_sg_estado where id='principal';
  if v_dados is not null and v_papel <> 'admin' then
    v_dados := jsonb_set(v_dados, '{S,ocorr}', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(v_dados->'S'->'ocorr','[]'::jsonb)) x where not (x ? 'del') or x->'del' = 'null'::jsonb),'[]'::jsonb));
    v_dados := jsonb_set(v_dados, '{S,coment}', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(v_dados->'S'->'coment','[]'::jsonb)) x where not (x ? 'del') or x->'del' = 'null'::jsonb),'[]'::jsonb));
  end if;
  return jsonb_build_object('ok', true, 'papel', v_papel, 'quem', sg_quem(p_senha), 'dados', v_dados);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_gravar(p_senha text, p_dados jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare v_papel text := sg_porta(p_senha); v_old jsonb; v_s jsonb; v_inc jsonb := p_dados->'S'; v_itens jsonb; v_k text;
begin
  if v_papel is null then return false; end if;
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' or jsonb_typeof(p_dados->'S') is distinct from 'object' or pg_column_size(p_dados) > 12000000 then return false; end if;
  if v_papel = 'supervisor' then
    if exists (select 1 from jsonb_array_elements(coalesce(v_inc->'ocorr','[]'::jsonb) || coalesce(v_inc->'coment','[]'::jsonb)) x where coalesce(x->>'id','') !~ '^[A-Za-z0-9_-]{1,40}$') then return false; end if;
    if exists (select 1 from jsonb_object_keys(coalesce(v_inc->'dias','{}'::jsonb)) kk where kk !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') then return false; end if;
  end if;
  if v_papel = 'admin' then
    perform sg_bk_auto('auto'); perform sg_aud_lim(sg_chave(p_senha),'gravar');
    -- protege modulos: versao antiga/desatualizada do painel nao envia a chave e apagaria os dados
    select dados into v_old from painel_sg_estado where id='principal';
    if v_old is not null then
      for v_k in select unnest(array['cartas','equipe','equip','dedet','event','audit','resid','almox','os','rs']) loop
        if not (v_inc ? v_k) and (v_old->'S') ? v_k then p_dados := jsonb_set(p_dados, array['S',v_k], v_old->'S'->v_k); end if;
      end loop;
    end if;
    insert into painel_sg_estado(id,dados,atualizado_em) values ('principal',p_dados,now())
    on conflict (id) do update set dados=excluded.dados, atualizado_em=now();
    return true;
  elsif v_papel = 'supervisor' then
    select dados into v_old from painel_sg_estado where id='principal';
    if v_old is null then return false; end if;
    v_s := v_old->'S';
    -- checklists: cada dia enviado substitui o dia guardado
    v_s := jsonb_set(v_s,'{dias}', coalesce(v_s->'dias','{}'::jsonb) || coalesce(v_inc->'dias','{}'::jsonb));
    -- estoque dos DMLs: só a quantidade atual dos itens que já existem
    select coalesce(jsonb_agg(
        coalesce((select o || jsonb_build_object('atual', n->'atual') from jsonb_array_elements(coalesce(v_inc->'itens','[]'::jsonb)) n where n->>'id' = o->>'id' and (n->'atual') is not null limit 1), o)
        order by ord), '[]'::jsonb)
      into v_itens from jsonb_array_elements(v_s->'itens') with ordinality t(o,ord);
    v_s := jsonb_set(v_s,'{itens}', v_itens);
    v_s := jsonb_set(v_s,'{mov}', coalesce((select jsonb_agg(x order by (x->>'t')::numeric) from (select distinct on (x->>'t', x->>'id') x from jsonb_array_elements(coalesce(v_s->'mov','[]'::jsonb) || coalesce(v_inc->'mov','[]'::jsonb)) x order by x->>'t', x->>'id') q(x)),'[]'::jsonb));
    v_s := jsonb_set(v_s,'{log}', coalesce((select jsonb_agg(x order by (x->>'t')::numeric desc) from (select x from (select distinct on (x->>'t', x->>'texto') x from jsonb_array_elements(coalesce(v_s->'log','[]'::jsonb) || coalesce(v_inc->'log','[]'::jsonb)) x order by x->>'t', x->>'texto') d(x) order by (x->>'t')::numeric desc limit 40) l(x)),'[]'::jsonb));
    v_s := jsonb_set(v_s,'{ocorr}', sg_uniao_id(v_s->'ocorr', v_inc->'ocorr'));
    v_s := jsonb_set(v_s,'{coment}', sg_uniao_id(v_s->'coment', v_inc->'coment'));
    update painel_sg_estado set dados = jsonb_set(jsonb_set(v_old,'{S}',v_s),'{t}', coalesce(p_dados->'t', to_jsonb((extract(epoch from now())*1000)::bigint))), atualizado_em = now() where id='principal';
    return true;
  end if;
  return false;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_foto_gravar(p_senha text, p_dia text, p_amb text, p_k integer, p_data text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if sg_porta(p_senha) not in ('admin','supervisor') then return false; end if;
  if p_dia is null or p_dia !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or p_amb is null or length(p_amb) > 60 or p_k is null or p_k < 0 or p_k > 20 then return false; end if;
  if p_data is null or length(p_data) > 1500000 or p_data !~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$' then return false; end if;
  if (select count(*) from painel_sg_fotos) > 20000 then return false; end if;
  insert into painel_sg_fotos(dia,amb,k,data) values (p_dia,p_amb,p_k,p_data)
  on conflict (dia,amb,k) do update set data=excluded.data, atualizado_em=now();
  return true;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_foto_ler(p_senha text, p_dia text, p_amb text, p_k integer)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if sg_porta(p_senha) is null then return null; end if;
  return (select data from painel_sg_fotos where dia=p_dia and amb=p_amb and k=p_k);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_foto_apagar(p_senha text, p_dia text, p_amb text, p_de integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if sg_porta(p_senha) not in ('admin','supervisor') then return false; end if;
  if p_dia is null or p_dia !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or p_amb is null or length(p_amb) > 60 or p_de is null or p_de < 0 or p_de > 100 then return false; end if;
  delete from painel_sg_fotos where dia=p_dia and amb=p_amb and k>=p_de;
  return true;
end $function$;

-- ===== Auditoria, backup e retenção (só admin) =========================================

CREATE OR REPLACE FUNCTION public.sg_auditar(p_tk text, p_acao text, p_det text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk);
begin
  if k is null or p_acao not in ('exportar','importar','zerar_painel','excluir_item','privacidade') then return false; end if;
  if p_acao = 'zerar_painel' then
    if public.sg_papel_de(k) <> 'admin' then return false; end if;
    perform public.sg_bk_auto('antes_zerar', true);
  end if;
  perform public.sg_aud(k, p_acao, p_det); return true;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_auditoria_ler(p_tk text, p_n integer DEFAULT 80)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if public.sg_papel(p_tk) is distinct from 'admin' then return null; end if;
  return (select coalesce(jsonb_agg(x),'[]'::jsonb) from (select t, chave, acao, detalhe, ip from public.painel_sg_auditoria order by id desc limit least(greatest(coalesce(p_n,80),1),300)) x);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_backup_agora(p_tk text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk);
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return false; end if;
  perform public.sg_bk_auto('manual', true); perform public.sg_aud(k,'backup_manual'); return true;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_backup_listar(p_tk text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if public.sg_papel(p_tk) is distinct from 'admin' then return null; end if;
  return (select coalesce(jsonb_agg(x),'[]'::jsonb) from (select id, t, motivo, fotos_n from public.painel_sg_backups order by id desc limit 30) x);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_backup_testar(p_tk text, p_id bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk); b public.painel_sg_backups%rowtype; ok1 boolean; ok2 boolean; s jsonb; n_it int; n_amb int;
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return null; end if;
  select * into b from public.painel_sg_backups where (p_id is null or id = p_id) order by id desc limit 1;
  if not found then return jsonb_build_object('ok',false,'erro','sem_backup'); end if;
  s := b.dados->'S';
  ok1 := jsonb_typeof(s) = 'object' and jsonb_typeof(s->'ambientes') = 'array' and jsonb_typeof(s->'itens') = 'array' and jsonb_typeof(s->'dmls') = 'array';
  n_it := jsonb_array_length(coalesce(s->'itens','[]')); n_amb := jsonb_array_length(coalesce(s->'ambientes','[]'));
  delete from public.painel_sg_estado where id = 'teste_restauracao';
  insert into public.painel_sg_estado(id,dados) values ('teste_restauracao', b.dados);
  ok2 := (select dados = b.dados from public.painel_sg_estado where id = 'teste_restauracao');
  delete from public.painel_sg_estado where id = 'teste_restauracao';
  perform public.sg_aud(k,'backup_testado', 'id '||b.id||' ok='||(ok1 and ok2));
  return jsonb_build_object('ok', ok1 and ok2, 'id', b.id, 't', b.t, 'itens', n_it, 'ambientes', n_amb);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_backup_restaurar(p_tk text, p_id bigint)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk); b public.painel_sg_backups%rowtype;
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return false; end if;
  select * into b from public.painel_sg_backups where id = p_id;
  if not found or jsonb_typeof(b.dados->'S') <> 'object' then return false; end if;
  perform public.sg_bk_auto('antes_restaurar', true);
  update public.painel_sg_estado set dados = jsonb_set(b.dados, '{t}', to_jsonb((extract(epoch from now())*1000)::bigint)), atualizado_em = now() where id = 'principal';
  perform public.sg_aud(k,'backup_restaurado','id '||p_id); return true;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_purgar_excluidos(p_tk text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk); d jsonb; n1 int; n2 int;
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return jsonb_build_object('ok',false); end if;
  perform public.sg_bk_auto('antes_purga', true);
  select dados into d from public.painel_sg_estado where id = 'principal';
  n1 := (select count(*) from jsonb_array_elements(coalesce(d->'S'->'ocorr','[]')) x where x ? 'del' and x->'del' <> 'null'::jsonb);
  n2 := (select count(*) from jsonb_array_elements(coalesce(d->'S'->'coment','[]')) x where x ? 'del' and x->'del' <> 'null'::jsonb);
  d := jsonb_set(d, '{S,ocorr}', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(d->'S'->'ocorr','[]')) x where not (x ? 'del') or x->'del' = 'null'::jsonb),'[]'::jsonb));
  d := jsonb_set(d, '{S,coment}', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(d->'S'->'coment','[]')) x where not (x ? 'del') or x->'del' = 'null'::jsonb),'[]'::jsonb));
  d := jsonb_set(d, '{t}', to_jsonb((extract(epoch from now())*1000)::bigint));
  update public.painel_sg_estado set dados = d, atualizado_em = now() where id = 'principal';
  perform public.sg_aud(k,'purga_excluidos','ocorr '||n1||' coment '||n2);
  return jsonb_build_object('ok',true,'ocorr',n1,'coment',n2);
end $function$;

CREATE OR REPLACE FUNCTION public.sg_retencao(p_tk text, p_dias integer DEFAULT 180)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_tk); f int; a int;
begin
  if public.sg_papel_de(k) is distinct from 'admin' or p_dias is null or p_dias < 30 then return jsonb_build_object('ok',false); end if;
  perform public.sg_bk_auto('antes_retencao', true);
  delete from public.painel_sg_fotos where atualizado_em < now() - make_interval(days => p_dias); get diagnostics f = row_count;
  delete from public.painel_sg_auditoria where t < now() - interval '365 days'; get diagnostics a = row_count;
  perform public.sg_aud(k,'retencao','fotos '||f||' auditoria '||a);
  return jsonb_build_object('ok',true,'fotos',f,'auditoria',a);
end $function$;
