-- Painel de Serviços Gerais (Teresina Shopping) — banco próprio
-- Migration 1/4: extensões, tabelas, constraints, índices e RLS.
--
-- Baseline que espelha o estado do banco em 15/12/2026 (projeto de origem: hsm-compras-painel).
-- Gerada a partir do catálogo do Postgres (somente leitura). Não contém dados nem segredos.
--
-- Modelo de acesso: todas as tabelas ficam com RLS ligado, SEM policies e SEM privilégios
-- para anon/authenticated. O navegador só chega aos dados pelas funções RPC `sg_*`
-- (SECURITY DEFINER), que validam o token de sessão no servidor.

set check_function_bodies = off;

create extension if not exists pgcrypto with schema extensions;

-- sequências ------------------------------------------------------------
create sequence if not exists public.painel_sg_auditoria_id_seq;
create sequence if not exists public.painel_sg_backups_id_seq;

-- tabelas ---------------------------------------------------------------

-- Contas: 'admin', 'admin_b', 'acesso', 'entrada', 'sup_e*' (supervisores), 'vis_*' (visitantes)
create table public.painel_sg_config (
  chave      text    not null,
  hash       text    not null,                 -- bcrypt (crypt/gen_salt('bf',8))
  ativo      boolean not null default true,
  trocar     boolean not null default false,   -- true = senha temporária, troca obrigatória
  mfa_secret bytea,
  mfa_ok     boolean not null default false,
  mfa_ultimo bigint  not null default 0,
  usuario    text
);

-- Estado do painel: uma linha (id = 'principal') com todo o app em JSON
create table public.painel_sg_estado (
  id            text        not null,
  dados         jsonb       not null,
  atualizado_em timestamptz not null default now()
);

create table public.painel_sg_fotos (
  dia           text        not null,
  amb           text        not null,
  k             integer     not null,
  data          text        not null,
  atualizado_em timestamptz not null default now()
);

-- Tentativas de login por rede (rate limit)
create table public.painel_sg_falhas (
  chave text        not null,
  n     integer     not null default 0,
  ult   timestamptz not null default now(),
  ate   timestamptz
);

-- Sessões: só o hash SHA-256 do token é guardado
create table public.painel_sg_sessoes (
  token_hash text        not null,
  chave      text        not null,
  criado     timestamptz not null default now(),
  ult        timestamptz not null default now(),
  expira     timestamptz not null
);

create table public.painel_sg_auditoria (
  id      bigint      not null default nextval('public.painel_sg_auditoria_id_seq'::regclass),
  t       timestamptz not null default now(),
  chave   text,
  papel   text,
  acao    text        not null,
  detalhe text,
  ip      text
);
alter sequence public.painel_sg_auditoria_id_seq owned by public.painel_sg_auditoria.id;

create table public.painel_sg_backups (
  id      bigint      not null default nextval('public.painel_sg_backups_id_seq'::regclass),
  t       timestamptz not null default now(),
  motivo  text,
  dados   jsonb       not null,
  fotos_n integer
);
alter sequence public.painel_sg_backups_id_seq owned by public.painel_sg_backups.id;

-- constraints -----------------------------------------------------------
alter table public.painel_sg_config    add constraint painel_sg_config_pkey    primary key (chave);
alter table public.painel_sg_estado    add constraint painel_sg_estado_pkey    primary key (id);
alter table public.painel_sg_fotos     add constraint painel_sg_fotos_pkey     primary key (dia, amb, k);
alter table public.painel_sg_falhas    add constraint painel_sg_falhas_pkey    primary key (chave);
alter table public.painel_sg_sessoes   add constraint painel_sg_sessoes_pkey   primary key (token_hash);
alter table public.painel_sg_auditoria add constraint painel_sg_auditoria_pkey primary key (id);
alter table public.painel_sg_backups   add constraint painel_sg_backups_pkey   primary key (id);

-- índices ---------------------------------------------------------------
create unique index painel_sg_config_usuario_uq on public.painel_sg_config using btree (lower(usuario));

-- RLS (sem policies: acesso só via funções SECURITY DEFINER) -------------
alter table public.painel_sg_config    enable row level security;
alter table public.painel_sg_estado    enable row level security;
alter table public.painel_sg_fotos     enable row level security;
alter table public.painel_sg_falhas    enable row level security;
alter table public.painel_sg_sessoes   enable row level security;
alter table public.painel_sg_auditoria enable row level security;
alter table public.painel_sg_backups   enable row level security;
