-- Teste da Fase 2 (perfis e permissão por módulo), com contas e dados FICTÍCIOS.
-- Rode DEPOIS das migrations, em um banco de teste (usa BEGIN/ROLLBACK: não deixa nada gravado).
-- Qualquer falha levanta EXCEPTION; se chegar ao fim, imprime "fase2_acesso OK".
begin;

do $$
declare
  senha text := 'Senha-Teste-123';
  tk_adm text; tk_ges text; tk_sup text; tk_ope text; tk_vis text; r jsonb; d jsonb;
  n int;
  function_ok boolean;
begin
  -- contas fictícias (um perfil cada)
  insert into painel_sg_config(chave,hash,usuario,papel,trocar,ativo) values
    ('t_admin',  extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_admin',  'admin',      false, true),
    ('t_gestor', extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_gestor', 'gestor',     false, true),
    ('sup_et1',  extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_sup',    'supervisor', false, true),
    ('t_oper',   extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_oper',   'operador',   false, true),
    ('vis_t1',   extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_vis',    'visitante',  false, true),
    ('entrada',extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_entrada','entrada',    false, true);

  -- estado fictício com todos os módulos
  delete from painel_sg_estado where id = 'principal';
  insert into painel_sg_estado(id,dados) values ('principal', jsonb_build_object('t',1,'S', jsonb_build_object(
    'dias','{}'::jsonb,'itens','[]'::jsonb,'mov','[]'::jsonb,'log','[]'::jsonb,'ocorr','[]'::jsonb,'coment','[]'::jsonb,
    'almox','{"x":1}'::jsonb,'equip','[{"id":"e1"}]'::jsonb,'os','{"l":[]}'::jsonb,'rs','{"l":[]}'::jsonb,
    'event','{"x":1}'::jsonb,'audit','{"x":1}'::jsonb,'cartas','{"x":1}'::jsonb,'equipe','{"f":[{"id":"f1","nome":"Fulano Ficticio"}]}'::jsonb,'fx','{"n":0}'::jsonb)));

  -- logins (como anon, o papel do navegador)
  set local role anon;
  r := sg_login('t_admin',  senha); tk_adm := r->>'token'; if r->>'papel' <> 'admin'      then raise exception 'papel admin: %', r; end if;
  r := sg_login('t_gestor', senha); tk_ges := r->>'token'; if r->>'papel' <> 'gestor'     then raise exception 'papel gestor: %', r; end if;
  r := sg_login('t_sup',    senha); tk_sup := r->>'token'; if r->>'papel' <> 'supervisor' then raise exception 'papel supervisor: %', r; end if;
  r := sg_login('t_oper',   senha); tk_ope := r->>'token'; if r->>'papel' <> 'operador'   then raise exception 'papel operador: %', r; end if;
  r := sg_login('t_vis',    senha); tk_vis := r->>'token'; if r->>'papel' <> 'visitante'  then raise exception 'papel visitante: %', r; end if;
  r := sg_login('t_entrada',senha); if (r->>'cadastro') is distinct from 'true' then raise exception 'entrada deve ir ao cadastro: %', r; end if;
  if (sg_login('t_admin','senha-errada')->>'ok') <> 'false' then raise exception 'senha errada aceita'; end if;

  -- leitura por perfil: o SERVIDOR retira os módulos proibidos
  d := sg_ler(tk_adm)->'dados'->'S';
  if not (d ? 'equipe' and d ? 'almox' and d ? 'fx' and d ? 'os') then raise exception 'admin deve ver tudo'; end if;
  d := sg_ler(tk_ges)->'dados'->'S';
  if not (d ? 'equipe' and d ? 'almox' and d ? 'fx') then raise exception 'gestor deve ver os módulos de operação'; end if;
  d := sg_ler(tk_sup)->'dados'->'S';
  if d ? 'almox' or d ? 'fx' then raise exception 'supervisor não deve receber almox/fx'; end if;
  if not (d ? 'equipe' and d ? 'os' and d ? 'equip') then raise exception 'supervisor deve ver equipe/os/equip'; end if;
  d := sg_ler(tk_ope)->'dados'->'S';
  if d ? 'equipe' or d ? 'almox' or d ? 'fx' or d ? 'cartas' or d ? 'event' then raise exception 'operador recebeu módulo proibido: %', (select array_agg(k) from jsonb_object_keys(d) k); end if;
  if not (d ? 'os' and d ? 'equip' and d ? 'rs') then raise exception 'operador deve ver os/equip/rs'; end if;
  d := sg_ler(tk_vis)->'dados'->'S';
  if d ? 'equipe' then raise exception 'visitante NÃO pode receber dados de funcionários (LGPD)'; end if;
  if not (d ? 'almox' and d ? 'os') then raise exception 'visitante deve ver almox/os'; end if;

  -- acessos proibidos
  if (sg_ler('tk_' || repeat('0',48))->>'ok') <> 'false' then raise exception 'token inválido aceito'; end if;
  if sg_gravar(tk_vis, jsonb_build_object('t',2,'S','{}'::jsonb)) then raise exception 'visitante gravou'; end if;
  if sg_gravar(tk_ope, jsonb_build_object('t',2,'S','{}'::jsonb)) then raise exception 'operador gravou (ainda sem regra de escrita)'; end if;
  begin perform 1 from painel_sg_permissoes; raise exception 'anon leu a matriz de permissões'; exception when insufficient_privilege then null; end;
  begin perform sg_nivel('admin','os');       raise exception 'anon executou sg_nivel';        exception when insufficient_privilege then null; end;
  begin perform sg_papel_de('t_admin');       raise exception 'anon executou sg_papel_de';     exception when insufficient_privilege then null; end;
  begin perform 1 from painel_sg_config;      raise exception 'anon leu painel_sg_config';     exception when insufficient_privilege then null; end;

  reset role;
  if sg_papel_de('entrada') is not null then raise exception 'entrada não é perfil'; end if;
  select count(*) into n from painel_sg_permissoes; if n <> 5*13 then raise exception 'matriz incompleta: %', n; end if;

  raise notice 'fase2_acesso OK';
end $$;

rollback;
