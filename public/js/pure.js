(function (root, factory) {
  const api = factory();
  if (typeof module === "object" && module.exports) {
    module.exports = api;
  }
  root.IntercambioPure = api;
})(typeof window !== "undefined" ? window : globalThis, function () {
  const REVEAL_FALLBACK = "2026-12-19T11:30:00-05:00";

  function normalizeName(value) {
    return String(value || "")
      .trim()
      .toLowerCase()
      .replace(/[áàäâ]/g, "a")
      .replace(/[éèëê]/g, "e")
      .replace(/[íìïî]/g, "i")
      .replace(/[óòöô]/g, "o")
      .replace(/[úùüû]/g, "u")
      .replace(/ñ/g, "n");
  }

  function isConfigured(config) {
    if (!config || typeof config.url !== "string" || typeof config.anonKey !== "string") {
      return false;
    }
    const url = config.url.trim();
    const key = config.anonKey.trim();
    if (!url.startsWith("https://") || url.includes("TU-PROYECTO")) return false;
    if (!key || key.includes("TU-ANON-KEY")) return false;
    return true;
  }

  function pad2(n) {
    return String(n).padStart(2, "0");
  }

  function formatCountdown(ms) {
    const safe = Number.isFinite(ms) ? ms : 0;
    const clamped = Math.max(0, safe);
    const total = Math.floor(clamped / 1000);
    const days = Math.floor(total / 86400);
    const hours = Math.floor((total % 86400) / 3600);
    const minutes = Math.floor((total % 3600) / 60);
    const seconds = total % 60;
    const unit = (n, one, many) => (n === 1 ? one : many);
    return {
      days,
      hours,
      minutes,
      seconds,
      dayLabel: unit(days, "día", "días"),
      hourLabel: unit(hours, "hora", "horas"),
      minuteLabel: unit(minutes, "minuto", "minutos"),
      secondLabel: unit(seconds, "segundo", "segundos"),
      done: safe <= 0,
    };
  }

  function isoToGuayaquilInput(iso) {
    const date = new Date(iso);
    if (Number.isNaN(date.getTime())) return "";
    const shifted = new Date(date.getTime() - 5 * 60 * 60 * 1000);
    const y = shifted.getUTCFullYear();
    const m = pad2(shifted.getUTCMonth() + 1);
    const d = pad2(shifted.getUTCDate());
    const h = pad2(shifted.getUTCHours());
    const min = pad2(shifted.getUTCMinutes());
    return `${y}-${m}-${d}T${h}:${min}`;
  }

  function guayaquilToIso(localValue) {
    const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(localValue || "");
    if (!match) return null;
    const [, y, m, d, h, min] = match;
    const date = new Date(`${y}-${m}-${d}T${h}:${min}:00-05:00`);
    if (Number.isNaN(date.getTime())) return null;
    if (isoToGuayaquilInput(date.toISOString()) !== `${y}-${m}-${d}T${h}:${min}`) return null;
    return date.toISOString();
  }

  function formatRevealLong(iso) {
    const date = new Date(iso);
    if (Number.isNaN(date.getTime())) return "";
    try {
      const formatted = new Intl.DateTimeFormat("es-EC", {
        weekday: "long",
        day: "numeric",
        month: "long",
        year: "numeric",
        hour: "2-digit",
        minute: "2-digit",
        hourCycle: "h23",
        timeZone: "America/Guayaquil",
      }).format(date);
      return `${formatted} (hora de Ecuador)`;
    } catch (_error) {
      return `${isoToGuayaquilInput(iso).replace("T", " ")} (hora de Ecuador)`;
    }
  }

  function isRevealed(serverNowIso, revealAtIso) {
    const now = Date.parse(serverNowIso);
    const at = Date.parse(revealAtIso);
    if (Number.isNaN(now) || Number.isNaN(at)) return false;
    return now >= at;
  }

  function viewFromSession(session) {
    if (!session) {
      return { showAll: false, myReceiver: null, assignments: null, giftOrder: null };
    }
    const showAll = session.revealed === true && Array.isArray(session.assignments);
    return {
      showAll,
      myReceiver: session.my_receiver || null,
      assignments: showAll ? session.assignments : null,
      giftOrder: showAll && Array.isArray(session.gift_order) ? session.gift_order : null,
    };
  }

  return {
    REVEAL_FALLBACK,
    normalizeName,
    isConfigured,
    pad2,
    formatCountdown,
    isoToGuayaquilInput,
    guayaquilToIso,
    formatRevealLong,
    isRevealed,
    viewFromSession,
  };
});
