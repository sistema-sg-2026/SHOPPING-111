-- Cria o PRIMEIRO auditor (o painel não cria auditor sozinho: o administrador não gerencia acessos).
-- Rodar uma vez pelo TI/dono do banco, no SQL Editor do Supabase, DEPOIS das migrations 6, 7 e 8.
-- Troque os dois valores abaixo. A senha precisa de 10+ caracteres com letras e números.
-- O auditor entra, e deve trocar a senha em seguida (Minha conta). Não guarde a senha neste arquivo.
insert into public.painel_sg_config(chave, hash, usuario, trocar, ativo, papel)
values ('aud_PRIMEIRO',
        extensions.crypt(lower('TROQUE-ESTA-SENHA-123'), extensions.gen_salt('bf', 8)),
        'TROQUE_O_USUARIO', true, true, 'auditor');
