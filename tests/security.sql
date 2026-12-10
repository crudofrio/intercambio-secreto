-- Pruebas de la base: círculo, secreto antes de la hora, sorteo inmutable.
-- La frase de arranque de esta base de prueba es clave-de-prueba.

create or replace procedure pg_temp.expect_fail(stmt text, needle text)
language plpgsql
as $$
begin
  begin
    execute stmt;
    raise exception using errcode = 'P0001', message = format('Tendría que fallar: %s', stmt);
  exception
    when sqlstate 'P0001' then
      if sqlerrm like 'Tendría que fallar:%' then
        raise;
      end if;
      if sqlerrm not ilike needle then
        raise exception 'Mensaje inesperado (%) para [%]', sqlerrm, stmt;
      end if;
    when others then
      if sqlerrm not ilike needle then
        raise exception 'Mensaje inesperado (%) para [%]', sqlerrm, stmt;
      end if;
  end;
end;
$$;

do $$
declare
  lobby jsonb;
  n integer;
begin
  lobby := public.get_lobby();
  if jsonb_array_length(lobby->'participants') <> 9 then
    raise exception 'esperaba 9 personas';
  end if;
  if lobby->'participants'->0->>'slug' <> 'delfina' then
    raise exception 'orden inesperado: %', lobby->'participants'->0->>'slug';
  end if;
  if lobby->'participants'->5->>'name' <> 'José' then
    raise exception 'José no se ve bien: %', lobby->'participants'->5->>'name';
  end if;
  if lobby->'participants'->8->>'name' <> 'Daniela' then
    raise exception 'Daniela no se ve bien';
  end if;
  if (lobby->>'drawn')::boolean then
    raise exception 'el sorteo no debería existir';
  end if;
  if lobby ? 'assignments' or lobby ? 'gift_order' or lobby::text like '%$2%' then
    raise exception 'el lobby filtró datos';
  end if;
  if (select reveal_at from public.app_state) <> timestamptz '2026-12-19 11:30:00 America/Guayaquil' then
    raise exception 'la hora por defecto no es la de Ecuador';
  end if;
  if abs(extract(epoch from (now() - (lobby->>'server_now')::timestamptz))) > 5 then
    raise exception 'server_now raro';
  end if;
  select count(*) into n from pg_proc where prosrc ilike '%clave-de-prueba%' or prosrc ilike '%CAMBIA-ESTE-CODIGO%';
  if n <> 0 then
    raise exception 'la frase quedó dentro de una función';
  end if;
  if (select admin_code_hash from public.app_state) like '%clave-de-prueba%' then
    raise exception 'el código de arranque no está cifrado';
  end if;
  if (select admin_code_hash from public.app_state) not like '$2%' then
    raise exception 'el hash no parece bcrypt';
  end if;
end $$;

create temporary table cyc (giver text, receiver text);
create temporary table ord (place integer, slug text);

do $$
declare
  i integer;
  s integer;
  start_slug text;
  cur text;
  seen text[];
  edge_count integer := 0;
  n integer;
begin
  for i in 1..300 loop
    truncate cyc;
    insert into cyc select * from app_private.random_cycle();

    if (select count(*) from cyc) <> 9
       or (select count(distinct giver) from cyc) <> 9
       or (select count(distinct receiver) from cyc) <> 9
       or exists (select 1 from cyc where giver = receiver) then
      raise exception 'ciclo inválido en la prueba %', i;
    end if;

    select giver into start_slug from cyc order by giver limit 1;
    cur := start_slug;
    seen := '{}';
    for s in 1..9 loop
      if cur = any (seen) then
        raise exception 'el círculo se cortó en la prueba %', i;
      end if;
      seen := seen || cur;
      select receiver into cur from cyc where giver = cur;
    end loop;
    if cur <> start_slug or array_length(seen, 1) <> 9 then
      raise exception 'no es un solo círculo en la prueba %', i;
    end if;

    if exists (select 1 from cyc where giver = 'delfina' and receiver = 'jordana') then
      edge_count := edge_count + 1;
    end if;

    truncate ord;
    insert into ord select * from app_private.random_gift_order();
    select count(*) into n from ord;
    if n <> 9
       or (select count(distinct slug) from ord) <> 9
       or (select count(distinct place) from ord) <> 9
       or (select min(place) from ord) <> 1
       or (select max(place) from ord) <> 9 then
      raise exception 'el orden de entrega no es una permutación';
    end if;
  end loop;

  if edge_count < 5 or edge_count > 90 then
    raise exception 'el azar se ve mal: delfina le da a jordana % veces de 300', edge_count;
  end if;
end $$;

call pg_temp.expect_fail(
  $q$select public.register_pin('leonardo', '9999', null)$q$,
  '%código de arranque%'
);

do $$
declare
  result jsonb;
  fails integer;
begin
  result := public.register_pin('leonardo', '9999', 'no-es-esta');
  if result->>'error' not ilike '%código de arranque no coincide%' then
    raise exception 'código malo: %', result;
  end if;
  select admin_failed into fails from public.app_state;
  if fails <> 1 then
    raise exception 'no contó el intento del código: %', fails;
  end if;
end $$;

select public.register_pin('delfina', '1234', null);
select public.register_pin('José', '2468', null);
select public.register_pin('leonardo', '9999', 'clave-de-prueba');
select public.register_pin('jordana', '3333', null);
select public.register_pin('milu', '1111', null);

call pg_temp.expect_fail(
  $q$select public.register_pin('delfina', '1234', null)$q$,
  '%ya tiene clave%'
);

call pg_temp.expect_fail(
  $q$select public.register_pin('leonardo', '9999', 'clave-de-prueba')$q$,
  '%ya tiene clave%'
);

do $$
declare
  i integer;
  session jsonb;
  attempts integer;
begin
  for i in 1..10 loop
    begin
      perform public.get_session('delfina', 'abcd');
    exception
      when others then
        if sqlerrm not ilike '%4 números%' then
          raise;
        end if;
    end;
  end loop;
  select failed_attempts into attempts from public.participants where slug = 'delfina';
  if attempts <> 0 then
    raise exception 'un formato malo contó como intento: %', attempts;
  end if;

  session := public.get_session('  JOSE  ', '2468');
  if session->>'slug' <> 'jose' or session->>'name' <> 'José' then
    raise exception 'José no entró con el nombre escrito: %', session;
  end if;
  if (session->>'revealed')::boolean then
    raise exception 'todavía no es 19 de diciembre';
  end if;
  if session->>'assignments' is not null or session->>'gift_order' is not null then
    raise exception 'se filtraron pares antes del sorteo';
  end if;
  if session->>'my_receiver' is not null then
    raise exception 'hay destino sin sorteo';
  end if;
  if session::text like '%$2%' then
    raise exception 'se filtró un hash';
  end if;
end $$;

do $$
declare
  i integer;
  result jsonb;
  attempts integer;
  locked timestamptz;
begin
  for i in 1..5 loop
    result := public.get_session('milu', '0000');
    if result->>'error' not ilike '%Clave incorrecta%' then
      raise exception 'intento % no rechazó la clave: %', i, result;
    end if;
  end loop;
  select failed_attempts, locked_until into attempts, locked
  from public.participants where slug = 'milu';
  if attempts <> 5 or locked is null or locked <= now() then
    raise exception 'el bloqueo no se guardó (intentos %, hasta %)', attempts, locked;
  end if;
end $$;

call pg_temp.expect_fail(
  $q$select public.get_session('milu', '0000')$q$,
  '%Demasiados intentos%'
);

call pg_temp.expect_fail(
  $q$select public.get_session('milu', '1111')$q$,
  '%Demasiados intentos%'
);

select public.reset_pin('leonardo', '9999', 'milu');

do $$
declare
  person public.participants%rowtype;
begin
  select * into person from public.participants where slug = 'milu';
  if person.pin_hash is not null or person.failed_attempts <> 0 or person.locked_until is not null then
    raise exception 'el reinicio no limpió la clave de Milu';
  end if;
end $$;

select public.register_pin('milu', '4444', null);
select public.get_session('milu', '4444');

call pg_temp.expect_fail(
  $q$select public.perform_draw('delfina', '1234')$q$,
  '%Solo Leonardo%'
);

call pg_temp.expect_fail(
  $q$select public.set_reveal_at('jordana', '3333', now())$q$,
  '%Solo Leonardo%'
);

call pg_temp.expect_fail(
  $q$select public.reset_pin('delfina', '1234', 'jordana')$q$,
  '%Solo Leonardo%'
);

select public.perform_draw('leonardo', '9999');

do $$
declare
  session jsonb;
  expected text;
  start_slug text;
  cur text;
  seen text[];
  s integer;
  delfina text;
  jordana text;
begin
  if not (select draw_locked from public.app_state) then
    raise exception 'el sorteo no quedó cerrado';
  end if;
  if (select drawn_at from public.app_state) is null then
    raise exception 'falta la hora del sorteo';
  end if;
  if (select count(*) from public.assignments) <> 9
     or (select count(*) from public.gift_order) <> 9
     or exists (select 1 from public.assignments where giver_slug = receiver_slug) then
    raise exception 'el sorteo guardado está mal';
  end if;

  select giver_slug into start_slug from public.assignments order by giver_slug limit 1;
  cur := start_slug;
  seen := '{}';
  for s in 1..9 loop
    if cur = any (seen) then
      raise exception 'el sorteo guardado no es un solo círculo';
    end if;
    seen := seen || cur;
    select receiver_slug into cur from public.assignments where giver_slug = cur;
  end loop;
  if cur <> start_slug then
    raise exception 'el círculo no cerró';
  end if;

  session := public.get_session('delfina', '1234');
  select receiver_slug into expected from public.assignments where giver_slug = 'delfina';
  if session->'my_receiver'->>'slug' <> expected then
    raise exception 'Delfina no vio a su persona';
  end if;
  if session->>'assignments' is not null or session->>'gift_order' is not null then
    raise exception 'Delfina vio los otros pares antes de tiempo';
  end if;
  if (session->>'revealed')::boolean then
    raise exception 'la revelación se adelantó';
  end if;

  session := public.get_session('leonardo', '9999');
  if session->>'assignments' is not null or (session->>'is_admin')::boolean is not true then
    raise exception 'Leonardo no debe ver todos los pares antes de la hora';
  end if;

  select receiver_slug into delfina from public.assignments where giver_slug = 'delfina';
  select receiver_slug into jordana from public.assignments where giver_slug = 'jordana';
  if delfina = jordana then
    raise exception 'dos personas le dan a la misma';
  end if;
end $$;

set role anon;

do $$
begin
  begin
    perform 1 from public.assignments;
    raise exception 'anon pudo leer los pares';
  exception
    when insufficient_privilege then
      null;
  end;
  begin
    perform 1 from public.participants;
    raise exception 'anon pudo leer las claves';
  exception
    when insufficient_privilege then
      null;
  end;
  begin
    perform 1 from public.gift_order;
    raise exception 'anon pudo leer el orden';
  exception
    when insufficient_privilege then
      null;
  end;
end $$;

select public.get_session('delfina', '1234');

reset role;

call pg_temp.expect_fail(
  $q$select public.perform_draw('leonardo', '9999')$q$,
  '%no se puede cambiar%'
);

call pg_temp.expect_fail(
  $q$update public.assignments set receiver_slug = giver_slug$q$,
  '%no se puede cambiar%'
);

call pg_temp.expect_fail(
  $q$delete from public.assignments$q$,
  '%no se puede cambiar%'
);

call pg_temp.expect_fail(
  $q$insert into public.assignments (giver_slug, receiver_slug) values ('delfina', 'jordana')$q$,
  '%no se puede cambiar%'
);

call pg_temp.expect_fail(
  $q$truncate public.assignments$q$,
  '%no se puede cambiar%'
);

call pg_temp.expect_fail(
  $q$delete from public.gift_order$q$,
  '%no se puede cambiar%'
);

call pg_temp.expect_fail(
  $q$truncate public.gift_order$q$,
  '%no se puede cambiar%'
);

call pg_temp.expect_fail(
  $q$update public.app_state set draw_locked = false$q$,
  '%permanente%'
);

call pg_temp.expect_fail(
  $q$update public.app_state set reveal_at = now()$q$,
  '%fecha de la revelación%'
);

call pg_temp.expect_fail(
  $q$delete from public.app_state$q$,
  '%no se puede borrar%'
);

do $$
begin
  perform set_config('app.allow_draw_lock', 'on', true);
  begin
    update public.app_state set draw_locked = false where id = 1;
    raise exception 'pudo reabrir el sorteo';
  exception
    when others then
      if sqlerrm ilike '%pudo reabrir%' then
        raise;
      end if;
      if sqlerrm not ilike '%permanente%' then
        raise exception 'inesperado al reabrir: %', sqlerrm;
      end if;
  end;
end $$;

select public.set_reveal_at(
  'leonardo',
  '9999',
  timestamptz '2026-12-25 11:30:00 America/Guayaquil'
);

do $$
declare
  session jsonb;
begin
  session := public.get_session('delfina', '1234');
  if (session->>'revealed')::boolean or session->>'assignments' is not null then
    raise exception 'una fecha futura no ocultó los pares';
  end if;
  if session->'my_receiver'->>'slug' is null then
    raise exception 'Delfina perdió a su persona';
  end if;
  if (select count(*) from public.assignments) <> 9 then
    raise exception 'cambiar la fecha borró el sorteo';
  end if;
end $$;

select public.reveal_now('leonardo', '9999');

do $$
declare
  session jsonb;
  n integer;
begin
  session := public.get_session('jordana', '3333');
  if not (session->>'revealed')::boolean then
    raise exception 'revelar ahora no destapó';
  end if;
  if jsonb_array_length(session->'assignments') <> 9
     or jsonb_array_length(session->'gift_order') <> 9 then
    raise exception 'faltan pares u orden en la revelación';
  end if;
  select count(*) into n
  from jsonb_array_elements(session->'gift_order') item;
  if n <> 9 then
    raise exception 'orden incompleto';
  end if;

  session := public.get_session('leonardo', '9999');
  if jsonb_array_length(session->'assignments') <> 9 then
    raise exception 'Leonardo no vio la revelación';
  end if;
end $$;

select public.set_reveal_at(
  'leonardo',
  '9999',
  timestamptz '2026-12-19 11:30:00 America/Guayaquil'
);

do $$
declare
  session jsonb;
begin
  session := public.get_session('delfina', '1234');
  if session->>'assignments' is not null or session->>'gift_order' is not null then
    raise exception 'volver la fecha al futuro no ocultó los pares';
  end if;
  if (select draw_locked from public.app_state) is not true then
    raise exception 'ocultar la revelación reabrió el sorteo';
  end if;
end $$;

select public.recover_admin_pin('clave-de-prueba', '8888');

do $$
declare
  result jsonb;
begin
  result := public.get_session('leonardo', '9999');
  if result->>'error' not ilike '%Clave incorrecta%' or (result->>'ok')::boolean is true then
    raise exception 'la clave vieja sigue sirviendo: %', result;
  end if;
  result := public.get_session('leonardo', '8888');
  if (result->>'ok')::boolean is not true or result->>'slug' <> 'leonardo' then
    raise exception 'la clave nueva no entró: %', result;
  end if;
end $$;

do $$
begin
  raise notice 'PRUEBAS OK';
end $$;
