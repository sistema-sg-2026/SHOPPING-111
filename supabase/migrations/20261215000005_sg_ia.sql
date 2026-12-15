-- Painel de Serviços Gerais — Migration 5: assistente de IA
-- Cria o limite de uso e a função que entrega à Edge Function `assistente` um RESUMO
-- AGREGADO do painel (só totais; sem nomes, matrículas, senhas ou fotos).
-- A função NÃO é liberada para anon: só a Edge Function (service_role) chama.

create table if not exists public.painel_sg_ia_uso (
  id bigserial primary key,
  t timestamptz not null default now(),
  chave text not null,
  papel text
);
create index if not exists painel_sg_ia_uso_chave_t on public.painel_sg_ia_uso (chave, t desc);
alter table public.painel_sg_ia_uso enable row level security;
revoke all on table public.painel_sg_ia_uso from public, anon, authenticated;
revoke all on sequence public.painel_sg_ia_uso_id_seq from public, anon, authenticated;

create or replace function public.sg_ia_contexto(p_tk text, p_limite integer default 30)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'extensions'
as $$
declare
  k text := public.sg_chave(p_tk, false);
  v_papel text;
  S jsonb;
  hoje date := (now() at time zone 'America/Fortaleza')::date;
  n int;
  r jsonb;
begin
  if k is null then return jsonb_build_object('ok', false, 'erro', 'sessao'); end if;
  v_papel := public.sg_papel_de(k);
  select count(*) into n from public.painel_sg_ia_uso where chave = k and t > now() - interval '1 hour';
  if n >= greatest(p_limite, 1) then return jsonb_build_object('ok', false, 'erro', 'limite'); end if;
  insert into public.painel_sg_ia_uso(chave, papel) values (k, v_papel);
  delete from public.painel_sg_ia_uso where t < now() - interval '30 days';

  select dados->'S' into S from public.painel_sg_estado where id = 'principal';
  S := coalesce(S, '{}'::jsonb);

  r := jsonb_build_object(
    'data_hoje', hoje,
    'equipamentos', jsonb_build_object(
      'total', (select count(*) from jsonb_array_elements(coalesce(S->'equip','[]')) e),
      'em_manutencao', (select count(*) from jsonb_array_elements(coalesce(S->'equip','[]')) e where e->>'est' = 'manut'),
      'inativos', (select count(*) from jsonb_array_elements(coalesce(S->'equip','[]')) e where e->>'est' = 'inativo')),
    'os', jsonb_build_object(
      'abertas', (select count(*) from jsonb_array_elements(coalesce(S->'os'->'l','[]')) o where o->>'st' <> 'concl'),
      'atrasadas', (select count(*) from jsonb_array_elements(coalesce(S->'os'->'l','[]')) o where o->>'st' <> 'concl' and coalesce(o->>'prev','') ~ '^\d{4}-\d{2}-\d{2}$' and (o->>'prev')::date < hoje),
      'preventivas_proximos_7_dias', (select count(*) from jsonb_array_elements(coalesce(S->'os'->'l','[]')) o where o->>'tp' = 'prev' and o->>'st' <> 'concl' and coalesce(o->>'prev','') ~ '^\d{4}-\d{2}-\d{2}$' and (o->>'prev')::date between hoje and hoje + 7)),
    'estoque_dmls', jsonb_build_object(
      'itens', (select count(*) from jsonb_array_elements(coalesce(S->'itens','[]')) i),
      'em_falta', (select count(*) from jsonb_array_elements(coalesce(S->'itens','[]')) i where coalesce((i->>'atual')::numeric, 0) <= 0),
      'nivel_critico', (select count(*) from jsonb_array_elements(coalesce(S->'itens','[]')) i where coalesce((i->>'atual')::numeric, 0) > 0 and coalesce((i->>'atual')::numeric, 0) < 0.5 * coalesce((i->>'ideal')::numeric, 0))),
    'almoxarifado', jsonb_build_object(
      'posicao_de', S->'almox'->>'data',
      'itens', (select count(*) from jsonb_array_elements(coalesce(S->'almox'->'itens','[]')) i),
      'valor_total', (select coalesce(sum((i->>'vt')::numeric), 0) from jsonb_array_elements(coalesce(S->'almox'->'itens','[]')) i),
      'no_estoque_minimo', (select count(*) from jsonb_array_elements(coalesce(S->'almox'->'itens','[]')) i where coalesce(i->>'obs','') ilike '%mínimo%')),
    'residuos', jsonb_build_object(
      'kg_hoje', (select coalesce(sum((x->>'kg')::numeric), 0) from jsonb_array_elements(coalesce(S->'rs'->'l','[]')) x where x->>'dia' = hoje::text),
      'cacambas_criticas_ou_cheias', (select count(*) from (select distinct on (x->>'area', x->>'tp') x from jsonb_array_elements(coalesce(S->'rs'->'l','[]')) x order by x->>'area', x->>'tp', (x->>'dia') || ' ' || (x->>'hora') desc) q where q.x->>'st' in ('crit','cheia'))),
    'equipe', jsonb_build_object(
      'funcionarios_no_quadro', (select count(*) from jsonb_array_elements(coalesce(S->'equipe'->'f','[]')) f where f->>'st' <> 'desligado'),
      'com_ausencia_registrada', (select count(*) from jsonb_array_elements(coalesce(S->'equipe'->'f','[]')) f where f->>'st' in ('folga','ferias','doente','falta') and (coalesce(f->>'ate','') = '' or f->>'ate' >= hoje::text))),
    'dedetizacao', jsonb_build_object(
      'datas_importadas', (select count(*) from jsonb_array_elements(coalesce(S->'cartas'->'it','[]')) c),
      'programadas_hoje', (select count(*) from jsonb_array_elements(coalesce(S->'cartas'->'it','[]')) c where c->>'data' = hoje::text))
  );
  return jsonb_build_object('ok', true, 'papel', v_papel, 'resumo', r);
end $$;

revoke all on function public.sg_ia_contexto(text, integer) from public, anon, authenticated;
grant execute on function public.sg_ia_contexto(text, integer) to service_role;
