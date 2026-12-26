# Funkcie z Knihovníčka pre PocketBook v plugine

Schválené 26. 12. 2026. Zdroj: `misko903/knihovnicek`, vetva `dev` (`ac7cfd8`).

## Zámer

Čitateľ s KOReaderom (Kobo, Kindle, PocketBook, Android) má mať to, čo vie aplikácia pre PocketBook. Plugin 0.3.0
hľadá a požičiava len v 12 knižniciach na katalog.tsk.sk.

## Časti, v tomto poradí

1. **Knižnice:** zoznam z `assets/kniznice.json`, výber podľa mesta alebo kraja, vlastná adresa, viac knižníc
   s oddelenými heslami. Tritius a DaWinci s požičaním (poplatok, súhlas s podmienkami), ARL a Knihovny.cz len na
   hľadanie, CAPTCHA cez web; adresa ako QR kód alebo v prehliadači, ak ho čítačka má.
2. **Hľadanie a požičanie:** detail (obálka, popis, formát), označenie požičaných, limit, história hľadania,
   Na neskôr, čakanie na výpožičku a jej stiahnutie.
3. **Výpožičky:** zoznam bez internetu, končiace knihy, formát a veľkosť, Požičať znova, Stiahnuť znova zmazané,
   sťahovanie pri spustení, pokračovanie po výpadku Wi-Fi, zabudnutie prihlásenia, nahlásenie chyby cez QR kód.

## Mimo rozsahu

Ikona v menu PocketBooku, spúšťač, vlastný prehliadač priečinkov, podpis aktualizácií pluginu, dva účty v jednej
knižnici (v aplikácii pribudli až po schválení).

## Prístupy

- **Prepis logiky do Lua (zvolené):** funguje všade, kde beží KOReader; logika sa testuje na rovnakých stránkach.
- **Volať program aplikácie:** odpadol, beží len na PocketBooku.
- **Spoločný server:** odpadol, heslá čitateľov by išli cez tretiu stranu.

## Pravidlá

- Heslo a číslo preukazu patria jednej knižnici; inej sa neposielajú, ani pri presmerovaní na iný server.
- V ARL a na Knihovny.cz sa plugin nikdy neprihlasuje.
- Zoznam knižníc je zabudovaný. Stiahnutý sa použije, len ak je podpísaný kľúčom autora a má vyššie sériové číslo.
- V DaWinci sa nič neobjedná, kým čitateľ nepotvrdí presne to upozornenie, ktoré knižnica ukazuje. Objednávka sa po
  nejasnej odpovedi neopakuje.
- Doterajšia knižnica, heslo a výpožičky sa pri aktualizácii zachovajú.
- Texty v slovenčine, češtine a angličtine.
