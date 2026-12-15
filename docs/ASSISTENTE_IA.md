# Assistente de IA do painel

Chat flutuante (botão 💬) que responde sobre o uso do painel e sobre **totais gerais** do dia.

## Como funciona
1. O navegador envia `{tk, mensagens}` para a Edge Function `assistente` (token da sessão do painel).
2. A função chama `sg_ia_contexto` (só `service_role`), que valida a sessão, aplica o limite de 30 perguntas/hora por usuário e devolve um resumo **agregado** (sem nomes, matrículas, senhas ou fotos).
3. A função chama a API da Claude com o guia do painel + o resumo e devolve a resposta.

A chave da API **nunca** fica no navegador nem no repositório: é um segredo do servidor.

## Ativação (feita pelo responsável do projeto Supabase)
```bash
supabase db push                                   # aplica 20261215000005_sg_ia.sql
supabase secrets set ANTHROPIC_API_KEY=<chave>     # a chave é digitada só no terminal do responsável
supabase secrets set ANTHROPIC_MODEL=claude-haiku-5-5   # opcional
supabase functions deploy assistente --no-verify-jwt
```
Sem a chave/função instalada, o chat mostra uma mensagem amigável e o resto do painel não é afetado.

## Privacidade (LGPD)
- Só totais são enviados à IA. Nomes de funcionários, matrículas e senhas nunca são incluídos.
- Perguntas ficam apenas na conversa aberta; o servidor guarda apenas contagem de uso (`painel_sg_ia_uso`, 30 dias).
- Custo: cobrado por uso na conta da API; o limite por usuário reduz o risco de abuso.
