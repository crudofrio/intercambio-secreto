-- Intercambio secreto
-- Un solo archivo: personas, claves, sorteo (una sola vez) y revelación.
-- No hay lista de deseos ni archivos.
--
-- ============================================================
-- FRASE DE ARRANQUE
-- Antes de pulsar Run, cambia la frase de arranque (la línea
-- code text := '...') por una que solo Leonardo conozca.
-- Mínimo 8 caracteres, sin comilla simple (').
-- Anótala: con ella se crea y se recupera SU clave de 4 números.
-- No la subas a GitHub.
-- ============================================================

do $setup$
declare
  code text := 'CAMBIA-ESTE-CODIGO';
begin
  if code = 'CAMBIA-ESTE-' || 'CODIGO' or char_length(trim(code)) < 8 then
    raise exception 'Antes de ejecutar, cambia la frase de arranque (busca CAMBIA-ESTE- en este archivo) por una frase secreta de al menos 8 caracteres, sin comilla simple.';
  end if;
  if strpos(code, '''') > 0 then
    raise exception 'La frase de arranque no puede llevar comilla simple.';
  end if;
  perform set_config('client_min_messages', 'warning', true);
  drop table if exists intercambio_setup;
  perform set_config('client_min_messages', 'notice', true);
  create temporary table intercambio_setup (code text);
  insert into intercambio_setup values (trim(code));
end
$setup$;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create schema if not exists app_private;

do $roles$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
end
$roles$;

grant usage on schema public to anon, authenticated;

-- Las tablas no se leen directo. La API solo entra por las funciones.
create table public.participants (
  slug text primary key,
  display_name text not null unique,
  is_admin boolean not null default false,
  sort_order smallint not null unique,
  pin_hash text,
  failed_attempts integer not null default 0 check (failed_attempts >= 0),
  locked_until timestamptz,
  check (slug ~ '^[a-z0-9]+$'),
  check (char_length(display_name) between 1 and 40)
);

create unique index participants_one_admin
  on public.participants (is_admin)
  where is_admin;

create table public.app_state (
  id smallint primary key default 1 check (id = 1),
  reveal_at timestamptz not null,
  drawn_at timestamptz,
  draw_locked boolean not null default false,
  admin_code_hash text not null,
  admin_failed integer not null default 0 check (admin_failed >= 0),
  admin_locked_until timestamptz,
  check (draw_locked = (drawn_at is not null))
);

create table public.assignments (
  giver_slug text primary key references public.participants (slug),
  receiver_slug text not null unique references public.participants (slug),
  check (giver_slug <> receiver_slug)
);

create table public.gift_order (
  place smallint primary key check (place >= 1),
  slug text not null unique references public.participants (slug)
);

comment on table public.assignments is
  'Pares del sorteo. Una vez guardados no se editan ni se borran.';
comment on table public.gift_order is
  'Orden para entregar los regalos el día de la revelación.';
comment on table public.app_state is
  'Una sola fila: fecha de revelación y el cierre del sorteo.';

create function app_private.fold_name(raw text)
returns text
language sql
immutable
as $$
  select lower(translate(
    trim(coalesce(raw, '')),
    'ÁÉÍÓÚÜÑáéíóúüñ',
    'AEIOUUNaeiouun'
  ));
$$;

create function app_private.resolve_slug(raw text)
returns text
language sql
stable
security definer
set search_path = public, app_private, extensions
as $$
  select p.slug
  from public.participants p
  where p.slug = app_private.fold_name(raw)
     or app_private.fold_name(p.display_name) = app_private.fold_name(raw)
  limit 1;
$$;

create function app_private.shuffled_slugs()
returns text[]
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  arr text[];
  n integer;
  i integer;
  j integer;
  tmp text;
begin
  select array_agg(p.slug order by p.sort_order)
    into arr
  from public.participants p;

  n := coalesce(array_length(arr, 1), 0);
  if n < 2 then
    raise exception 'Se necesitan al menos 2 personas para el sorteo';
  end if;

  -- Fisher-Yates. Después se arma un solo círculo: nadie se da a sí mismo.
  for i in reverse n..2 loop
    j := 1 + floor(random() * i)::integer;
    tmp := arr[i];
    arr[i] := arr[j];
    arr[j] := tmp;
  end loop;

  if (select count(distinct person) from unnest(arr) as person) <> n then
    raise exception 'El azar repitió una persona';
  end if;

  return arr;
end;
$$;

create function app_private.random_cycle()
returns table (giver text, receiver text)
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  arr text[];
  n integer;
  i integer;
begin
  arr := app_private.shuffled_slugs();
  n := array_length(arr, 1);
  for i in 1..n loop
    giver := arr[i];
    receiver := arr[case when i = n then 1 else i + 1 end];
    return next;
  end loop;
end;
$$;

create function app_private.random_gift_order()
returns table (place integer, slug text)
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  arr text[];
  n integer;
  i integer;
begin
  arr := app_private.shuffled_slugs();
  n := array_length(arr, 1);
  for i in 1..n loop
    place := i;
    slug := arr[i];
    return next;
  end loop;
end;
$$;

create function app_private.session_payload(person public.participants)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_state public.app_state%rowtype;
  v_revealed boolean;
  v_receiver jsonb;
  v_assignments jsonb;
  v_order jsonb;
begin
  select * into v_state from public.app_state where id = 1;
  v_revealed := now() >= v_state.reveal_at;

  select jsonb_build_object('slug', r.slug, 'name', r.display_name)
    into v_receiver
  from public.assignments a
  join public.participants r on r.slug = a.receiver_slug
  where a.giver_slug = person.slug;

  if v_revealed then
    select coalesce(jsonb_agg(jsonb_build_object(
      'giver', jsonb_build_object('slug', g.slug, 'name', g.display_name),
      'receiver', jsonb_build_object('slug', r.slug, 'name', r.display_name)
    ) order by g.sort_order), '[]'::jsonb)
      into v_assignments
    from public.assignments a
    join public.participants g on g.slug = a.giver_slug
    join public.participants r on r.slug = a.receiver_slug;

    select coalesce(jsonb_agg(jsonb_build_object(
      'position', o.place,
      'slug', g.slug,
      'name', g.display_name
    ) order by o.place), '[]'::jsonb)
      into v_order
    from public.gift_order o
    join public.participants g on g.slug = o.slug;
  end if;

  return jsonb_build_object(
    'ok', true,
    'slug', person.slug,
    'name', person.display_name,
    'is_admin', person.is_admin,
    'drawn', v_state.draw_locked,
    'reveal_at', v_state.reveal_at,
    'server_now', now(),
    'revealed', v_revealed,
    'my_receiver', v_receiver,
    'assignments', v_assignments,
    'gift_order', v_order
  );
end;
$$;

create function app_private.require_admin_code(admin_code text)
returns text
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_state public.app_state%rowtype;
  v_code text := trim(coalesce(admin_code, ''));
begin
  if char_length(v_code) = 0 then
    raise exception 'Falta el código de arranque';
  end if;
  if char_length(v_code) > 80 then
    raise exception 'El código de arranque es demasiado largo';
  end if;

  select * into v_state
  from public.app_state
  where id = 1
  for update;

  if v_state.admin_locked_until is not null and v_state.admin_locked_until > now() then
    raise exception 'Demasiados intentos con el código de arranque. Espera un ratito.';
  end if;

  if v_state.admin_locked_until is not null and v_state.admin_locked_until <= now() then
    update public.app_state
    set admin_failed = 0, admin_locked_until = null
    where id = 1;
    v_state.admin_failed := 0;
    v_state.admin_locked_until := null;
  end if;

  if extensions.crypt(v_code, v_state.admin_code_hash) is distinct from v_state.admin_code_hash then
    update public.app_state
    set admin_failed = admin_failed + 1,
        admin_locked_until = case
          when admin_failed + 1 >= 5 then now() + interval '15 minutes'
          else null
        end
    where id = 1;
    -- No se lanza error: si no, Postgres deshace el conteo de intentos.
    return 'El código de arranque no coincide';
  end if;

  update public.app_state
  set admin_failed = 0, admin_locked_until = null
  where id = 1
    and (admin_failed <> 0 or admin_locked_until is not null);

  return null;
end;
$$;

create function app_private.require_participant(raw_slug text, pin text)
returns public.participants
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_slug text;
  v_person public.participants%rowtype;
begin
  -- Siempre la fila de estado primero, para no cruzar cierres.
  perform 1 from public.app_state where id = 1 for update;

  v_slug := app_private.resolve_slug(raw_slug);
  if v_slug is null then
    raise exception 'No encontramos ese nombre en el grupo';
  end if;

  select * into v_person
  from public.participants
  where slug = v_slug
  for update;

  if v_person.pin_hash is null then
    raise exception 'Todavía no tienes clave. Créala primero.';
  end if;

  if pin is null or pin !~ '^[0-9]{4}$' then
    raise exception 'La clave debe ser de 4 números';
  end if;

  if v_person.locked_until is not null and v_person.locked_until > now() then
    raise exception 'Demasiados intentos. Espera un ratito o pídele a Leonardo que reinicie tu clave.';
  end if;

  if v_person.locked_until is not null and v_person.locked_until <= now() then
    update public.participants
    set failed_attempts = 0, locked_until = null
    where slug = v_slug;
    v_person.failed_attempts := 0;
    v_person.locked_until := null;
  end if;

  if extensions.crypt(pin, v_person.pin_hash) is distinct from v_person.pin_hash then
    update public.participants
    set failed_attempts = failed_attempts + 1,
        locked_until = case
          when failed_attempts + 1 >= 5 then now() + interval '15 minutes'
          else null
        end
    where slug = v_slug;
    -- El error va en un ajuste de la transacción, no en un raise:
    -- un raise desharía el conteo y se podría probar las 10000 claves.
    perform set_config('app.auth_error', 'Clave incorrecta', true);
    return null;
  end if;

  if v_person.failed_attempts <> 0 or v_person.locked_until is not null then
    update public.participants
    set failed_attempts = 0, locked_until = null
    where slug = v_slug;
  end if;

  return v_person;
end;
$$;

create function public.get_lobby()
returns jsonb
language sql
stable
security definer
set search_path = public, app_private, extensions
as $$
  select jsonb_build_object(
    'server_now', now(),
    'reveal_at', s.reveal_at,
    'drawn', s.draw_locked,
    'participants', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'slug', p.slug,
        'name', p.display_name,
        'has_pin', p.pin_hash is not null,
        'is_admin', p.is_admin
      ) order by p.sort_order), '[]'::jsonb)
      from public.participants p
    )
  )
  from public.app_state s
  where s.id = 1;
$$;

create function public.register_pin(slug text, pin text, admin_code text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_slug text;
  v_person public.participants%rowtype;
  v_code_error text;
begin
  if pin is null or pin !~ '^[0-9]{4}$' then
    raise exception 'La clave debe ser de 4 números';
  end if;

  perform 1 from public.app_state where id = 1 for update;

  v_slug := app_private.resolve_slug(slug);
  if v_slug is null then
    raise exception 'No encontramos ese nombre en el grupo';
  end if;

  select * into v_person
  from public.participants
  where participants.slug = v_slug
  for update;

  if v_person.pin_hash is not null then
    if v_person.is_admin then
      raise exception 'Leonardo ya tiene clave. Si se te olvidó, recupérala con el código de arranque.';
    end if;
    raise exception 'Esta persona ya tiene clave. Si se te olvidó, pídele a Leonardo que la reinicie.';
  end if;

  if v_person.is_admin then
    v_code_error := app_private.require_admin_code(admin_code);
    if v_code_error is not null then
      return jsonb_build_object('ok', false, 'error', v_code_error);
    end if;
  end if;

  update public.participants
  set pin_hash = extensions.crypt(pin, extensions.gen_salt('bf', 8)),
      failed_attempts = 0,
      locked_until = null
  where participants.slug = v_slug
    and pin_hash is null;

  if not found then
    raise exception 'Esta persona ya tiene clave. Si se te olvidó, pídele a Leonardo que la reinicie.';
  end if;

  select * into v_person
  from public.participants
  where participants.slug = v_slug;

  return app_private.session_payload(v_person);
end;
$$;

create function public.recover_admin_pin(admin_code text, pin text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_person public.participants%rowtype;
  v_code_error text;
begin
  if pin is null or pin !~ '^[0-9]{4}$' then
    raise exception 'La clave debe ser de 4 números';
  end if;

  v_code_error := app_private.require_admin_code(admin_code);
  if v_code_error is not null then
    return jsonb_build_object('ok', false, 'error', v_code_error);
  end if;

  update public.participants
  set pin_hash = extensions.crypt(pin, extensions.gen_salt('bf', 8)),
      failed_attempts = 0,
      locked_until = null
  where is_admin
  returning * into v_person;

  if not found then
    raise exception 'No está configurado el admin';
  end if;

  return app_private.session_payload(v_person);
end;
$$;

create function public.get_session(slug text, pin text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_person public.participants%rowtype;
begin
  v_person := app_private.require_participant(slug, pin);
  if v_person is null then
    return jsonb_build_object('ok', false, 'error', coalesce(current_setting('app.auth_error', true), 'No se pudo entrar'));
  end if;
  return app_private.session_payload(v_person);
end;
$$;

create function public.perform_draw(slug text, pin text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_person public.participants%rowtype;
  v_state public.app_state%rowtype;
  v_count integer;
  v_start text;
  v_current text;
  v_next text;
  v_seen text[] := '{}';
  i integer;
begin
  v_person := app_private.require_participant(slug, pin);
  if v_person is null then
    return jsonb_build_object('ok', false, 'error', coalesce(current_setting('app.auth_error', true), 'No se pudo entrar'));
  end if;
  if not v_person.is_admin then
    raise exception 'Solo Leonardo puede hacer el sorteo';
  end if;

  select * into v_state
  from public.app_state
  where id = 1
  for update;

  if v_state.draw_locked then
    raise exception 'El sorteo ya se hizo y no se puede cambiar';
  end if;

  insert into public.assignments (giver_slug, receiver_slug)
  select giver, receiver from app_private.random_cycle();

  insert into public.gift_order (place, slug)
  select picked.place, picked.person
  from app_private.random_gift_order() as picked(place, person);

  select count(*) into v_count from public.participants;

  if (select count(*) from public.assignments) <> v_count
     or (select count(*) from public.gift_order) <> v_count
     or (select count(distinct gift_order.slug) from public.gift_order) <> v_count then
    raise exception 'El sorteo no se pudo guardar completo';
  end if;

  if exists (
    select 1
    from public.participants p
    where not exists (select 1 from public.gift_order g where g.slug = p.slug)
       or not exists (select 1 from public.assignments a where a.giver_slug = p.slug)
  ) then
    raise exception 'El sorteo no se pudo guardar completo';
  end if;

  select a.giver_slug into v_start
  from public.assignments a
  order by a.giver_slug
  limit 1;

  v_current := v_start;
  for i in 1..v_count loop
    if v_current = any (v_seen) then
      raise exception 'El sorteo no formó un solo círculo';
    end if;
    v_seen := v_seen || v_current;
    select a.receiver_slug into v_next
    from public.assignments a
    where a.giver_slug = v_current;
    if v_next is null or v_next = v_current then
      raise exception 'El sorteo no formó un solo círculo';
    end if;
    v_current := v_next;
  end loop;

  if v_current <> v_start or coalesce(array_length(v_seen, 1), 0) <> v_count then
    raise exception 'El sorteo no formó un solo círculo';
  end if;

  perform set_config('app.allow_draw_lock', 'on', true);
  update public.app_state
  set draw_locked = true,
      drawn_at = now()
  where id = 1;

  return app_private.session_payload(v_person);
end;
$$;

create function public.set_reveal_at(slug text, pin text, reveal_at timestamptz)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_person public.participants%rowtype;
  v_when timestamptz;
begin
  v_person := app_private.require_participant(slug, pin);
  if v_person is null then
    return jsonb_build_object('ok', false, 'error', coalesce(current_setting('app.auth_error', true), 'No se pudo entrar'));
  end if;
  if not v_person.is_admin then
    raise exception 'Solo Leonardo puede cambiar la fecha';
  end if;

  v_when := set_reveal_at.reveal_at;
  if v_when is null then
    raise exception 'Falta la fecha';
  end if;

  perform set_config('app.allow_reveal_change', 'on', true);
  update public.app_state
  set reveal_at = v_when
  where id = 1;

  return app_private.session_payload(v_person);
end;
$$;

create function public.reveal_now(slug text, pin text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_person public.participants%rowtype;
begin
  v_person := app_private.require_participant(slug, pin);
  if v_person is null then
    return jsonb_build_object('ok', false, 'error', coalesce(current_setting('app.auth_error', true), 'No se pudo entrar'));
  end if;
  if not v_person.is_admin then
    raise exception 'Solo Leonardo puede cambiar la fecha';
  end if;

  perform set_config('app.allow_reveal_change', 'on', true);
  update public.app_state
  set reveal_at = now()
  where id = 1;

  return app_private.session_payload(v_person);
end;
$$;

create function public.reset_pin(slug text, pin text, target_slug text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, app_private, extensions
as $$
declare
  v_admin public.participants%rowtype;
  v_target text;
  v_name text;
begin
  v_admin := app_private.require_participant(slug, pin);
  if v_admin is null then
    return jsonb_build_object('ok', false, 'error', coalesce(current_setting('app.auth_error', true), 'No se pudo entrar'));
  end if;
  if not v_admin.is_admin then
    raise exception 'Solo Leonardo puede reiniciar una clave';
  end if;

  v_target := app_private.resolve_slug(target_slug);
  if v_target is null then
    raise exception 'No encontramos ese nombre en el grupo';
  end if;
  if v_target = v_admin.slug then
    raise exception 'Tu clave se recupera con el código de arranque.';
  end if;

  update public.participants
  set pin_hash = null,
      failed_attempts = 0,
      locked_until = null
  where participants.slug = v_target
  returning display_name into v_name;

  return jsonb_build_object('ok', true, 'slug', v_target, 'name', v_name);
end;
$$;

insert into public.participants (slug, display_name, is_admin, sort_order) values
  ('delfina', 'Delfina', false, 1),
  ('jordana', 'Jordana', false, 2),
  ('milu', 'Milu', false, 3),
  ('agatica', 'Agatica', false, 4),
  ('samira', 'Samira', false, 5),
  ('jose', 'José', false, 6),
  ('leonardo', 'Leonardo', true, 7),
  ('alejandro', 'Alejandro', false, 8),
  ('daniela', 'Daniela', false, 9);

do $seed$
declare
  code text;
  hashed text;
begin
  select s.code into code from intercambio_setup s;
  if coalesce(char_length(code), 0) < 8 then
    raise exception 'Falta la frase de arranque. Ejecuta este archivo completo, desde la primera línea.';
  end if;

  hashed := extensions.crypt(code, extensions.gen_salt('bf', 8));
  insert into public.app_state (id, reveal_at, admin_code_hash)
  values (
    1,
    timestamptz '2026-12-19 11:30:00 America/Guayaquil',
    hashed
  );

  if extensions.crypt(code, hashed) is distinct from hashed then
    raise exception 'No se pudo guardar el código de arranque';
  end if;

  drop table intercambio_setup;
end
$seed$;

create function app_private.reject_draw_edit()
returns trigger
language plpgsql
set search_path = public, app_private, extensions
as $$
begin
  raise exception 'El sorteo ya quedó guardado y no se puede cambiar';
end;
$$;

create function app_private.reject_draw_insert()
returns trigger
language plpgsql
set search_path = public, app_private, extensions
as $$
begin
  if exists (select 1 from public.app_state where id = 1 and draw_locked) then
    raise exception 'El sorteo ya se hizo y no se puede cambiar';
  end if;
  if tg_table_name = 'assignments' then
    if new.giver_slug = new.receiver_slug then
      raise exception 'Nadie puede salir sorteado consigo mismo';
    end if;
  end if;
  return new;
end;
$$;

create function app_private.guard_app_state()
returns trigger
language plpgsql
set search_path = public, app_private, extensions
as $$
begin
  if tg_op = 'DELETE' or tg_op = 'TRUNCATE' then
    raise exception 'La configuración del sorteo no se puede borrar';
  end if;

  if new.admin_code_hash is distinct from old.admin_code_hash then
    raise exception 'El código de arranque no se puede cambiar';
  end if;

  if new.draw_locked is distinct from old.draw_locked
     or new.drawn_at is distinct from old.drawn_at then
    if coalesce(current_setting('app.allow_draw_lock', true), '') is distinct from 'on' then
      raise exception 'El sorteo es permanente y no se puede cambiar';
    end if;
    if old.draw_locked and (
      not new.draw_locked or new.drawn_at is distinct from old.drawn_at
    ) then
      raise exception 'El sorteo es permanente y no se puede cambiar';
    end if;
  end if;

  if new.reveal_at is distinct from old.reveal_at then
    if coalesce(current_setting('app.allow_reveal_change', true), '') is distinct from 'on' then
      raise exception 'Solo el admin puede cambiar la fecha de la revelación';
    end if;
  end if;

  return new;
end;
$$;

create trigger assignments_no_edit
  before update or delete on public.assignments
  for each row execute function app_private.reject_draw_edit();

create trigger assignments_no_truncate
  before truncate on public.assignments
  for each statement execute function app_private.reject_draw_edit();

create trigger assignments_insert_guard
  before insert on public.assignments
  for each row execute function app_private.reject_draw_insert();

create trigger gift_order_no_edit
  before update or delete on public.gift_order
  for each row execute function app_private.reject_draw_edit();

create trigger gift_order_no_truncate
  before truncate on public.gift_order
  for each statement execute function app_private.reject_draw_edit();

create trigger gift_order_insert_guard
  before insert on public.gift_order
  for each row execute function app_private.reject_draw_insert();

create trigger app_state_guard
  before update or delete on public.app_state
  for each row execute function app_private.guard_app_state();

create trigger app_state_no_truncate
  before truncate on public.app_state
  for each statement execute function app_private.guard_app_state();

alter table public.participants enable row level security;
alter table public.app_state enable row level security;
alter table public.assignments enable row level security;
alter table public.gift_order enable row level security;

create policy sin_acceso_directo on public.participants
  as restrictive for all to public using (false) with check (false);
create policy sin_acceso_directo on public.app_state
  as restrictive for all to public using (false) with check (false);
create policy sin_acceso_directo on public.assignments
  as restrictive for all to public using (false) with check (false);
create policy sin_acceso_directo on public.gift_order
  as restrictive for all to public using (false) with check (false);

do $lock$
declare
  rel text;
  role_name text;
  fn text;
begin
  foreach rel in array array['participants', 'app_state', 'assignments', 'gift_order']
  loop
    execute format('revoke all on table public.%I from public', rel);
    foreach role_name in array array['anon', 'authenticated', 'service_role']
    loop
      if exists (select 1 from pg_roles where rolname = role_name) then
        execute format('revoke all on table public.%I from %I', rel, role_name);
      end if;
    end loop;
  end loop;

  for fn in
    select format(
      '%I.%I(%s)',
      n.nspname,
      p.proname,
      pg_get_function_identity_arguments(p.oid)
    )
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'app_private')
      and p.prokind = 'f'
  loop
    execute format('revoke all on function %s from public', fn);
    foreach role_name in array array['anon', 'authenticated', 'service_role']
    loop
      if exists (select 1 from pg_roles where rolname = role_name) then
        execute format('revoke all on function %s from %I', fn, role_name);
      end if;
    end loop;
  end loop;
end
$lock$;

revoke all on schema app_private from public;
do $revoke_private$
declare
  role_name text;
begin
  foreach role_name in array array['anon', 'authenticated', 'service_role']
  loop
    if exists (select 1 from pg_roles where rolname = role_name) then
      execute format('revoke all on schema app_private from %I', role_name);
    end if;
  end loop;
end
$revoke_private$;

grant execute on function public.get_lobby() to anon, authenticated;
grant execute on function public.register_pin(text, text, text) to anon, authenticated;
grant execute on function public.recover_admin_pin(text, text) to anon, authenticated;
grant execute on function public.get_session(text, text) to anon, authenticated;
grant execute on function public.perform_draw(text, text) to anon, authenticated;
grant execute on function public.set_reveal_at(text, text, timestamptz) to anon, authenticated;
grant execute on function public.reveal_now(text, text) to anon, authenticated;
grant execute on function public.reset_pin(text, text, text) to anon, authenticated;

do $check$
begin
  if (select count(*) from public.participants) <> 9 then
    raise exception 'No se cargaron las 9 personas';
  end if;
  if (select count(*) from public.app_state) <> 1 then
    raise exception 'No se guardó la configuración';
  end if;
  if (select admin_code_hash from public.app_state where id = 1) is null then
    raise exception 'No se guardó el código de arranque';
  end if;
  if to_regclass('pg_temp.intercambio_setup') is not null then
    raise exception 'La frase de arranque quedó en una tabla temporal';
  end if;
end
$check$;

-- Para que la API de Supabase vea las funciones al instante.
notify pgrst, 'reload schema';
