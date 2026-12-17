-- Painel de Serviços Gerais — Migration 6 (Fase 2, etapa A): perfis e permissão por módulo
--
-- O que muda:
--   1. O perfil passa a ser uma COLUNA da conta (`painel_sg_config.papel`), não mais deduzido do
--      texto da chave. Perfis: admin, gestor, supervisor, operador, visitante (+ 'entrada', que não
--      é um perfil: só leva ao cadastro).
--   2. Matriz de permissão por módulo (`painel_sg_permissoes`): nenhum | ver | editar.
--   3. `sg_ler` deixa de entregar a TODOS os perfis o estado inteiro: módulos com nível 'nenhum'
--      para o perfil são removidos da resposta NO SERVIDOR (esconder botão na tela não protege dado).
--
-- O que NÃO muda: contas, senhas, sessões, tabelas fechadas (RLS ligado, sem policy). Perfis
-- existentes mantêm o comportamento de hoje, exceto o ajuste de LGPD descrito abaixo.
--
-- AJUSTE DE LGPD (decisão a confirmar): visitante passa a NÃO receber o módulo `equipe`
-- (nomes, matrículas, faltas e atestados). Hoje ele recebia. Para voltar ao comportamento
-- anterior: update painel_sg_permissoes set nivel='ver' where papel='visitante' and modulo='equipe';
--
-- Aplicar com backup antes. Testes: supabase/tests/fase2_acesso.sql e supabase/tests/permissoes.sql.

set check_function_bodies = off;

-- 1) perfil como coluna -----------------------------------------------------------------
alter table public.painel_sg_config add column if not exists papel text;

update public.painel_sg_config set papel = case
    when chave in ('admin','admin_b') then 'admin'
    when chave like 'sup\_e%'         then 'supervisor'
    when chave = 'acesso' or chave like 'vis\_%' then 'visitante'
    when chave = 'entrada'            then 'entrada'
  end
where papel is null;

alter table public.painel_sg_config
  drop constraint if exists painel_sg_config_papel_chk,
  add  constraint painel_sg_config_papel_chk
       check (papel is null or papel in ('admin','gestor','supervisor','operador','visitante','entrada'));

-- 2) módulos e matriz de permissão ---------------------------------------------------------
-- `chaves` = chaves do estado (S) que pertencem ao módulo e que o servidor pode retirar da leitura.
create table if not exists public.painel_sg_modulos (
  modulo text primary key,
  nome   text not null,
  chaves text[] not null default '{}'
);

create table if not exists public.painel_sg_permissoes (
  papel  text not null check (papel in ('admin','gestor','supervisor','operador','visitante')),
  modulo text not null references public.painel_sg_modulos(modulo) on delete cascade,
  nivel  text not null check (nivel in ('nenhum','ver','editar')),
  primary key (papel, modulo)
);

alter table public.painel_sg_modulos    enable row level security;
alter table public.painel_sg_permissoes enable row level security;
revoke all on table public.painel_sg_modulos, public.painel_sg_permissoes from public, anon, authenticated;

insert into public.painel_sg_modulos(modulo, nome, chaves) values
  ('checklist',   'Checklist de limpeza',            '{}'),
  ('estoque',     'Estoque dos DMLs',                '{}'),
  ('comentarios', 'Ocorrências e comentários',       '{}'),
  ('bi',          'BI / Painel geral',               '{}'),
  ('almox',       'Almoxarifado',                    '{almox}'),
  ('equip',       'Equipamentos',                    '{equip}'),
  ('os',          'Preventivas e OS',                '{os}'),
  ('resid',       'Gestão de resíduos',              '{rs,resid}'),
  ('event',       'Eventos e apoio operacional',     '{event}'),
  ('audit',       'Auditorias e vistorias',          '{audit}'),
  ('cartas',      'Cartas de dedetização',           '{cartas,dedet}'),
  ('equipe',      'Equipe (funcionários, escala, faltas)', '{equipe}'),
  ('fluxos',      'Processos e fluxos operacionais', '{fx}')
on conflict (modulo) do nothing;

-- matriz padrão: espelha o que cada perfil já enxerga hoje, com o ajuste de LGPD acima
with m(modulo) as (select modulo from public.painel_sg_modulos),
     p(papel)  as (values ('admin'),('gestor'),('supervisor'),('operador'),('visitante'))
insert into public.painel_sg_permissoes(papel, modulo, nivel)
select p.papel, m.modulo,
  case
    when p.papel = 'admin' then 'editar'
    -- gestor: opera tudo, exceto o que for só do admin (usuários/backup não são módulos de dados)
    when p.papel = 'gestor' then case when m.modulo = 'bi' then 'ver' else 'editar' end
    -- supervisor: hoje edita checklist, estoque dos DMLs e comentários; vê o resto, sem almox/fluxos
    when p.papel = 'supervisor' then case
        when m.modulo in ('checklist','estoque','comentarios') then 'editar'
        when m.modulo in ('almox','fluxos') then 'nenhum'
        else 'ver' end
    -- operador (novo): atualiza OS e checklist; vê equipamentos e resíduos
    when p.papel = 'operador' then case
        when m.modulo in ('os','checklist') then 'editar'
        when m.modulo in ('equip','resid','comentarios','estoque') then 'ver'
        else 'nenhum' end
    -- visitante: só leitura; sem dados de pessoas (LGPD)
    when p.papel = 'visitante' then case
        when m.modulo = 'equipe' then 'nenhum'
        else 'ver' end
  end
from p cross join m
on conflict (papel, modulo) do nothing;

-- 3) funções -----------------------------------------------------------------------------
-- Perfil da conta (NULL para 'entrada' e para conta inexistente): agora lido da coluna.
CREATE OR REPLACE FUNCTION public.sg_papel_de(p_chave text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  select case when c.papel = 'entrada' then null else c.papel end
  from public.painel_sg_config c where c.chave = p_chave $function$;

-- Nível de acesso de um perfil a um módulo ('nenhum' se não houver regra).
CREATE OR REPLACE FUNCTION public.sg_nivel(p_papel text, p_modulo text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  select coalesce((select nivel from public.painel_sg_permissoes where papel = p_papel and modulo = p_modulo), 'nenhum') $function$;

-- Leitura do estado: mantém a regra de exclusão lógica de ocorrências/comentários e retira
-- do resultado os módulos que o perfil não pode ver.
CREATE OR REPLACE FUNCTION public.sg_ler(p_senha text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare v_papel text := sg_porta(p_senha); v_dados jsonb; r record; k text;
begin
  if v_papel is null then return jsonb_build_object('ok', false); end if;
  select dados into v_dados from painel_sg_estado where id='principal';
  if v_dados is not null and v_papel <> 'admin' then
    v_dados := jsonb_set(v_dados, '{S,ocorr}', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(v_dados->'S'->'ocorr','[]'::jsonb)) x where not (x ? 'del') or x->'del' = 'null'::jsonb),'[]'::jsonb));
    v_dados := jsonb_set(v_dados, '{S,coment}', coalesce((select jsonb_agg(x) from jsonb_array_elements(coalesce(v_dados->'S'->'coment','[]'::jsonb)) x where not (x ? 'del') or x->'del' = 'null'::jsonb),'[]'::jsonb));
    for r in select m.chaves from public.painel_sg_modulos m
             where cardinality(m.chaves) > 0 and sg_nivel(v_papel, m.modulo) = 'nenhum' loop
      foreach k in array r.chaves loop v_dados := v_dados #- array['S', k]; end loop;
    end loop;
  end if;
  return jsonb_build_object('ok', true, 'papel', v_papel, 'quem', sg_quem(p_senha), 'dados', v_dados);
end $function$;

-- Funções novas ficam internas: sem EXECUTE para o navegador (as grants da migration 4 só
-- cobriam as funções existentes naquele momento).
revoke all on function public.sg_nivel(text, text) from public, anon, authenticated;
revoke all on function public.sg_papel_de(text)    from public, anon, authenticated;
