import test from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const pure = require("../public/js/pure.js");

test("normaliza nombres con tildes y espacios", () => {
  assert.equal(pure.normalizeName("  José "), "jose");
  assert.equal(pure.normalizeName("JOSE"), "jose");
  assert.equal(pure.normalizeName("DANIELA"), "daniela");
  assert.equal(pure.normalizeName("Agatica"), "agatica");
  assert.equal(pure.normalizeName("Leónardo"), "leonardo");
});

test("rechaza la config de ejemplo", () => {
  assert.equal(pure.isConfigured({
    url: "https://TU-PROYECTO.supabase.co",
    anonKey: "TU-ANON-KEY",
  }), false);
  assert.equal(pure.isConfigured({
    url: "http://abc.supabase.co",
    anonKey: "eyJhbGciOiJIUzI1NiJ9.a.b",
  }), false);
  assert.equal(pure.isConfigured({
    url: "https://abc.supabase.co",
    anonKey: "eyJhbGciOiJIUzI1NiJ9.a.b",
  }), true);
});

test("11:30 de Ecuador es 16:30 UTC", () => {
  assert.equal(pure.guayaquilToIso("2026-12-19T11:30"), "2026-12-19T16:30:00.000Z");
  assert.equal(pure.isoToGuayaquilInput("2026-12-19T16:30:00.000Z"), "2026-12-19T11:30");
  assert.equal(pure.isoToGuayaquilInput("2026-12-20T03:30:00.000Z"), "2026-12-19T22:30");
  assert.equal(pure.guayaquilToIso("2026-02-31T11:30"), null);
  assert.equal(pure.guayaquilToIso("no"), null);
});

test("la revelación usa la hora del servidor, no un reloj adelantado", () => {
  assert.equal(pure.isRevealed("2026-12-19T16:29:59.000Z", "2026-12-19T11:30:00-05:00"), false);
  assert.equal(pure.isRevealed("2026-12-19T16:30:00.000Z", "2026-12-19T11:30:00-05:00"), true);
  assert.equal(pure.isRevealed("no", "2026-12-19T11:30:00-05:00"), false);
});

test("antes de la revelación no se muestran los otros pares", () => {
  const view = pure.viewFromSession({
    revealed: false,
    my_receiver: { slug: "samira", name: "Samira" },
    assignments: [{ giver: { slug: "delfina", name: "Delfina" }, receiver: { slug: "samira", name: "Samira" } }],
    gift_order: [{ position: 1, slug: "milu", name: "Milu" }],
  });
  assert.equal(view.showAll, false);
  assert.equal(view.assignments, null);
  assert.equal(view.giftOrder, null);
  assert.equal(view.myReceiver.name, "Samira");
});

test("en la revelación sí se muestra el círculo y el orden", () => {
  const assignments = [{ giver: { slug: "delfina", name: "Delfina" }, receiver: { slug: "samira", name: "Samira" } }];
  const giftOrder = [{ position: 1, slug: "milu", name: "Milu" }];
  const view = pure.viewFromSession({
    revealed: true,
    my_receiver: { slug: "samira", name: "Samira" },
    assignments,
    gift_order: giftOrder,
  });
  assert.equal(view.showAll, true);
  assert.equal(view.assignments, assignments);
  assert.equal(view.giftOrder, giftOrder);
});

test("la cuenta regresiva habla en español", () => {
  const count = pure.formatCountdown((2 * 86400 + 3 * 3600 + 4 * 60 + 5) * 1000);
  assert.equal(count.days, 2);
  assert.equal(count.hours, 3);
  assert.equal(count.minutes, 4);
  assert.equal(count.seconds, 5);
  assert.equal(count.dayLabel, "días");
  assert.equal(pure.formatCountdown(86400 * 1000).dayLabel, "día");
  assert.equal(pure.formatCountdown(3600 * 1000).hourLabel, "hora");
  assert.equal(pure.formatCountdown(-5).done, true);
  assert.equal(pure.formatCountdown(-5).seconds, 0);
});

test("la fecha larga menciona Ecuador", () => {
  const text = pure.formatRevealLong("2026-12-19T16:30:00.000Z");
  assert.match(text, /19/);
  assert.match(text, /diciembre/i);
  assert.match(text, /2026/);
  assert.match(text, /11:30/);
  assert.match(text, /Ecuador/);
});
