(function () {
  const pure = window.IntercambioPure;
  const config = window.INTERCAMBIO_CONFIG || {};
  const STORAGE = "intercambio-secreto-v1";

  const DOC_URL = "https://docs.google.com/document/d/1MLtXjnbyZe2yH5vlK07FbvEsDxfCh_FN7Kc-5kkm5h0/edit";

  const state = {
    mode: "loading",
    lobby: null,
    session: null,
    wishes: null,
    selected: null,
    offset: 0,
    modal: null,
    adminOpen: false,
    notice: "",
    busy: false,
  };

  const card = document.getElementById("card");

  function esc(value) {
    return String(value ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function loadSaved() {
    try {
      const raw = localStorage.getItem(STORAGE);
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      if (!parsed || typeof parsed.slug !== "string" || !/^[0-9]{4}$/.test(parsed.pin)) return null;
      return parsed;
    } catch (_error) {
      return null;
    }
  }

  function saveSaved(slug, pin) {
    localStorage.setItem(STORAGE, JSON.stringify({ slug, pin }));
  }

  function clearSaved() {
    localStorage.removeItem(STORAGE);
  }

  function syncOffset(serverNowIso) {
    const stamp = Date.parse(serverNowIso);
    if (!Number.isNaN(stamp)) state.offset = stamp - Date.now();
  }

  function revealIso() {
    return (state.session && state.session.reveal_at)
      || (state.lobby && state.lobby.reveal_at)
      || pure.REVEAL_FALLBACK;
  }

  function remainingMs() {
    const at = Date.parse(revealIso());
    if (Number.isNaN(at)) return 0;
    return at - (Date.now() + state.offset);
  }

  function translateError(message) {
    const text = String(message || "");
    if (/Failed to fetch|NetworkError|Load failed|timeout|aborted/i.test(text)) {
      return "No pudimos conectar. Revisa tu internet e intenta de nuevo.";
    }
    if (/Invalid API key|JWT|apikey/i.test(text)) {
      return "La clave de Supabase no funciona. Revisa public/js/config.js.";
    }
    if (/function .* does not exist|schema cache|Could not find the function/i.test(text)) {
      return "La base todavía no tiene el sorteo. Hay que ejecutar el SQL en Supabase.";
    }
    if (/permission denied/i.test(text)) {
      return "Falta un permiso en la base. Vuelve a correr el SQL.";
    }
    return text;
  }

  async function rpc(name, args) {
    const url = `${config.url.replace(/\/$/, "")}/rest/v1/rpc/${name}`;
    const response = await fetch(url, {
      method: "POST",
      headers: {
        apikey: config.anonKey,
        Authorization: `Bearer ${config.anonKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(args || {}),
      signal: typeof AbortSignal !== "undefined" && AbortSignal.timeout
        ? AbortSignal.timeout(20000)
        : undefined,
    });
    const text = await response.text();
    let data = null;
    try {
      data = text ? JSON.parse(text) : null;
    } catch (_error) {
      data = { message: text };
    }
    if (!response.ok) {
      const error = new Error(translateError((data && data.message) || "No pudimos hablar con el servidor."));
      throw error;
    }
    if (data && data.ok === false) {
      throw new Error(translateError(data.error || "No se pudo."));
    }
    return data;
  }

  function showStatus(message, kind) {
    document.querySelectorAll("[data-status]").forEach((el) => {
      el.textContent = message || "";
      el.className = `status ${kind || ""}`;
    });
  }

  function giftSvg() {
    return `<svg class="gift" viewBox="0 0 64 64" width="72" height="72" aria-hidden="true">
      <rect x="8" y="28" width="48" height="28" rx="4" fill="#c73748"/>
      <rect x="6" y="22" width="52" height="12" rx="3" fill="#8e1c2b"/>
      <rect x="28" y="22" width="8" height="34" fill="#f3d48a"/>
      <rect x="6" y="26" width="52" height="6" fill="#f3d48a"/>
      <circle cx="24" cy="18" r="6" fill="none" stroke="#f3d48a" stroke-width="3"/>
      <circle cx="40" cy="18" r="6" fill="none" stroke="#f3d48a" stroke-width="3"/>
    </svg>`;
  }

  function statusHtml() {
    return `<p class="status" data-status role="alert"></p>`;
  }

  function pinField(name, label) {
    return `<label>${label}
      <input class="pin" name="${name}" inputmode="numeric" autocomplete="off" autocapitalize="off" autocorrect="off" maxlength="4" pattern="[0-9]*" required>
    </label>`;
  }

  function namesHtml() {
    const people = (state.lobby && state.lobby.participants) || [];
    const buttons = people.map((person) => {
      const badge = person.is_admin ? "<small>organiza</small>" : "";
      return `<button type="button" data-pick="${esc(person.slug)}">${esc(person.name)}${badge}</button>`;
    }).join("");
    return `<h2>¿Quién eres?</h2>
      <p>Toca tu nombre. La primera vez creas una clave de 4 números para que nadie más abra tu resultado.</p>
      ${docButtonHtml()}
      <div class="names">${buttons}</div>
      <form data-form="typed">
        <label>O escribe tu nombre
          <input name="who" maxlength="40" autocomplete="off" autocapitalize="words" placeholder="Por ejemplo, José">
        </label>
        <button class="btn secondary" type="submit">Entrar con este nombre</button>
        ${statusHtml()}
      </form>`;
  }

  function createHtml() {
    const person = state.selected;
    const admin = person && person.is_admin
      ? `<label>Código de arranque
          <input name="admin_code" type="password" maxlength="80" autocomplete="off" required>
        </label>
        <p class="hint">Es la frase que quedó en el SQL. Solo la usa Leonardo, una vez, para crear su clave.</p>`
      : "";
    return `<h2>Crea tu clave</h2>
      <p>Hola, ${esc(person.name)}. Elige 4 números. Los vas a usar cada vez que entres, en este celular o en otro. No la compartas.</p>
      <form data-form="create">
        ${admin}
        ${pinField("pin", "Clave de 4 números")}
        ${pinField("pin2", "Repite la clave")}
        <button class="btn" type="submit">Crear clave</button>
        ${statusHtml()}
      </form>
      <button class="linkish" type="button" data-action="back">Elegir otro nombre</button>`;
  }

  function enterHtml() {
    const person = state.selected;
    const forgot = person && person.is_admin
      ? `<button class="linkish" type="button" data-action="recover">Olvidé mi clave</button>`
      : `<p class="hint">Si se te olvidó, pídele a Leonardo que reinicie tu clave.</p>`;
    return `<h2>Hola, ${esc(person.name)}</h2>
      <p>Escribe tu clave de 4 números.</p>
      <form data-form="enter">
        ${pinField("pin", "Tu clave")}
        <button class="btn" type="submit">Entrar</button>
        ${statusHtml()}
      </form>
      ${forgot}
      <button class="linkish" type="button" data-action="back">No soy ${esc(person.name)}</button>`;
  }

  function recoverHtml() {
    return `<h2>Recuperar la clave</h2>
      <p>Con el código de arranque puedes crear una clave nueva de Leonardo.</p>
      <form data-form="recover">
        <label>Código de arranque
          <input name="admin_code" type="password" maxlength="80" autocomplete="off" required>
        </label>
        ${pinField("pin", "Clave nueva")}
        ${pinField("pin2", "Repite la clave nueva")}
        <button class="btn" type="submit">Guardar clave nueva</button>
        ${statusHtml()}
      </form>
      <button class="linkish" type="button" data-action="back-enter">Volver</button>`;
  }

  function assignmentHtml(view) {
    if (!state.session.drawn) {
      if (state.session.is_admin) {
        return `<div class="wait">
          <h2>Todavía no hay sorteo</h2>
          <p>Cuando el grupo esté listo, haz el sorteo. Se hace una sola vez: después no se puede cambiar ni repetir.</p>
          <button class="btn" type="button" data-action="ask-draw">Hacer el sorteo</button>
        </div>`;
      }
      return `<div class="wait">
        <h2>Todavía no hay sorteo</h2>
        <p>Cuando Leonardo lo haga, aquí aparece la persona a la que le vas a dar el regalo. Nadie más ve tu resultado.</p>
      </div>`;
    }
    const name = view.myReceiver ? view.myReceiver.name : "alguien del grupo";
    return `<div class="gift-card">
      ${giftSvg()}
      <p class="kicker">Te tocó</p>
      <p>Le das tu regalo a</p>
      <h2>${esc(name)}</h2>
      <p class="hint">${view.showAll ? "Ya se puede decir en voz alta." : "Chitón hasta el día en que se destape el secreto."}</p>
    </div>`;
  }

  function revealHtml(view) {
    if (!view.showAll) return "";
    const me = state.session.slug;
    const pairs = view.assignments.map((pair) => {
      const mine = pair.giver && pair.giver.slug === me ? " is-me" : "";
      return `<p class="pair${mine}"><span>${esc(pair.giver.name)}</span><span class="sr">le da a</span><span class="arrow" aria-hidden="true">→</span><span>${esc(pair.receiver.name)}</span></p>`;
    }).join("");
    const order = (view.giftOrder || []).map((item) => {
      return `<li><span>${esc(item.position)}</span> ${esc(item.name)}</li>`;
    }).join("");
    return `<h3>Todos los pares</h3>
      <div class="pairs">${pairs}</div>
      <h3>Orden para entregar</h3>
      <p class="hint">De la primera persona a la última. Cada quien entrega el regalo de la persona que le tocó.</p>
      <ol class="order">${order}</ol>`;
  }

  function adminHtml() {
    if (!state.session || !state.session.is_admin) return "";
    const people = (state.lobby && state.lobby.participants) || [];
    const pins = people.map((person) => {
      const label = person.slug === state.session.slug
        ? "eres tú"
        : (person.has_pin ? "ya tiene clave" : "todavía no");
      const klass = person.has_pin ? "yes" : "no";
      return `<li><span>${esc(person.name)}</span><span class="${klass}">${label}</span></li>`;
    }).join("");
    const options = people
      .filter((person) => person.slug !== state.session.slug)
      .map((person) => `<option value="${esc(person.slug)}">${esc(person.name)}</option>`)
      .join("");
    const closed = state.session.drawn
      ? `<p class="hint">El sorteo ya quedó cerrado.</p>`
      : "";
    return `<details class="admin" ${state.adminOpen ? "open" : ""}>
      <summary>Ajustes de Leonardo</summary>
      ${closed}
      <h3>Fecha de la revelación</h3>
      <p class="hint">Hora de Ecuador (Guayaquil). Si la adelantas, se ven todos los pares. Si la pasas al futuro, se vuelven a ocultar.</p>
      <form data-form="date">
        <label>Fecha y hora
          <input name="reveal" type="datetime-local" required value="${esc(pure.isoToGuayaquilInput(state.session.reveal_at))}">
        </label>
        <button class="btn" type="submit">Guardar fecha</button>
      </form>
      <button class="btn secondary" type="button" data-action="ask-reveal">Revelar ahora</button>
      <h3>Claves del grupo</h3>
      <ul class="pin-list">${pins}</ul>
      <form data-form="reset">
        <label>Reiniciar la clave de alguien
          <select name="target" required>
            <option value="">Elige a la persona</option>
            ${options}
          </select>
        </label>
        <button class="btn secondary" type="submit">Reiniciar clave</button>
      </form>
      <p class="hint">Esa persona crea una clave nueva la próxima vez que entre. La tuya se recupera con el código de arranque.</p>
      ${statusHtml()}
    </details>`;
  }

  function homeHtml() {
    const view = pure.viewFromSession(state.session);
    const notice = state.notice ? `<p class="note">${esc(state.notice)}</p>` : "";
    return `${notice}
      <div class="hello">
        <p>Hola, ${esc(state.session.name)}</p>
        <button class="linkish" type="button" data-action="logout">Salir</button>
      </div>
      ${assignmentHtml(view)}
      ${wishesHtml(view.myReceiver && view.myReceiver.slug)}
      ${revealHtml(view)}
      ${adminHtml()}
      ${state.modal ? modalHtml() : ""}`;
  }

  function modalHtml() {
    if (state.modal === "draw") {
      return `<div class="modal-back">
        <div class="modal" role="dialog" aria-modal="true" aria-labelledby="modal-title">
          <h2 id="modal-title">¿Hacemos el sorteo?</h2>
          <p>Se arma un solo círculo al azar: nadie se da el regalo a sí mismo y cada quien tiene una sola persona. Después no se puede deshacer.</p>
          <button class="btn" type="button" data-action="confirm-draw">Sí, sortear ahora</button>
          <button class="btn secondary" type="button" data-action="close-modal">Mejor no</button>
          ${statusHtml()}
        </div>
      </div>`;
    }
    return `<div class="modal-back">
      <div class="modal" role="dialog" aria-modal="true" aria-labelledby="modal-title">
        <h2 id="modal-title">¿Destapamos el secreto ahora?</h2>
        <p>Todas las personas van a ver los pares y el orden para entregar. Si te arrepientes, puedes poner otra fecha futura y se vuelven a ocultar.</p>
        <button class="btn" type="button" data-action="confirm-reveal">Sí, revelar ahora</button>
        <button class="btn secondary" type="button" data-action="close-modal">Cancelar</button>
        ${statusHtml()}
      </div>
    </div>`;
  }

  function docButtonHtml() {
    const url = (state.wishes && state.wishes.doc_url) || DOC_URL;
    return `<a class="btn doc-btn" href="${esc(url)}" target="_blank" rel="noopener noreferrer">Escribe tu deseo en el doc</a>`;
  }

  function safeWishSrc(src) {
    return /^deseos\/img\/[a-z0-9-]+\.jpe?g$/.test(src || "") ? src : "";
  }

  function formatUpdated(iso) {
    const date = new Date(iso);
    if (Number.isNaN(date.getTime())) return "";
    try {
      return `${new Intl.DateTimeFormat("es-EC", {
        dateStyle: "medium",
        timeStyle: "short",
        timeZone: "America/Guayaquil",
      }).format(date)} (hora de Ecuador)`;
    } catch (_error) {
      return iso;
    }
  }

  function wishItemsHtml(person) {
    const items = person.items || [];
    if (!items.length) return `<p class="hint">Todavía no ha puesto su deseo</p>`;
    return items.map((item) => {
      if (item.type === "image") {
        const src = safeWishSrc(item.src);
        if (!src) return "";
        return `<img class="wish-img" src="${esc(src)}" alt="${esc(item.alt || `Deseo de ${person.name}`)}" loading="lazy" decoding="async">`;
      }
      return `<p class="wish-text">${esc(item.text)}</p>`;
    }).join("");
  }

  function wishesHtml(assigneeSlug) {
    const people = (state.wishes && state.wishes.people) || [];
    if (!people.length) {
      return `<section class="wishes"><h2>Deseos</h2>${docButtonHtml()}<p class="hint">Los deseos del documento aparecen aquí cuando se actualiza la página.</p></section>`;
    }
    const ordered = [];
    if (assigneeSlug) {
      const featured = people.find((person) => person.slug === assigneeSlug);
      if (featured) ordered.push({ person: featured, featured: true });
    }
    people.forEach((person) => {
      if (assigneeSlug && person.slug === assigneeSlug) return;
      ordered.push({ person, featured: false });
    });
    const cards = ordered.map(({ person, featured }) => `
      <article class="wish${featured ? " is-featured" : ""}">
        ${featured ? `<p class="kicker">Su deseo</p>` : ""}
        <h3>${esc(person.name)}</h3>
        ${wishItemsHtml(person)}
      </article>`).join("");
    const updated = state.wishes.updated_at ? formatUpdated(state.wishes.updated_at) : "";
    const when = updated ? `<p class="fine">Última actualización: ${esc(updated)}</p>` : "";
    return `<section class="wishes"><h2>Deseos</h2>${docButtonHtml()}${when}${cards}</section>`;
  }

  function setupHtml() {
    return `<h2>Falta conectar Supabase</h2>
      <p>La página ya está, pero todavía no tiene la base. Leonardo: pega la URL y la clave anon en <strong>public/js/config.js</strong> y corre el SQL. Los pasos están en el README.</p>
      ${wishesHtml(null)}`;
  }

  async function loadWishes() {
    try {
      const response = await fetch("deseos/deseos.json", { cache: "no-cache" });
      if (!response.ok) {
        state.wishes = null;
        return;
      }
      state.wishes = await response.json();
    } catch (_error) {
      state.wishes = null;
    }
  }

  function errorHtml() {
    return `<h2>No pudimos conectar</h2>
      <p data-status class="status bad"></p>
      <button class="btn" type="button" data-action="retry">Reintentar</button>`;
  }

  function render() {
    const views = {
      loading: () => `<p class="loading">Cargando…</p>`,
      setup: setupHtml,
      error: errorHtml,
      pick: namesHtml,
      create: createHtml,
      enter: enterHtml,
      recover: recoverHtml,
      home: homeHtml,
    };
    const view = views[state.mode] || views.loading;
    card.innerHTML = view();
    paintCountdown();
    const first = card.querySelector("input");
    if (state.modal) {
      const cancel = card.querySelector("[data-action='close-modal']");
      if (cancel) cancel.focus();
    } else if (first && (state.mode === "create" || state.mode === "enter" || state.mode === "recover")) {
      first.focus();
    }
  }

  function paintCountdown() {
    const el = document.getElementById("countdown");
    if (!el) return;
    const view = state.session ? pure.viewFromSession(state.session) : null;
    if (view && view.showAll) {
      if (el.dataset.mode !== "done") {
        el.dataset.mode = "done";
        el.innerHTML = `<p class="revealed-banner">Ya se destapó el secreto</p>`;
      }
      return;
    }
    if (el.dataset.mode !== "count") {
      el.dataset.mode = "count";
      el.innerHTML = `
        <div class="tick"><strong id="n-days">--</strong><span id="l-days">días</span></div>
        <div class="tick"><strong id="n-hours">--</strong><span id="l-hours">horas</span></div>
        <div class="tick"><strong id="n-mins">--</strong><span id="l-mins">minutos</span></div>
        <div class="tick"><strong id="n-secs">--</strong><span id="l-secs">segundos</span></div>
        <p class="when" id="when"></p>`;
    }
    const count = pure.formatCountdown(remainingMs());
    const set = (id, value) => {
      const node = document.getElementById(id);
      if (node) node.textContent = value;
    };
    set("n-days", pure.pad2(count.days));
    set("n-hours", pure.pad2(count.hours));
    set("n-mins", pure.pad2(count.minutes));
    set("n-secs", pure.pad2(count.seconds));
    set("l-days", count.dayLabel);
    set("l-hours", count.hourLabel);
    set("l-mins", count.minuteLabel);
    set("l-secs", count.secondLabel);
    set("when", pure.formatRevealLong(revealIso()));
  }

  async function withBusy(button, fn) {
    if (state.busy) return;
    state.busy = true;
    if (button) button.disabled = true;
    try {
      await fn();
    } catch (error) {
      showStatus(error.message || "Algo salió mal. Intenta otra vez.", "bad");
    } finally {
      state.busy = false;
      if (button && button.isConnected) button.disabled = false;
    }
  }

  function savedArgs() {
    const saved = loadSaved();
    if (!saved) throw new Error("Tu sesión se cerró. Entra otra vez.");
    return saved;
  }

  async function enterHome(session, pin, notice) {
    saveSaved(session.slug, pin);
    state.session = session;
    syncOffset(session.server_now);
    if (session.is_admin) {
      try {
        state.lobby = await rpc("get_lobby");
      } catch (_error) {
        /* la lista de claves se puede ver después */
      }
    }
    state.mode = "home";
    state.modal = null;
    state.notice = notice || "";
    render();
  }

  async function selectPerson(slugOrName) {
    if (state.busy) return;
    state.busy = true;
    try {
      state.lobby = await rpc("get_lobby");
      syncOffset(state.lobby.server_now);
      const folded = pure.normalizeName(slugOrName);
      const person = state.lobby.participants.find((item) => {
        return item.slug === slugOrName || item.slug === folded || pure.normalizeName(item.name) === folded;
      });
      if (!person) {
        showStatus("Ese nombre no está en el grupo.", "bad");
        return;
      }
      state.selected = person;
      state.mode = person.has_pin ? "enter" : "create";
      state.notice = "";
      render();
    } catch (error) {
      showStatus(error.message, "bad");
    } finally {
      state.busy = false;
    }
  }

  function readPins(form) {
    const data = new FormData(form);
    const pin = String(data.get("pin") || "").trim();
    const confirm = form.querySelector("[name='pin2']");
    const pin2 = String(data.get("pin2") || "").trim();
    if (!/^[0-9]{4}$/.test(pin)) {
      showStatus("La clave tiene que ser de 4 números.", "bad");
      return null;
    }
    if (confirm && pin !== pin2) {
      showStatus("Las claves no coinciden. Intenta otra vez.", "bad");
      return null;
    }
    return pin;
  }

  async function onCreate(form, button) {
    const pin = readPins(form);
    if (!pin) return;
    const args = { slug: state.selected.slug, pin };
    if (state.selected.is_admin) {
      args.admin_code = String(new FormData(form).get("admin_code") || "").trim();
      if (args.admin_code.length < 8) {
        showStatus("Falta el código de arranque (mínimo 8 caracteres).", "bad");
        return;
      }
    }
    await withBusy(button, async () => {
      const session = await rpc("register_pin", args);
      await enterHome(session, pin, "Clave guardada en este celular. No se la pases a nadie.");
    });
  }

  async function onEnter(form, button) {
    const pin = readPins(form);
    if (!pin) return;
    await withBusy(button, async () => {
      const session = await rpc("get_session", { slug: state.selected.slug, pin });
      await enterHome(session, pin, "");
    });
  }

  async function onRecover(form, button) {
    const pin = readPins(form);
    if (!pin) return;
    const adminCode = String(new FormData(form).get("admin_code") || "").trim();
    await withBusy(button, async () => {
      const session = await rpc("recover_admin_pin", { admin_code: adminCode, pin });
      await enterHome(session, pin, "Listo. Ya tienes una clave nueva.");
    });
  }

  async function onDraw(button) {
    await withBusy(button, async () => {
      const saved = savedArgs();
      const session = await rpc("perform_draw", saved);
      state.session = session;
      syncOffset(session.server_now);
      state.modal = null;
      state.notice = "Listo. El sorteo quedó cerrado y ya no se puede repetir.";
      render();
    });
  }

  async function onReveal(button) {
    await withBusy(button, async () => {
      const saved = savedArgs();
      const session = await rpc("reveal_now", saved);
      state.session = session;
      syncOffset(session.server_now);
      state.modal = null;
      state.adminOpen = true;
      state.notice = "Listo. Ya se destapó el secreto para todo el grupo.";
      render();
    });
  }

  async function onDate(form, button) {
    const value = String(new FormData(form).get("reveal") || "");
    const iso = pure.guayaquilToIso(value);
    if (!iso) {
      showStatus("Esa fecha no sirve. Elige día y hora.", "bad");
      return;
    }
    await withBusy(button, async () => {
      const saved = savedArgs();
      const session = await rpc("set_reveal_at", { ...saved, reveal_at: iso });
      state.session = session;
      syncOffset(session.server_now);
      state.adminOpen = true;
      state.notice = `Fecha guardada: ${pure.formatRevealLong(session.reveal_at)}`;
      render();
    });
  }

  async function onReset(form, button) {
    const target = String(new FormData(form).get("target") || "");
    if (!target) {
      showStatus("Elige a la persona.", "bad");
      return;
    }
    await withBusy(button, async () => {
      const saved = savedArgs();
      const result = await rpc("reset_pin", { ...saved, target_slug: target });
      state.lobby = await rpc("get_lobby");
      state.adminOpen = true;
      state.notice = `Listo. ${result.name} puede crear una clave nueva.`;
      render();
    });
  }

  card.addEventListener("click", (event) => {
    const pick = event.target.closest("[data-pick]");
    if (pick) {
      selectPerson(pick.dataset.pick);
      return;
    }
    const action = event.target.closest("[data-action]");
    if (!action) {
      if (event.target.classList.contains("modal-back")) {
        state.modal = null;
        render();
      }
      return;
    }
    const name = action.dataset.action;
    if (name === "back") {
      state.mode = "pick";
      state.selected = null;
      render();
    } else if (name === "back-enter") {
      state.mode = "enter";
      render();
    } else if (name === "recover") {
      state.mode = "recover";
      render();
    } else if (name === "logout") {
      clearSaved();
      state.session = null;
      state.modal = null;
      state.notice = "";
      state.mode = "pick";
      render();
    } else if (name === "retry") {
      boot();
    } else if (name === "ask-draw") {
      state.modal = "draw";
      render();
    } else if (name === "ask-reveal") {
      state.modal = "reveal";
      render();
    } else if (name === "close-modal") {
      state.modal = null;
      render();
    } else if (name === "confirm-draw") {
      onDraw(action);
    } else if (name === "confirm-reveal") {
      onReveal(action);
    }
  });

  card.addEventListener("submit", (event) => {
    event.preventDefault();
    const form = event.target;
    const button = form.querySelector("button[type='submit']");
    const kind = form.dataset.form;
    if (kind === "typed") {
      const who = String(new FormData(form).get("who") || "").trim();
      if (!who) {
        showStatus("Escribe tu nombre.", "bad");
        return;
      }
      selectPerson(who);
    } else if (kind === "create") onCreate(form, button);
    else if (kind === "enter") onEnter(form, button);
    else if (kind === "recover") onRecover(form, button);
    else if (kind === "date") onDate(form, button);
    else if (kind === "reset") onReset(form, button);
  });

  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && state.modal) {
      state.modal = null;
      render();
    }
  });

  let lastPull = 0;
  let pulling = false;

  async function pullLatest() {
    if (!pure.isConfigured(config) || pulling || state.modal || state.busy) return;
    if (state.mode === "create" || state.mode === "enter" || state.mode === "recover") return;
    pulling = true;
    lastPull = Date.now();
    try {
      if (state.session && state.mode === "home") {
        const saved = loadSaved();
        if (!saved) return;
        const next = await rpc("get_session", saved);
        const beforeRevealed = state.session.revealed;
        const beforeAt = state.session.reveal_at;
        state.session = next;
        syncOffset(next.server_now);
        if (next.is_admin) state.lobby = await rpc("get_lobby");
        if (beforeRevealed !== next.revealed || beforeAt !== next.reveal_at) render();
      } else if (state.mode === "pick" || state.mode === "loading") {
        state.lobby = await rpc("get_lobby");
        syncOffset(state.lobby.server_now);
      }
    } catch (_error) {
      /* la cuenta sigue con la última hora conocida */
    } finally {
      pulling = false;
    }
  }

  setInterval(() => {
    paintCountdown();
    const ms = remainingMs();
    const gap = ms < 15000 ? 5000 : 30000;
    if (Date.now() - lastPull >= gap) pullLatest();
  }, 1000);

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible") pullLatest();
  });

  async function boot() {
    state.modal = null;
    await loadWishes();
    if (!pure.isConfigured(config)) {
      state.mode = "setup";
      render();
      return;
    }
    state.mode = "loading";
    render();
    const saved = loadSaved();
    try {
      state.lobby = await rpc("get_lobby");
      syncOffset(state.lobby.server_now);
      if (saved) {
        try {
          const session = await rpc("get_session", saved);
          await enterHome(session, saved.pin, "");
          return;
        } catch (error) {
          clearSaved();
          if (/no tienes clave/i.test(error.message)) {
            state.selected = state.lobby.participants.find((person) => person.slug === saved.slug) || null;
            if (state.selected) {
              state.selected.has_pin = false;
              state.mode = "create";
              render();
              showStatus(error.message, "bad");
              return;
            }
          }
          state.mode = "pick";
          render();
          showStatus(error.message, "bad");
          return;
        }
      }
      state.mode = "pick";
      render();
    } catch (error) {
      state.mode = "error";
      render();
      showStatus(error.message, "bad");
    }
  }

  const MUSIC_KEY = "intercambio-secreto-musica";

  function musicPreference() {
    try {
      const value = localStorage.getItem(MUSIC_KEY);
      if (value === "no" || value === "si") return value;
    } catch (_error) {
      /* el celular puede bloquear el almacenamiento */
    }
    return "si";
  }

  function saveMusicPreference(value) {
    try {
      localStorage.setItem(MUSIC_KEY, value);
    } catch (_error) {
      /* seguimos igual en esta visita */
    }
  }

  function setupMusic() {
    const audio = document.getElementById("bgm");
    const button = document.getElementById("music");
    const stateLabel = document.getElementById("music-state");
    let enabled = musicPreference() !== "no";
    let playing = false;

    function paint() {
      button.classList.toggle("is-on", enabled);
      button.setAttribute("aria-pressed", enabled ? "true" : "false");
      button.setAttribute(
        "aria-label",
        enabled ? "Música: sí. Toca para apagarla." : "Música: no. Toca para prenderla.",
      );
      if (stateLabel) stateLabel.textContent = enabled ? "sí" : "no";
    }

    function startPlayback() {
      audio.volume = 0.35;
      const pending = audio.play();
      if (!pending) {
        playing = true;
        return;
      }
      pending.then(() => {
        playing = true;
        paint();
      }).catch(() => {
        playing = false;
      });
    }

    function stopPlayback() {
      audio.pause();
      playing = false;
    }

    document.addEventListener("pointerdown", (event) => {
      if (!enabled || playing) return;
      if (event.target.closest("#music")) return;
      startPlayback();
    });

    button.addEventListener("click", (event) => {
      event.stopPropagation();
      enabled = !enabled;
      saveMusicPreference(enabled ? "si" : "no");
      if (enabled) startPlayback();
      else stopPlayback();
      paint();
    });

    paint();
  }

  setupMusic();
  boot();
})();
