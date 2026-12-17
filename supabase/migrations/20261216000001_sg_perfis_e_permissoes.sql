-- Painel de Serviços Gerais — Migration 6 (Fase 2, etapa A): perfis e permissão por módulo
--
-- O que muda:
--   1. O perfil passa a ser uma COLUNA da conta (`painel_sg_config.papel`), não mais deduzido do
--      texto da chave. Perfis: admin, supervisor, operacional, visitante, auditor (somente trilha de auditoria) (+ 'entrada', que não é
--      perfil: só leva ao cadastro). Contas novas sem perfil recebem um por gatilho (visitante).
--   2. Matriz de permissão por módulo (`painel_sg_permissoes`): nenhum | ver | editar.
--   3. Funções auxiliares sg_papel_de / sg_nivel. (A leitura e a gravação por perfil estão na migration 7.)
--
-- O que NÃO muda: contas, senhas, sessões, tabelas fechadas (RLS ligado, sem policy).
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
       check (papel is null or papel in ('admin','supervisor','operacional','visitante','auditor','entrada'));

-- 2) módulos e matriz de permissão ---------------------------------------------------------
-- `chaves` = chaves do estado (S) que pertencem ao módulo e que o servidor pode retirar da leitura.
create table if not exists public.painel_sg_modulos (
  modulo text primary key,
  nome   text not null,
  chaves text[] not null default '{}'
);

create table if not exists public.painel_sg_permissoes (
  papel  text not null check (papel in ('admin','supervisor','operacional','visitante','auditor')),
  modulo text not null references public.painel_sg_modulos(modulo) on delete cascade,
  nivel  text not null check (nivel in ('nenhum','ver','editar')),
  primary key (papel, modulo)
);

alter table public.painel_sg_modulos    enable row level security;
alter table public.painel_sg_permissoes enable row level security;
revoke all on table public.painel_sg_modulos, public.painel_sg_permissoes from public, anon, authenticated;

insert into public.painel_sg_modulos(modulo, nome, chaves) values
  ('visao',      'Visão geral',                        '{}'),
  ('bi',         'BI / Dashboard',                     '{}'),
  ('checklist',  'Checklist de limpeza e auditorias',  '{dias,audit}'),
  ('resid',      'Gestão de resíduos',                 '{rs,resid}'),
  ('event',      'Eventos e apoio operacional',        '{event}'),
  ('coment',     'Comentários e ocorrências',          '{ocorr,coment}'),
  ('estoque',    'Estoque e DMLs',                     '{itens,dmls,mov}'),
  ('almox',      'Almoxarifado',                       '{almox}'),
  ('equip',      'Equipamentos',                       '{equip}'),
  ('os',         'Preventivas e OS',                   '{os}'),
  ('equipe',     'Equipe (funcionários, escala, faltas)', '{equipe}'),
  ('cartas',     'Cartas de dedetização',              '{cartas,dedet}'),
  ('proc',       'Processos e planta (fluxos)',        '{fx}'),
  ('usuarios',   'Auditoria e controle de usuários',   '{}')
on conflict (modulo) do nothing;

-- matriz padrão (pode ser ajustada por perfil e, na migration 7, por usuário)
with m(modulo) as (select modulo from public.painel_sg_modulos),
     p(papel)  as (values ('admin'),('supervisor'),('operacional'),('visitante'),('auditor'))
insert into public.painel_sg_permissoes(papel, modulo, nivel)
select p.papel, m.modulo,
  case
    when p.papel = 'admin' then 'editar'
    when m.modulo = 'usuarios' then 'nenhum'
    when p.papel = 'supervisor' then case when m.modulo in ('visao','bi','cartas','proc') then 'ver' else 'editar' end
    when p.papel = 'operacional' then case m.modulo when 'coment' then 'editar' when 'estoque' then 'ver' else 'nenhum' end
    when p.papel = 'auditor' then 'nenhum'   -- auditor só consulta a trilha de auditoria (RPC própria), sem dados do painel
    else case when m.modulo in ('visao','bi') then 'ver' else 'nenhum' end   -- visitante
  end
from p cross join m
on conflict (papel, modulo) do nothing;

-- conta nova sem perfil (ex.: sg_cadastrar, sg_usuario_criar) recebe o perfil pelo padrão da chave
create or replace function public.sg_papel_padrao() returns trigger language plpgsql
 set search_path to 'public' as $$
begin
  if new.papel is null then
    new.papel := case
      when new.chave in ('admin','admin_b') then 'admin'
      when new.chave like 'sup\_e%' then 'supervisor'
      when new.chave = 'entrada' then 'entrada'
      else 'visitante' end;
  end if;
  return new;
end $$;
drop trigger if exists sg_papel_padrao_tg on public.painel_sg_config;
create trigger sg_papel_padrao_tg before insert on public.painel_sg_config for each row execute function public.sg_papel_padrao();
revoke all on function public.sg_papel_padrao() from public, anon, authenticated;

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

-- Funções novas ficam internas: sem EXECUTE para o navegador (as grants da migration 4 só
-- cobriam as funções existentes naquele momento).
revoke all on function public.sg_nivel(text, text) from public, anon, authenticated;
revoke all on function public.sg_papel_de(text)    from public, anon, authenticated;
