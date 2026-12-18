-- Migration 17 (18/12/2026): dois supervisores gravando o checklist no mesmo dia não apagam mais o registro um do outro.
-- Antes: o dia enviado SUBSTITUÍA o dia guardado (a cópia atrasada de um celular apagava o que o outro acabara de salvar).
-- Agora: o dia é mesclado por LOCAL (ambiente): vale o registro mais recente (campo data); local ausente no envio mantém o do servidor.
-- "Limpar registro" propaga por um registro 'pendente' com data (tombstone) que o painel passou a enviar.
set check_function_bodies = off;

create or replace function public.sg_ts(j jsonb) returns numeric language sql immutable set search_path to 'public' as $$
  select case when (j->>'data') ~ '^[0-9]{1,16}(\.[0-9]+)?$' then (j->>'data')::numeric else 0 end $$;

create or replace function public.sg_mescla_dia(o jsonb, n jsonb) returns jsonb language sql immutable set search_path to 'public' as $$
  select coalesce(jsonb_object_agg(k,
    case when jsonb_typeof(o->k) is distinct from 'object' then n->k
         when jsonb_typeof(n->k) is distinct from 'object' then o->k
         when public.sg_ts(n->k) >= public.sg_ts(o->k) then n->k else o->k end), '{}'::jsonb)
  from (select jsonb_object_keys(case when jsonb_typeof(o)='object' then o else '{}'::jsonb end) k
        union select jsonb_object_keys(case when jsonb_typeof(n)='object' then n else '{}'::jsonb end)) x $$;
revoke all on function public.sg_ts(jsonb), public.sg_mescla_dia(jsonb,jsonb) from public, anon, authenticated;

do $$ declare d text; velho text := $v$v_s := jsonb_set(v_s,'{dias}', coalesce(v_s->'dias','{}'::jsonb) || (v_inc->'dias'));$v$;
  novo text := $n$v_s := jsonb_set(v_s,'{dias}', coalesce(v_s->'dias','{}'::jsonb) || coalesce((select jsonb_object_agg(e.key, public.sg_mescla_dia(v_s->'dias'->e.key, e.value)) from jsonb_each(v_inc->'dias') e), '{}'::jsonb));$n$;
begin
  d := pg_get_functiondef('public.sg_gravar(text,jsonb)'::regprocedure);
  if position(velho in d) = 0 then raise exception 'trecho de dias nao encontrado em sg_gravar'; end if;
  execute replace(d, velho, novo);
end $$;
