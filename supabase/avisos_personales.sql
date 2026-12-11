-- ------------------------------------------------------- Avisos personales de Caudal
-- Un aviso puede ir dirigido a UNA cuenta (columna `para`) y salirle cada vez que abre la app
-- (`cada_vez`). Los avisos generales (para = null) siguen igual: los lee cualquiera.
-- Un aviso personal solo lo puede leer su destinatario: nadie más ve que existe.
-- Va después de avisos.sql. Se puede ejecutar de nuevo sin romper nada.
alter table public.avisos add column if not exists para uuid references auth.users(id) on delete cascade;
alter table public.avisos add column if not exists cada_vez boolean not null default false;

create index if not exists avisos_para_idx on public.avisos (para) where para is not null;

drop policy if exists "avisos: leer los vigentes" on public.avisos;
create policy "avisos: leer los vigentes" on public.avisos for select to anon, authenticated
    using (activo and (caduca is null or caduca > now())
           and (para is null or para = (select auth.uid())));
