-- Migration 15 (18/12/2026): o QR passa a ser POR LOCAL (cada checklist/ambiente, ex.: u1-a0 = "Limpeza Mall piso térreo - 1").
-- Ler o QR abre direto o checklist daquele local. Só o hash de cada código fica no banco; os códigos/QR são entregues
-- ao responsável e NÃO vão para o repositório. Substitui o QR por unidade da migration 13. Idempotente.
set check_function_bodies = off;

create table if not exists public.painel_sg_qr_ambiente (
  ambiente    text primary key check (ambiente ~ '^u[0-9]{1,2}-a[0-9]{1,3}$'),
  codigo_hash text not null unique,
  trocado_em  timestamptz not null default now()
);
alter table public.painel_sg_qr_ambiente enable row level security;
revoke all on public.painel_sg_qr_ambiente from public, anon, authenticated;

drop function if exists public.sg_qr_validar(text, text);
create or replace function public.sg_qr_validar(p_tk text, p_codigo text) returns text
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); cod text := upper(regexp_replace(coalesce(p_codigo,''),'[^A-Za-z0-9]','','g')); amb text;
begin
  if k is null then return null; end if;
  select ambiente into amb from public.painel_sg_qr_ambiente where codigo_hash = encode(digest(cod,'sha256'),'hex');
  if amb is null then perform public.sg_aud(k, 'checklist_qr_invalido', null, 'checklist'); return null; end if;
  perform public.sg_aud_lim(k, 'checklist_qr', amb);
  return amb;
end $$;
revoke all on function public.sg_qr_validar(text,text) from public, anon, authenticated;
grant execute on function public.sg_qr_validar(text,text) to anon;

drop table if exists public.painel_sg_qr_unidade;
