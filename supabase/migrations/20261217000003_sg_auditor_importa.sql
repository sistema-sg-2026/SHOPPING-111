-- Migration 11 (17/12/2026): importações de arquivos pelo AUDITOR e pelo ADMINISTRADOR.
-- Decisão do responsável: ambos importam planilhas (almoxarifado, cartas, escala da equipe).
-- O auditor passa a gravar o estado como o admin (com backup automático e proteção de módulos);
-- a gestão de usuários continua exclusiva do auditor. Idempotente.
set check_function_bodies = off;

create or replace function public.sg_gravar(p_senha text, p_dados jsonb) returns boolean
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare v_k text := sg_chave(p_senha); v_papel text := sg_porta(p_senha); v_old jsonb; v_s jsonb; v_inc jsonb := p_dados->'S';
        v_itens jsonb; v_x jsonb; m record; key text; v_neg text; v_mods text[] := '{}'; v_nn numeric;
begin
  if v_papel is null then return false; end if;
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' or jsonb_typeof(p_dados->'S') is distinct from 'object' or pg_column_size(p_dados) > 12000000 then return false; end if;

  if v_papel in ('admin','auditor') then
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

-- nível efetivo: auditor edita os módulos de dados (importação) além de gerir usuários
create or replace function public.sg_nivel_u(p_chave text, p_modulo text) returns text
 language sql stable security definer set search_path to 'public', 'extensions' as $$
  select coalesce((
    select case
      when c.papel = 'admin'   then case when p_modulo = 'usuarios' then 'nenhum' else 'editar' end
      when c.papel = 'auditor' then 'editar'
      else coalesce(
        (select u.nivel from public.painel_sg_perm_usuario u where u.chave = c.chave and u.modulo = p_modulo),
        (select m.nivel from public.painel_sg_permissoes m where m.papel = c.papel and m.modulo = p_modulo),
        'nenhum') end
    from public.painel_sg_config c
    where c.chave = p_chave and c.ativo and c.papel in ('admin','supervisor','operacional','visitante','auditor')), 'nenhum') $$;

update public.painel_sg_permissoes set nivel = 'editar' where papel = 'auditor';
