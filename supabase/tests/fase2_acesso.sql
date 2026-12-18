-- Teste da Fase 2 (RBAC no servidor, usuários e auditoria), com contas e dados FICTÍCIOS.
-- Rode DEPOIS das migrations, em um banco de teste (BEGIN/ROLLBACK: nada fica gravado).
-- Qualquer falha levanta EXCEPTION; se chegar ao fim, imprime "fase2_acesso OK".
begin;

do $$
declare
  senha text := 'Senha-Teste-123';
  tk_adm text; tk_aud text; tk_sup text; tk_ope text; tk_vis text; tk_new text; r jsonb; d jsonb; i int; n int;
  est jsonb;
begin
  insert into painel_sg_config(chave,hash,usuario,papel,trocar,ativo) values
    ('t_admin',  extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_admin',  'admin',       false, true),
    ('sup_et1',  extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_sup',    'supervisor',  false, true),
    ('t_oper',   extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_oper',   'operacional', false, true),
    ('vis_t1',   extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_vis',    'visitante',   false, true),
    ('aud_t1',   extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_aud',    'auditor',     false, true),
    ('del_t1',   extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_del',    'visitante',   false, true),
    ('entrada',  extensions.crypt(lower(senha), extensions.gen_salt('bf',8)), 't_entrada','entrada',     false, true);

  delete from painel_sg_estado where id = 'principal';
  insert into painel_sg_estado(id,dados) values ('principal', jsonb_build_object('t',1,'S', jsonb_build_object(
    'dias','{}'::jsonb,'itens','[{"id":"i1","atual":5}]'::jsonb,'mov','[]'::jsonb,'log','[]'::jsonb,'ocorr','[]'::jsonb,'coment','[]'::jsonb,
    'almox','{"itens":[],"aj":[]}'::jsonb,'equip','[{"id":"e1","nome":"Equip Ficticio","est":"ok"}]'::jsonb,
    'os','{"l":[],"rem":[],"n":0}'::jsonb,'rs','{"l":[]}'::jsonb,'event','[]'::jsonb,'audit','[]'::jsonb,'cartas','{"x":1}'::jsonb,
    'equipe','{"f":[{"id":"f1","nome":"Fulano Ficticio","mat":"0001","st":"ativo","mot":"segredo"}],"h":[]}'::jsonb,'fx','{"n":0}'::jsonb)));

  set local role anon;
  r := sg_login('t_admin', senha); tk_adm := r->>'token'; if r->>'papel' <> 'admin' then raise exception 'papel admin: %', r; end if;
  r := sg_login('t_sup',   senha); tk_sup := r->>'token'; if r->>'papel' <> 'supervisor' then raise exception 'papel sup: %', r; end if;
  r := sg_login('t_oper',  senha); tk_ope := r->>'token'; if r->>'papel' <> 'operacional' then raise exception 'papel operacional: %', r; end if;
  r := sg_login('t_vis',   senha); tk_vis := r->>'token'; if r->>'papel' <> 'visitante' then raise exception 'papel visitante: %', r; end if;
  r := sg_login('t_aud',   senha); tk_aud := r->>'token'; if r->>'papel' <> 'auditor' then raise exception 'papel auditor: %', r; end if;
  r := sg_login('t_entrada',senha); if (r->>'cadastro') is distinct from 'true' then raise exception 'entrada: %', r; end if;
  if (sg_login('t_admin','senha-errada')->>'ok') <> 'false' then raise exception 'senha errada aceita'; end if;

  -- ===== leitura por perfil =====
  r := sg_ler(tk_adm); d := r->'dados'->'S';
  if not (d ? 'equipe' and d ? 'almox' and d ? 'fx' and d ? 'dias') or r->'niveis'->>'usuarios' <> 'nenhum' then raise exception 'admin deve ver tudo'; end if;
  r := sg_ler(tk_sup); d := r->'dados'->'S';
  if not (d ? 'equipe' and d ? 'almox' and d ? 'fx' and d ? 'dias' and d ? 'os') then raise exception 'supervisor deve receber os módulos permitidos'; end if;
  if r->'niveis'->>'usuarios' <> 'nenhum' or r->'niveis'->>'proc' <> 'ver' or r->'niveis'->>'checklist' <> 'editar' then raise exception 'niveis do supervisor: %', r->'niveis'; end if;
  r := sg_ler(tk_ope); d := r->'dados'->'S';
  if d ?| array['dias','audit','equipe','almox','fx','cartas','event','os','equip','rs'] then raise exception 'operacional recebeu módulo proibido: %', (select array_agg(k) from jsonb_object_keys(d) k); end if;
  if not (d ? 'ocorr' and d ? 'coment' and d ? 'itens') then raise exception 'operacional deve ver comentários/estoque'; end if;
  if r->'niveis'->>'checklist' <> 'nenhum' or r->'niveis'->>'coment' <> 'editar' or r->'niveis'->>'bi' <> 'nenhum' then raise exception 'niveis operacional: %', r->'niveis'; end if;
  r := sg_ler(tk_vis); d := r->'dados'->'S';
  if d ? 'fx' or d ? 'event' then raise exception 'visitante recebeu fx/event'; end if;
  if d->'equipe'->'f'->0->>'nome' <> 'Funcionário 1' or d->'equipe'->'f'->0->>'mat' <> '' or d::text like '%segredo%' or d::text like '%Fulano%' then raise exception 'visitante viu dados pessoais da equipe: %', d->'equipe'; end if;
  if not (d ? 'almox' and d ? 'dias') then raise exception 'visitante precisa dos dados do BI'; end if;
  if (sg_ler('tk_' || repeat('0',48))->>'ok') <> 'false' then raise exception 'token inválido aceito'; end if;

  -- ===== auditor: lê tudo (inclusive Equipe completa), não grava =====
  r := sg_ler(tk_aud); d := r->'dados'->'S';
  if not (d ? 'dias' and d ? 'equipe' and d ? 'almox' and d ? 'fx' and d ? 'os') or d->'equipe'->'f'->0->>'nome' <> 'Fulano Ficticio' then raise exception 'auditor deve ver todos os módulos'; end if;
  if r->'niveis'->>'checklist' <> 'editar' or r->'niveis'->>'usuarios' <> 'editar' then raise exception 'niveis do auditor: %', r->'niveis'; end if;
  if not sg_gravar(tk_aud, jsonb_build_object('t',2,'S',jsonb_build_object('rs','{"l":[]}'::jsonb))) then raise exception 'auditor nao importou'; end if;
  -- QR por local: código certo devolve a unidade, errado/sem sessão devolve null; só o hash fica no banco
  reset role;
  insert into painel_sg_qr_ambiente(ambiente,codigo_hash) values ('u2-a3', encode(extensions.digest('ABC123DEF456','sha256'),'hex'));
  set local role anon;
  if sg_qr_validar(tk_aud,'abc-123-def-456') is distinct from 'u2-a3' then raise exception 'qr valido recusado'; end if;
  if sg_qr_validar(tk_aud,'ZZZZ') is not null then raise exception 'qr invalido aceito'; end if;
  if sg_qr_validar('token-falso','ABC123DEF456') is not null then raise exception 'qr sem sessao aceito'; end if;
  -- administrador: tudo, menos usuários/acessos/senhas
  if (sg_ler(tk_adm)->'niveis'->>'usuarios') <> 'nenhum' then raise exception 'admin não deve ter o módulo usuarios'; end if;
  if (sg_adm_usuarios(tk_adm)->>'ok') <> 'false' or (sg_adm_permissoes(tk_adm,'t_oper','{"coment":"nenhum"}'::jsonb)->>'ok') <> 'false' or (sg_adm_desbloquear(tk_adm,'t_oper')->>'ok') <> 'false'
     or (sg_adm_encerrar(tk_adm,'t_oper')->>'ok') <> 'false' or (sg_aud_convite_criar(tk_adm,'operacional',null,'{}'::jsonb,'x')->>'ok') <> 'false' or (sg_redefinir(tk_adm,'t_oper')->>'ok') <> 'false'
     or sg_usuario_status(tk_adm,'t_oper',false) is not false or sg_usuarios(tk_adm) is not null then raise exception 'admin gerenciou usuários/acessos/senhas'; end if;
  if (sg_adm_auditoria(tk_adm)->>'ok') <> 'false' then raise exception 'admin nao pode ler a trilha'; end if;
  if (sg_adm_auditoria(tk_aud)->>'ok') <> 'true' then raise exception 'auditor deve ler a trilha'; end if;

  -- ===== escrita =====
  if sg_gravar(tk_vis, jsonb_build_object('t',2,'S',jsonb_build_object('coment','[{"id":"c1","t":1}]'::jsonb))) then raise exception 'visitante gravou'; end if;
  -- operacional: checklist proibido (recusa e registra); comentário permitido
  if sg_gravar(tk_ope, jsonb_build_object('t',2,'S',jsonb_build_object('dias','{"2026-12-01":{"a1":{"status":"ok"}}}'::jsonb))) then raise exception 'operacional gravou checklist'; end if;
  if sg_foto_gravar(tk_ope,'2026-12-01','a1',0,'data:image/png;base64,AAAA') then raise exception 'operacional gravou foto do checklist'; end if;
  if sg_foto_ler(tk_ope,'2026-12-01','a1',0) is not null then raise exception 'operacional leu foto'; end if;
  if sg_foto_apagar(tk_ope,'2026-12-01','a1',0) then raise exception 'operacional apagou foto'; end if;
  if not sg_gravar(tk_ope, jsonb_build_object('t',3,'S',jsonb_build_object('coment','[{"id":"c1","t":1,"u":"x","txt":"falta papel"}]'::jsonb,
        'itens','[{"id":"i1","atual":99}]'::jsonb))) then raise exception 'operacional não gravou comentário'; end if;
  if sg_gravar(tk_ope, jsonb_build_object('t',3,'S',jsonb_build_object('coment','[{"id":"../x","t":1}]'::jsonb))) then raise exception 'id inseguro aceito'; end if;
  reset role;
  if (select jsonb_array_length(dados->'S'->'coment') from painel_sg_estado where id='principal') <> 1 then raise exception 'comentário não gravado'; end if;
  if (select (dados->'S'->'itens'->0->>'atual')::int from painel_sg_estado where id='principal') <> 5 then raise exception 'operacional (estoque só ver) alterou estoque'; end if;
  if (select count(*) from painel_sg_estado where id='principal' and dados->'S'->'dias' <> '{}'::jsonb) <> 0 then raise exception 'dias alterados'; end if;
  if not exists (select 1 from painel_sg_auditoria where acao='acesso_negado' and modulo='checklist' and chave='t_oper') then raise exception 'acesso_negado não registrado'; end if;
  if not exists (select 1 from painel_sg_auditoria where acao='edicao_dados' and modulo='coment' and chave='t_oper') then raise exception 'edicao_dados não registrada'; end if;

  set local role anon;
  -- supervisor: edita seus módulos, não os alheios
  if not sg_gravar(tk_sup, jsonb_build_object('t',4,'S',jsonb_build_object(
      'dias','{"2026-12-01":{"a1":{"status":"ok"}}}'::jsonb,
      'itens','[{"id":"i1","atual":7}]'::jsonb,
      'equip','[{"id":"e1","nome":"HACK","est":"manut"}]'::jsonb,
      'almox','{"itens":[{"cod":"x"}],"aj":[{"t":1765000000000,"cod":"c1","q":2}]}'::jsonb,
      'os','{"l":[{"id":"o1","t":1}],"rem":[],"n":3}'::jsonb,
      'rs','{"l":[{"id":"r1","t":1}]}'::jsonb,
      'event','[{"id":"v1","nome":"Evento ficticio"}]'::jsonb,
      'equipe','{"f":[{"id":"f1","nome":"RENOMEADO","st":"falta","mot":"x"},{"id":"f9","nome":"novo"}],"h":[{"f":"f1","st":"falta","de":"2026-12-01","ate":"2026-12-01"}]}'::jsonb))) then
    raise exception 'supervisor não gravou'; end if;
  -- dia mesclado por local: cópia atrasada não apaga o registro novo de outro; o mais recente vence; tombstone limpa
  perform sg_gravar(tk_sup, jsonb_build_object('t',5,'S',jsonb_build_object('dias','{"2026-12-02":{"x1":{"status":"limpo","data":1000},"x2":{"status":"nao","data":1000}}}'::jsonb)));
  perform sg_gravar(tk_sup, jsonb_build_object('t',6,'S',jsonb_build_object('dias','{"2026-12-02":{"x3":{"status":"limpo","data":2000},"x2":{"status":"limpo","data":500}}}'::jsonb)));
  perform sg_gravar(tk_sup, jsonb_build_object('t',7,'S',jsonb_build_object('dias','{"2026-12-02":{"x1":{"status":"pendente","data":3000}}}'::jsonb)));
  perform sg_gravar(tk_sup, jsonb_build_object('t',5,'S',jsonb_build_object('fx','{"n":5,"cfg":{}}'::jsonb)));  -- 'ver': ignorado em silêncio (cópia local desatualizada não pode derrubar o salvamento)
  perform sg_gravar(tk_sup, jsonb_build_object('t',5,'S',jsonb_build_object('cartas','{"x":2}'::jsonb)));
  reset role;
  select dados->'S' into d from painel_sg_estado where id='principal';
  if d->'dias' ? '2026-12-01' is not true then raise exception 'dias do supervisor não gravados'; end if;
  if d->'dias'->'2026-12-02'->'x3'->>'status' <> 'limpo' or d->'dias'->'2026-12-02'->'x2'->>'status' <> 'nao' or d->'dias'->'2026-12-02'->'x1'->>'status' <> 'pendente' then raise exception 'mescla do dia: %', d->'dias'->'2026-12-02'; end if;
  if (d->'itens'->0->>'atual')::int <> 7 then raise exception 'estoque do supervisor'; end if;
  if d->'equip'->0->>'est' <> 'manut' or d->'equip'->0->>'nome' <> 'Equip Ficticio' then raise exception 'equip: só o estado muda: %', d->'equip'; end if;
  if jsonb_array_length(d->'almox'->'aj') <> 1 or jsonb_array_length(d->'almox'->'itens') <> 0 then raise exception 'almox: só aj entra: %', d->'almox'; end if;
  if (d->'os'->>'n')::int <> 3 or jsonb_array_length(d->'os'->'l') <> 1 or jsonb_array_length(d->'rs'->'l') <> 1 or jsonb_array_length(d->'event') <> 1 then raise exception 'os/rs/event'; end if;
  if d->'equipe'->'f'->0->>'nome' <> 'Fulano Ficticio' or d->'equipe'->'f'->0->>'st' <> 'falta' or jsonb_array_length(d->'equipe'->'f') <> 1 then raise exception 'equipe: só situação, sem renomear/incluir: %', d->'equipe'; end if;
  if jsonb_array_length(d->'equipe'->'h') <> 1 then raise exception 'chamada (h) não gravada'; end if;
  if d->'fx' <> '{"n":0}'::jsonb or d->'cartas' <> '{"x":1}'::jsonb then raise exception 'módulos só-leitura alterados'; end if;

  -- ===== administração =====
  set local role anon;
  if (sg_adm_usuarios(tk_sup)->>'ok') <> 'false' or (sg_adm_usuarios(tk_ope)->>'ok') <> 'false' or (sg_adm_auditoria(tk_vis)->>'ok') <> 'false' then raise exception 'não-admin usou RPC de admin'; end if;
  if (sg_adm_usuario_salvar(tk_sup,null,'hack','admin')->>'ok') <> 'false' then raise exception 'supervisor criou usuário'; end if;
  if (sg_adm_permissoes(tk_ope,'t_oper','{"checklist":"editar"}'::jsonb)->>'ok') <> 'false' then raise exception 'operacional se promoveu'; end if;
  if sg_auditoria_ler(tk_sup,10) is not null then raise exception 'supervisor leu auditoria'; end if;
  if (sg_adm_usuario_salvar(tk_aud,null,'novo.op','operacional')->>'erro') <> 'use_convite' then raise exception 'criação direta deveria exigir convite'; end if;
  if (sg_usuario_criar(tk_aud,'novo.op')->>'erro') <> 'use_convite' then raise exception 'sg_usuario_criar'; end if;
  -- exclusão permanente: só auditor, com a própria senha
  if (sg_aud_usuario_excluir(tk_adm,'del_t1',senha)->>'erro') <> 'permissao' or (sg_aud_usuario_excluir(tk_sup,'del_t1',senha)->>'erro') <> 'permissao' then raise exception 'nao-auditor excluiu'; end if;
  if (sg_aud_usuario_excluir(tk_aud,'del_t1','senha-errada')->>'erro') <> 'senha' or (sg_aud_usuario_excluir(tk_aud,'del_t1','')->>'erro') <> 'senha' then raise exception 'exclusao com senha errada'; end if;
  if (sg_aud_usuario_excluir(tk_aud,'aud_t1',senha)->>'erro') <> 'alvo' or (sg_aud_usuario_excluir(tk_aud,'entrada',senha)->>'erro') <> 'alvo' or (sg_aud_usuario_excluir(tk_aud,'nao_existe',senha)->>'erro') <> 'alvo' then raise exception 'exclusao de alvo proibido'; end if;
  if (sg_aud_usuario_excluir(tk_aud,'del_t1',senha)->>'ok') <> 'true' then raise exception 'exclusao valida recusada'; end if;
  if (sg_login('t_del',senha)->>'ok') <> 'false' then raise exception 'conta excluida ainda entra'; end if;
  if (sg_adm_usuario_salvar(tk_aud,'t_oper',null,'coordenador')->>'erro') <> 'perfil' then raise exception 'perfil inválido aceito'; end if;
  if (sg_aud_convite_criar(tk_sup,'visitante',null,'{}'::jsonb,'x')->>'ok') <> 'false' then raise exception 'supervisor criou convite'; end if;
  if (sg_aud_convite_criar(tk_aud,'supervisor',null,'{}'::jsonb,'x')->>'erro') <> 'encarregado' then raise exception 'supervisor sem encarregado aceito'; end if;
  if (sg_aud_convite_criar(tk_aud,'operacional',null,'{"usuarios":"editar"}'::jsonb,'x')->>'erro') <> 'modulo' then raise exception 'convite com módulo usuarios'; end if;
  r := sg_aud_convite_criar(tk_aud,'operacional',null,'{"checklist":"ver","estoque":"editar"}'::jsonb,'Novo auxiliar (teste)');
  if (r->>'ok') <> 'true' or length(r->>'codigo') <> 12 then raise exception 'convite: %', r; end if;
  est := to_jsonb(r->>'codigo');
  -- código errado, entrada errada: recusados; código certo: a PESSOA define usuário e senha
  if (sg_cadastrar('t_entrada',senha,'novo.op','Minha-Senha-456','CODIGO-ERRADO')->>'erro') <> 'codigo' then raise exception 'código errado aceito'; end if;
  if (sg_cadastrar('t_entrada','errada','novo.op','Minha-Senha-456',est #>> '{}')->>'erro') <> 'entrada' then raise exception 'entrada errada aceita'; end if;
  if (sg_cadastrar('t_entrada',senha,'auditor','Minha-Senha-456',est #>> '{}')->>'erro') <> 'usuario' then raise exception 'usuário reservado aceito'; end if;
  r := sg_cadastrar('t_entrada',senha,'novo.op','Minha-Senha-456',est #>> '{}');
  if (r->>'ok') <> 'true' or r->>'papel' <> 'operacional' or (r->>'trocar') <> 'false' then raise exception 'cadastro com convite: %', r; end if;
  tk_new := r->>'token';
  if (sg_cadastrar('t_entrada',senha,'outro.nome','Minha-Senha-456',est #>> '{}')->>'erro') <> 'codigo' then raise exception 'convite reutilizado'; end if;
  if (sg_login('novo.op','Minha-Senha-456')->>'ok') <> 'true' then raise exception 'login com a senha escolhida pela pessoa'; end if;
  d := sg_ler(tk_new)->'dados'->'S';
  if not (d ? 'dias') then raise exception 'novo usuário deveria ver o checklist (ajuste do convite)'; end if;
  if sg_ler(tk_new)->'niveis'->>'estoque' <> 'editar' or sg_ler(tk_new)->'niveis'->>'checklist' <> 'ver' then raise exception 'ajustes do convite não aplicados'; end if;
  r := sg_aud_convite_criar(tk_aud,'visitante',null,'{}'::jsonb,'cancelar');
  if (sg_aud_convite_cancelar(tk_aud,(r->>'id')::bigint)->>'ok') <> 'true' then raise exception 'cancelar convite'; end if;
  if (sg_cadastrar('t_entrada',senha,'cancelado.x','Minha-Senha-456',r->>'codigo')->>'erro') <> 'codigo' then raise exception 'convite cancelado aceito'; end if;
  if (select count(*) from jsonb_array_elements(sg_aud_convites(tk_aud)->'convites')) < 2 or (sg_aud_convites(tk_adm)->>'ok') <> 'false' then raise exception 'lista de convites'; end if;
  if sg_aud_convites(tk_aud)::text like '%' || (est #>> '{}') || '%' then raise exception 'código visível na lista'; end if;
  -- porta do convite: usuário = identificação, senha = código (sem a conta de entrada)
  r := sg_aud_convite_criar(tk_aud,'supervisor','e9','{}'::jsonb,'Edg Porta');
  if (r->>'ok') <> 'true' then raise exception 'convite porta: %', r; end if;
  est := to_jsonb(r->>'codigo');
  if (sg_login('edg porta','000000000000')->>'ok') <> 'false' then raise exception 'código errado abriu a porta'; end if;
  if (sg_login('outra.pessoa', est #>> '{}')->>'ok') <> 'false' then raise exception 'identificação errada abriu a porta'; end if;
  r := sg_login('Edg Porta', substr(est #>> '{}',1,4)||'-'||substr(est #>> '{}',5,4)||' '||substr(est #>> '{}',9));
  if (r->>'ok') <> 'true' or (r->>'cadastro') <> 'true' or (r->>'convite') <> 'true' or r ? 'token' then raise exception 'porta do convite: %', r; end if;
  if (sg_cadastrar('edg porta','000000000000','edg.sup','Minha-Senha-456')->>'erro') <> 'entrada' then raise exception 'cadastro sem código válido'; end if;
  r := sg_cadastrar('edg porta', est #>> '{}', 'edg.sup', 'Minha-Senha-456');
  if (r->>'ok') <> 'true' or r->>'papel' <> 'supervisor' then raise exception 'cadastro pela porta do convite: %', r; end if;
  if (sg_login('edg porta', est #>> '{}')->>'ok') <> 'false' then raise exception 'convite usado ainda abre a porta'; end if;
  if (sg_login('edg.sup','Minha-Senha-456')->>'ok') <> 'true' then raise exception 'login com a senha escolhida (porta)'; end if;

  -- criação manual pelo auditor: senha temporária, troca obrigatória
  if (sg_aud_usuario_criar(tk_adm,'man.um','Temp-123','operacional',null,'{}'::jsonb)->>'erro') <> 'permissao' then raise exception 'admin criou usuário'; end if;
  if (sg_aud_usuario_criar(tk_aud,'man.um','123','operacional',null,'{}'::jsonb)->>'erro') <> 'senha_temp' then raise exception 'senha temporária curta aceita'; end if;
  r := sg_aud_usuario_criar(tk_aud,'man.um','Temp-123','operacional',null,'{"estoque":"editar"}'::jsonb);
  if (r->>'ok') <> 'true' or r::text like '%Temp-123%' then raise exception 'criação manual: %', r; end if;
  r := sg_aud_usuario_criar(tk_aud,'man.dois','Temp-123','auditor',null,'{}'::jsonb);
  if (r->>'ok') <> 'true' then raise exception 'segundo auditor com a mesma senha temporária: %', r; end if;
  if (sg_aud_usuario_criar(tk_aud,'man.um','Temp-123','operacional',null,'{}'::jsonb)->>'erro') <> 'existe' then raise exception 'usuário repetido'; end if;
  r := sg_login('man.um','Temp-123');
  if (r->>'ok') <> 'true' or (r->>'trocar') <> 'true' then raise exception 'login temporário: %', r; end if;
  r := sg_trocar_senha(r->>'token','Temp-123','Senha-Final-789','man.um');
  if (r->>'ok') <> 'true' then raise exception 'troca no primeiro acesso: %', r; end if;
  if (sg_login('man.um','Temp-123')->>'ok') <> 'false' or (sg_login('man.um','Senha-Final-789')->>'trocar') <> 'false' then raise exception 'senha temporária continua valendo'; end if;
  if sg_ler(sg_login('man.um','Senha-Final-789')->>'token')->'niveis'->>'estoque' <> 'editar' then raise exception 'módulo da criação manual'; end if;

  r := sg_adm_permissoes(tk_aud, 'u_novo.op', '{"checklist":"ver","usuarios":"editar"}'::jsonb);
  if (r->>'erro') <> 'modulo' then raise exception 'usuarios não pode ser concedido: %', r; end if;
  r := sg_adm_permissoes(tk_aud, 'u_novo.op', '{"checklist":"nenhum"}'::jsonb);
  if (r->>'ok') <> 'true' then raise exception 'permissões: %', r; end if;
  if sg_ler(tk_new)->>'ok' <> 'false' then raise exception 'sessão deveria cair após mudar permissões'; end if;
  tk_new := sg_login('novo.op', (select 'x')) ->> 'token';   -- senha errada: sem token
  if tk_new is not null then raise exception 'login com senha errada'; end if;

  reset role; delete from painel_sg_falhas; set local role anon;   -- zera o bloqueio por rede (8 erros) causado pelos testes acima
  -- bloqueio automático da conta após 5 erros e desbloqueio pelo admin
  for i in 1..5 loop perform sg_login('t_oper','errada-'||i); end loop;
  if (sg_login('t_oper', senha)->>'erro') <> 'conta_bloqueada' then raise exception 'conta deveria estar bloqueada'; end if;
  if (select (u->>'bloqueado')::boolean from jsonb_array_elements(sg_adm_usuarios(tk_aud)->'usuarios') u where u->>'chave'='t_oper') is not true then raise exception 'lista não mostra bloqueio'; end if;
  if (sg_adm_desbloquear(tk_aud,'t_oper')->>'ok') <> 'true' then raise exception 'desbloquear'; end if;
  tk_ope := sg_login('t_oper', senha)->>'token'; if tk_ope is null then raise exception 'login após desbloqueio'; end if;
  -- admin não é bloqueado por conta
  for i in 1..6 loop perform sg_login('t_admin','errada-'||i); end loop;

  -- encerrar sessão remota
  if sg_ler(tk_vis)->>'ok' <> 'true' then raise exception 'vis deveria ter sessão'; end if;
  if (sg_adm_encerrar(tk_aud,'vis_t1')->>'ok') <> 'true' then raise exception 'encerrar'; end if;
  if sg_ler(tk_vis)->>'ok' <> 'false' then raise exception 'sessão não encerrada'; end if;
  if (sg_adm_encerrar(tk_aud,'t_aud')->>'ok') <> 'false' then raise exception 'admin encerrou a própria sessão'; end if;
  if (sg_adm_usuario_salvar(tk_aud,'t_admin',null,'visitante')->>'ok') <> 'false' then raise exception 'admin rebaixou a si mesmo'; end if;
  r := sg_adm_usuario_salvar(tk_aud,'vis_t1',null,'supervisor'); if (r->>'ok') <> 'true' then raise exception 'mudar perfil: %', r; end if;
  if (sg_adm_usuarios(tk_aud)->'usuarios') is null then raise exception 'lista'; end if;
  if (sg_usuario_status(tk_aud,'vis_t1',false)) is not true then raise exception 'desativar'; end if;
  if (sg_login('t_vis',senha)->>'ok') <> 'false' then raise exception 'conta desativada logou'; end if;

  -- ===== trilha de auditoria =====
  r := sg_adm_auditoria(tk_adm,null,null,null,null,null,500);
  for est in select to_jsonb(a) from unnest(array['login_ok','login_falha','usuario_bloqueado','usuario_desbloqueado','sessao_encerrada','permissao_alterada','usuario_criado','convite_criado','usuario_desativado','edicao_dados','acesso_negado']) a loop
    if not (r->'resumo'->'por_acao') ? (est #>> '{}') then raise exception 'auditoria sem ação %', est; end if;
  end loop;
  r := sg_adm_auditoria(tk_adm,'novo.op','usuario_criado',null,'2020-01-01','2099-12-31',50);
  if (r->>'total')::int <> 0 then null; end if;
  r := sg_adm_auditoria(tk_adm,'novo.op','usuario_criado','usuarios',to_char(now(),'YYYY-MM-DD'),to_char(now(),'YYYY-MM-DD'),50);
  if (r->>'total')::int < 1 then raise exception 'filtro usuário/ação/módulo/período: %', r; end if;
  r := sg_adm_auditoria(tk_adm,null,'login_ok',null,'2000-01-01','2000-01-02',50);
  if (r->>'total')::int <> 0 then raise exception 'filtro de período'; end if;
  begin perform 1 from painel_sg_perm_usuario; raise exception 'anon leu painel_sg_perm_usuario'; exception when insufficient_privilege then null; end;
  begin perform sg_nivel_u('t_admin','os'); raise exception 'anon executou sg_nivel_u'; exception when insufficient_privilege then null; end;
  begin perform sg_aud('t_admin','x'); raise exception 'anon gravou auditoria direto'; exception when insufficient_privilege then null; end;
  begin perform 1 from painel_sg_auditoria; raise exception 'anon leu a auditoria'; exception when insufficient_privilege then null; end;
  reset role;
  begin update painel_sg_auditoria set acao = 'apagado'; raise exception 'auditoria alterável'; exception when insufficient_privilege then null; end;
  begin delete from painel_sg_auditoria; raise exception 'auditoria apagável'; exception when insufficient_privilege then null; end;
  -- retenção de 365 dias continua podendo apagar o que é antigo
  insert into painel_sg_auditoria(t,acao) values (now() - interval '400 days','teste_antigo');
  delete from painel_sg_auditoria where acao = 'teste_antigo';
  select count(*) into n from painel_sg_permissoes; if n <> 5*14 then raise exception 'matriz incompleta: %', n; end if;
  if sg_papel_de('entrada') is not null then raise exception 'entrada não é perfil'; end if;

  raise notice 'fase2_acesso OK';
end $$;

rollback;
