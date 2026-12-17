-- Painel de Serviços Gerais — Migration 7 (Fase 2, etapa B): RBAC no servidor, gestão de usuários e auditoria
--
-- Depende da migration 6 (perfil como coluna, módulos e matriz).
--
-- O que muda:
--   1. Permissão por USUÁRIO (`painel_sg_perm_usuario`): sobrescreve a matriz do perfil, só o admin edita.
--   2. `sg_ler` devolve só o que o usuário pode ver (módulos 'nenhum' saem da resposta) + o mapa `niveis`.
--      Exceção honesta: quem tem BI recebe os dados que alimentam os gráficos; a Equipe, nesse caso,
--      vai SEM nomes, matrículas e motivos (pseudônimos).
--   3. `sg_gravar` para não-admin é por módulo (só 'editar' grava; cada módulo tem sua regra de mescla);
--      tentativa de gravar em módulo 'nenhum' é recusada (devolve false) e registrada ('acesso_negado').
--   4. Fotos do checklist exigem o módulo checklist (ler = ver, gravar/apagar = editar).
--   5. Bloqueio automático da conta após 5 senhas erradas (30 min; admin desbloqueia na hora).
--      O perfil admin não é bloqueado por conta (evita negar acesso ao próprio administrador); segue valendo
--      o bloqueio por rede (8 erros / 15 min).
--   6. Auditoria: coluna `modulo`, ações padronizadas (login_ok, login_falha, usuario_bloqueado,
--      usuario_desbloqueado, senha_resetada, sessao_encerrada, permissao_alterada, usuario_criado,
--      usuario_desativado, edicao_dados, acesso_negado) e tabela IMUTÁVEL (sem UPDATE; só a retenção de
--      365 dias apaga).
--   7. Perfil `auditor`: só consulta a trilha (sg_adm_auditoria); não recebe dados do painel nem grava.
--   8. RPCs do admin: sg_adm_usuarios, sg_adm_usuario_salvar, sg_adm_permissoes, sg_adm_desbloquear,
--      sg_adm_encerrar, sg_adm_auditoria.
--
-- Idempotente. Aplicar com backup antes. Testes: supabase/tests/fase2_acesso.sql e supabase/tests/permissoes.sql.

set check_function_bodies = off;

-- 1) colunas e tabelas --------------------------------------------------------------------
alter table public.painel_sg_config
  add column if not exists falhas    integer not null default 0,
  add column if not exists ult_falha timestamptz,
  add column if not exists bloq_ate  timestamptz;

alter table public.painel_sg_auditoria add column if not exists modulo text;
create index if not exists painel_sg_auditoria_t_idx on public.painel_sg_auditoria (t desc);

create table if not exists public.painel_sg_perm_usuario (
  chave  text not null references public.painel_sg_config(chave) on delete cascade on update cascade,
  modulo text not null references public.painel_sg_modulos(modulo) on delete cascade,
  nivel  text not null check (nivel in ('nenhum','ver','editar')),
  primary key (chave, modulo)
);
alter table public.painel_sg_perm_usuario enable row level security;
revoke all on table public.painel_sg_perm_usuario from public, anon, authenticated;

-- auditoria imutável: nada é alterado; só a retenção (365 dias) apaga
create or replace function public.sg_aud_imutavel() returns trigger language plpgsql
 set search_path to 'public' as $$
begin
  if tg_op = 'DELETE' and old.t < now() - interval '365 days' then return old; end if;
  raise exception 'auditoria imutavel' using errcode = '42501';
end $$;
drop trigger if exists sg_aud_imutavel_tg on public.painel_sg_auditoria;
create trigger sg_aud_imutavel_tg before update or delete on public.painel_sg_auditoria
  for each row execute function public.sg_aud_imutavel();
revoke all on function public.sg_aud_imutavel() from public, anon, authenticated;

-- 2) auxiliares ---------------------------------------------------------------------------
-- nível efetivo do USUÁRIO no módulo: admin = tudo; 'usuarios' só admin; senão exceção do usuário, senão perfil
create or replace function public.sg_nivel_u(p_chave text, p_modulo text) returns text
 language sql stable security definer set search_path to 'public', 'extensions' as $$
  select coalesce((
    select case
      when c.papel = 'admin' then 'editar'
      when p_modulo = 'usuarios' then 'nenhum'
      else coalesce(
        (select u.nivel from public.painel_sg_perm_usuario u where u.chave = c.chave and u.modulo = p_modulo),
        (select m.nivel from public.painel_sg_permissoes m where m.papel = c.papel and m.modulo = p_modulo),
        'nenhum') end
    from public.painel_sg_config c
    where c.chave = p_chave and c.ativo and c.papel in ('admin','supervisor','operacional','visitante','auditor')), 'nenhum') $$;

create or replace function public.sg_vazio(j jsonb) returns boolean
 language sql immutable set search_path to 'public' as $$
  select j is null or j = 'null'::jsonb or j = '{}'::jsonb or j = '[]'::jsonb or j = '""'::jsonb $$;

-- lista de objetos, todos com id seguro
create or replace function public.sg_ids_ok(j jsonb) returns boolean
 language sql immutable set search_path to 'public' as $$
  select j is null or j = 'null'::jsonb or (jsonb_typeof(j) = 'array' and not exists (
    select 1 from jsonb_array_elements(j) x
    where jsonb_typeof(x) <> 'object' or coalesce(x->>'id','') !~ '^[A-Za-z0-9_-]{1,40}$')) $$;

-- Equipe sem dados pessoais (para quem só vê BI): nomes viram "Funcionário N", sem matrícula nem motivos
create or replace function public.sg_equipe_anon(e jsonb) returns jsonb
 language sql immutable set search_path to 'public' as $$
  select case when jsonb_typeof(e) <> 'object' then e else jsonb_build_object(
    'f', coalesce((select jsonb_agg(jsonb_build_object('id',x->'id','nome','Funcionário '||t.ord,'mat','','cargo',x->'cargo','turno',x->'turno',
        'escala','','setor',x->'setor','st',x->'st','de',x->'de','ate',x->'ate') order by t.ord)
        from jsonb_array_elements(case when jsonb_typeof(e->'f') = 'array' then e->'f' else '[]'::jsonb end) with ordinality t(x,ord)), '[]'::jsonb),
    'h', coalesce((select jsonb_agg(x - 'mot' - 'obs')
        from jsonb_array_elements(case when jsonb_typeof(e->'h') = 'array' then e->'h' else '[]'::jsonb end) x), '[]'::jsonb),
    'resp', coalesce(e->'resp', '{}'::jsonb), 'esc', coalesce(e->'esc', '{}'::jsonb), 'fer', coalesce(e->'fer', '{}'::jsonb)) end $$;

-- 3) auditoria com módulo -----------------------------------------------------------------
drop function if exists public.sg_aud(text, text, text);
create or replace function public.sg_aud(p_chave text, p_acao text, p_det text default null, p_modulo text default null) returns void
 language sql security definer set search_path to 'public', 'extensions' as $$
  insert into public.painel_sg_auditoria(chave,papel,acao,detalhe,ip,modulo)
  values (p_chave, public.sg_papel_de(p_chave), p_acao, left(p_det,300), public.sg_ip(), p_modulo) $$;

-- mesma ação do mesmo usuário (e módulo) só é registrada de novo após 10 min
create or replace function public.sg_aud_lim(p_chave text, p_acao text, p_modulo text default null) returns void
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
begin
  if not exists (select 1 from public.painel_sg_auditoria where chave = p_chave and acao = p_acao
                 and modulo is not distinct from p_modulo and t > now() - interval '10 minutes') then
    perform public.sg_aud(p_chave, p_acao, null, p_modulo);
  end if;
end $$;
drop function if exists public.sg_aud_lim(text, text);

-- 4) leitura: o servidor só entrega o que o usuário pode ver ---------------------------------
create or replace function public.sg_ler(p_senha text) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare v_k text := sg_chave(p_senha); v_papel text := sg_porta(p_senha); v_dados jsonb; v_nv jsonb; r record; k text; v_bi boolean;
begin
  if v_papel is null then return jsonb_build_object('ok', false); end if;
  select dados into v_dados from painel_sg_estado where id='principal';
  select coalesce(jsonb_object_agg(m.modulo, sg_nivel_u(v_k, m.modulo)), '{}'::jsonb) into v_nv from painel_sg_modulos m;
  if v_dados is not null and v_papel <> 'admin' then
    v_bi := sg_nivel_u(v_k, 'bi') <> 'nenhum';
    v_dados := jsonb_set(v_dados, '{S,ocorr}', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(v_dados->'S'->'ocorr','[]'::jsonb)) x where not (x ? 'del') or x->'del' = 'null'::jsonb),'[]'::jsonb));
    v_dados := jsonb_set(v_dados, '{S,coment}', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(v_dados->'S'->'coment','[]'::jsonb)) x where not (x ? 'del') or x->'del' = 'null'::jsonb),'[]'::jsonb));
    for r in select m.modulo, m.chaves from painel_sg_modulos m
             where cardinality(m.chaves) > 0 and sg_nivel_u(v_k, m.modulo) = 'nenhum' loop
      if v_bi and r.modulo in ('checklist','estoque','coment','almox','cartas','equip','os','resid') then continue; end if;  -- alimentam o BI
      if v_bi and r.modulo = 'equipe' then
        v_dados := jsonb_set(v_dados, '{S,equipe}', sg_equipe_anon(v_dados->'S'->'equipe'));
        continue;
      end if;
      foreach k in array r.chaves loop v_dados := v_dados #- array['S', k]; end loop;
    end loop;
  end if;
  return jsonb_build_object('ok', true, 'papel', v_papel, 'quem', sg_quem(p_senha), 'niveis', v_nv, 'dados', v_dados);
end $$;

-- 5) gravação ---------------------------------------------------------------------------
create or replace function public.sg_gravar(p_senha text, p_dados jsonb) returns boolean
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare v_k text := sg_chave(p_senha); v_papel text := sg_porta(p_senha); v_old jsonb; v_s jsonb; v_inc jsonb := p_dados->'S';
        v_itens jsonb; v_x jsonb; m record; key text; v_neg text; v_mods text[] := '{}'; v_nn numeric;
begin
  if v_papel is null then return false; end if;
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' or jsonb_typeof(p_dados->'S') is distinct from 'object' or pg_column_size(p_dados) > 12000000 then return false; end if;

  if v_papel = 'admin' then
    perform sg_bk_auto('auto'); perform sg_aud_lim(v_k, 'gravar');
    -- protege módulos: versão antiga do painel não envia a chave e apagaria os dados
    select dados into v_old from painel_sg_estado where id='principal';
    if v_old is not null then
      for key in select unnest(array['cartas','equipe','equip','dedet','event','audit','resid','almox','os','rs','fx']) loop
        if not (v_inc ? key) and (v_old->'S') ? key then p_dados := jsonb_set(p_dados, array['S',key], v_old->'S'->key); end if;
      end loop;
    end if;
    insert into painel_sg_estado(id,dados,atualizado_em) values ('principal',p_dados,now())
    on conflict (id) do update set dados=excluded.dados, atualizado_em=now();
    return true;
  end if;

  if v_papel not in ('supervisor','operacional') then return false; end if;
  select dados into v_old from painel_sg_estado where id='principal';
  if v_old is null then return false; end if;
  v_s := v_old->'S';

  -- tentativa de gravar em módulo sem acesso ('nenhum'): recusa tudo e registra
  for m in select modulo, chaves from painel_sg_modulos where cardinality(chaves) > 0 loop
    if sg_nivel_u(v_k, m.modulo) = 'nenhum' then
      foreach key in array m.chaves loop
        if not sg_vazio(v_inc->key) and (v_inc->key) is distinct from (v_s->key) then v_neg := m.modulo; end if;
      end loop;
    end if;
  end loop;
  if v_neg is not null then perform sg_aud_lim(v_k, 'acesso_negado', v_neg); return false; end if;

  -- checklist: cada dia enviado substitui o dia guardado; auditorias/vistorias por id
  if sg_nivel_u(v_k,'checklist') = 'editar' then
    if jsonb_typeof(v_inc->'dias') = 'object' then
      if exists (select 1 from jsonb_object_keys(v_inc->'dias') kk where kk !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$') then return false; end if;
      v_s := jsonb_set(v_s,'{dias}', coalesce(v_s->'dias','{}'::jsonb) || (v_inc->'dias'));
    end if;
    if not sg_ids_ok(v_inc->'audit') then return false; end if;
    if jsonb_typeof(v_inc->'audit') = 'array' then v_s := jsonb_set(v_s,'{audit}', sg_uniao_id(v_s->'audit', v_inc->'audit')); end if;
  end if;

  -- comentários e ocorrências: união por id (exclusão lógica é só do admin)
  if sg_nivel_u(v_k,'coment') = 'editar' then
    if not sg_ids_ok(v_inc->'ocorr') or not sg_ids_ok(v_inc->'coment') then return false; end if;
    if jsonb_typeof(v_inc->'ocorr') = 'array' then v_s := jsonb_set(v_s,'{ocorr}', sg_uniao_id(v_s->'ocorr', v_inc->'ocorr')); end if;
    if jsonb_typeof(v_inc->'coment') = 'array' then v_s := jsonb_set(v_s,'{coment}', sg_uniao_id(v_s->'coment', v_inc->'coment')); end if;
  end if;

  -- estoque dos DMLs: só a quantidade atual dos itens que já existem + movimentações e log
  if sg_nivel_u(v_k,'estoque') = 'editar' then
    select coalesce(jsonb_agg(
        coalesce((select o || jsonb_build_object('atual', n->'atual') from jsonb_array_elements(case when jsonb_typeof(v_inc->'itens')='array' then v_inc->'itens' else '[]'::jsonb end) n where n->>'id' = o->>'id' and (n->'atual') is not null limit 1), o)
        order by ord), '[]'::jsonb)
      into v_itens from jsonb_array_elements(coalesce(v_s->'itens','[]'::jsonb)) with ordinality t(o,ord);
    v_s := jsonb_set(v_s,'{itens}', v_itens);
    v_s := jsonb_set(v_s,'{mov}', coalesce((select jsonb_agg(x order by (x->>'t')::numeric) from (select distinct on (x->>'t', x->>'id') x from jsonb_array_elements(coalesce(v_s->'mov','[]'::jsonb) || case when jsonb_typeof(v_inc->'mov')='array' then v_inc->'mov' else '[]'::jsonb end) x order by x->>'t', x->>'id') q(x)),'[]'::jsonb));
    v_s := jsonb_set(v_s,'{log}', coalesce((select jsonb_agg(x order by (x->>'t')::numeric desc) from (select x from (select distinct on (x->>'t', x->>'texto') x from jsonb_array_elements(coalesce(v_s->'log','[]'::jsonb) || case when jsonb_typeof(v_inc->'log')='array' then v_inc->'log' else '[]'::jsonb end) x order by x->>'t', x->>'texto') d(x) order by (x->>'t')::numeric desc limit 40) l(x)),'[]'::jsonb));
  end if;

  -- resíduos: pesagens/coletas (rs.l) por id
  if sg_nivel_u(v_k,'resid') = 'editar' and jsonb_typeof(v_inc->'rs') = 'object' then
    if not sg_ids_ok(v_inc->'rs'->'l') then return false; end if;
    v_s := jsonb_set(v_s,'{rs}', coalesce(case when jsonb_typeof(v_s->'rs')='object' then v_s->'rs' end,'{}'::jsonb)
             || jsonb_build_object('l', sg_uniao_id(v_s->'rs'->'l', v_inc->'rs'->'l')));
  end if;

  -- eventos e apoio: por id
  if sg_nivel_u(v_k,'event') = 'editar' and jsonb_typeof(v_inc->'event') = 'array' then
    if not sg_ids_ok(v_inc->'event') then return false; end if;
    v_s := jsonb_set(v_s,'{event}', sg_uniao_id(v_s->'event', v_inc->'event'));
  end if;

  -- preventivas e OS: l e rem por id; n = maior contador
  if sg_nivel_u(v_k,'os') = 'editar' and jsonb_typeof(v_inc->'os') = 'object' then
    if not sg_ids_ok(v_inc->'os'->'l') or not sg_ids_ok(v_inc->'os'->'rem') then return false; end if;
    v_nn := greatest(coalesce((v_s->'os'->>'n')::numeric,0), coalesce((v_inc->'os'->>'n')::numeric,0));
    v_s := jsonb_set(v_s,'{os}', coalesce(case when jsonb_typeof(v_s->'os')='object' then v_s->'os' end,'{}'::jsonb)
             || jsonb_build_object('l', sg_uniao_id(v_s->'os'->'l', v_inc->'os'->'l'), 'rem', sg_uniao_id(v_s->'os'->'rem', v_inc->'os'->'rem'), 'n', v_nn));
  end if;

  -- equipamentos: só o estado (defeito/manutenção) de equipamentos que já existem
  if sg_nivel_u(v_k,'equip') = 'editar' and jsonb_typeof(v_inc->'equip') = 'array' and jsonb_typeof(v_s->'equip') = 'array' then
    select coalesce(jsonb_agg(
        coalesce((select o || jsonb_strip_nulls(jsonb_build_object('est', case when length(coalesce(n->>'est','')) between 1 and 20 then n->>'est' end,
                                                                  'est0', case when length(coalesce(n->>'est0','')) between 1 and 20 then n->>'est0' end))
                  from jsonb_array_elements(v_inc->'equip') n where n->>'id' = o->>'id' limit 1), o) order by ord), '[]'::jsonb)
      into v_x from jsonb_array_elements(v_s->'equip') with ordinality t(o,ord);
    v_s := jsonb_set(v_s,'{equip}', v_x);
  end if;

  -- almoxarifado: só requisições/entradas (aj); posição geral (importação) é do admin
  if sg_nivel_u(v_k,'almox') = 'editar' and jsonb_typeof(v_inc->'almox') = 'object' and jsonb_typeof(v_s->'almox') = 'object'
     and jsonb_typeof(v_inc->'almox'->'aj') = 'array' then
    v_s := jsonb_set(v_s,'{almox,aj}', coalesce((select jsonb_agg(x order by (x->>'t')::numeric) from (
        select distinct on (x->>'t', x->>'cod') x from jsonb_array_elements(coalesce(v_s->'almox'->'aj','[]'::jsonb) || (v_inc->'almox'->'aj')) x
        where jsonb_typeof(x) = 'object' and (x->>'t') ~ '^[0-9]{10,14}$' order by x->>'t', x->>'cod') q(x)), '[]'::jsonb));
  end if;

  -- equipe: chamada e escala do dia (situação de quem já existe + histórico); sem incluir/desligar pessoas
  if sg_nivel_u(v_k,'equipe') = 'editar' and jsonb_typeof(v_inc->'equipe') = 'object' and jsonb_typeof(v_s->'equipe') = 'object' then
    if jsonb_typeof(v_inc->'equipe'->'f') = 'array' and jsonb_typeof(v_s->'equipe'->'f') = 'array' then
      select coalesce(jsonb_agg(
          coalesce((select o || jsonb_strip_nulls(jsonb_build_object('st', n->'st','de', n->'de','ate', n->'ate','mot', n->'mot','cob', n->'cob'))
                    from jsonb_array_elements(v_inc->'equipe'->'f') n where n->>'id' = o->>'id' limit 1), o) order by ord), '[]'::jsonb)
        into v_x from jsonb_array_elements(v_s->'equipe'->'f') with ordinality t(o,ord);
      v_s := jsonb_set(v_s,'{equipe,f}', v_x);
    end if;
    if jsonb_typeof(v_inc->'equipe'->'h') = 'array' and jsonb_array_length(v_inc->'equipe'->'h') <= 30000
       and not exists (select 1 from jsonb_array_elements(v_inc->'equipe'->'h') x where jsonb_typeof(x) <> 'object') then
      v_s := jsonb_set(v_s,'{equipe,h}', v_inc->'equipe'->'h');
    end if;
  end if;
  -- cartas, processos, BI, visão: somente leitura para não-admin

  -- auditoria por módulo realmente alterado
  for m in select modulo, chaves from painel_sg_modulos where cardinality(chaves) > 0 loop
    foreach key in array m.chaves loop
      if (v_s->key) is distinct from (v_old->'S'->key) then v_mods := array_append(v_mods, m.modulo); exit; end if;
    end loop;
  end loop;
  foreach key in array v_mods loop perform sg_aud_lim(v_k, 'edicao_dados', key); end loop;

  update painel_sg_estado set dados = jsonb_set(jsonb_set(v_old,'{S}',v_s),'{t}', coalesce(p_dados->'t', to_jsonb((extract(epoch from now())*1000)::bigint))), atualizado_em = now() where id='principal';
  return true;
end $$;

-- 6) fotos do checklist: dependem do módulo checklist ---------------------------------------------
create or replace function public.sg_foto_gravar(p_senha text, p_dia text, p_amb text, p_k integer, p_data text) returns boolean
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare v_k text := sg_chave(p_senha);
begin
  if v_k is null then return false; end if;
  if sg_nivel_u(v_k,'checklist') <> 'editar' then perform sg_aud_lim(v_k,'acesso_negado','checklist'); return false; end if;
  if p_dia is null or p_dia !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or p_amb is null or length(p_amb) > 60 or p_k is null or p_k < 0 or p_k > 20 then return false; end if;
  if p_data is null or length(p_data) > 1500000 or p_data !~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$' then return false; end if;
  if (select count(*) from painel_sg_fotos) > 20000 then return false; end if;
  insert into painel_sg_fotos(dia,amb,k,data) values (p_dia,p_amb,p_k,p_data)
  on conflict (dia,amb,k) do update set data=excluded.data, atualizado_em=now();
  return true;
end $$;

create or replace function public.sg_foto_apagar(p_senha text, p_dia text, p_amb text, p_de integer) returns boolean
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare v_k text := sg_chave(p_senha);
begin
  if v_k is null then return false; end if;
  if sg_nivel_u(v_k,'checklist') <> 'editar' then perform sg_aud_lim(v_k,'acesso_negado','checklist'); return false; end if;
  if p_dia is null or p_dia !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or p_amb is null or length(p_amb) > 60 or p_de is null or p_de < 0 or p_de > 100 then return false; end if;
  delete from painel_sg_fotos where dia=p_dia and amb=p_amb and k>=p_de;
  return true;
end $$;

create or replace function public.sg_foto_ler(p_senha text, p_dia text, p_amb text, p_k integer) returns text
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare v_k text := sg_chave(p_senha);
begin
  if v_k is null then return null; end if;
  if sg_nivel_u(v_k,'checklist') = 'nenhum' then perform sg_aud_lim(v_k,'acesso_negado','checklist'); return null; end if;
  return (select data from painel_sg_fotos where dia=p_dia and amb=p_amb and k=p_k);
end $$;

-- 7) login com bloqueio da conta e ação login_ok -----------------------------------------------
create or replace function public.sg_login(p_usuario text, p_senha text, p_codigo text default null) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare c public.painel_sg_config%rowtype; u text := lower(btrim(coalesce(p_usuario,''))); cod text := regexp_replace(coalesce(p_codigo,''),'\s','','g'); st bigint := floor(extract(epoch from now())/30); i int; okc boolean := false; tk text; achou boolean; nf int;
begin
  if public.sg_trava() then return jsonb_build_object('ok',false,'erro','bloqueado'); end if;
  if p_senha is null or length(p_senha) > 128 or length(u) > 40 then perform public.sg_falha(); return jsonb_build_object('ok',false,'erro','credenciais'); end if;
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

-- 8) ações existentes com os nomes padronizados ---------------------------------------------------
create or replace function public.sg_usuarios(p_tk text) returns jsonb
 language plpgsql stable security definer set search_path to 'public', 'extensions' as $$
begin
  if public.sg_papel(p_tk) is distinct from 'admin' then return null; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('chave',c.chave,'usuario',c.usuario,'papel',public.sg_papel_de(c.chave),'ativo',c.ativo,'trocar',c.trocar,'mfa',c.mfa_ok,
    'ultimo',(select max(t) from public.painel_sg_auditoria a where a.chave = c.chave and a.acao in ('login','login_ok'))) order by c.usuario),'[]'::jsonb) from public.painel_sg_config c);
end $$;

create or replace function public.sg_usuario_status(p_tk text, p_chave text, p_ativo boolean) returns boolean
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk);
begin
  if public.sg_papel_de(k) is distinct from 'admin' or p_chave is null or p_chave = k or p_ativo is null then return false; end if;
  if not p_ativo and public.sg_papel_de(p_chave) = 'admin' and (select count(*) from public.painel_sg_config where ativo and papel = 'admin' and chave <> p_chave) < 1 then return false; end if;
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
  if public.sg_papel_de(k) is distinct from 'admin' or (public.sg_papel_de(p_chave) is null and p_chave <> 'entrada') or p_chave = k or not exists (select 1 from public.painel_sg_config where chave = p_chave) then return jsonb_build_object('ok',false); end if;
  t := encode(gen_random_bytes(5),'hex') || 'x' || floor(random()*90+10)::int;
  update public.painel_sg_config set hash = crypt(t, gen_salt('bf',8)), trocar = true, ativo = true, falhas = 0, ult_falha = null, bloq_ate = null where chave = p_chave;
  delete from public.painel_sg_sessoes where chave = p_chave;
  perform public.sg_aud(k,'senha_resetada',p_chave,'usuarios');
  return jsonb_build_object('ok',true,'temp',t);
end $$;

create or replace function public.sg_usuario_criar(p_tk text, p_usuario text) returns jsonb
 language sql security definer set search_path to 'public', 'extensions' as $$
  select public.sg_adm_usuario_salvar(p_tk, null, p_usuario, 'visitante', null) $$;

-- 9) RPCs do administrador -----------------------------------------------------------------------
create or replace function public.sg_adm_usuarios(p_tk text) returns jsonb
 language plpgsql stable security definer set search_path to 'public', 'extensions' as $$
begin
  if public.sg_papel(p_tk) is distinct from 'admin' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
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

-- cria (p_chave nulo) ou altera o perfil de um usuário; senha temporária de uso único na criação
create or replace function public.sg_adm_usuario_salvar(p_tk text, p_chave text, p_usuario text, p_papel text, p_quem text default null) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); u text := lower(btrim(coalesce(p_usuario,''))); t text; nk text; antes text;
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  if p_papel is null or p_papel not in ('admin','supervisor','operacional','visitante','auditor') then return jsonb_build_object('ok',false,'erro','perfil'); end if;
  if coalesce(p_chave,'') = '' then
    if u !~ '^[a-z0-9._-]{3,20}$' or u in ('entrada','root') then return jsonb_build_object('ok',false,'erro','nome'); end if;
    if exists (select 1 from public.painel_sg_config where lower(usuario) = u) then return jsonb_build_object('ok',false,'erro','existe'); end if;
    if (select count(*) from public.painel_sg_config) >= 80 then return jsonb_build_object('ok',false,'erro','limite'); end if;
    if p_papel = 'supervisor' and coalesce(p_quem,'') ~ '^e[0-9]{1,3}$' then nk := 'sup_' || p_quem;
    elsif p_papel = 'visitante' then nk := 'vis_' || u;
    elsif p_papel = 'auditor' then nk := 'aud_' || u;
    else nk := 'u_' || u; end if;
    if exists (select 1 from public.painel_sg_config where chave = nk) then return jsonb_build_object('ok',false,'erro','existe'); end if;
    t := encode(gen_random_bytes(5),'hex') || 'x' || floor(random()*90+10)::int;
    insert into public.painel_sg_config(chave,hash,usuario,trocar,ativo,papel) values (nk, crypt(t, gen_salt('bf',8)), u, true, true, p_papel);
    perform public.sg_aud(k,'usuario_criado',u || ' (' || p_papel || ')','usuarios');
    return jsonb_build_object('ok',true,'chave',nk,'usuario',u,'temp',t);
  end if;
  select papel into antes from public.painel_sg_config where chave = p_chave and chave <> 'entrada';
  if not found or p_chave = k then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  if antes = 'admin' and p_papel <> 'admin' and (select count(*) from public.painel_sg_config where ativo and papel = 'admin' and chave <> p_chave) < 1 then return jsonb_build_object('ok',false,'erro','ultimo_admin'); end if;
  if antes is distinct from p_papel then
    update public.painel_sg_config set papel = p_papel where chave = p_chave;
    delete from public.painel_sg_sessoes where chave = p_chave;
    perform public.sg_aud(k,'permissao_alterada', p_chave || ': perfil ' || coalesce(antes,'?') || ' -> ' || p_papel,'usuarios');
  end if;
  return jsonb_build_object('ok',true,'chave',p_chave);
end $$;

-- exceções de permissão de UM usuário: {"modulo":"nenhum|ver|editar" | null (volta ao padrão do perfil)}
create or replace function public.sg_adm_permissoes(p_tk text, p_chave text, p_perm jsonb) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); e record; d text := ''; antes text;
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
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
  if public.sg_papel_de(k) is distinct from 'admin' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  update public.painel_sg_config set falhas = 0, ult_falha = null, bloq_ate = null where chave = p_chave and chave <> 'entrada';
  if not found then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  perform public.sg_aud(k,'usuario_desbloqueado',p_chave,'usuarios');
  return jsonb_build_object('ok',true);
end $$;

create or replace function public.sg_adm_encerrar(p_tk text, p_chave text) returns jsonb
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); n int;
begin
  if public.sg_papel_de(k) is distinct from 'admin' then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  if p_chave is null or p_chave = k or not exists (select 1 from public.painel_sg_config where chave = p_chave) then return jsonb_build_object('ok',false,'erro','alvo'); end if;
  delete from public.painel_sg_sessoes where chave = p_chave; get diagnostics n = row_count;
  perform public.sg_aud(k,'sessao_encerrada',p_chave || ' (' || n || ' sessão)','usuarios');
  return jsonb_build_object('ok',true,'n',n);
end $$;

-- trilha de auditoria com filtros (usuário, ação, módulo, período AAAA-MM-DD) e resumo; admin e auditor (somente leitura)
create or replace function public.sg_adm_auditoria(p_tk text, p_usuario text default null, p_acao text default null, p_modulo text default null,
                                                   p_de text default null, p_ate text default null, p_n integer default 500) returns jsonb
 language plpgsql stable security definer set search_path to 'public', 'extensions' as $$
declare d0 timestamptz; d1 timestamptz; u text := lower(btrim(coalesce(p_usuario,'')));
begin
  if public.sg_papel(p_tk) not in ('admin','auditor') or public.sg_papel(p_tk) is null then return jsonb_build_object('ok',false,'erro','permissao'); end if;
  if coalesce(p_de,'') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then d0 := (p_de || ' 00:00:00-03')::timestamptz; end if;
  if coalesce(p_ate,'') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then d1 := (p_ate || ' 23:59:59.999-03')::timestamptz; end if;
  return (with f as (
      select a.id, a.t, a.chave, c.usuario, a.papel, a.acao, a.modulo, a.detalhe, a.ip
      from public.painel_sg_auditoria a left join public.painel_sg_config c on c.chave = a.chave
      where (u = '' or lower(coalesce(c.usuario,a.chave,'')) = u or lower(coalesce(a.chave,'')) = u)
        and (coalesce(p_acao,'') = '' or a.acao = p_acao)
        and (coalesce(p_modulo,'') = '' or a.modulo = p_modulo)
        and (d0 is null or a.t >= d0) and (d1 is null or a.t <= d1))
    select jsonb_build_object('ok',true,
      'total',(select count(*) from f),
      'resumo',jsonb_build_object(
         'por_acao',(select coalesce(jsonb_object_agg(acao,n),'{}'::jsonb) from (select acao, count(*) n from f group by acao) z),
         'por_usuario',(select coalesce(jsonb_object_agg(us,n),'{}'::jsonb) from (select coalesce(usuario,chave,'?') us, count(*) n from f group by 1 order by 2 desc limit 15) z)),
      'linhas',(select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc),'[]'::jsonb) from (select * from f order by id desc limit least(greatest(coalesce(p_n,500),1),2000)) x)));
end $$;

-- 10) permissões: só as RPCs do navegador ficam abertas ---------------------------------------------
revoke all on function
  public.sg_nivel_u(text,text), public.sg_vazio(jsonb), public.sg_ids_ok(jsonb), public.sg_equipe_anon(jsonb),
  public.sg_aud(text,text,text,text), public.sg_aud_lim(text,text,text)
from public, anon, authenticated;

revoke all on function
  public.sg_adm_usuarios(text), public.sg_adm_usuario_salvar(text,text,text,text,text), public.sg_adm_permissoes(text,text,jsonb),
  public.sg_adm_desbloquear(text,text), public.sg_adm_encerrar(text,text),
  public.sg_adm_auditoria(text,text,text,text,text,text,integer)
from public, anon, authenticated;
grant execute on function
  public.sg_adm_usuarios(text), public.sg_adm_usuario_salvar(text,text,text,text,text), public.sg_adm_permissoes(text,text,jsonb),
  public.sg_adm_desbloquear(text,text), public.sg_adm_encerrar(text,text),
  public.sg_adm_auditoria(text,text,text,text,text,text,integer)
to anon;

-- funções redefinidas acima mantêm o EXECUTE de anon (create or replace preserva), exceto as recriadas:
grant execute on function public.sg_usuario_criar(text,text) to anon;
