// Edge Function `assistente`: conversa com a Claude sobre o Painel de Serviços Gerais.
// Segredos (Supabase > Edge Functions > Secrets): ANTHROPIC_API_KEY (obrigatório), ANTHROPIC_MODEL (opcional).
// Deploy: supabase functions deploy assistente --no-verify-jwt   (a autenticação é feita aqui, pelo token de sessão do painel)
import { createClient } from "jsr:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...CORS, "Content-Type": "application/json" } });

const GUIA = `Você é o assistente do Painel de Serviços Gerais do Teresina Shopping. Responda SEMPRE em português do Brasil, de forma curta, clara e prática (no máximo ~8 linhas), com passos numerados quando for ensinar algo.
Responda só sobre o uso do painel e sobre os números do RESUMO abaixo. Se a pergunta for de outro assunto, diga educadamente que só ajuda com o painel. Se não souber ou o dado não estiver no resumo, diga isso e sugira falar com o administrador. Nunca invente números, nomes ou datas. Nunca peça, mostre ou comente senhas.

COMO O PAINEL FUNCIONA
Perfis: Administrador (cria/edita tudo), Supervisor (encarregado: registra checklist, ocorrências e baixa de estoque dos DMLs) e Visitante (só consulta). Só o administrador cadastra e edita Equipamentos, OS, Resíduos, Equipe, Cartas, Eventos e atualiza o Almoxarifado.
Menu (grupos):
- MONITORAMENTO: Visão Geral (indicadores do dia), BI / Dashboard (KPIs e gráficos configuráveis, exporta PDF/Excel).
- OPERAÇÃO EM CAMPO: Checklist de Limpeza (cada encarregado registra por ambiente, com foto e motivo se não estiver limpo); Gestão de Resíduos (pesagem/coleta por área/doca e tipo, nível das caçambas, alerta de retirada imediata, PDF/Excel); Eventos e Apoio Operacional; Comentários e Ocorrências.
- RECURSOS & LOGÍSTICA: Estoque e DMLs (miniestoques; baixa por requisição); Almoxarifado (posição de estoque importada do relatório "Posição de estoque"; lançar entrada/requisição; histórico permanente); Equipamentos (cadastro com TAG, estado e localização); Preventivas & OS (disponibilidade da frota, abrir OS corretiva ou agendar preventiva, acompanhar estados Aberta/Em execução/Aguardando peça/Concluída, remanejar máquina entre áreas); Equipe / Funcionários (quadro, importação do Excel, folgas/férias/doentes, Chamada do dia, Relatório do mês com mais faltosos).
- CONTROLE TÉCNICO: Cartas de Dedetização (importa o cronograma, gera a carta individual por loja, acompanhamento por dia); Processos e Planta.
Atalhos: o botão de lua/sol no topo troca o modo claro/escuro; "Minha conta" (avatar) troca a senha.
Como fazer:
- Abrir OS: Preventivas & OS > "Nova OS / preventiva" > escolha o equipamento (TAG), tipo, prioridade, descrição, responsável e a previsão. Em corretiva, o equipamento fica "Em manutenção" até concluir a OS.
- Remanejar máquina: na tabela "Máquinas paradas", use "Remanejar para cá" no equipamento similar, ou "Remanejar equipamento".
- Registrar pesagem: Gestão de Resíduos > "Registrar pesagem / coleta". Caçamba cheia ou crítica gera alerta; "Retirada feita" zera o nível.
- Marcar falta: Equipe > Chamada do dia > "Faltou" (só administrador). O Relatório do mês mostra quantas pessoas faltaram e o ranking.
- Importar posição do almoxarifado: Almoxarifado > "Atualizar relatório (admin)" e escolher o arquivo Excel.
- Carta de dedetização: Cartas > importar o cronograma > na loja, "Gerar carta" > Imprimir/PDF.
- Exportar: os botões "Exportar PDF" e "Exportar Excel" de cada tela usam os filtros da tela.
Quando perguntarem números de hoje (máquinas paradas, OS, estoque, caçambas, etc.), use apenas o RESUMO.`;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ erro: "metodo" }, 405);
  let corpo: { tk?: string; mensagens?: { role: string; content: string }[] };
  try { corpo = await req.json(); } catch { return json({ erro: "json" }, 400); }
  const tk = String(corpo.tk || "");
  const msgs = (Array.isArray(corpo.mensagens) ? corpo.mensagens : [])
    .filter((m) => (m.role === "user" || m.role === "assistant") && typeof m.content === "string" && m.content.trim())
    .slice(-10).map((m) => ({ role: m.role, content: m.content.slice(0, 1500) }));
  if (!tk || msgs.length === 0 || msgs[msgs.length - 1].role !== "user") return json({ erro: "pedido" }, 400);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data, error } = await sb.rpc("sg_ia_contexto", { p_tk: tk, p_limite: 30 });
  if (error || !data) return json({ erro: "servidor" }, 500);
  if (!data.ok) return json({ erro: data.erro }, data.erro === "limite" ? 429 : 401);

  const chave = Deno.env.get("ANTHROPIC_API_KEY");
  if (!chave) return json({ erro: "sem_chave" }, 503);
  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": chave, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({
      model: Deno.env.get("ANTHROPIC_MODEL") || "claude-haiku-5-5",
      max_tokens: 600,
      system: GUIA + "\n\nPERFIL DE QUEM PERGUNTA: " + data.papel + "\nRESUMO ATUAL (só totais): " + JSON.stringify(data.resumo),
      messages: msgs,
    }),
  });
  if (!r.ok) return json({ erro: "ia", status: r.status }, 502);
  const out = await r.json();
  const texto = (out.content || []).filter((b: { type: string }) => b.type === "text").map((b: { text: string }) => b.text).join("\n").trim();
  return json({ resposta: texto || "Não consegui responder agora." });
});
