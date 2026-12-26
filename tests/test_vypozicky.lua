-- Loans, Palmknihy and the number of loans in the catalogue; ported from Knihovníček for PocketBook.
local t = require("helper")
local eq, ok = t.eq, t.ok
local Dw = require("nk_dawinci")
local Katalog = require("nk_katalog")
local Loans = require("nk_vypozicky")
local Palm = require("nk_palmknihy")

local NOW = 1796119200 -- 2026-12-01T10:00:00Z
local ACTIVE, EXPIRED = "2026-12-20T00:00:00Z", "2026-11-20T00:00:00Z"
local files
local function exists(b) return (b.filename or "") ~= "" and files[b.filename] or false end
local function rent(id, title, end_time) return { palm_id = id, title = title, end_time = end_time, authors = "" } end
local function titles(list)
    local out = {}
    for _, b in ipairs(list) do out[#out + 1] = b.title end
    return table.concat(out)
end

-- merging
local s = {}
files = {}
Loans.merge(s, { rent(1, "A", EXPIRED), rent(2, "B"), rent(3, "C", "2026-12-24T00:00:00Z"),
    rent(4, "e", "2026-12-20T01:00:00+01:00"), rent(5, "D", ACTIVE), rent(6, "F", "2026-11-25T00:00:00Z") }, NOW)
eq(titles(Loans.visible(s, NOW)), "DeCBFA", "order: by the end, without a date, ended")
eq(titles(Loans.toDownload(s, NOW, exists)), "DeCB", "ended ones are not downloaded")
s["5"].filename, s["5"].dir, s["5"].status = "d.epub", "/d", "ok"
files["d.epub"] = true
Loans.merge(s, { rent(5, "Nový", "2026-12-30T00:00:00Z"), rent(3, "C") }, NOW)
eq(s["5"].title .. s["5"].filename .. s["5"].status, "Novýd.epubok", "a loan made longer keeps its file")
eq(s["3"].end_time, "2026-12-24T00:00:00Z", "the end is kept when the answer has none")
ok(s["2"], "a loan missing in the answer stays")

s = {}
Loans.merge(s, { rent(1, "A", EXPIRED), rent(2, "B", ACTIVE) }, NOW)
s["1"].status, s["2"].status = "deleted", "deleted"
Loans.merge(s, { rent(1, "A", EXPIRED), rent(2, "B", ACTIVE) }, NOW)
eq(#Loans.visible(s, NOW), 0, "deleted ones do not come back while Palmknihy lists them")
eq(titles(Loans.deleted(s, NOW)), "B", "the active one can be downloaded again")
Loans.merge(s, { rent(2, "B", ACTIVE) }, NOW)
eq(s["1"], nil, "an ended one is forgotten when it is no longer listed")
s = {}
Loans.merge(s, { rent(1, "A", EXPIRED) }, NOW)
s["1"].status, s["1"].filename = "ok", "a.epub"
files["a.epub"] = true
Loans.merge(s, { rent(1, "A", ACTIVE) }, NOW)
eq(titles(Loans.toDownload(s, NOW, exists)), "A", "borrowed again: a new loan")
Loans.merge(s, { { palm_id = 1, title = "A", end_time = ACTIVE, formats = "PDF", size = 5 } }, NOW)
Loans.merge(s, { rent(1, "A", ACTIVE) }, NOW)
eq(s["1"].formats .. s["1"].size, "PDF5", "an answer without a format keeps it")
s = {}
Loans.merge(s, { rent(1, "A", "2026-12-03T10:00:00Z"), rent(2, "B", "2026-12-02T00:00:00Z"), rent(3, "C", ACTIVE),
    rent(4, "D", EXPIRED) }, NOW)
eq(titles(Loans.expiring(s, NOW, 3)), "BA", "ending within three days")

-- which loan is the one just made
local function match(rents, p)
    local r = Loans.match(rents, p, NOW)
    return r and r.palm_id
end
local p = { title = "Nová", before = { ["1"] = ACTIVE } }
eq(match({ rent(1, "A", ACTIVE) }, p), nil, "not there yet")
eq(match({ rent(1, "Nová", ACTIVE) }, p), nil, "an older loan with the same title")
eq(match({ rent(1, "A", ACTIVE), rent(2, "Iný", ACTIVE) }, p), 2, "the only new one")
eq(match({ rent(2, "X", ACTIVE), rent(3, "nova.", ACTIVE) }, p), 3, "by the title")
eq(match({ rent(2, "X", ACTIVE), rent(3, "Y", ACTIVE) }, p), nil, "not certain")
eq(match({ rent(2, "Nová", EXPIRED) }, p), nil, "ended")
p = { title = "A", before = { ["1"] = EXPIRED, ["2"] = EXPIRED } }
eq(match({ rent(1, "A", ACTIVE) }, p), 1, "borrowed again")
eq(match({ rent(2, "B", ACTIVE) }, p), nil, "another book made longer")
p = { title = "Nová" }
eq(match({ rent(1, "A", ACTIVE) }, p), nil, "learns the state before")
eq(match({ rent(1, "A", ACTIVE), rent(2, "B", ACTIVE) }, p), 2, "and then finds the new one")

s = {}
Loans.merge(s, { rent(1, "A", ACTIVE), rent(2, "B", ACTIVE), rent(3, "B", ACTIVE), rent(4, "C", EXPIRED) }, NOW)
s["2"].work_id, s["2"].catalog = 900, "k"
local function work(id, catalog, title)
    local b = Loans.forWork(s, id, catalog, title, NOW)
    return b and b.palm_id
end
eq(work(900, "k", "iný"), 2, "remembered")
eq(work(900, "x", "iný"), nil, "another library")
eq(work(901, "k", "a"), 1, "by the title")
eq(work(901, "k"), nil, "no guessing without a title")
eq(work(902, "k", "B"), 3, "the other one belongs to another record")
eq(work(903, "k", "C"), nil, "ended")

eq(Loans.sizeText(20294828, ","), "19,4 MB", "MB")
eq(Loans.sizeText(1500, ","), "2 kB", "kB")
eq(Loans.sizeText(nil, ","), "", "no size")
eq(Loans.formatCounts({ "a.epub", "b.pdf", "c.EPUB", "d" }), "2× EPUB, 1× PDF", "counts")

-- for later, history
local later = {}
for i = 1, Loans.LATER_MAX do ok(Loans.laterAdd(later, "k", { work_id = i, title = "K" .. i })) end
ok(not Loans.laterAdd(later, "k", { work_id = 500 }), "full")
ok(Loans.laterAdd(later, "k", { work_id = 5 }), "already there")
eq(#later, Loans.LATER_MAX, "once")
ok(Loans.laterRemove(later, "k", 5) and not Loans.laterRemove(later, "k", 5), "removed")
ok(Loans.laterAdd(later, "x", { work_id = 7 }) and #Loans.laterOf(later, "x") == 1, "of one library")
local history = {}
for i = 1, 10 do Loans.remember(history, "q" .. i) end
Loans.remember(history, "Q7")
eq(table.concat(history, " "), "Q7 q10 q9 q8 q6 q5 q4 q3", "history")

-- Palmknihy
eq(Palm.joinAuthors({ "Arthur Conan Doyle", "Sir Artur Conan Doyle", "Sir Doyle", "Gilbert Keith Chesterton" }),
    "Arthur Conan Doyle, Gilbert Keith Chesterton", "one person, more spellings")
eq(Palm.joinAuthors({ "Agatha Christie", "Agatha Christie\194\160", "Agatha Christie Mallowanová" }), "Agatha Christie")
eq(Palm.joinAuthors({ "Karel Čapek", "Josef Čapek" }), "Karel Čapek, Josef Čapek", "brothers")
local json = require("json")
local rents = Palm.parseRents(json.decode([[{"results":[
 {"palm_id":"1","variant_palm_id":"5","title":"A","end_time":"2026-12-01T10:00:00Z",
  "files":[{"mime":"application/pdf","size":20294828}]},
 {"palm_id":2,"title":null,"persons":null,"end_time":null,"variant_palm_id":null,
  "files":[{"mime":"application/pdf","size":5},{"mime":"application/epub+zip","size":6}]},
 {"palm_id":3,"item_type":"audiobook"}, {"title":"x"}, {"palm_id":null}, {"palm_id":4,"files":null}]}]]))
eq(#rents, 3, "e-books with a number")
eq(rents[1].palm_id + rents[1].variant_palm_id, 6, "numbers as text")
eq(rents[1].formats .. rents[1].size, "PDF20294828", "format and size")
eq(rents[2].formats, "EPUB, PDF", "two formats")
ok(not rents[2].size and not rents[2].title and not rents[2].end_time, "empty values")

local crumbs = '<script type="application/ld+json">{"@type":"BreadcrumbList"}</script>'
local book = '<script type="application/ld+json">\n{"name":"Kniha","description":"Prv\\u00fd riadok.<br/>Druhý &amp; posledný. <br/>"}\n</script>'
eq(Palm.parseBookPage(crumbs .. book).description, "Prvý riadok.\nDruhý & posledný.", "description")
eq(Palm.parseBookPage('<script type="application/ld+json">{broken</script>' .. book).title, "Kniha", "a broken block")
eq(Palm.parseBookPage("").description, "", "no page")
for list, formats in pairs({ ["pdf, epub, mobi"] = "EPUB, PDF", pdf = "PDF", ["epub, mobi"] = "EPUB", mobi = "MOBI" }) do
    eq(Palm.parseBookPage('<p>epub</p><li data-cy="detail-formats"><ul><li>' .. list .. "</li></ul></li><li>pdf</li>").formats,
        formats, "formats " .. list)
end
eq(Palm.parseBookPage('<li data-cy="detail-formats"><ul></ul></li><ul><li>pdf</li></ul>').formats, nil, "no formats")

-- the login is used again, a refused one is replaced once
local n = t.net()
n.page('{"token":"T1"}') n.page('{"results":[]}')
local a = Palm.new("me@x.sk", "pw")
ok(a:login() and a:rents(), "loans")
a = Palm.new("me@x.sk", "pw")
n.page("", 401) n.page('{"token":"T2"}') n.page('{"results":[{"palm_id":1}]}')
ok(a:login(), "no request")
eq(#a:rents(), 1, "a new login")
eq(n.count("POST", "login"), 2, "two logins together")
n.page("", 401)
eq(select(2, Palm.new("other@x.sk", "pw"):login()), "bad_login", "wrong password")
n.page("", 503)
eq(select(2, Palm.new("other@x.sk", "pw"):login()), "Palmknihy: HTTP 503", "server")
n.fail("timeout")
eq(select(2, Palm.new("other@x.sk", "pw"):login()), "net: timeout", "offline")
Palm.forgetSession()

-- number of loans in the catalogue
eq(Katalog.parseLoanLimit(t.read("tests/fixtures/katalog-tsk-eborrow.html")), 10, "limit")
eq(Katalog.parseLoanLimit("<p>Je možné vypůjčit si maximálně 3 dokumenty najednou.</p>"), 3, "limit in Czech")
eq(Katalog.parseLoanLimit("<p>Výpožičná doba je 31 dní.</p>"), nil, "no limit")
local list = t.read("tests/fixtures/katalog-tsk-eborrowings.html")
local active, works = Katalog.parseActiveEloans(list)
eq(active .. " " .. #works .. " " .. tostring(works[1]), "1 1 1000", "one active, eight returned")
eq(Katalog.parseActiveEloans((list:gsub("z celkom 9", "z celkom 12"))), nil, "not the whole list")
local LINK = '<a href="/library/vkmr/profile/borrowings/eborrowings">E</a>'
local EMPTY = LINK .. '<div class="alert">Neboli nájdené žiadne záznamy.</div>'
eq(Katalog.parseActiveEloans(EMPTY), 0, "none")
eq(Katalog.parseActiveEloans(t.read("tests/fixtures/katalog-tsk-home.html")), nil, "another page")
eq(Katalog.parseActiveEloans(LINK .. '<form id="login-form"><input name="password"></form>'), nil, "login page")
eq(Katalog.parseActiveEloans(LINK .. "Knižnica bude zatvorená."), nil, "a notice")
local function account(tab)
    return '<label id="page1_link">Požičané / Upomienky (3 / 0)</label><a id="page8_link" href="#">' .. tab .. "</a>"
end
eq(Dw.parseEloans(account("\n V&#253;po&#382;i&#269;ky e-kníh&#160;( 12 ) \n")), 12, "DaWinci")
for _, tab in ipairs({ "Výpožičky e-kníh", "Výpožičky (1 / 0)", "Výpožičky ()", "Výpožičky (x)", "Výpožičky (1", "Kredit (5)" }) do
    eq(Dw.parseEloans(account(tab)), nil, "DaWinci " .. tab)
end
n = t.net()
local k = Katalog.new("https://katalog.tsk.sk/library/vkmr", "tritius", "me", "pw")
n.page("<meta name='_csrf' content='T'>") n.redirect("https://katalog.tsk.sk/library/vkmr/")
n.page(list) n.page(t.read("tests/fixtures/katalog-tsk-search.html")) n.page(t.read("tests/fixtures/katalog-tsk-eborrow.html"))
local q = k:loanQuota()
eq(q.active .. "/" .. q.limit, "1/10", "count and limit")
n.page(EMPTY)
eq(k:loanQuota(10).active, 0, "a known limit is not asked for again")
n.fail("timeout")
eq(select(2, k:loanQuota(10)), "net: timeout", "offline")
require("nk_http").transport = nil
