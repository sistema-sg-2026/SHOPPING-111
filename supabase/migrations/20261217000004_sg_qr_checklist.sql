-- Migration 12 (17/12/2026): QR code fixo para iniciar o checklist.
-- O QR impresso leva ao painel com ?qr=<codigo>. O servidor confere o código (só o hash fica no banco),
-- registra na trilha quem leu e devolve true; o front libera o checklist do dia. Idempotente.
set check_function_bodies = off;

create table if not exists public.painel_sg_qr (
  id          smallint primary key default 1 check (id = 1),
  codigo_hash text not null,
  trocado_em  timestamptz not null default now()
);
alter table public.painel_sg_qr enable row level security;
revoke all on public.painel_sg_qr from public, anon, authenticated;

create or replace function public.sg_qr_validar(p_tk text, p_codigo text) returns boolean
 language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare k text := public.sg_chave(p_tk); cod text := upper(regexp_replace(coalesce(p_codigo,''),'[^A-Za-z0-9]','','g'));
begin
  if k is null then return false; end if;
  if exists (select 1 from public.painel_sg_qr where codigo_hash = encode(digest(cod,'sha256'),'hex')) then
    perform public.sg_aud_lim(k, 'checklist_qr', 'checklist');
    return true;
  end if;
  perform public.sg_aud(k, 'checklist_qr_invalido', null, 'checklist');
  return false;
end $$;
revoke all on function public.sg_qr_validar(text,text) from public, anon, authenticated;
grant execute on function public.sg_qr_validar(text,text) to anon;
