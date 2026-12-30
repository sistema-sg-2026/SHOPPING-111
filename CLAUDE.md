# Painel de Serviços Gerais — Teresina Shopping

Decisões de arquitetura e segurança (sem segredos neste arquivo).

- App em arquivo único (`index.html`), hospedado no GitHub Pages; dados no Supabase (projeto `sg-teresina-shopping`, tabelas `painel_sg_*`).
- Nenhuma tabela é acessível pelo navegador: RLS ligado e sem permissões para `anon`. Todo acesso passa por funções RPC `SECURITY DEFINER` (`sg_*`), que validam o perfil no servidor.
- Login: `sg_login(usuario, senha, codigo)` devolve um token de sessão aleatório (vale até as 04:00 do dia seguinte, mínimo 8 h; ver 'Login uma vez por dia'). As funções recebem o token, nunca a senha.
- Entrada: usuário `entrada` com senha compartilhada só leva à tela de cadastro (a pessoa cria usuário e senha e vira visitante; limite 5 cadastros/hora por rede; admin fecha ou troca a entrada). Supervisores são criados pelo admin (perfil não é escolhido por quem se cadastra).
- Usuários fixos (admin, um por supervisor, visitante; admin cria novos visitantes). Senha inicial temporária de uso único, troca obrigatória no primeiro acesso (admin tem senha única definida pelo responsável).
- Senhas: bcrypt (custo 8) em `painel_sg_config`, comparação sem diferenciar maiúsculas. Bloqueio de 15 min após 8 erros por endereço de rede. Senha temporária de uso único (`trocar=true`), troca obrigatória no primeiro acesso, mínimo 10 caracteres com letras e números.
- MFA (TOTP): o código existe no servidor, mas NÃO é exigido (desativado a pedido do responsável). Pendência de risco: administrador só com senha.
- Perfis: admin (tudo), supervisor (checklist próprio, estoque dos DMLs, comentários), visitante (só leitura). Funcionário desligado: admin bloqueia em Minha conta (sessões encerradas na hora).
- Auditoria em `painel_sg_auditoria` (logins, falhas, trocas de senha, MFA, bloqueios, backups, zerar painel). Visível só ao admin.
- Backup: snapshot do estado em `painel_sg_backups` (automático nas gravações do admin, a cada 30 min no máximo, e antes de zerar/restaurar/purgar). Teste de restauração em área isolada e restauração pela tela Minha conta. Fotos não entram no snapshot.
- Retenção/LGPD: fotos > 180 dias e exclusão definitiva de itens já excluídos, ambas só pelo admin, com backup antes.
- "Zerar Painel": só admin; exige backup bem-sucedido antes (senão não apaga).
- Front: CSP restritiva, SRI nas bibliotecas (jsDelivr), escape de HTML, validação de imagens (data URL), anti-clickjacking.
- Pendências: ver relatório da Fase 2 (subdomínio do shopping, SSO com o sistema deles, cabeçalhos HSTS no domínio próprio, repositório privado).

## Atualização 14/12/2026
- Sessão persistente: o token fica em localStorage (`pgsg_tk`) e é revalidado por `sg_retomar` ao abrir/recarregar. Validade no servidor: 30 dias no total e 14 dias sem uso. Só "Sair"/"Trocar de conta" (ou bloqueio pelo admin) encerra. Risco aceito: quem usa um computador compartilhado deve clicar em Sair.
- Menu: cabeçalho só com "Serviços Gerais" + logo; rodapé só com "Trocar de conta" e "Sair". "Minha conta" fica no avatar do topo; "Zerar painel" foi para dentro de Minha conta (admin). Zerar preserva equipamentos e almoxarifado.
- Almoxarifado: base de 17/12/2026 (POSICAO_17.xlsx, 135 itens, R$128.286,00; antes 16/12 com 140 itens R$146.246,76 e 15/12 com 139). Botão "Importar posição de estoque (Excel)" só para administrador. `S.almox.aj` (entradas/requisições) é histórico permanente; ao importar, as entradas antigas ganham `ap:1` (já refletidas no relatório) e perdem o botão Desfazer.
- Mapa: só pontos DML (quadrados) são exibidos; pontos "área de limpeza" antigos continuam nos dados, escondidos.
- Equipamentos (`S.equip`): cadastro/edição/exclusão só pelo admin; os demais só consultam. TAG única.
- Dedetização e Preventivas (`S.dedet`): escala por loja/LUC/setor/data/horário/orientações e baixa (Feito com executante e data/hora; Não feito com motivo obrigatório e reagendamento). Só o admin altera. PDF = impressão do navegador (`#docPrint`, "Salvar como PDF") com a logo oficial da barra lateral; Excel via SheetJS (cai para CSV se a biblioteca não carregar). Zerar painel preserva `dedet`.
- Gestão de Resíduos (`S.resid`), Eventos e Apoio Operacional (`S.event`) e Auditorias/Vistorias (`S.audit`): só o admin altera; os demais consultam e exportam. Resíduos: recicláveis = papelão, plástico, óleo, vidro, metal; orgânico é contado à parte; rejeito/destino final = lixo comum, infectante, entulho; % reciclagem = recicláveis ÷ total (kg). Fotos de apontamentos são reduzidas no navegador (máx. 800 px, ~140 KB) e guardadas dentro do estado (`S.audit[].apont[].foto`), sem a tabela de fotos do servidor. Exportações usam `docImprimir` (PDF com a logo) e `docXls` (Excel). Zerar painel preserva os três módulos.

## Cartas de Dedetização (substitui a aba Gestão de Resíduos)
- A aba `resid` foi trocada por `cartas` (`S.cartas={it:[],g:{},imp}`). Os dados antigos de `S.resid` NÃO foram apagados (continuam salvos/preservados em `save()`/Zerar painel), só não têm mais tela.
- `it` = uma linha por loja+data (`loja,luc,data,hora,hora2,stp,obs`); `g[loja|luc|AAAA-MM]` = `{n (nº do comunicado), em (emissão), gen (carta gerada), st (override real/nao)}`. Status do grupo: realizado/não realizado (override ou todas as linhas finalizadas), "Carta gerada" (g.gen), senão "Pendente de carta".
- Importador (`ctImportar`, só admin): lê todas as abas (SheetJS, datas como serial → conversão sem fuso), escolhe a aba com melhor cabeçalho (sinônimos em `CT_SIN`), aceita formato longo (BD: Data/Hora/Descrição/Status) e largo (v1..v5), CSV com `;`. Pré-visualização com mapeamento manual de colunas, escolha de meses (padrão: mês atual em diante) e modo substituir/somar (chave loja+data+hora, preserva status e cartas).
- Carta: `ctCartaHtml` (modelo oficial, A4 retrato, `dp-carta` em `docImprimir`), Nº e data editáveis, Copiar texto, Baixar .doc (HTML), Imprimir/PDF. Marca "carta gerada" só para admin.
- Cartas > "Acompanhamento por dia": itens por data com situação Dedetizada (stp realizada ou grupo marcado realizado), Passou do prazo (data < hoje e não feita), Programada, Cancelada/Reagendada. Admin marca/desfaz item (`ctMarcaItem`, `okt`).

## BI / Dashboard
- Aba `bi` (`renderBI`): KPIs (`BI_KPIS`) e gráficos (`BI_CHARTS`) calculados por `biDados()` a partir de S (almox, itens/dmls/mov, cartas, equip, dias, ocorr). Gráficos em SVG próprio (barras/linhas/pizza-rosca), sem biblioteca externa (evita CDN/SRI/CSP).
- Preferências (blocos visíveis, tipo de gráfico, período, encarregado, setor, painel aberto) em localStorage `pgsg_bi_<usuário>`; nada vai para o servidor. Encarregado/setor valem só para o checklist; período vale para checklist, ocorrências, movimentações e dedetização.
- Exportação: PDF via `docImprimir` (logo + cabeçalho formal) e Excel com uma aba de indicadores + uma aba por gráfico visível.

## Equipe / Funcionários
- Aba `equipe` (`renderEquipe`, estado `S.equipe={f:[],h:[],resp:{},imp}`). `f`: id,nome,mat,cargo,turno,escala,setor,st(ativo|folga|ferias|doente|falta|desligado),de,ate,mot,cob(id do substituto). `h`: histórico de ausências (alimenta o absenteísmo do BI). `resp[ambienteId]=idFuncionario` = responsável por área do checklist.
- Situação efetiva do dia: `fqSit(f,dia)`; fora do período (de/ate) o funcionário volta a "Trabalhando" sozinho; falta sem data vale só o dia. A coluna Escala/folga é só texto (não é interpretada).
- Importador (`fqImportar`) reaproveita `ctLerArquivo`, detecta cabeçalho por sinônimos + fallback por trecho, pré-visualização e mapeamento manual; modo atualizar (por matrícula ou nome) ou substituir base.
- Integrações: requisição do almoxarifado (`aj.fn/fnN`), card de cada área do checklist (`fqLinhaArea`), ocorrência (`o.fn`), equipamento (`op`, `opT`), BI (módulo `eqp`). Só o admin grava (sg_gravar), como os demais módulos novos.

### Equipe — Chamada do dia e Relatório do mês
- Sub-abas `cham` e `mes`. Falta = entrada em `S.equipe.h` `{st:'falta',de:d,ate:d}`; `fqSitData(f,d)` dá a situação em uma data; `fqMarca(id,tipo,d)` (só admin) marca Presente/Faltou (hoje via `fqSetSit`, dias passados direto no histórico). Sem marcação = presente.
- `fqMesCalc(ym)`: conta dias distintos por situação no mês (até hoje); absenteísmo = (faltas+atestados)/(efetivo×dias decorridos). Ranking "Mais faltosos"; exporta PDF/Excel (2 abas). Chamada exporta PDF/Excel com todos os funcionários.

### Proteção contra perda de módulos (15/12/2026)
- Incidente: as cartas de dedetização sumiram do estado na nuvem (14/12 entre 14:35 e 16:15). Causa provável: um admin com versão antiga do painel em cache gravou `S` inteiro sem a chave `cartas` (o `save()` antigo tinha lista fixa de chaves) e sobrescreveu tudo (`sg_gravar` admin = último a gravar vence).
- Correção no servidor (migração `sg_gravar_preserva_modulos`): no `sg_gravar` do admin, se o `S` recebido NÃO trouxer `cartas, equipe, equip, dedet, event, audit, resid, almox`, a chave é copiada do estado atual. Apagar de propósito continua funcionando (o cliente novo envia a chave vazia).
- Restaurado de `painel_sg_backups` id 15: `cartas.g` (3 cartas numeradas). As 458 datas foram reimportadas pelo usuário em 15/12 11:04.
- Aba Preventivas removida do menu em 15/12/2026 (botão retirado; seção, código e dados `S.dedet` preservados).

### Menu agrupado, tema escuro, Preventivas & OS e Gestão de Resíduos (15/12/2026)
- Menu lateral com títulos de grupo (`.nav-grp`): MONITORAMENTO, OPERAÇÃO EM CAMPO, RECURSOS & LOGÍSTICA, CONTROLE TÉCNICO. Tema claro/escuro: botão `#btnTema` no topo, preferência em `localStorage pgsg_tema`, atributo `html[data-tema="dark"]` (variáveis CSS + overrides no fim do primeiro `<style>`).
- `os` (`S.os={l,rem,n}`, só admin grava): OS/preventivas ligadas a `S.equip` por `eq`. Parado = `est==='manut'` ou OS corretiva aberta; disponibilidade = (base sem inativos − parados)/base. Corretiva com "marcar em manutenção" guarda `est0` e restaura o estado ao concluir (se não houver outra OS corretiva aberta). Preventiva com `rec` dias gera a próxima ao concluir. Remanejamento (`S.os.rem`) muda `loc` (e operador) do equipamento similar; "Devolver" restaura. Contador do menu = OS atrasadas.
- `rs` (`S.rs={l}`, só admin grava): pesagens/coletas; situação de cada caçamba = último registro por área+tipo; crítica/cheia gera alerta de retirada; "Retirada feita" cria um registro `colet` com 0 kg (preserva o histórico).
- `sg_gravar` (admin) preserva `os` e `rs` (e os demais módulos) quando o cliente não os envia. Menu antigo "Preventivas" (dedet) segue oculto; `S.resid` (legado) preservado sem uso.

### Visual moderno (15/12/2026)
- Bloco CSS 'Visual moderno' no fim do primeiro <style>: menu como painel flutuante arredondado com item ativo em pílula branca, topbar em cartão, cartões grandes sem borda, controles em pílula (desktop ≥901px); no celular, barra de abas flutuante com aba ativa em gradiente. Seletores com prefixo 'html body' para vencer regras antigas. Só CSS: nenhuma função mudou.
- Tema escuro: bloco 'sobrescritas geradas' (fundos claros fixos -> var(--surface), textos escuros -> var(--ink)); ao criar CSS novo com cor fixa clara, conferir no modo escuro.
- Refinamento de cores/ícones (15/12/2026): paleta navy (#0d2a52/#1f5fbf), ícones traço 1.75 com chip no menu, tons semânticos suaves; bloco 'Refinamento de cores e ícones' no fim do primeiro <style>.
- Tema escuro (legibilidade): --ink #f8fafc, --muted #c0cce0; cinzas fixos viram cinza-claro; cabeçalhos de tabela e placeholders claros. Auditoria de contraste feita por script (texto x fundo efetivo).

## Assistente rápido (chat flutuante, sem IA)
- Botão `#iaBtn`/`#iaBox` no fim do index.html. Funciona 100% no navegador: `TOPICOS` (palavras-chave -> resposta + aba) e `dados()` (totais via `osKpis()`/`rsKpis()`). Não usa servidor, API nem chave. Perfil não muda o que ele mostra além do que o usuário já vê.
- Ao criar abas novas, adicionar um item em `TOPICOS`.
- Uma versão com IA (Edge Function + chave de API) foi descartada por decisão do usuário.

## Equipe > Escala do mês
- Aba "Escala do mês": importa a planilha mensal (cabeçalho "Mês/Ano", colunas Reg./Funcionário/H/dias 1..31; códigos F=folga, LM=licença médica; sequência de 7+ "F" seguidos vira férias; dia "NN - Feriado" na legenda marca feriado). Guarda em `S.equipe.esc[YYYY-MM][idFunc]` (string com 1 caractere por dia: `.` trabalho, `F` folga, `V` férias, `L` licença) e `S.equipe.fer[YYYY-MM]` (dias de feriado). Cria no quadro quem ainda não existe (casa por matrícula/nome).
- Grade por dia: clicar no dia de trabalho (até hoje, só admin) abre Faltou / Atestado / Presente(limpar) com motivo; grava em `S.equipe.h` (st `falta`/`doente`, de=ate=dia), alimenta o Relatório do mês. A escala também alimenta `fqSit/fqSitData` (folga/férias/licença) e as colunas Folgas/Férias do relatório. LM não entra em "atestados".
- A aba "Quadro de funcionários" foi removida do menu da Equipe (código preservado, `#fqQuadro`); a tela inicial da Equipe é a Escala do mês.
- Abas Chamada do dia, Relatório do mês e Áreas e responsáveis removidas do menu da Equipe (código e dados preservados; `renderEquipe` força `U.sub='esc'`). Só a Escala do mês fica visível.
- Correção: a Equipe mantém Escala do mês, Chamada do dia e Relatório do mês (faltosos). Só "Quadro de funcionários" e "Áreas e responsáveis" ficam fora do menu.

## Processos e Planta > Fluxos Operacionais (BPMN)
- `PROCS` agora é um catálogo: 3 fluxos legados (limpeza, abast, nc; raias fixas `LANES`) + `manut` (Solicitação de Manutenção, 7 etapas) + 23 modelos gerados por `fxTpl()` (categorias em `FX_CATS`, nomes em `FX_NOMES`). Para criar um fluxo novo: acrescentar o nome em `FX_NOMES` (modelo padrão) ou chamar `fxTpl(id,cat,nome,main,overrides)`.
- Dados do usuário em `S.fx={cfg:{[fluxo]:{[etapa]:{resp,apr,h,evid[]}}},runs:[chamados],n}`. Chamado: `{id,f,num,tit,loc,sol,desc,t0,tin,cur,st,pri,due,fim,retr,v,va,h:[histórico]}`. Engine genérico `fxAvanca`: tarefas seguem o 1º fluxo de saída; gateway segue 'Sim'/'Não' (Não = retrabalho, volta à Execução); etapa `pri` define prioridade/SLA (Crítica 4h, Alta 24h, Média 72h, Baixa 7 dias); evidências obrigatórias precisam de marcação para avançar. Indicadores em `fxInd`. Exportações `fxPdf`/`fxXls` (logo via docImprimir/docCab).
- Só administrador escreve (config, novo chamado, avançar). Supervisor não acessa a aba Processos. Migration `20261215000005_sg_gravar_preserva_fx.sql` inclui `fx` na lista de módulos preservados (aplicar no Supabase novo; sem ela o app funciona, só perde a proteção contra cliente desatualizado).
- Importação da escala lê a cor da fonte do .xlsx (parser próprio de zip/XML em `fqXlsxVermelhos`): F vermelho = férias, F preto/azul = folga. Sem cor legível (CSV) vale a heurística de 7+ dias seguidos.
- Equipe agora tem 4 abas: Escala do mês (grade), Escala do dia (mês + botões 1..31 e setas; mostra Trabalhando/De folga/De férias/Licença), Chamada do dia e Relatório do mês. Na grade: botão "Atestado" ao lado do nome (início e fim -> grava `h` st `doente` com de/ate via `fqSetSit`), clique na célula = Faltou/Atestado/limpar, e "Apagar escala do mês" (mantém faltas/atestados e o quadro). A importação detecta o mês em qualquer célula acima do cabeçalho (ou pede o mês).

### Atestado / Licença médica (Equipe → Escala do mês)
- Botão "Atestado / LM" por pessoa (`fqAtestadoForm`): tipo Atestado ou Licença médica, início, fim ou "sem data de retorno". Grava em `S.equipe.h` com `st:'doente'`; LM leva `tp:'lm'`.
- LM sem fim cobre os dias até hoje/até o fim do mês (célula `LM`, classe `c-l`) e não conta como atestado nos totais. Botão "Voltou" (`fqVoltou`) fecha os afastamentos em aberto no dia anterior à volta.
- Escala do dia tem colunas "Licença médica" e "Atestado" a partir do histórico.
- No mesmo botão há a lista 'Já lançados' com **Remover** para apagar atestado/LM lançado por engano.
- Botão vermelho 'Remover atestado' na linha da pessoa (fqRemAtestado) apaga todos os atestados/LM dela, com confirmação.
- Turma 12x36 (fqTurma): deduzida da escala (dias sem marca = trabalha; F = folga). >=75% dos dias em ímpares => Ímpar, em pares => Par, senão 'Outra' (sem selo). Selo ao lado do nome, filtro #feTu (U.tu) na grade e na Escala do dia.
- **Projeção 12x36** (`fqEscGet`/`fqEscMeses`/`fqEscProj`): meses sem planilha importada (de 6 meses antes a 12 depois) são calculados, não gravados: continua a alternância de dias a partir do mês importado mais próximo, só para quem tem turma Ímpar/Par. Não projeta férias/licenças/feriados. Aviso "projetada" na grade; importar a planilha real substitui. Selo/filtro de turma só na Escala do mês (não na Escala do dia).
- Botão "Atestado / Férias": o formulário tem tipo Atestado, Licença médica ou Férias (histórico `st:'ferias'`, célula FÉRIAS). "Remover atestado/férias" e "Voltou" também valem para férias lançadas.
- Botão '+ Adicionar funcionário' (fqNovoFunc) na Escala do mês: nome, matrícula, turma Ímpar/Par/Todos os dias, turno, cargo; gera a linha nos meses importados (alternância ancorada no 1º mês importado) e os meses projetados seguem.
- (Atualização) O rótulo '(projetada)' e o aviso foram removidos a pedido do usuário; meses projetados aparecem como os importados.
- Botão único '+ Adicionar / remover funcionário' (fqNovoFunc): abas Adicionar e Remover (busca + Remover com confirmação; apaga histórico e linhas da escala). Legenda de cores da grade removida.
- (Atualização) A aba 'Remover' virou 'Desligar': f.st='desligado' + f.dl (data); sai da grade a partir do mês do desligamento e da escala do dia depois dele; histórico mantido; lista 'Desligados' com Reativar.
- Lista de meses da escala (fqEscMeses): mês atual primeiro, depois os próximos (12) em ordem, e por fim os 6 anteriores; acompanha a data de hoje.
- Encarregados (ENC_DEF) mantêm os nomes originais (decisão do usuário). Funcionários da aba Equipe: botão 'Trocar todos os nomes por nomes fictícios' (fqFicticio, aba Desligar) troca nome/matrícula, limpa motivos e log; irreversível e sincroniza. Nomes reais NÃO estão no repositório (vêm da planilha importada).
- Aviso vermelho 'Dados sensíveis' (fqBannerFic) no topo da Equipe para o admin enquanto E.fic não for true; botão 'Trocar por nomes fictícios' abre a confirmação de fqFicticio. Nova importação de planilha zera E.fic.

### Fluxos: tempo estimado e desenho sem cortes
- Cada etapa tem tempo estimado de atividade em minutos (`fxDur`: ajuste do admin em "Configurar etapa" > `S.fx.cfg[f][etapa].dur`, senão `dur` do modelo, senão o 1º número do SLA, senão 10 min tarefa / 5 min decisão). É trabalho efetivo, sem esperas; o SLA continua sendo o prazo máximo. Padrões: abertura 10, triagem 15, classificação 5, encaminhamento 15, validação 15, encerramento 10 e a execução por fluxo em `FX_DUR_EXEC` (valores de referência, não medidos). `fxCiclo` soma o caminho feliz (gateway segue "Sim") e aparece como card "Tempo estimado do ciclo", no resumo/PDF/Excel e dentro de cada caixa ("≈ 15 min").
- `bpmnSvg` calcula a folga acima/abaixo dos rótulos de decisão e de fim e cresce o SVG/raias; testado nos 27 fluxos (nenhum texto fora da área). Antes o rótulo da decisão da última raia era cortado.
- Chamada do dia: removido o aviso "Sem escala importada" (a escala dos meses sem planilha é projetada).
## Fase 2 — Controle de acesso (branch `fase2-controle-acesso`, ainda NÃO aplicada ao banco)
- Plano e diagnóstico: `docs/FASE1_DIAGNOSTICO.md` (arquivo local, fora do Git por ser repositório público). Fase 1 aprovada em 17/12/2026.
- **Separação de funções (migration 8, decisão de 17/12/2026)**: o AUDITOR vê todos os módulos (somente leitura), a trilha de auditoria e GERENCIA os acessos (convites, perfil e módulos por usuário, desbloquear, encerrar sessões, ativar/desativar, redefinir senha). O ADMINISTRADOR tem acesso total aos módulos e lê a trilha, mas NÃO gerencia usuários, acessos nem senhas (RPCs de gestão exigem papel `auditor`). Novo usuário: o auditor gera um código de convite (uso único, 7 dias, só o hash fica no banco) com perfil e módulos; a pessoa usa o código na tela de cadastro (`sg_cadastrar` com `p_codigo`) e cria o próprio usuário e senha, que o auditor nunca vê. Sem código, o cadastro pela porta `entrada` continua criando visitante. Limite: quem tem o código poderia usá-lo antes da pessoa (uso único, expira, fica na auditoria). Primeiro auditor: `supabase/seed/criar_primeiro_auditor.sql`, rodado pelo TI. Auditor não grava dados dos módulos (`sg_gravar` recusa).
- **Convite como porta (migration 9, 17/12/2026)**: ao gerar o convite o auditor informa um nome breve (`obs`, mín. 3 caracteres). A pessoa entra na tela de login com usuário = nome breve e senha = código; `sg_login` devolve `cadastro/convite` (sem sessão) e abre a criação de usuário e senha (`sg_cadastrar` aceita p_eu = nome breve, p_es = código). A conta `entrada` continua valendo para cadastro de visitante sem convite.
- **Criação manual (migration 10, 17/12/2026)**: além do convite, o auditor pode criar o usuário com senha TEMPORÁRIA (`sg_aud_usuario_criar`; mín. 6 caracteres; a mesma senha pode servir para várias pessoas). `trocar=true`: no primeiro acesso a pessoa troca a senha (e pode trocar o usuário). A senha temporária não é guardada em claro nem devolvida; o auditor a conhece porque a definiu. Proteção deliberadamente simples nesta fase de escopo (decisão do responsável).
- **Perfis**: admin, supervisor, operacional (equipe de limpeza), visitante (+ conta `entrada`, que só leva ao cadastro). Perfil é coluna `painel_sg_config.papel` (migration 6; gatilho dá `visitante` a conta nova sem perfil). Sem o perfil "gestor"/"operador" do rascunho anterior.
- **Módulos** (`painel_sg_modulos`): visao, bi, checklist(`dias`,`audit`), resid(`rs`,`resid`), event, coment(`ocorr`,`coment`), estoque(`itens`,`dmls`,`mov`), almox, equip, os, equipe, cartas(`cartas`,`dedet`), proc(`fx`), usuarios (só admin). Matriz padrão em `painel_sg_permissoes`; exceção por usuário em `painel_sg_perm_usuario` (migration 7). Nível efetivo = `sg_nivel_u(chave, modulo)`.
- Padrão: supervisor edita checklist/resid/event/coment/estoque/almox(requisição)/equip(defeito)/os/equipe(chamada) e só vê visão/BI/cartas/processos; operacional só registra comentários/ocorrências e vê o estoque (admin pode elevar por usuário); visitante só vê visão geral e BI.
- **Servidor (migration 7)**: `sg_ler` remove módulos 'nenhum' e devolve `niveis`; quem tem BI recebe os dados que alimentam os gráficos e a Equipe vem anonimizada (`sg_equipe_anon`: "Funcionário N", sem matrícula/motivo). `sg_gravar` não-admin faz mescla por módulo só com nível 'editar' (checklist por dia, listas por id, equip só `est`, almox só `aj`, equipe só situação/histórico, sem incluir/desligar). Tentativa de gravar em módulo 'nenhum' devolve `false` e grava `acesso_negado`; em módulo 'ver' é ignorada em silêncio (cópia local velha não pode derrubar o salvamento). Fotos exigem checklist.
- **Contas**: 5 senhas erradas bloqueiam a conta 30 min (`falhas/ult_falha/bloq_ate`); admin não é bloqueado por conta (só por rede) e desbloqueia pelo painel. Mudar perfil/permissão encerra as sessões do usuário.
- **Auditoria**: coluna `modulo`; ações login_ok, login_falha, usuario_bloqueado/desbloqueado, senha_resetada, sessao_encerrada, permissao_alterada, usuario_criado/ativado/desativado, edicao_dados (1 por usuário+módulo a cada 10 min), acesso_negado. Tabela imutável por gatilho (sem UPDATE; DELETE só >365 dias, retenção). Consequência: não dá para apagar a coluna de IP por UPDATE (precisa desligar o gatilho).
- **Tela** "Auditoria & Usuários" (menu ADMINISTRAÇÃO, só admin): usuários (criar, perfil/módulos, redefinir senha, desbloquear, encerrar sessões, ativar/desativar) e trilha com filtros + CSV. RPCs `sg_adm_*`. Front: `podeVer/podeEd/nivelMod`, `viewOk`, `navPerfil`; as travas `SB_PAPEL==='admin'` de event, auditorias, os, resíduos e chamada viraram `podeEd(módulo)`.
- Limites conhecidos: a requisição de almoxarifado do supervisor grava só `aj` (se a tela alterar mais coisas, o servidor descarta); visitante recebe `dias` e demais dados dos gráficos mesmo sem a tela do checklist; `pedirAdmin()` continua em importações/entradas do almoxarifado.
- Testes: `supabase/tests/fase2_acesso.sql` (4 perfis, escrita/leitura, bloqueio, sessões, auditoria imutável; contas e dados fictícios, BEGIN/ROLLBACK) e `supabase/tests/permissoes.sql` (0 linhas). Rodados em Postgres 16 local descartável, NÃO no Supabase. Migrations 6 e 7 não foram aplicadas a nenhum banco.
- Achado pendente: `sg_login` compara a senha em minúsculas (`crypt(lower(senha))`). Corrigir exige redefinir as senhas; decisão pendente.

## App instalável (PWA, 17/12/2026)
- `manifest.webmanifest`, `icon-192.png`, `icon-512.png`, `icon-maskable-512.png` e `sw.js` na raiz. O service worker é mínimo (só repassa à rede, sem cache), para nunca prender uma versão antiga. CSP ganhou `manifest-src 'self'` e `worker-src 'self' blob:`. Android/Chrome: menu ⋮ > Instalar app. iPhone: Safari > Compartilhar > Adicionar à Tela de Início.
- Celular (≤600px): barra de baixo com 4 atalhos fixos por perfil (Início, Checklist, Ocorrências, Estoque; completa com os demais se faltar) + botão **Mais**, que abre uma gaveta (`#maisSheet`) com grade de cartões grandes e busca para os outros módulos do perfil. Até 5 módulos disponíveis, não há "Mais". Selo de pendências soma os módulos escondidos. Código em `montaApp`/`marcaAba`.
- Celular (≤600px), modo enxuto: cartões com ícone (`statCard`, `.mini`, `.pc`, `.qa`, hero) usam ícone ao lado do número, sem texto de apoio; ações rápidas numa linha e pendências em barras. Tudo por CSS no fim do primeiro `<style>` (blocos "Celular: ...").

## Importações pelo auditor e pelo administrador (migration 11, 17/12/2026)
- Decisão do responsável: AUDITOR e ADMINISTRADOR respondem pelas importações de arquivo (almoxarifado, cartas de dedetização, escala da equipe). Front: `podeImp()` (admin ou auditor) governa `pedirAdmin()`, `ctImportar`, `fqImportar`, `fqEscImportar`; classe `r-imp` no body mostra os botões `.so-imp`/`[data-alximp]`. Supervisor/operacional/visitante não importam.
- Servidor: `sg_gravar` trata `auditor` como `admin` (backup automático + proteção de módulos) e `sg_nivel_u` dá 'editar' ao auditor em todos os módulos. Gestão de usuários/senhas continua só do auditor; o admin segue sem ela. Isso substitui a regra anterior "auditor somente leitura" (e "sem admin ninguém edita dados": agora o auditor também edita). Backup das permissões antigas: tabela `painel_sg_bkp_perm_17dez` (apagar depois, com OK do responsável).

## QR do checklist por LOCAL (migration 15, 18/12/2026; substitui o QR por unidade das migrations 12/13)
- Cada LOCAL/checklist (ambiente `u{n}-a{i}` de `AMB_BASE`, 43 ao todo, ex.: "Limpeza Mall piso térreo - 1", "Banheiro Feminino", "Checklist de Limpeza - Banheiros") tem o seu QR fixo + tag de 12 caracteres. Decisão do responsável: o QR leva direto ao local, nunca ao painel geral nem ao grupo de unidades.
- Navegar por unidades e listas é livre. Ao abrir um local (`abrirAmb(id)` -> `qrGarante(id)`) no checklist de HOJE por quem pode editar (`podeEd('checklist')`: admin, auditor, supervisor), aparece o modal "Leia o QR do local" (câmera BarcodeDetector ou digitar a tag). QR de outro local é recusado ("Este QR é de X. Leia o QR de Y"). Locais criados depois (ids fora do padrão) não exigem QR. Dias anteriores e perfis só de leitura não pedem QR.
- Link do QR (`?qr=<codigo>`) aberto pela câmera do celular: `qrProcessa` valida, libera o local, ajusta filtro "todas", unidade e `UI.sel` e abre o detalhe do local.
- Servidor: `sg_qr_validar(tk, codigo)` devolve o id do ambiente (ou null) e audita `checklist_qr`/`checklist_qr_invalido`; tabela `painel_sg_qr_ambiente` (ambiente, hash SHA-256; RLS, sem grants). Códigos reais NÃO ficam no repositório (público); só o hash no banco. Trocar: `update painel_sg_qr_ambiente set codigo_hash = encode(digest('NOVO','sha256'),'hex'), trocado_em = now() where ambiente='u1-a4';` e reimprimir.
- Liberação NÃO é mais do dia inteiro (ajuste de 18/12): vale só enquanto o local está aberto (`UI.qrAbre===UI.sel`). Voltar à lista, trocar de aba, de dia ou recarregar apaga a liberação e o QR é pedido de novo; cada local exige o seu QR, e o botão "Próximo pendente" some quando o próximo local exigiria QR. Limites: BarcodeDetector só no Chrome/Android (iPhone/desktop: câmera do celular abre o link, ou digitar a tag; jsQR é opção futura); a trava é no front e quem fotografar o QR de um local pode usá-lo de longe.

## Login uma vez por dia (migration 14, 18/12/2026)
- Decisão do responsável: a sessão NÃO dura mais 30 dias. `sg_login` grava `expira = sg_sessao_fim()`: o próximo corte das 04:00 (America/Fortaleza), com no mínimo 8 horas de vida. Passado o corte, `sg_retomar` falha e o painel pede usuário e senha. A migration também encurtou as sessões já abertas. Substitui a regra de 14/12 (30 dias total / 14 dias sem uso; o limite de 14 dias sem uso continua valendo, mas o corte diário vem antes). "Sair"/"Trocar de conta" continuam encerrando na hora.
- Para mudar o horário do corte ou o mínimo: editar só `sg_sessao_fim()` (uma função). Opção futura discutida: regra mais rígida só para administrador/auditor (ex.: 4 h).

## Trilha só do auditor e exclusão de conta (migration 16, 18/12/2026)
- Decisão do responsável: o ADMINISTRADOR não vê mais a aba "Auditoria & Usuários" nem a trilha (`sg_adm_auditoria` só responde ao auditor; `viewOk('adm')` só para auditor). Substitui as frases anteriores de que o admin lê a trilha.
- Botão vermelho "Excluir conta" por usuário (só auditor): abre modal que pede a SENHA DO PRÓPRIO AUDITOR (`sg_aud_usuario_excluir(tk, chave, senha)`). Senha errada não exclui e fica na trilha (`exclusao_senha_errada`). Exclui definitivamente conta, permissões individuais e sessões; a trilha mantém os registros e ganha `usuario_excluido` com o nome. Não exclui a si mesmo, a conta `entrada` nem o último auditor/admin ativo. Irreversível (sem backup da conta).

- **QR desligado temporariamente (18/12/2026)**: durante o teste do checklist pelos supervisores, a constante `QR_ATIVO=false` (perto de `qrPrecisa` no index.html) dispensa o QR/tag ao abrir os locais. Banco, tabela de hashes, modal e PDFs seguem prontos. Para religar: trocar para `true` e publicar.

- **Checklist visível a todos (18/12/2026)**: supervisor agora vê o checklist de TODOS os encarregados (filtro "Todos os encarregados" sem senha) e abre qualquer local em modo só leitura; só edita os locais do seu encarregado ou sem encarregado (`soVer(a)` desabilita campos/salvar; "Limpar hoje" só limpa os editáveis). Auditor entra como administrador no filtro (sem senha de encarregado) e vê/edita tudo. Antes: "Você só acessa os seus próprios checklists".

- **Checklist no celular (18/12/2026)**: ao abrir um local (≤600px) o painel entra em modo preencher (`body.cl-det`): esconde cabeçalho, indicadores, dia, passos e a barra de abas; sobram "Voltar", o local, Sim/Não limpo em botões grandes, tarefas, fotos, "Satisfação e sugestão" recolhida e "Salvar registro" fixo embaixo. Nas listas (`body.cl-lista`): sem banner, dia e progresso em uma linha, linhas e cartões de unidade enxutos (sem subtítulos, DML nem "Ver checklists"). Tudo CSS no fim do primeiro `<style>` + classes `mob-x`/`m-no`; desktop não muda.

## Modo treinamento do checklist (18/12/2026)
- `MODO_TREINO=true` (index.html, perto de `blankAmb`): o checklist mostra só os 30 locais do treinamento (`TR_BASE`; ids `tr-01`..`tr-11` de Michalany `e1` e Maria `e4`; `tr-12`..`tr-30` de Auridete `e2` e Wagno `e3`: 6 DMLs, Estacionamento, Jardim, Portarias 06/07/09, Mall Superior e Passarela, Corredores de Serviços e Docas, DL, 7 banheiros masculinos): PA1/PA2, Portarias 01/02/04/05, Mall Entradas, Mall Revitalização e 7 banheiros femininos (WC Átrio Superior, PA2, Doca 02, PA1, Átrio Térreo, Acesso ADX, Setor 17), com as tarefas enviadas pelo responsável (`TR_PLANO`). Os 43 locais originais e o histórico (`S.dias`) NÃO foram apagados: `load()` só filtra a lista; `commitDay` preserva registros de ids fora da lista. Para voltar ao checklist completo: `MODO_TREINO=false` e publicar. Wagno e Auridete (e todos) veem os locais em modo só leitura.
- Migration 17: `sg_gravar` (supervisor/operacional) mescla o dia por LOCAL (`sg_mescla_dia`: vale o registro com `data` mais recente; local ausente mantém o do servidor). "Limpar registro" envia um registro `pendente` com data (`a.clr`) para propagar. Corrige a corrida em que dois celulares gravando no mesmo dia apagavam o registro um do outro.
- Escala dos supervisores (informada pelo responsável): dupla A = Wagno e Michalany; dupla B = Maria e Auridete; uma dupla trabalha num dia e a outra no seguinte. O painel ainda NÃO segue essa escala (cada local tem os seus encarregados fixos); decidir depois se os quatro preenchem tudo ou se a escala é automática.

- **QR só para quem tem o sistema (18/12/2026)**: link de QR (`?qr=`) aberto num aparelho que nunca usou o sistema (sem `pgsg_dev`/`pgsg_tk`/`pgsg_v3` no localStorage) é levado a um endereço que não existe (`/pagina-nao-encontrada`) e o servidor devolve um 404 de verdade, que não some (script no `<head>`; a 1ª versão só escrevia uma página 404 e o app aparecia depois de alguns segundos). A marca `pgsg_dev` é gravada no primeiro login. É só visual: o site é público (GitHub Pages) e quem abrir o endereço normal e entrar com usuário e senha usa o sistema; bloqueio real por rede/domínio fica para a TI.

- **Cores no celular (19/12):** bloco `@media(max-width:600px)` no fim do 1º `<style>` com paleta mais rica só no tema claro: fundo em degradê, hero azul→roxo, cards `.stat` tingidos por tom (`:has(.tone-*)`) com ícone em degradê, faixa azul nas listas de locais/unidades (cor única, sem significado de status), selos vivos, aba ativa azul. Tema escuro e desktop inalterados.

- **Fotos do checklist (19/12):** dois botões lado a lado: "Tirar foto" (`#dFotos`, `capture="environment"`, abre a câmera) e "Escolher da galeria" (`#dFotosG`, múltiplas). Mesmo tratamento no handler; antes um único campo abria só a galeria em alguns celulares.

- **Cores no celular, revisão (19/12):** a 1ª versão (cards multicoloridos, fundo pêssego, hero roxo) foi trocada por um visual limpo inspirado em referências do usuário: um azul vivo como marca, cartões brancos com cantos grandes e sombra suave, ícones em círculo claro, selos suaves, aba ativa azul-claro; verde/vermelho/amarelo só para status.

- **Celular, cabeçalho azul-marinho (19/12):** topbar em degradê marinho (igual à lateral do desktop) com cantos inferiores arredondados e título branco; cartão do topo no mesmo marinho/azul do desktop; marca d'água `#wm` escondida no celular (aparecia por cima dos cartões e deixava o fundo "sujo").

- **Celular estilo aplicativo (20/12):** cabeçalho enxuto, cartões compactos (números 22px, ícones 34px), barra inferior colada na base com indicador dourado (#f2b705, cor da logo) na aba ativa, títulos de seção com filete dourado. Escolha do usuário: "parecido com apps"; incômodos: cores, tamanho, aparência genérica.

- **Painel Geral no celular (20/12):** card "Pendências" também escondido no celular (`m-no`), além de Ações rápidas, Maiores faltas e Atividade ao vivo.

- **Inatividade (21/12):** após 5 h sem uso (`INATIV_MS`), o painel encerra a sessão e pede senha de novo. Controle no navegador: `localStorage pgsg_act` atualizado a cada interação (no máx. a cada 30 s); verificado ao abrir, ao voltar à aba e a cada minuto; `sairPorInatividade()` chama `sg_sair`. Não há checagem no servidor (a sessão no servidor segue a regra de migração 14).

- **Instalação (PWA) (21/12):** o painel já é instalável (manifest, ícones 192/512/maskable, `sw.js` com fetch, servidos pelo GitHub Pages). Cor da barra do app (`theme_color`) trocada de verde para azul-marinho #0d2a52 para combinar com o cabeçalho do celular.

- **Manifesto (21/12):** adicionados `id`, `display_override`, `prefer_related_applications:false` e `categories` para tentar destravar a instalação (WebAPK) num celular que mostra "Não é possível instalar o app". Causa real não confirmada (checagem do Chrome não acusa erro).

- **Escala dos supervisores (21/12):** rodízio automático por dia, alternando todo dia corrido: 21/12/2026 = Maria (e4) e Auridete (e2); 22/12 = Michalany (e1) e Wagno (e3); e assim por diante (`ESCALA_DUPLAS`, `duplaDoDia`, `foraEscala`). Supervisor fora da dupla do dia vê tudo mas só visualiza (campos desabilitados, não salva); faixa "Dupla do dia" na barra do dia. Admin e auditor não são afetados. Regra só no front (o servidor não checa escala). Para mudar a âncora/duplas, editar `ESCALA_DUPLAS` e a data 2026-12-21 em `duplaDoDia`.

- **Painel Geral (21/12):** "Conformidade por encarregado" lista só a dupla do dia (`duplaDoDia(UI.hoje)`).

- **Painel Geral (21/12):** card "Ações rápidas" removido (desktop e celular); "Maiores faltas" ocupa a linha inteira.

- **Fichas do Painel Geral (21/12):** cards "Pendências" (`.pend .pc`) e resumo (`.mini`) redesenhados no tema claro: fundo branco, faixa colorida no topo, ícone em círculo com anel, número grande na cor do tom, botão vazado com seta; mini-cards com número colorido e barra na base. CSS no fim do 1º `<style>`; escuro e celular inalterados.

- **Abas (21/12):** `.seg` (abas/segmentados) no tema claro viram abas com linha-guia e sublinhado em degradê azul→dourado na ativa; rolam na horizontal se não couberem. Exceção: `.form-sec>.seg` (Sim/Não do checklist) mantém o estilo antigo.

- **Fundo (21/12):** marca d'água `#wm` (logo grande transparente no fundo) removida em todas as telas, desktop e celular; fica só a logo da lateral.

- **Menu lateral animado (21/12):** destaque branco `#navInd` desliza entre as abas do menu (mola, `cubic-bezier(.34,1.45,.55,1)`), posição calculada por JS (script no fim do body, MutationObserver + ResizeObserver); respeita `prefers-reduced-motion`. Só no menu lateral; a barra inferior do celular não desliza.

- **Identidade v2 (21/12), liberdade de design do usuário:** conceito "Marinho + Flor" (marinho #0c2750, azul de ação, verde-flor #5fa317 e laranja-centro #f5871f da logo). Bloco "Identidade v2" no fim do 1º `<style>`: tokens `--navy/--flor-*`, animação de entrada só no contêiner `.view.active` (não nos filhos, para não piscar a cada re-render), cartões com elevação ao passar o mouse (mola), botões primários em degradê com press, detalhe laranja no menu lateral, abas azul→laranja, barras verde-flor, pulso no sino e no "ao vivo", janelas/avisos com entrada em mola, flor da marca bem sutil no canto do cartão do topo, `prefers-reduced-motion` respeitado. Tema escuro intocado.

- **Logo da lateral (21/12):** removido o texto "Serviços Gerais"; só a logo Teresina Shopping, toda em branco (CSS `filter:brightness(0) invert(1)`, sem caixa branca). O `<img>` continua o mesmo (usado nos PDFs).

- **Logo da lateral v2 (21/12):** flor com as cores originais e só o nome "TERESINA SHOPPING" em branco (PNG regerado, texto a partir da linha 146 pintado de branco). O original escuro fica em `data-pdf` no `<img>` e `docLogo()` o usa nos PDFs (fundo branco).

- **Virada do dia às 04:00 (22/12):** `hojeStr()` usa o dia operacional (agora − 4 h, constante `VIRADA_H`). Antes das 04:00 ainda vale o dia anterior; às 04:00 `checkRollover` (a cada 30 s e ao voltar à aba) abre o dia novo com os checklists zerados e o anterior fica salvo no histórico. Vale também para a dupla de supervisores do dia. Mesmo horário do corte do login.

- **Equipamentos cadastrados (22/12, direto no banco, backup em `painel_sg_bkp_estado_20261222`):** 8 itens com TAG provisória SG-EQ-01..08 (Alfa 400, Fox, T1, T12, A5, A750, A780 e drone DJI Mavic 2). Sem localização/quantidade; o admin ajusta TAG e local pelo botão Editar. Os PDFs de manual ficaram fora do repositório.

- **Documentos e manuais (22/12):** card em Processos e Planta (`renderDocs`, `docVer`, `docForm`), guardado em `S.fx.docs=[{id,cat,tit,txt}]` (módulo `fx`, só admin grava; sem migração nova). Categorias: norma, limpeza, equip, outro. Cadastrados direto no banco (backup `painel_sg_bkp_estado_20261222b`): Regimento (capítulo Serviços Gerais), limpeza de móveis por material (Artesian), madeira jatobá (mmcité), tapetes articulados e quantidade de lixeiras. Só o texto; os PDFs não foram hospedados.

- **ATENÇÃO ao gravar direto no banco (22/12):** o estado fica em `painel_sg_estado.dados = {S:{...}, t, filtro}`. Módulos como `equip` e `fx` ficam em `dados->S`, não na raiz, e é preciso atualizar `dados->t` (milissegundos) para os navegadores abertos puxarem a mudança; senão o próximo salvamento deles apaga a edição. Equipamentos (8) e documentos (5) foram regravados assim. Backups: `painel_sg_bkp_estado_20261222`, `...b`, `...c`.

- **Fotos dos equipamentos (22/12):** campo `foto` (data URL JPEG até 380 px) em cada item de `S.equip`; miniatura na tabela e campo "Foto do equipamento" (enviar/remover) no formulário. As 8 fotos iniciais (extraídas dos catálogos/manuais) ficam no mapa `EQ_FOTO` do front (por id `eqcat01..08`) e valem enquanto `foto===undefined`; ao salvar o formulário a foto passa para o registro. Fotos de catálogo de fabricante, sem dados pessoais.

- **Pesagens importadas em Gestão de Resíduos (22/12, direto no banco, backup `painel_sg_bkp_estado_20261222d`):** 55 registros `rsimp001..055` em `S.rs.l` (jan: 19 tickets de úmidos = Orgânico, 88.800 kg; fev: 17 = Rejeito, 73.000 kg; mar: 19 = Rejeito, 92.380 kg; a planilha de março vem em toneladas e foi convertida x1000). Área "Caixa compactadora", status Coletada, sem hora/turno (não constam nas planilhas). Manifestos MTR de nov, CDFs, MRTR, medições e notas NÃO foram lançados (têm dados de empresas e valores; MTR traz quantidade estimada, não pesagem).

- **Pesagens jan–nov/2026 (22/12, atualiza a nota anterior; backup `painel_sg_bkp_estado_20261222e`):** `S.rs.l` agora tem 218 registros `rsimp001..218` (1.027.520 kg). Fontes: planilhas (jan, fev, mar), relatórios de tickets das medições da CTR (jun, jul, ago, out; jan corrigido com o ticket 4953 e fev com os números de ticket) e fotos dos tickets de pesagem (abr, mai, set, nov; lidos à mão, cada ticket conferido por entrada − saída = líquido). Conferência por mês: set bate com o CDF (90,79 t). DOMICILIAR = Orgânico, EXTRADOMICILIAR = Rejeito. Dezembro não tem documento. Para regravar: apagar só os `rsimp*` e inserir de novo (ver SQL com `unnest`).

- **Pesagens importadas removidas (22/12, a pedido do usuário):** os 218 registros `rsimp*` foram apagados de `S.rs.l` (fica 0 registros) e os arquivos de origem foram excluídos. Só resta a cópia `painel_sg_bkp_estado_20261222e` com parte deles (55 registros) até ser descartada.

- **Resíduos, cards do topo (22/12):** passaram de "hoje" para acompanhamento geral: Total coletado no ano (com mês atual e hoje), Reaproveitável/rejeito do ano, Média por mês (com maior mês) e Caçambas críticas. "Coletas pendentes no turno" saiu dos cards (continua o alerta de retirada). Dados: 218 tickets `rsimp*` (jan–nov) + 9 MTRs de dezembro `rsmtr*` com 0 kg aguardando peso.

- **Equipamentos/Resíduos (22/12):** clicar na miniatura do equipamento abre a foto ampliada (modal); botão da aba Resíduos passou a "Adicionar pesagem" (formulário com data, hora, turno, área, tipo, peso, volumes/MTR, status, nível e responsável). "Adicionar equipamento" já aceitava foto.

- **Resíduos, evolução mensal (22/12):** o card "Caçambas e contentores" foi escondido (display:none, código mantido; o alerta de retirada continua) e no lugar entrou "Evolução mensal" (`#rsEvo`): barras de jan a dez do ano, em toneladas, divididas em reaproveitável (verde) e rejeito (vermelho), com a variação do último mês contra o anterior.

- **Resíduos sem Orgânico/Rejeito nos indicadores (22/12, a pedido do usuário):** o tipo atribuído às pesagens era suposição (nenhum documento diz orgânico ou rejeito). Cards: Total do ano, Pesagens do ano (e média por pesagem), Média por mês, Caçambas críticas; gráfico mensal em uma cor só (maior mês em laranja, linha tracejada da média). O campo de tipo continua nos registros e no formulário, só não entra mais nos indicadores.

- **Resíduos (22/12):** card "Caçambas críticas / cheias" removido dos cards do topo a pedido do usuário (o alerta vermelho de retirada imediata continua).

- **Resíduos, filtro e tipo (22/12, a pedido do usuário):** a barra de filtros (data, turno, tipo, área) virou um único seletor de mês ("Todos os meses" ou um mês com pesagem; `UI.rs.mes`) com o total do mês/geral. A coluna e o campo "Tipo" saíram da tabela, do formulário e dos PDF/Excel; o registro novo grava `tp:rej` por padrão e o editado mantém o que tinha (os 218 tickets ainda têm o tipo suposto no banco, sem uso na tela).

- **Botões de adicionar (22/12):** em Equipamentos, "Adicionar equipamento", Editar e Excluir agora valem para admin e auditor (`eqPode()`; supervisor segue só consultando/reportando defeito); antes só admin (o auditor não via os botões). Em Resíduos "Adicionar pesagem"/Editar/Excluir aparecem para quem tem edição no módulo (admin, auditor, supervisor). Equipamento `eqcat09` = Lavadora A16 Alfa Tennant (TAG provisória SG-EQ-09, foto em `EQ_FOTO`; backup `painel_sg_bkp_estado_20261222f`).

- **Menu (22/12):** botão "Preventivas & OS" retirado do menu lateral a pedido do usuário (código da aba `os` e dados `S.os` preservados; o assistente rápido ainda cita a aba, ajustar se for retirada de vez).

- **Calendário e lembretes (22/12):** na Visão Geral, dois cartões (calendário do mês com navegação, hoje destacado e ponto laranja nos dias com lembrete; e lista de lembretes do dia selecionado + próximos). Lembretes ficam em `S.cfg.lemb=[{id,dia,hora,txt,ok}]` (dentro de `cfg`, que já viaja no estado para todos); só admin e auditor criam/marcam/excluem (`calPode()`); os demais perfis apenas veem. Código: `calHtml`, `calForm`, CSS "Calendário e lembretes". Não há aviso/notificação automática no dia: o lembrete só aparece no calendário e em "Próximos lembretes".

- **Calendário (22/12, ajuste):** o cartão "Lembretes" saiu; só o calendário (largura total) com ponto laranja nos dias com lembrete pendente. Clicar no dia abre uma caixa (`calDia`) com os lembretes do dia; admin/auditor adicionam (texto + hora), marcam feito e excluem. Cartão "Maiores faltas" removido da Visão Geral. Cuidado: `openModal` devolve o `#modal` compartilhado, então usar `m.onclick=` (não `addEventListener`, que acumula e dobra os cliques).

- **Visão Geral (22/12):** dias do calendário viraram quadradinhos (hoje com fundo laranja suave; dia com lembrete com borda laranja e ponto) e o cartão "Atividade ao vivo" passou para o lado do calendário (`calHtml(lado)`); "Conformidade por encarregado" ocupa a linha de baixo.

- **Lembretes compartilhados (22/12):** o calendário é o mesmo para todos (`S.cfg.lemb`, viaja no estado para todos os perfis). Admin, auditor, supervisor e operacional adicionam e marcam como feito; só admin e auditor excluem (`calPode`, `calExc`); visitante só vê. Migração no Supabase `sg_gravar_lembretes_calendario` (22/12): `sg_gravar` de supervisor/operacional agora mescla `cfg.lemb` por id (`sg_uniao_id`, validando id, data e tamanho, máx. 3000); backup da função anterior em `painel_sg_bkp_func_20261222` (apagável com OK). Não testado com sessão real de supervisor.

- **BI restilizado (22/12):** indicadores agrupados por módulo (faixa colorida, ícone e cartões com número grande e detalhe), gráficos com barra de destaque e estado vazio compacto ("Ainda sem dados"). Só a tela mudou: configuração (Personalizar), PDF e Excel iguais. CSS "BI: indicadores agrupados e gráficos".

- **Eventos e Apoio restilizado (22/12):** painel com 4 indicadores (cadastrados, em andamento, próximo evento, equipe prevista), eventos em cartões agrupados por estado (Em andamento/Planejados/Concluídos) com data em destaque, e estado vazio explicativo. Funções (filtros, formulário, acompanhamento, PDF/Excel) inalteradas.

- **Processos e Planta: editor de fluxos (22/12):** botão "Editar fluxo" (admin e auditor) abre o modo edição: nova etapa, editar etapa (nome, tipo, raia, tempo, procedimento, saídas/ligações com rótulo Sim/Não), excluir (religa as setas), reorganizar e restaurar padrão. Edições ficam em `S.fx.ed[fluxo]={steps,flows}` (substituem o padrão via `fxAplica()`; original em `PROCS_ORI`). O desenho se reorganiza sozinho (`fxLayout`). Verificação automática das ligações (`fxCheck`) aparece sempre acima do desenho (etapa sem entrada/saída, decisão sem Sim/Não, inalcançável, posição repetida); todos os 30+ fluxos padrão passam. Conexões: etapa pode abrir um painel (`tab`) ou seguir para outro fluxo (`go`), ex.: Limpeza → Tratamento de NC; botões no painel lateral da etapa. Removidas menções à aba "Preventivas & OS" nos textos dos fluxos.

- **BI (22/12):** indicadores em tiras compactas (valor à direita); seletor de setor do BI sem "Geral e Supervisão".

- **Processos (22/12):** card "Chamados" oculto (`hidden`, código mantido); "Documentos e manuais" movido para baixo do Mapa. **Estoque e DMLs:** tabela de itens agrupada por DML (cabeçalho com contagem, chips falta/baixo/ok e barra de itens OK) na visão "Todos os DMLs".

- **BI (22/12):** filtros de encarregado e setor removidos da tela (forçados a "todos"); PDF/Excel mostram só o período.

- **BI reconstruído (22/12) no estilo de painel de referência:** uma seção por módulo (ícone redondo, título e totais em linha à direita) com medidor semicircular de % (cobertura, dedetização, checklists, presença, equipamentos em bom estado) e gráficos em cartões lado a lado. PDF/Excel e Personalizar inalterados.

- **Visão Geral (22/12):** cartões "Checklists limpos" e "Alertas de pendência" passam a somar todas as áreas de todos os encarregados (S.ambientes), não só o filtro.

- **Telas grandes / TV (23/12):** removido o limite de largura (1500px) do conteúdo; `fitTela()` aplica zoom no `html` (min(largura/1500, altura/880), só acima de 1600px de largura) e define `--z`; todos os `vh` do CSS viram `calc(Nvh / var(--z,1))`. Em 1920x1080 e 3840x2160 o painel preenche a tela sem barra horizontal. Não testado em TV real nem com o mapa 3D/planta em zoom.
- Correção (23/12): a troca automática de `vh` corrompeu o logo em base64; restaurado (todas as imagens embutidas conferem com a versão anterior). Cuidado: nunca usar regex global em index.html sem excluir os blocos data:...base64.
- **Menu lateral (23/12):** barra de abas mais larga (292px; conteúdo com margem 320px em telas ≥901px) e botões do menu um pouco maiores.
- **Menu lateral (23/12):** largura 340px, letras 16,5px e ícones 32px; rodapé (Trocar de conta/Sair) sempre visível, menu rola se a tela for baixa. **Maquete 3D:** pixel ratio do WebGL agora multiplica pelo zoom da tela grande (`fitTela`), senão ficava borrada. Não testado com WebGL real (CDN bloqueado no ambiente de testes).

- **Revertido (23/12), a pedido:** zoom automático para TV, menu lateral mais largo/maior e ajuste do 3D foram desfeitos; o painel voltou ao layout de antes (versão do commit "Visão Geral: checklists somam todos os encarregados"). Mantidos BI, Eventos, Processos, DMLs e demais ajustes anteriores.
- **Largura (23/12):** limite do conteúdo subiu de 1500px para 1900px para preencher melhor telas largas (sem zoom).

- **Uso sem internet (23/12):** (1) `sw.js` agora guarda cópia do painel e das bibliotecas (rede primeiro, cópia se offline); (2) falha ao gravar na nuvem não se perde: `pgsg_pend=1`, faixa fixa "Sem internet..." (`#offBar`), nova tentativa a cada 20 s e ao voltar a conexão (`sbEnvia`); enquanto há pendência a atualização automática NÃO sobrescreve o aparelho com a nuvem; (3) se o aparelho já tinha sessão (token `pgsg_tk`, <5 h sem uso) e não há rede, o painel abre com os dados salvos nele (`pgsg_off` guarda papel e permissões da última sessão). Limites: quem nunca entrou naquele aparelho não consegue entrar offline; fotos usam a fila própria; ao reconectar vale "última gravação vence" (admin/auditor substituem tudo; supervisor/operacional mesclam por módulo). Testado com rede simulada; não testado em celular real nem com o service worker em HTTPS.

- 23/12 Maquete 3D corrigida com base no "Mapa de Marcação para IA" (PDF): codigos T-/S-, Armazém Paraíba sem rótulo duplicado (térreo estendido ao extremo direito), Marisa/Armazém sup. em L, Riachuelo com fachada curva, incluidos Âncora 10, BB, Caixa, Parque da Villa, Rest. 01/02, ML05/06 (térreo), Trampolim e ML 02A (superior). Rótulos sem sobreposição (declutter), clique em rótulo, opacidade por piso, Explodir, grade de eixos 20 m, ajuste X/Z do superior. Alinhamento exato entre pisos depende de DWG/DXF.

- 23/12 Maquete 3D: contornos dos blocos encaixados nas paredes da planta (ajuste automatico das bordas, ate ~1 m), Praca de Alimentacao/Renner/Trampolim/Mega Loja 02A refeitos, removidos 42 falsos volumes (escadas, vazios, corredores, equipamentos). Precisao final so com DWG/DXF.

- 23/12 Animacoes: entrada escalonada de cartoes/KPIs, contagem dos numeros dos KPIs (so quando mudam), barras que enchem, elevacao no hover, retorno no clique, tremida no KPI em alerta; respeitam prefers-reduced-motion. Caminhada 1a pessoa da maquete 3D foi descartada pelo usuario (esta no git stash).

- **Checklist especial do dia 25/12/2026 (Natal; Maria e Auridete):** `CHK_DIA_DEF['2026-12-25']` define 14 checklists (ids `n25-01`..`n25-14`, do documento CHECKLIST DE ATIVIDADES dia 25; itens 12 a 14 são da equipe noturna), com 3 a 5 perguntas cada (`CHK_PLANO`). `ambDoDia(dia)` (chamada em `applyDay`) troca a lista só nesse dia e restaura a normal nos outros; `save()` grava sempre a lista normal (`_ambBase`). Registros em `S.dias['2026-12-25']` com ids próprios; os 30 checklists normais não são tocados. Para outro dia especial, adicionar outra data em `CHK_DIA_DEF`.

- **Maquete 3D, ajustes de 24/12/2026** (patch `ajustes()` no IIFE g3d, depois do `CLIP`): Âncora 02 Americanas sem a faixa de lojas 281 a 289 (viraram lojas separadas); Âncora 04 Riachuelo térreo recortada, com as lojas 232A a 237A na fileira de cima; Casas Bahia, Ri Happy e Smart Fit seguem as paredes da planta (Zambyfit 350A/351 separada); marcações baixas (`open:1`, altura 0.06) das Praças de Eventos 01 (octógono) e 02 (círculo) e do quadrado tracejado do térreo = Área da Cidadania (nome informado pelo responsável, `T-CIDADANIA`). Coordenadas medidas sobre `pl_*.jpg` com grade de 0,01.

- **Correções de 24/12/2026 (Cloudflare):** (1) o filtro de encarregado salvo (`sem`) não é mais restaurado ao atualizar a página e, se não houver checklist sem encarregado, `renderKpis` volta para 'todas' (antes zerava os cartões do topo); no Painel Geral o topo conta o setor inteiro; sem itens nos DMLs, os cartões de estoque usam o Almoxarifado. (2) As animações de entrada só rodam ao abrir o painel ou trocar de tela (`body.anim-on`, 1,3 s, `animaEntrada()`), não a cada atualização de dados (causava piscar ao voltar para a aba). (3) Voltar para a aba só recarrega a página após 30 min fora (antes 1 min).

## Escala/Equipe: supervisoras lançam falta e atestado (24/12/2026)
- Antes só o administrador via os botões "Atestado / Férias", "Voltar", "Remover atestado/férias" e clicava nos dias da escala. Agora vale a regra do módulo: `podeEd('equipe')` (admin sempre; supervisor se o nível de "Equipe" dele for "editar" em Auditoria & Usuários). Continuam só do admin: adicionar/remover funcionário, apagar escala do mês, importar escala.
- Se uma supervisora não vir os botões, conferir o nível do módulo Equipe dela.

## Checklist (detalhe): visual com as cores da marca (24/12/2026)
- Bloco CSS no fim da folha de estilos: cabeçalho do local em degradê marinho com filete laranja, títulos com barra laranja, botão "Sim" em verde da flor, tarefas em verde ao marcar, áreas de foto em laranja suave, botão Salvar laranja. Só no tema claro.

## Checklist "não salva" / "não atualiza": causas achadas e correções (24/12/2026)
- **Falha calada no envio:** `sg_gravar` devolve `false` quando a sessão venceu (senha trocada/redefinida, login antigo) ou o servidor recusa. O front ignorava o `false`: ficava "pendente" para sempre, sem aviso, e ainda bloqueava a atualização automática. Agora `sbEnvia` detecta, confere a sessão (`sg_ler`); se venceu, avisa e volta ao login (o que foi marcado fica no aparelho e é enviado depois do login); se não, mostra o aviso "o servidor não aceitou o envio". Após salvar um checklist, se em 7 s ainda não chegou ao servidor, aparece aviso.
- **Perda por tela desatualizada:** admin e auditor gravam o estado inteiro (o servidor só mescla para supervisor/operacional). Uma tela velha deles apagava registros feitos pelas supervisoras. `sbMesclaDias` traz da nuvem, antes de enviar, os registros de checklist mais novos ou desconhecidos e junta.
- Pendente (precisa de autorização para mexer no banco): fazer o servidor mesclar `dias` também para admin/auditor (como já faz para supervisor).

## Visão Geral: cartões "Checklists limpos" e "Alertas de pendência" clicáveis (24/12/2026)
- Clique (ou Enter) no cartão verde abre o Checklist já filtrado em "Limpo" (o que foi feito); no vermelho, filtrado em "Não Limpo". Reaproveita `goTo('limpeza', status)`. `statCard` ganhou o 7º parâmetro `go`.

## Proteção no servidor: admin e auditor não apagam checklists (24/12/2026)
- Incidente: uma gravação de admin/auditor com a tela desatualizada apagou os dias 23 e 24/12 (restaurados do backup `painel_sg_backups` id 99). `sg_gravar` agora, no ramo admin/auditor, une `dias` do servidor com os enviados via `sg_mescla_dia` (vale o registro mais novo por local; dia ou local ausente no envio é mantido). Migração: `sg_gravar_protege_checklists_admin_auditor`. Backups antes: ids 100 e 101.
- Consequência assumida: o administrador não consegue mais "sumir" com registros de checklist por gravação. Corrigir/limpar um registro continua valendo porque gera um registro mais novo (`pendente` com data). Zerar tudo (botão de reset) não apaga mais os dias; se um dia for preciso, fazer por SQL com backup.
- Se algum dia a função `sg_gravar` for recriada, manter o bloco "PROTECAO".

## Modo offline REMOVIDO (24/12/2026)
- Decisão do dono: sem "marcar sem internet e enviar depois". O servidor (Supabase) é a única fonte da verdade.
- Removidos: fila `pgsg_pend`, reenvio a cada 20 s e ao voltar a rede, login offline com sessão salva (`pgsg_off`), cópia de cache no service worker (`sw.js` agora só apaga caches antigos e não guarda nada), regra "mantém o estado local se houver pendência".
- Agora: ao entrar, sempre carrega o estado do servidor (`sbCarrega`). Ao salvar checklist, o envio é imediato (`sbAgora`) e o toast de sucesso só aparece se o servidor aceitou; se falhar, aviso vermelho "NÃO foi salvo" e o rodapé (`#offBar`) permite tocar para tentar de novo. Fotos: o envio é aguardado; se falhar, o registro não é salvo (mensagem no formulário).
- Sessão vencida: aviso e volta ao login.

## Checklist: quem está de folga no dia aparece apagado (24/12/2026)
- Na lista de encarregados, quem não está na dupla do dia (`duplaDoDia(UI.dia)`) vira um cartão cinza "Folga", sem barra verde nem contagem ("Fora da dupla deste dia · só para consulta"); continua clicável para consultar. Muda sozinho ao trocar de dia. Só visual; não altera dados nem permissões.

## Cartas de dedetização: tipo Loja/Quiosque (24/12/2026)
- A carta mostra "dedetização preventiva da **Loja|Quiosque** <nome>". O modal da carta tem o campo "Tipo" (guardado em `dedet.g[chave].tp` ao gerar). Sem escolha, `ctTipoAuto` adivinha: "quiosque/quiosk/kiosk" no nome ou LUC, ou LUC começando com Q + número.

## Cartas de dedetização: tipo Loja/Quiosque (24/12/2026)
- Campo "Tipo" (Loja/Quiosque) no modal da carta, guardado em `dedet.g[chave].tp` ao gerar. Texto: "dedetização preventiva da Loja X" / "do Quiosque X". O sufixo "(Quiosque)"/"(Loja)" no fim do nome é removido do texto e do destinatário. Sem escolha, `ctTipoAuto` adivinha por "quiosque" no nome/LUC ou LUC "Q12".

## Tela cheia dos mapas ficava branca (24/12/2026)
- Causa: `.view.active{animation:vIn ... both}` mantinha um `transform` no ancestral após a animação, e isso faz `position:fixed` virar relativo a ele (o mapa ia para fora da tela). Agora o fill-mode é `backwards` (e há regra `:has(.plt-full,.g3d-full)` que zera animação/transform dos ancestrais). Não voltar a usar `both` em animações de `.view`.

## Relatório do dia em PDF com fotos (28/12/2026)
- Botão "Relatório do dia (PDF)" na barra do dia do Checklist (`relatorioDiaPdf`, usa `docImprimir`, classe `dp-relia`): resumo, tabela com hora/local/por/status/observação e galeria de fotos por checklist (via `getFotos`, do servidor se preciso). Funciona para qualquer dia aberto na barra. As fotos só existem no banco/aparelho, nunca no repositório.
- PDFs/impressões (`docImprimir`): `@page{margin:0}` e a margem de 14 mm vem de uma tabela-moldura (`.dp-wrap`, thead/tfoot espaçadores que se repetem em cada página). Com margem 0 o navegador não imprime o endereço do site (rodapé/cabeçalho do Chrome). Não voltar a usar margem no `@page`.

## Bloco "Pendências" no modelo do cartão azul-marinho do topo (28/12/2026)
- Os 3 cartões (Checklists Não Limpos / Aguardando auditoria / Itens com alerta nos DMLs) usam o mesmo fundo azul-marinho do hero, com vidro, a mesma florzinha do hero no canto e só o ícone/número coloridos (rosa, azul, âmbar), apenas no tema claro (CSS no fim do `<style>`). No celular o bloco fica oculto (como antes).

## Cartas de dedetização: geradas em verde (28/12/2026)
- Linhas com carta já gerada (`G.gen`) ficam com fundo verde claro, faixa verde à esquerda, etiqueta "Carta gerada" verde e botão "Ver Carta" verde; pendentes seguem com "Gerar Carta" azul.

## Cartas de dedetização: número segue o fluxo (28/12/2026)
- Ao abrir uma carta ainda sem número, o campo "Nº do comunicado" já vem com o próximo (`ctProxNum`): maior número das cartas geradas + 1, mantendo os zeros (014 → 015). Só é gravado quando a carta é impressa/copiada/baixada; dá para editar. Sem nenhuma carta gerada, o campo começa vazio.

## Cartas: registros sem loja ficam ocultos (28/12/2026)
- `ctTemLoja`: linhas com nome vazio ou "Loja Vaga ..." (unidade vaga) não aparecem na lista, nos filtros nem nos totais das Cartas de Dedetização. Só ocultam; os dados não são apagados (se o nome for preenchido na planilha e reimportado, voltam).
- Cartas (29/12/2026): gerar/numerar carta, status e importação valem para admin **e auditor** (`podeImp()`); antes só `admin` gravava a carta como gerada (por isso, logado como auditor, a linha não ficava verde). Supervisores não gravam o módulo de cartas.

## Checklist especial de 01/01/2027 (29/12/2026)
- `CHK_DIA_DEF['2027-01-01']`: 19 checklists (ids `n01-01`..`n01-19`) só para esse dia; cada um com "Serviço realizado? / Execução satisfatória? / Registro fotográfico?" + as sub-atividades informadas. Em dia especial os encarregados passaram a ser a dupla escalada do dia (`duplaDoDia`), não mais fixa (`CHK_DIA_ENC` ficou sem uso). O item 19 (Fraldário superior) veio cortado na mensagem: só tem as 3 perguntas padrão. Outros dias não mudam. O dia só abre quando for 01/01 (o calendário não deixa abrir datas futuras).
- Cartas (29/12/2026): os cartões de topo agora fecham a conta: Pendentes + Cartas geradas + Realizadas + **Não realizadas** (cartão novo) = Lojas na relação. Antes as "não realizadas" (todas as datas canceladas) só apareciam numa dica, e a soma não batia.
- Cartas (29/12/2026): o cartão "Cartas geradas" mostra "· próxima: nº XXX" (`ctProxNum`).
- Cartas (29/12/2026): `ctProxNum` = max(maior número gravado, total de cartas geradas) + 1. Motivo: números repetidos/pulados por erro de digitação (ex.: 009, 013, 017, 112, 193 repetidos; 2, 3 e 100 pulados; 2 geradas sem número) deixavam a sugestão atrás da contagem real.

## Cartas - Acompanhamento por dia (29/12/2026)
- Cada loja/dia tem dois botões: **Realizada** e **Não realizada** (abre janela com motivo da lista `CT_MOTIVOS` + detalhes; "Outro motivo" exige texto). Guardado em `item.stp='nrealizada'` + `item.mot`; "Desfazer" limpa ambos. Situação nova `nr` (badge "Não realizada" + "Motivo: ..."), cartão "Não realizadas", filtro de situação e BI (conta junto com canceladas).
- Ao marcar, a lista **não volta mais ao topo nem fecha os dias**: o estado aberto/fechado de cada dia fica em `UI.ct.ab` e `ctRerenderFixo` mantém a rolagem.
- Textos no feminino: Realizada / Não realizada (status do grupo, opções do administrador, cartões).

## Fluxos - formulário de etapa (30/12/2026)
- `fxStepForm` reorganizado em 2 blocos: "1 · O que é esta etapa" (nome, tipo, raia, tempo, "como fazer") e "2 · Para onde segue depois" (setas). O rótulo da seta virou lista (Sempre / Se Sim / Se Não); ao trocar o tipo para Decisão já surgem as linhas Sim e Não; etapa nova já vem com uma seta. Prazo, registro, painel e "continua em outro fluxo" ficam em "Mais opções" (recolhido).

## Auditoria de sistemas - correções (30/12/2026)
Relatório (PDF, não publicado) e correções aplicadas. Backup antes: id 139 (`antes_auditoria_p0`).
- **Trilha do negócio**: nova RPC `sg_evento(p_tk,p_acao,p_det,p_modulo)` (qualquer sessão válida; ações permitidas: acao_confirmada, evento, exclusao, importacao, exportacao, reabertura, reagendamento; limite 400/hora por usuário). O cliente chama `sbEvt` em todo `logEv` e em todo `askConfirm` confirmado, então exclusões/importações/reabertura ficam em `painel_sg_auditoria` com usuário e hora.
- **Cartas**: `ctNumDup` bloqueia gerar/copiar/baixar/imprimir com número já usado (campo fica vermelho) e exige número; botão "Conferir numeração" (`ctFuros`) lista repetidos, pulados e sem número; "Realizada/Não realizada" guardam `oku` (usuário) e mostram "por X em data"; botão **Reagendar** (`ctReagendar`: marca a visita como `reagendada` com `rgto` e cria nova visita com `rgde`); importação avisa linhas com horário inválido (`hbad`).
- **Fotos** (migration `auditoria_trilha_fotos_equipe_backup`): nova tabela `painel_sg_fotos_hist` (RLS ligado); `sg_foto_gravar` guarda a versão anterior ao substituir e audita `foto_gravada`; `sg_foto_apagar` copia para o histórico e audita `foto_apagada`.
- **Equipe**: `sg_gravar` recusa (e audita `acesso_negado/equipe_historico`) gravação de supervisor que reduz o histórico de ausências em mais de 10 registros.
- **Backup**: `sg_bk_auto` mantém os 60 mais recentes + o último de cada dia dos últimos 90 dias (antes só 30 h).
- **Não feito (decisão consciente)**: fusão por id de cartas/outros módulos na gravação de admin/auditor (exige versão-base no protocolo); aviso por módulo na gravação descartada do supervisor (mudaria o retorno de `sg_gravar`); restauração por dia; MFA obrigatório (risco de travar o acesso do administrador); exclusão das tabelas `painel_sg_bkp_*` (destrutivo, precisa de autorização).

## Relatório do último dia na Visão Geral (30/12/2026)
- Card "Relatório do último dia" no topo da Visão Geral (`relOntemDados`/`relOntemHtml`): pega o último dia anterior com registros (não só "ontem", cobre folgas e feriados), mostra limpos/não limpos/pendentes/fotos/observações, quem fez e horários. Botões: "Abrir relatório em PDF" (vai ao dia e chama `relatorioDiaPdf`) e "Ver o dia". Não grava nada e não altera `S.ambientes` (NÃO usar `ambDoDia` para listar: ela muda o estado e não retorna valor).
- Banco: as 5 tabelas `painel_sg_bkp_*` foram copiadas (jsonb) para `painel_sg_arquivo_antigo` (RLS ligado, sem política) e excluídas (migration `arquivar_e_remover_tabelas_bkp_antigas`).
- Card do relatório: setas ‹ › (`data-relnav`, `UI.relIdx`) navegam pelos dias anteriores com registro; a seta fica desativada nos extremos. Só redesenha o card.

## Câmera traseira no leitor de QR (30/12/2026)
- O leitor de QR pede `facingMode:{exact:'environment'}` (cai para `ideal` se falhar) e, se mesmo assim abrir a frontal, procura a câmera traseira pelo nome (`enumerateDevices`: back/rear/traseira) e reabre por `deviceId`. O botão "Tirar foto" do checklist já usa `capture="environment"`.
- **Foto do checklist com câmera traseira**: `capture="environment"` é ignorado por alguns celulares (abre a frontal). O botão "Tirar foto" agora abre a câmera do próprio painel (`camFotos`/`camTraseira`: exige `facingMode exact environment`, cai para `ideal`, e se vier a frontal procura a traseira por nome). Dá para tirar várias fotos seguidas e "Concluir". Se o navegador não liberar a câmera, volta ao seletor normal do celular. Testado com câmera falsa do Chromium.
- Cards de Pendências (Visão Geral, tema claro): ícone e números em branco, maiores (número 44px com sombra, ícone 48px com fundo/borda translúcidos brancos), no fim do `<style>`.
