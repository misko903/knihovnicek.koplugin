-- Catalogues over a fake network; ported from the tests of Knihovníček for PocketBook, on the same saved pages.
local t = require("helper")
local eq, ok = t.eq, t.ok
local Address = require("nk_adresa")
local Arl = require("nk_arl")
local Dw = require("nk_dawinci")
local Katalog = require("nk_katalog")
local Portal = require("nk_portal")

local function page(name) return t.read("tests/fixtures/katalog-" .. name) end
local function at(url) return Address.parse(url) end

-- --- Tritius --------------------------------------------------------------------
local VKMR, TRINEC = "https://katalog.tsk.sk/library/vkmr", "https://tritius.knihovnatrinec.cz"
eq(Katalog.searchUrl(at(TRINEC), "Mornštajnová a&b", 2), TRINEC
    .. "/search?field=0&q=Morn%C5%A1tajnov%C3%A1%20a%26b&area=-1&allsrc=on&pageSize=100&page=2", "search address")
ok(Katalog.searchUrl(at(VKMR), "x", 1):find("&area=701&", 1, true), "area of e-books")
ok(Katalog.findCsrf(page("tsk-home.html")), "token tsk")
ok(Katalog.findCsrf(page("trinec-home.html")), "token trinec")
local found = Katalog.parseSearch(page("tsk-search.html"))
eq(found.total, 12, "tsk total")
eq(#found.results, 12, "tsk records")
for _, w in ipairs(found.results) do
    if w.work_id == 1477627 then
        eq(w.title, "Obsluhoval jsem anglického krále", "tsk title")
        eq(w.palm_id, 386194, "tsk palm")
        ok(w.ebook and not w.audiobook, "tsk e-book")
    elseif w.work_id == 1439831 then
        eq(w.authors[1], "Frejtichová, Jarmila", "tsk author")
    end
end
eq(#Katalog.parseSearch(page("tsk-empty.html")).results, 0, "tsk nothing")
ok(#Katalog.parseSearch(page("trinec-search.html")).results > 0, "trinec records")

local HOME = "<meta name='_csrf' content='T'>"
local function record(id, ebook)
    return '<div data-work-id="' .. id .. '" class="result"><div class="Title">K</div>'
        .. (ebook and '<a href="/eborrow/' .. id .. '">x</a>' or "") .. "</div>"
end
local function results(total, ...)
    return '<div class="pagination-info">1 - 100 z celkom ' .. total .. ".</div>" .. table.concat({ ... })
end

local n = t.net()
local k = Katalog.new(TRINEC, nil, "me@x.cz", "tajne&")
n.page(results(250, record(1)))
n.page(results(250, record(2, true)))
local r = k:search("x", 1)
eq(r.page .. " " .. r.first .. " " .. r.last .. " " .. r.pages, "2 1 2 3", "a page without e-books is passed over")
n.page(results(250, record(1)))
n.page(results(250, record(2, true)))
r = k:search("x", 3, -1)
eq(r.page .. " " .. r.first .. " " .. r.last, "2 2 3", "backwards")
n.redirect("https://x/i-am-not-a-robot?returnUrl=y")
n.page('{"token":"abc"}')
n.page(results(1, record(5, true)))
eq(#k:search("x").results, 1, "robot check passed")
eq(n.last().cookie, "AuthToken=abc", "with its token")
n.redirect("/challenge?rd=%2Fsearch")
eq(select(2, k:search("x")), "cat_captcha", "captcha")
n.page("Access from your country is blocked", 403)
eq(select(2, k:search("x")), "cat_country", "country")
n.page("", 503)
eq(select(2, k:search("x")), "Katalog: HTTP 503", "server error")
n.fail("timeout")
eq(select(2, k:search("x")), "net: timeout", "offline")
n.redirect("https://evil.example.com/")
n.page("")
k:search("x")
eq(n.last().cookie, nil, "cookies stay with the catalogue")
n.redirect("https://tritius.knihovnatrinec.cz.example.com/")
n.page("")
k:search("x")
eq(n.last().cookie, nil, "also from a longer host name")
n.redirect("http://tritius.knihovnatrinec.cz/")
eq(select(2, k:search("x")), "Katalog: HTTP 302", "never without encryption")

-- login and loan
n = t.net()
k = Katalog.new(VKMR, "tritius", "me@x.cz", "tajne&")
local function login()
    n.page(HOME)
    n.redirect(VKMR .. "/")
end
login()
n.page(HOME)
n.redirect(VKMR .. "/eborrow-success?x")
local done, err, posted = k:borrow(5)
ok(done and posted, "borrowed")
eq(n.calls[2].url, "https://katalog.tsk.sk/process-login", "login address")
eq(n.calls[2].body, "wd=vkmr&target_url=&username=me%40x.cz&password=tajne%26&_csrf=T", "login form")
eq(n.last().body, "workId=5&providerId=-1&agree=on&_csrf=T", "loan form")
n.page(HOME) -- the session has expired: one new login
n.redirect("/library/vkmr/login")
login()
n.page(HOME)
n.redirect(VKMR .. "/eborrow-success")
ok(k:borrow(6), "borrowed after a new login")
n.page(HOME)
n.redirect(VKMR .. "/eborrow/1?error")
done, err = k:borrow(7)
ok(not done and err == "cat_borrow", "loan refused")
n.page(HOME)
n.fail("timeout")
done, err, posted = k:borrow(8)
ok(not done and posted and err == "net: timeout", "cut off after the request")
eq(n.count("POST", "request-eborrow"), 5, "and not repeated")
n = t.net()
k = Katalog.new(VKMR, "tritius", "me@x.cz", "x")
n.page(HOME)
n.redirect("https://katalog.tsk.sk/login?error")
done, err, posted = k:borrow(5)
ok(not done and err == "cat_bad_login" and not posted, "wrong password")

-- which system it is
for system, html in pairs({
    dawinci = '<script src="/docs/dwjava/window.js?v=3"></script>',
    tritius = '<title>Katalog Tritius</title><input type="hidden" name="_csrf" value="abc"/>',
    unknown = '<a href="https://x.tritius.sk">Katalóg</a>',
}) do
    n = t.net()
    n.page(html)
    eq(Katalog.new("https://katalog.example.sk"):detect(), system, "detect " .. system)
end

-- --- ARL ------------------------------------------------------------------------
local RUZ, MAL = "https://www.library.sk/arl-ruz", "https://arl4.library.sk/arl-mal"
eq(Arl.searchUrl(at(MAL), "meč osudu", 100), MAL
    .. "/sk/vysledky/?op=result&src=mal_un_cat&field=G&term=me%C4%8D%20osudu&pagesize=100&limv_AVAIL=g", "arl address")
ok(Arl.searchUrl(at("https://www.library.sk/arl-vy-p3"), "x", 100):find("/cs/vysledky/?op=result&src=vy_us_cat-slavkov&",
    1, true), "arl shared catalogue")
local ARL = {
    { "arl-ruzinov.html", RUZ, 181, 2, "Pat a Mat: a je to", "Beneš Marek", "Praha: Egmont, 2024. - 72 s., 23 cm" },
    { "arl-malacky.html", MAL, 25, 3 },
    { "arl-brno.html", "https://katalog.kjm.cz/arl-kjm", 8540, 2,
        "... za kamna vlezem: aneb,hrst pranostik, povídání o tradicích a osvědčené babiččiny recepty",
        "Skopová, Kamila", "Praha: Grada Publishing, 2024" },
    { "arl-liberec.html", "https://ipac.kvkli.cz/arl-li", 7398, 1, "1938 jiná historie", "Junek, Václav",
        "Praha 8 - Karlín: Olympia, 2026" },
    { "arl-kladno.html", "https://ipac.svkkl.cz/arl-kl", 10585, 2, "Knihovna vypůjčených srdcí", "Gilmore, Lucy",
        "Praha: Dobrovský s.r.o., 2026" },
    { "arl-oldrichov.html", "https://oldrichov.kniholib.cz/arl-lir", 7452, 1, "1938 jiná historie", "Junek, Václav" },
    { "arl-slavkov.html", "https://www.library.sk/arl-vy-p3", 4097, 1, "Pekelné krásky. 1, Kráska na věčnosti",
        "Lynn, Jaysea", "Praha: Dobrovský s.r.o., 2026" },
}
for _, x in ipairs(ARL) do
    local html = page(x[1])
    local p = Arl.parse(html)
    eq(p.total, x[3], x[1] .. " total")
    eq(#p.results, x[4], x[1] .. " records")
    local w = p.results[1]
    if x[5] then
        eq(w.title, x[5], x[1] .. " title")
        eq(table.concat(w.authors, "|"), x[6], x[1] .. " authors")
        eq(w.publish_info, x[7] or w.publish_info, x[1] .. " publisher")
        ok(w.ebook, x[1] .. " e-book")
    end
    -- the addresses made by the plugin are those the catalogues themselves link to
    for _, b in ipairs(p.results) do
        if b.ebook then
            ok(html:find('href="' .. Arl.loanUrl(at(x[2]), b.work_id) .. "&amp;", 1, true), x[1] .. " loan address")
        end
    end
end
local ruz, mal = Arl.parse(page("arl-ruzinov.html")).results, Arl.parse(page("arl-malacky.html")).results
eq(ruz[1].palm_id, 408153, "arl palm")
ok(ruz[2].audiobook and not ruz[2].ebook, "arl audiobook")
eq(ruz[2].authors[3], "Mácha Karel Hynek", "arl more authors")
eq(mal[2].authors[1], "Sapkowski Andrzej", "arl without years")
eq(mal[3].publish_info, "Lindeni, 2020", "arl publisher")
eq(Arl.parse(page("arl-empty.html")).total, 0, "arl nothing")
eq(Arl.parse("<html>CQL chyba: Neznámy index</html>"), nil, "arl error")
eq(Arl.loanUrl(at("https://www.library.sk/arl-xyz"), 5), "https://www.library.sk/arl-xyz", "arl unknown numbering")

local function arlList(total, id, audio, links)
    return "Nájdených záznamov: " .. total .. " &nbsp;"
        .. (links ~= false and '<a href="' .. RUZ .. '/sk/vysledky/?pg=2&amp;iset=7">2</a>' or "")
        .. '<li data-idx="ruz_un_cat*00' .. id .. '"><h2><span>1.</span>Kniha</a></h2><li class="ebook nav-item"><a href="x'
        .. (audio and "&amp;type=eaudio" or "") .. '"></a></li>'
end
n = t.net()
k = Katalog.new(RUZ, "arl", "me@x.sk", "tajne")
n.page(arlList(250, 1))
r = k:search("kniha", 1)
eq(r.pages .. r.results[1].title, "3Kniha", "arl first page")
n.page(arlList(250, 1))
n.page(arlList(250, 3))
r = k:search("kniha", 3)
eq(r.results[1].work_id, 3, "arl third page")
eq(n.last().url, RUZ .. "/sk/vysledky/?pg=3&iset=7", "arl page address")
n.page(arlList(250, 1, true))
n.page(arlList(250, 2))
r = k:search("kniha", 1)
eq(r.page .. " " .. r.first .. " " .. r.last, "2 1 2", "arl page of audiobooks is passed over")
n.page(arlList(1, 1, true, false))
eq(#k:search("kniha", 1).results, 0, "arl only audiobooks")
n.page("<html>CQL chyba</html>")
eq(select(2, k:search("kniha", 1)), "Katalog: unexpected answer", "arl unexpected")
n = t.net()
done, err = k:borrow(5)
ok(not done and err == "cat_borrow" and not k:login() and #n.calls == 0, "arl never gets the password")

-- --- Knihovny.cz ------------------------------------------------------------------
local FOUND = [[{"resultCount":250,"records":[
{"id":"palmknihy.422190","title":"Zaklínač : Rozcestí krkavců","primaryAuthors":["Andrzej Sapkowski, 1948-"],
 "publishers":["Leonardo,"],"publicationDates":["2025"]},
{"id":"palmknihy.349546","title":"Krv elfov","primaryAuthors":["Sapkowski, Andrzej"],"publishers":[" Lindeni"],
 "publicationDates":null},
{"id":"palmknihy.1","title":"Bez údajov","primaryAuthors":[],"publishers":[],"publicationDates":[]},
{"id":"nkp.NKC01-003436923","title":"Tlačená kniha"}],"status":"OK"}]]
n = t.net()
k = Katalog.new("https://www.knihovny.cz", "portal", "me@x.cz", "tajne")
n.page(FOUND)
r = k:search('"meč (osudu', 2)
eq(r.page .. " " .. r.pages .. " " .. r.total .. " " .. #r.results, "2 3 250 3", "portal results")
eq(r.results[1].authors[1], "Andrzej Sapkowski", "portal author")
eq(r.results[1].publish_info, "Leonardo, 2025", "portal publisher")
eq(r.results[2].authors[1], "Sapkowski, Andrzej", "portal author the other way")
ok(n.last().url:find("/api/v1/search?type=AllFields&lookfor=me%C4%8D%20%20osudu&limit=100&page=2&", 1, true), "portal words")
eq(k:loanPage(r.results[1]), "https://www.knihovny.cz/Record/palmknihy.422190", "portal record")
eq(Portal.parse('{"resultCount":0,"status":"OK"}').total, 0, "portal nothing")
eq(Portal.parse('{"status":"ERROR"}'), nil, "portal error")
n.page("<html></html>")
eq(select(2, k:search("x")), "Katalog: unexpected answer", "portal page")
n = t.net()
ok(not k:borrow(1) and #n.calls == 0, "portal never gets the password")

-- --- DaWinci --------------------------------------------------------------------
local MKB = "https://opac.mestskakniznica.sk"
local OPEN = '<script>window.location.assign("?fn=resultform&rankfield=true&prequelF=");</script>'
local p = Dw.parse(page("mkb-search.html"))
eq(p.total .. " " .. #p.results, "11 3", "mkb records")
eq(p.results[1].work_id, 301496, "mkb id")
eq(p.results[1].title, "Percy Jackson 5 – Vojna bohov", "mkb title")
eq(p.results[1].publish_info, "Fragment, 2021", "mkb publisher")
eq(table.concat(p.results[1].authors, "|"), "Rick Riordan", "mkb author")
ok(p.results[3].ebook, "mkb e-book and audiobook")
for file, x in pairs({ ["dawinci-presov.html"] = { 982020, "Erich Maria Remarque", "Ikar CZ, 2023" },
    ["dawinci-trnava.html"] = { 636563, "Maria Remarque Erich", "2023, Ikar CZ, čeština" } }) do
    p = Dw.parse(page(file))
    eq(p.total .. " " .. #p.results, "3 2", file)
    eq(p.results[1].title, "ASCONA. E. M. Remarque v emigraci", file)
    local w = p.results[2]
    eq(w.work_id .. w.title .. w.publish_info .. table.concat(w.authors, "|"), x[1] .. "Cesta zpátky" .. x[3] .. x[2], file)
end
eq(Dw.classifySearch(page("mkb-empty.html")), "nothing", "mkb nothing")
eq(Dw.parsePalmId(page("mkb-detail.html")), 366348, "mkb palm")

n = t.net()
k = Katalog.new(MKB, nil, "me", "secret")
n.page(OPEN) n.page("") n.page(page("mkb-search.html")) n.page(page("mkb-empty.html"))
r = k:search("láska a&b", 1)
eq(#r.results .. " " .. r.pages .. " " .. #n.calls, "3 1 4", "mkb search")
ok(n.calls[1].body:find("condCombo2=3&srchEdit2=l%C3%A1ska+a%26b&", 1, true), "mkb author")
ok(n.calls[4].body:find("condCombo2=4&", 1, true), "mkb title form")
n.page(OPEN) n.page("") n.page("") n.page(page("mkb-search.html")) n.page(page("mkb-empty.html"))
eq(#k:search("x", 2).results, 0, "11 records have no second page")
n.page(OPEN) n.page("") n.page("<html>changed</html>")
eq(select(2, k:search("x")), "Katalog: unexpected answer", "mkb unexpected")
n = t.net()
k = Katalog.new("https://katalog.example.sk", "dawinci", "", "")
n.page(OPEN) n.page("") n.page(page("dawinci-presov.html"))
eq(#k:search("a&b").results, 2, "a catalogue found to be DaWinci")
ok(n.calls[1].body:find("googleedit=a%26b+E-knihy&googlecombo=allwords", 1, true), "one field")

-- loans: pages as the catalogues have them (2026-12-20)
local function recordPage(notice)
    local click = notice == "" and "ae(&#39;anRecordEbooks&#39;,&#39;imgRecordEbooksClickAjax&#39;);"
        or "createCustomAlertPosCallFnc(&#39;anRecordEbooks&#39;,&#39;" .. notice
        .. "&#39;,&#39;imgRecordEbooksClickAjax&#39;);var elmnt = 1;"
    return '<a  id="anRecordEbooks" class="button-blue" tabindex="0" onclick="javascript:' .. click
        .. '" >Požičať e-knihu</a><input name="fc" id="fc" type="hidden" value="00000470" />'
end
local LOGIN_PAGE = '<input type="password" id="editPassword" name="editPassword" value="" />'
    .. '<input name="fc" id="fc" type="hidden" value="000002D3" />'
local LOGIN_REFUSED = '<script>window.location.assign("?fn=login_userPswd");</script>'
local LOGIN_DONE = '<script>window.location.assign("?fn=*borrows");</script>'
local LOGIN_WINDOW = [[$('#divLogin').replaceWith('<div id="divLogin" ><script>x();</script>Prihlásenie<input type="password" name="fmRFframeDiv11__edPassword" /></div>');centerWindow();]]
local LENT = [[$('#w').replaceWith('<div class=\"m\"><script>x();</script>E-kniha bola úspešne požičaná.</div>');]]
local function window(info, checked)
    return [[$('#divRecordEbook').replaceWith('<div class="windowContainer"><div class="divpopisEBK">Objednávka knihy <label id="fmRFframeDiv51__lblInfo" class="infoEmail">]]
        .. info .. [[</label></div><textarea id="fmRFframeDiv51__txtAreaTerms" name="fmRFframeDiv51__txtAreaTerms" rows="15">Súhlasím s podmienkami: https://example.cz/podminky</textarea><input type="checkbox" name="fmRFframeDiv51__checkTerms" id="fmRFframeDiv51__checkTerms0" value=""]]
        .. checked .. [[ onchange="javascript:ae(&#39;fmRFframeDiv51__checkTerms&#39;,&#39;checkTermsChangeAjax&#39;);"> Súhlasím<span id="fmRFframeDiv51__btnSend">&#160;</span></div>');]]
end
local TERMS = window("", "")
local REASON = "Ľutujeme, ale objednávku e-knihy nie je možné uskutočniť z dôvodu blokovania vašej karty."
local REFUSED = window(REASON, ' checked="checked"')
local AGREED = [[$('#fmRFframeDiv51__btnSend').replaceWith('<input type="button" id="fmRFframeDiv51__btnSend" value="Odoslať" onclick="javascript:ae(&#39;fmRFframeDiv51__btnSend&#39;,&#39;btnSendClickNFAjax&#39;);"  />');]]

eq(Dw.parseNotice('<a id="anRecord">x</a>'), nil, "no button")
eq(Dw.parseNotice(recordPage("")), "", "no notice")
eq(Dw.parseNotice(recordPage("\n\t Suma <b>1,50€</b>.<br/> Potvrdením súhlasíte. ")), "Suma 1,50€ . Potvrdením súhlasíte.",
    "notice")
eq(Dw.parseNotice(recordPage("Suma &lt;b&gt;1,50€&lt;/b&gt;")), "Suma 1,50€", "escaped notice")
eq(Dw.parseNotice('<a id="anRecordEbooks" onclick="javascript:ae(&#39;a&#39;,&#39;b&#39;);">x</a>'), nil, "another action")
for answer, result in pairs({ [LOGIN_WINDOW] = "login", [LENT] = "ok", [REFUSED] = "refused", [""] = "unknown",
    ["createCustomAlert('Nepodarilo sa vykonať objednávku');"] = "unknown",
    ['alert("Požičanie bolo neúspešné");'] = "unknown",
    ["$('#a').replaceWith('<textarea>Po úspešnom vypožičaní</textarea>');"] = "unknown" }) do
    eq(Dw.classifyLoan(answer), result, "answer " .. answer:sub(1, 50))
end
-- what Mestská knižnica v Bratislave really answers (the texts are from the log of the PocketBook application)
local ORDERED = "$('#w').replaceWith('<div>Objednávka prebehla úspešne. V prípade, že v službe Palmknihy nemáte "
    .. "registrované používateľské konto, vytvorte si ho.</div>');"
local ALREADY = "$('#w').replaceWith('<div>Palmknihy.cz Objednávka knihy prostredníctvom služby Palmknihy.cz "
    .. "Tento titul už máte vypožičaný</div>');"
eq(Dw.classifyLoan(ORDERED), "ok", "ordered in Bratislava")
eq(Dw.classifyLoan(ALREADY), "refused", "already borrowed in Bratislava")
eq(select(2, Dw.classifyLoan(ALREADY)), "Tento titul už máte vypožičaný", "already borrowed: only the reason")
eq(Dw.classifyLoan('alert("Objednávka prebehla neúspešne.");'), "unknown", "not successful")
eq(select(2, Dw.classifyLoan(REFUSED)), REASON, "only the reason")
eq(select(2, Dw.classifyLoan(LENT)), "E-kniha bola úspešne požičaná.", "message")

local message
local function fresh(...)
    n = t.net()
    k = Katalog.new(MKB, "dawinci", "12345", "tajné&")
    n.page(LOGIN_PAGE)
    n.page(LOGIN_DONE)
    for _, a in ipairs({ ... }) do n.page(a) end
end
fresh(recordPage("Poplatok 1 €"))
eq(k:dawinciNotice(77), "Poplatok 1 €", "notice of the book")
eq(n.count("POST", "recview"), 0, "nothing is borrowed before the reader agrees")
ok(n.calls[2].body:find("editID=12345&editPassword=tajn%C3%A9%26&", 1, true)
    and n.calls[2].body:find("fc=000002D3", 1, true), "card login")
n.page(recordPage("Poplatok 1 €"))
n.page(LENT)
done, err, posted = k:borrowDawinci(77, "Poplatok 1 €")
ok(done and posted and n.count("POST", "recview") == 1 and n.count("POST", "login_userPswd") == 1, "lent")
ok(n.last().body:find("fo=anRecordEbooks&fc=00000470&", 1, true), "loan form")
fresh(recordPage("Poplatok 2 €"))
done, err, posted = k:borrowDawinci(77, "Poplatok 1 €")
ok(not done and err == "cat_notice" and not posted and n.count("POST", "recview") == 0, "only as agreed")

-- unclear answers are not repeated
for i, x in ipairs({ { "cat_answer", "Limit" }, { "cat_answer", "" }, { "net: timeout", "" } }) do
    fresh(recordPage(""))
    if i == 1 then n.page("alert('Limit');") elseif i == 2 then n.page("", 500) else n.fail("timeout") end
    done, err, posted, message = k:borrowDawinci(77, "")
    ok(not done and posted and n.count("POST", "recview") == 1, "unclear " .. i)
    eq(err .. message, x[1] .. x[2], "unclear " .. i)
end

-- the window with the terms
for i, x in ipairs({ "", "cat_refused", "cat_answer", "net: timeout", "cat_session", "cat_answer" }) do
    fresh(recordPage(""), TERMS)
    done, err, posted, message = k:borrowDawinci(77, "")
    ok(not done and err == "cat_terms" and not posted and n.count("POST", "recview") == 1, "terms " .. i)
    eq(message, "Súhlasím s podmienkami: https://example.cz/podminky", "text of the terms")
    n.page(AGREED)
    if i == 1 then n.page(LENT) elseif i == 2 then n.page(REFUSED) elseif i == 3 then n.page("", 504)
    elseif i == 4 then n.fail("timeout") elseif i == 5 then n.page(LOGIN_WINDOW) else n.page("") end
    done, err, posted, message = k:acceptTerms(77)
    eq(done, i == 1, "ordered " .. i)
    eq(err or "", x, "ordered " .. i)
    eq(posted, i ~= 2 and i ~= 5, "posted " .. i)
    eq(n.count("POST", "recview"), 3, "agreed and ordered once " .. i)
    ok(n.last().body:find("fo=fmRFframeDiv51__btnSend&fc=00000470&", 1, true)
        and n.last().body:find("aa=btnSendClickNFAjax&", 1, true), "order form")
    ok(not k:acceptTerms(77) and n.count("POST", "recview") == 3, "an agreement is good for one order")
end
fresh(recordPage(""), TERMS)
k:borrowDawinci(77, "")
eq(select(2, k:acceptTerms(78)), "cat_session", "another book")
fresh(recordPage(""), TERMS, "alert('Zadajte e-mail');")
k:borrowDawinci(77, "")
done, err, posted, message = k:acceptTerms(77)
eq(err .. message, "cat_refusedZadajte e-mail", "no button to order")
ok(not posted, "not ordered")

n = t.net()
k = Katalog.new(MKB, "dawinci", "12345", "x")
n.page(LOGIN_PAGE)
n.page(LOGIN_REFUSED)
eq(select(2, k:dawinciNotice(77)), "cat_bad_login", "wrong card")
fresh(recordPage(""), LOGIN_WINDOW, LOGIN_PAGE, LOGIN_REFUSED)
done, err, posted = k:borrowDawinci(77, "")
ok(not done and err == "cat_bad_login" and not posted, "one new login only")
n = t.net()
done, err = k:borrow(1)
ok(not done and err == "cat_borrow" and #n.calls == 0, "no loan without the agreement")
require("nk_http").transport = nil
