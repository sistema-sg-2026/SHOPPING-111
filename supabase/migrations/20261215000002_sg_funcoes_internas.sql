-- Painel de Serviços Gerais — Migration 2/4: funções INTERNAS
-- Funções auxiliares chamadas só por outras funções (sem EXECUTE para anon/authenticated;
-- ver a migration 4). Baseline do estado do banco em 15/12/2026.
--
-- Nota: a função legada `_mig_sg` (auxiliar de migração entre projetos, com token fixo)
-- existe no projeto de origem e NÃO é versionada de propósito. Ver docs/SEGURANCA.md.

set check_function_bodies = off;

-- IP do cliente (cf-connecting-ip; senão o último item de x-forwarded-for) -----
CREATE OR REPLACE FUNCTION public.sg_ip()
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare h json;
begin
  begin h := current_setting('request.headers', true)::json; exception when others then h := '{}'::json; end;
  return left(coalesce(nullif(btrim(h->>'cf-connecting-ip'),''), nullif(btrim(regexp_replace(coalesce(h->>'x-forwarded-for',''),'^.*,','')),''), 'desconhecido'), 64);
end $function$;

-- Papel a partir da chave da conta ---------------------------------------------
CREATE OR REPLACE FUNCTION public.sg_papel_de(p_chave text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select case when p_chave in ('admin','admin_b') then 'admin' when p_chave like 'sup\_e%' then 'supervisor' when p_chave = 'acesso' or p_chave like 'vis\_%' then 'visitante' end $function$;

-- Token de sessão -> chave da conta (NULL se inválido/expirado/inativo) --------
CREATE OR REPLACE FUNCTION public.sg_chave(p_tk text, p_trocar boolean DEFAULT false)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  select s.chave from public.painel_sg_sessoes s join public.painel_sg_config c on c.chave = s.chave
  where p_tk ~ '^tk_[0-9a-f]{48}$' and s.token_hash = encode(digest(p_tk,'sha256'),'hex') and s.expira > now() and s.ult > now() - interval '14 days'
    and c.ativo and (p_trocar or not c.trocar) $function$;

CREATE OR REPLACE FUNCTION public.sg_papel(p_cred text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  select public.sg_papel_de(public.sg_chave(p_cred)) $function$;

CREATE OR REPLACE FUNCTION public.sg_quem(p_cred text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  select case when public.sg_chave(p_cred) like 'sup\_e%' then substr(public.sg_chave(p_cred),5) end $function$;

CREATE OR REPLACE FUNCTION public.sg_porta(p_cred text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_chave(p_cred);
begin
  if k is null then return null; end if;
  update public.painel_sg_sessoes set ult = now() where token_hash = encode(digest(p_cred,'sha256'),'hex') and ult < now() - interval '30 seconds';
  return public.sg_papel_de(k);
end $function$;

-- Cria uma sessão nova (30 dias; no máximo 10 por conta) -------------------------
CREATE OR REPLACE FUNCTION public.sg_sessao(p_chave text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare c public.painel_sg_config%rowtype; tk text;
begin
  select * into c from public.painel_sg_config where chave = p_chave;
  delete from public.painel_sg_sessoes where expira < now() or ult < now() - interval '14 days';
  delete from public.painel_sg_sessoes where chave = c.chave and token_hash not in (select token_hash from public.painel_sg_sessoes where chave = c.chave order by criado desc limit 9);
  tk := 'tk_' || encode(gen_random_bytes(24),'hex');
  insert into public.painel_sg_sessoes(token_hash,chave,expira) values (encode(digest(tk,'sha256'),'hex'), c.chave, now() + interval '30 days');
  return jsonb_build_object('ok',true,'token',tk,'chave',c.chave,'usuario',c.usuario,'papel',public.sg_papel_de(c.chave),'quem',case when c.chave like 'sup\_e%' then substr(c.chave,5) end,'trocar',c.trocar,'mfa_ok',c.mfa_ok,'mfa_pendente',false);
end $function$;

-- Auditoria ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sg_aud(p_chave text, p_acao text, p_det text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  insert into public.painel_sg_auditoria(chave,papel,acao,detalhe,ip) values (p_chave, public.sg_papel_de(p_chave), p_acao, left(p_det,300), public.sg_ip()) $function$;

CREATE OR REPLACE FUNCTION public.sg_aud_lim(p_chave text, p_acao text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if not exists (select 1 from public.painel_sg_auditoria where chave = p_chave and acao = p_acao and t > now() - interval '10 minutes') then perform public.sg_aud(p_chave, p_acao); end if;
end $function$;

-- Rate limit por rede: 8 falhas em 15 min = bloqueio de 15 min -------------------
CREATE OR REPLACE FUNCTION public.sg_falha()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare k text := public.sg_ip(); r public.painel_sg_falhas%rowtype; nn int;
begin
  select * into r from public.painel_sg_falhas where chave = k;
  nn := case when found and r.ult > now() - interval '15 minutes' then r.n + 1 else 1 end;
  insert into public.painel_sg_falhas(chave,n,ult,ate) values (k, nn, now(), case when nn >= 8 then now() + interval '15 minutes' end)
  on conflict (chave) do update set n = excluded.n, ult = excluded.ult, ate = excluded.ate;
  delete from public.painel_sg_falhas where ult < now() - interval '1 day';
end $function$;

CREATE OR REPLACE FUNCTION public.sg_trava()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  select exists (select 1 from public.painel_sg_falhas where chave = public.sg_ip() and ate is not null and ate > now()) $function$;

-- Backup automático (no máximo 1 a cada 30 min; guarda os 60 mais recentes) --------
CREATE OR REPLACE FUNCTION public.sg_bk_auto(p_motivo text DEFAULT 'auto'::text, p_forcar boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  if p_forcar or not exists (select 1 from public.painel_sg_backups where t > now() - interval '30 minutes') then
    insert into public.painel_sg_backups(motivo,dados,fotos_n) select p_motivo, dados, (select count(*) from public.painel_sg_fotos) from public.painel_sg_estado where id='principal';
    delete from public.painel_sg_backups where id not in (select id from public.painel_sg_backups order by id desc limit 60);
  end if;
end $function$;

-- Une listas por id preservando marcas de exclusão (`del`) ------------------------
CREATE OR REPLACE FUNCTION public.sg_uniao_id(p_old jsonb, p_inc jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  with o as (select x, x->>'id' id, ord from jsonb_array_elements(coalesce(p_old,'[]'::jsonb)) with ordinality t(x,ord)),
       i as (select x, x->>'id' id from jsonb_array_elements(coalesce(p_inc,'[]'::jsonb)) x)
  select coalesce(jsonb_agg(
    case when o.id is null then (i.x - 'del')
         when i.id is null then o.x
         else (i.x - 'del') || case when o.x ? 'del' then jsonb_build_object('del', o.x->'del') else '{}'::jsonb end end
    order by o.ord nulls last, (i.x->>'t')::numeric), '[]'::jsonb)
  from o full join i on o.id = i.id;
$function$;

-- TOTP (MFA) — o código existe, mas a exigência está desligada por decisão do responsável --
CREATE OR REPLACE FUNCTION public.sg_b32(p bytea)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public', 'extensions'
AS $function$
declare a text := 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'; bits text := ''; i int; r text := '';
begin
  for i in 0..length(p)-1 loop bits := bits || (get_byte(p,i)::bit(8))::text; end loop;
  i := 1;
  while i + 4 <= length(bits) loop r := r || substr(a, (substr(bits,i,5)::bit(5))::int + 1, 1); i := i + 5; end loop;
  return r;
end $function$;

CREATE OR REPLACE FUNCTION public.sg_totp(p_key bytea, p_step bigint)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public', 'extensions'
AS $function$
declare h bytea; o int; n bigint;
begin
  h := hmac(decode(lpad(to_hex(p_step),16,'0'),'hex'), p_key, 'sha1');
  o := get_byte(h,19) & 15;
  n := ((get_byte(h,o) & 127)::bigint << 24) | (get_byte(h,o+1)::bigint << 16) | (get_byte(h,o+2)::bigint << 8) | get_byte(h,o+3)::bigint;
  return lpad((n % 1000000)::text, 6, '0');
end $function$;
