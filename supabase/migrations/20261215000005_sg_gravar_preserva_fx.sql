-- Painel de Serviços Gerais — Migration 5: guarda também o módulo "Fluxos Operacionais" (chave `fx`)
-- Igual à sg_gravar da migration 3, apenas com `fx` na lista de módulos preservados quando um
-- cliente administrador desatualizado grava sem essa chave (evita apagar chamados e configurações).
-- Os grants da migration 4 continuam valendo (CREATE OR REPLACE mantém as permissões).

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
      for v_k in select unnest(array['cartas','equipe','equip','dedet','event','audit','resid','almox','os','rs','fx']) loop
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
