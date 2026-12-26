# Časť 1: Knižnice – Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Plugin hľadá a požičiava vo všetkých knižniciach, ktoré pozná aplikácia pre PocketBook.

**Architecture:** Čisté moduly bez KOReadera pre každý systém katalógu, nad nimi jeden klient (`nk_katalog`)
a obrazovky v `nk_ui_kniznice`. Správanie je prepis C++ aplikácie, testy bežia na jej uložených stránkach.

**Tech Stack:** LuaJIT (KOReader), LuaSocket/LuaSec, bez ďalších závislostí.

**Spec:** `docs/superpowers/specs/2026-12-26-funkcie-z-pocketbooku-design.md`

## Global Constraints

- Len to, čo má KOReader; čisté moduly bežia v `luajit tests/run.lua`.
- Kódy chýb ako v aplikácii (`cat_bad_login`, `cat_captcha`…), chyba spojenia má predponu `net: `.
- Každý text vo všetkých troch jazykoch.

## Review Focus

- Presmerovanie na iný server: cookies sa nepošlú (test v úlohe 3).
- Výpadok po odoslaní objednávky: „nie je isté, či sa kniha požičala“, bez opakovania (úloha 3).
- Zmena knižnice: heslo sa neprenesie, po návrate sa vráti (úloha 2).
- Podvrhnutý, starší alebo pokazený zoznam: ostane doterajší (úloha 1).
- Aktualizácia z 0.3.0: knižnica a heslo ostanú (úloha 2).

## Úlohy

- [ ] **1. Zoznam a podpis.** `nk_signature.lua`: `verify(data, minisig, keys, comment) -> bool`.
  `nk_kniznice.lua`: `parse(json)`, `open(json, minisig, newer_than)`, `find(query)`, `regions(czech)`, `get(url)`,
  `fetch(serial)`. Testy: pravý podpis prejde, zmenený bajt, komentár, kľúč aj S ≥ L neprejde; `zil` nájde Žilinu.
- [ ] **2. Adresa a účty knižníc.** `nk_adresa.lua`: `parse(text) -> {host, path, code, text}`.
  `nk_kniznice.lua`: `choose(state, url, dawinci)`, `forget(state, url)`, `migrate(library, cat_pass)`.
- [ ] **3. Katalógy.** `nk_dawinci.lua`, `nk_arl.lua`, `nk_portal.lua` a klient `nk_katalog.lua`:
  `new(url, user, password)`, `search(query, page, step)`, `borrow(id) -> ok, err, posted`, `dawinciNotice(id)`,
  `borrowDawinci(id, agreed) -> ok, err, posted, message`, `acceptTerms(id)`, `detect()`.
  Testy: prepis `test_arl`, `test_dawinci`, `test_portal`, `test_katalog*` aplikácie.
- [ ] **4. Obrazovky.** `nk_ui_kniznice.lua`: výber, prihlásenie, Moje knižnice, výsledky, požičanie podľa systému,
  adresa s QR kódom; denná kontrola zoznamu. Test: tok obrazoviek nad náhradou KOReadera.
- [ ] **5. Vydanie.** `release.yml` balí `kniznice.json` a testuje v LuaJIT; README v troch jazykoch.
