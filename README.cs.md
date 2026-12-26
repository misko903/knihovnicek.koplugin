# Knihovníček.koplugin pro KOReader

[Slovensky](README.md) · **Česky** · [English](README.en.md)

### 📚 Půjčujte si e-knihy z knihovny přímo ve čtečce. Funguje se slovenskými i českými knihovnami!

Půjčujte si e-knihy ze **slovenských a českých knihoven** (přes Palmknihy)
a mějte je ve čtečce na jedno ťuknutí – bez počítače, bez kabelu, bez
přeposílání souborů. Výpůjčky se stáhnou rovnou do KOReaderu a po uplynutí
lhůty se samy uklidí.

Knihovníček.koplugin je samostatný plugin pro [KOReader](https://koreader.rocks/). Nepotřebuje
žádný server ani počítač: s Palmknihy a katalogem knihovny komunikuje přímo
ze čtečky. Pokud máte čtečku PocketBook a KOReader nepoužíváte, je tu i samostatná
aplikace [Knihovníček pro PocketBook](https://github.com/misko903/knihovnicek).

Co umí:

- **Moje výpůjčky** – seznam výpůjček z Palmknihy s formátem, velikostí a datem
  vypršení. Otevře se i bez internetu. Knihu stáhnete, otevřete nebo smažete; tu,
  které skončila lhůta, si můžete půjčit znovu,
- **Stáhnout nové výpůjčky** – stáhne všechny e-knihy, které ještě nemáte, a nabídne
  i ty, které jste smazali a ještě nepropadly. Po výpadku Wi-Fi pokračuje, až je
  čtečka znovu online,
- **Končící výpůjčky** – tři dny před koncem lhůty vás upozorní v menu pluginu,
- **Smazat prošlé knihy** – smaže soubory výpůjček, kterým skončila lhůta,
- **Hledat v katalogu knihovny** – vyhledá e-knihy podle názvu i autora a pamatuje si
  poslední hledání (dlouhým podržením hledání upravíte). U knihy ukáže popis, formát
  a obálku, označí ty, které už máte půjčené, a u knihoven, kde se to dá zjistit,
  i kolik z povolených výpůjček máte,
- **Půjčit** – knihu půjčí v knihovně, počká, než se objeví v Palmknihy (obvykle asi
  minutu), a stáhne ji,
- **Na později** – seznam knih, které si chcete půjčit jindy (nejvýše 100).

## Knihovny

V pluginu je seznam 331 slovenských a českých knihoven, stejný jako v aplikaci
Knihovníček pro PocketBook. Knihovnu najdete podle města nebo kraje, případně
zadáte adresu jejího katalogu. Můžete jich mít i víc: každá si pamatuje své heslo
a přepnete je v **Moje knihovny** (dlouhým podržením knihovnu odeberete).

| Katalog | Hledání | Půjčení |
| --- | --- | --- |
| Tritius | ano | ano, e-mailem z Palmknihy a heslem do knihovny |
| DaWinci | ano | ano, číslem průkazu a heslem; poplatek nebo podmínky knihovny plugin ukáže předem |
| ARL, Knihovny.cz | ano | na webu knihovny, plugin ukáže QR kód pro mobil |
| katalogy s ověřením „nejsem robot“ | ne | na webu knihovny, plugin ukáže QR kód pro mobil |

Novější seznam knihoven si plugin stahuje z GitHubu a přijme ho jen s podpisem autora.

Rozhraní je ve slovenštině, češtině a angličtině podle jazyka KOReaderu.

## Původ a poděkování

Původní projekt [Neknihy](https://github.com/thalman/neknihy), ze kterého
vychází komunikace s Palmknihy, vytvořil **Tomáš Halman** ([@thalman](https://github.com/thalman)).
Tento plugin vznikl jako součást forku [Neknihy NextGen](https://github.com/misko903/neknihy)
(autor forku: misko903).

## Instalace

1. Stáhněte `knihovnicek.koplugin.zip` z [Releases](../../releases), rozbalte ho a složku `knihovnicek.koplugin` zkopírujte do složky `plugins` v KOReaderu
   (na Kobo `.adds/koreader/plugins/`, na Kindle `koreader/plugins/`,
   na PocketBook `applications/koreader/plugins/`, v Androidu
   `koreader/plugins/` v úložišti).
2. Restartujte KOReader. Plugin se objeví v horním menu
   (ikona ozubeného kola → **Nástroje** → **Knihovníček**).

## Aktualizace

Plugin se umí aktualizovat sám z nejnovějšího vydání na GitHubu: klepněte na **Knihovníček →
Nainstalovaná verze**. Jednou denně (jen když je čtečka už online) ho
zkontroluje i automaticky; vypnete to v **Nastavení → Kontrolovat aktualizace
automaticky**. Před instalací se vždy ptá; po aktualizaci je třeba restartovat KOReader.

## Nastavení

V menu **Knihovníček → Nastavení** zadejte:

| Položka | Význam |
| --- | --- |
| E-mail / heslo Palmknihy | přihlášení do účtu Palmknihy (potřebné pro výpůjčky a stahování) |
| Složka pro stažené knihy | ve výchozím nastavení `Knihovnicek` v domovské složce KOReaderu |
| Knihovna | katalog, ve kterém se hledá a půjčuje |
| Číslo průkazu | jen pro knihovny s katalogem DaWinci |
| Heslo do knihovny | nepovinné heslo do katalogu knihovny (potřebné jen pro půjčování z katalogu, k hledání ani stahování není nutné); v katalozích Tritius se přihlašovací jméno přebírá z e-mailu Palmknihy, proto musí být e-mail v knihovně a v Palmknihy stejný |

> **Heslo do katalogu je nepovinné.** Bez něj plugin hledá i stahuje
> vypůjčené knihy, jen je neumí v knihovně půjčit.

Údaje se ukládají v souboru `knihovnicek.lua` ve složce nastavení KOReaderu
jako prostý text.

V nastavení se dá ještě zapnout:

- **Mazat prošlé knihy automaticky** – vždy, když se otevře správce souborů,
- **Stahovat nové výpůjčky automaticky, když je čtečka online** – jednou po
  spuštění KOReaderu; Wi-Fi kvůli tomu plugin sám nezapíná,

a najdete tam i:

- **Nahlásit chybu** – QR kód nebo odkaz na formulář na GitHubu s vyplněným modelem čtečky
  a verzemi. Plugin sám nic neodesílá; stránka je veřejná, heslo tam nepište,
- **Zapomenout přihlášení** – smaže přihlášení do Palmknihy a všech knihoven, historii
  hledání i seznam Na později. Stažené knihy zůstanou.

## Jak se půjčují e-knihy

E-knihu si můžete půjčit přímo v pluginu nebo na webových stránkách své
knihovny; takovou výpůjčku pak stáhnete přes **Stáhnout nové výpůjčky**. Návod k registraci a půjčování e-knih
(včetně propojení knihovního účtu s Palmknihy) najdete na webových stránkách
vaší knihovny.

## Omezení

Plugin zatím:

- pracuje jen s e-knihami (audioknihy KOReader nepřehrává),
- v katalozích ARL a na Knihovny.cz jen hledá, půjčit je třeba na webu knihovny.

Aktivní výpůjčku, jejíž soubor smažete, plugin skryje až do uplynutí lhůty,
takže se už sama nestahuje. Znovu ji stáhnete na konci seznamu Moje výpůjčky.

## Vývoj

Čisté moduly (všechny `nk_*.lua` kromě `nk_ui_*.lua`) a průběh obrazovek lze
testovat v LuaJIT bez KOReaderu:

```bash
luajit tests/run.lua
```

Skutečné obrazovky běží jen v KOReaderu.
