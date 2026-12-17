-- Migration 13 (17/12/2026): o QR passa a ser POR UNIDADE (u1..u6). Ler o QR abre o checklist daquela unidade.
-- Só o hash de cada código fica no banco; o código/QR é entregue ao responsável e NÃO vai para o repositório. Idempotente.
set check_function_bodies = off;

create table if not exists public.painel_sg_qr_unidade (
  unidade     text primary key check (unidade ~ '^u[0-9]{1,2}$'),
  codigo_hash text not null unique,
  trocado_em  timestamptz not null default now()
);
alter table public.painel_sg_qr_unidade enable row level security;
revoke all on public.painel_sg_qr_unidade from public, anon, authenticated;

drop function if exists public.sg_qr_validar(text, text);
create or replace function public.sg_qr_validar(p_tk text, p_codigo text) returns text
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); cod text := upper(regexp_replace(coalesce(p_codigo,''),'[^A-Za-z0-9]','','g')); un text;
begin
  if k is null then return null; end if;
  select unidade into un from public.painel_sg_qr_unidade where codigo_hash = encode(digest(cod,'sha256'),'hex');
  if un is null then perform public.sg_aud(k, 'checklist_qr_invalido', null, 'checklist'); return null; end if;
  perform public.sg_aud_lim(k, 'checklist_qr', un);
  return un;
end $$;
revoke all on function public.sg_qr_validar(text,text) from public, anon, authenticated;
grant execute on function public.sg_qr_validar(text,text) to anon;

drop table if exists public.painel_sg_qr;
