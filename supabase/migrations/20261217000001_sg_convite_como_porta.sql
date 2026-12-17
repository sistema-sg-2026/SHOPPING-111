-- Painel de Serviços Gerais — Migration 9 (Fase 2, etapa D): o código do convite é a senha da porta de cadastro
--
-- Decisão do responsável (17/12/2026): o auditor informa uma identificação curta (nome breve) e gera o código.
-- A pessoa entra na tela de login com usuário = identificação e senha = código; o sistema abre a criação do
-- próprio usuário e da própria senha. Não depende mais da senha compartilhada da conta `entrada`
-- (que continua valendo para o cadastro de visitante sem convite).
--   * sg_login: identificação + código de convite pendente => {ok, cadastro, convite}.
--   * sg_cadastrar: aceita a porta do convite (p_eu = identificação, p_es = código) além da conta de entrada.
-- O convite continua de uso único, expira em 7 dias, só o hash do código fica no banco.
-- Idempotente. Aplicar depois da migration 8.

set check_function_bodies = off;

create or replace function public.sg_login(p_usuario text, p_senha text, p_codigo text default null) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare cv0 public.painel_sg_convites%rowtype; c public.painel_sg_config%rowtype; u text := lower(btrim(coalesce(p_usuario,''))); cod text := regexp_replace(coalesce(p_codigo,''),'\s','','g'); st bigint := floor(extract(epoch from now())/30); i int; okc boolean := false; tk text; achou boolean; nf int;
begin
  if public.sg_trava() then return jsonb_build_object('ok',false,'erro','bloqueado'); end if;
  if p_senha is null or length(p_senha) > 128 or length(u) > 40 then perform public.sg_falha(); return jsonb_build_object('ok',false,'erro','credenciais'); end if;
  -- porta do convite: usuário = identificação escolhida pelo auditor, senha = código do convite
  if u <> '' then
    select * into cv0 from public.painel_sg_convites
     where lower(btrim(obs)) = u and codigo_hash = encode(digest(upper(regexp_replace(p_senha,'[^A-Za-z0-9]','','g')),'sha256'),'hex')
       and usado_em is null and not cancelado and expira > now();
    if found then
      delete from public.painel_sg_falhas where chave = public.sg_ip();
      return jsonb_build_object('ok',true,'cadastro',true,'convite',true,'sugestao',u);
    end if;
  end if;
  select * into c from public.painel_sg_config where lower(usuario) = u; achou := found;
  if not achou then perform crypt(p_senha, gen_salt('bf',8)); end if;
  if achou and c.bloq_ate is not null and c.bloq_ate > now() and c.papel is distinct from 'admin' then
    perform public.sg_falha(); perform public.sg_aud_lim(c.chave,'login_falha','conta bloqueada');
    return jsonb_build_object('ok',false,'erro','conta_bloqueada');
  end if;
  if not achou or not c.ativo or c.hash <> crypt(lower(btrim(p_senha)), c.hash) then
    perform public.sg_falha(); perform public.sg_aud(case when achou then c.chave end,'login_falha','usuario '||left(regexp_replace(u,'[^a-z0-9._-]','?','g'),40));
    if achou and c.papel in ('supervisor','operacional','visitante','auditor') then
      nf := case when c.ult_falha is not null and c.ult_falha > now() - interval '30 minutes' then c.falhas + 1 else 1 end;
      update public.painel_sg_config set falhas = nf, ult_falha = now(), bloq_ate = case when nf >= 5 then now() + interval '30 minutes' else bloq_ate end where chave = c.chave;
      if nf = 5 then perform public.sg_aud(c.chave,'usuario_bloqueado','5 senhas erradas (30 min)','usuarios'); end if;
    end if;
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
  update public.painel_sg_config set falhas = 0, ult_falha = null, bloq_ate = null where chave = c.chave;
  delete from public.painel_sg_falhas where chave = public.sg_ip();
  delete from public.painel_sg_sessoes where expira < now() or ult < now() - interval '14 days';
  delete from public.painel_sg_sessoes where chave = c.chave and token_hash not in (select token_hash from public.painel_sg_sessoes where chave = c.chave order by criado desc limit 9);
  tk := 'tk_' || encode(gen_random_bytes(24),'hex');
  insert into public.painel_sg_sessoes(token_hash,chave,expira) values (encode(digest(tk,'sha256'),'hex'), c.chave, now() + interval '30 days');
  perform public.sg_aud(c.chave,'login_ok', case when c.trocar then 'senha temporaria' end);
  return jsonb_build_object('ok',true,'token',tk,'chave',c.chave,'usuario',c.usuario,'papel',public.sg_papel_de(c.chave),'quem',case when c.chave like 'sup\_e%' then substr(c.chave,5) end,'trocar',c.trocar,'mfa_ok',c.mfa_ok,'mfa_pendente',false);
end $$;

create or replace function public.sg_cadastrar(p_eu text, p_es text, p_usuario text, p_senha text, p_codigo text default null) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare e public.painel_sg_config%rowtype; u text := lower(btrim(coalesce(p_usuario,''))); n text := lower(btrim(coalesce(p_senha,''))); achou boolean;
        cv public.painel_sg_convites%rowtype; cv0 public.painel_sg_convites%rowtype; cin text := upper(regexp_replace(coalesce(p_es,''),'[^A-Za-z0-9]','','g')); via boolean := false; cod text := upper(regexp_replace(coalesce(p_codigo,''),'[^A-Za-z0-9]','','g')); nk text; v_papel text := 'visitante'; pe record;
begin
  if public.sg_trava() then return jsonb_build_object('ok',false,'erro','bloqueado'); end if;
  -- porta do convite (identificação + código) ou, como antes, a conta de entrada
  if length(coalesce(p_es,'')) <= 128 and btrim(coalesce(p_eu,'')) <> '' then
    select * into cv0 from public.painel_sg_convites
     where lower(btrim(obs)) = lower(btrim(p_eu)) and codigo_hash = encode(digest(cin,'sha256'),'hex')
       and usado_em is null and not cancelado and expira > now();
    via := found;
  end if;
  if via then
    cod := cin;
  else
    select * into e from public.painel_sg_config where chave = 'entrada' and lower(usuario) = lower(btrim(coalesce(p_eu,''))); achou := found;
    if not achou then perform crypt(coalesce(p_es,''), gen_salt('bf',8)); end if;
    if not achou or not e.ativo or length(coalesce(p_es,'')) > 128 or e.hash <> crypt(lower(btrim(coalesce(p_es,''))), e.hash) then
      perform public.sg_falha(); return jsonb_build_object('ok',false,'erro','entrada');
    end if;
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

revoke all on function public.sg_cadastrar(text,text,text,text,text) from public, anon, authenticated;
grant execute on function public.sg_cadastrar(text,text,text,text,text) to anon;
revoke all on function public.sg_login(text,text,text) from public, anon, authenticated;
grant execute on function public.sg_login(text,text,text) to anon;
