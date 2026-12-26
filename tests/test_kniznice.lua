-- The list of libraries, its signature, addresses and logins.
local t = require("helper")
local eq, ok = t.eq, t.ok
local Address = require("nk_adresa")
local Libraries = require("nk_kniznice")
local Signature = require("nk_signature")
local Util = require("nk_util")

local json, minisig = t.read("kniznice.json"), t.read("tests/fixtures/kniznice.json.minisig")

-- signature
local function hex(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
eq(hex(Signature.sha512("abc")):sub(1, 32), "ddaf35a193617abacc417349ae204131", "sha512")
eq(hex(Signature.blake2b("abc")):sub(1, 32), "ba80a53f981c4d0d6a2797b69f12f6e9", "blake2b")
-- RFC 8032, test 2
local function bin(h) return (h:gsub("..", function(x) return string.char(tonumber(x, 16)) end)) end
local KEY = bin("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")
local SIG = bin("92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da"
    .. "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00")
ok(Signature.ed25519(SIG, KEY, "\114"), "RFC 8032")
ok(not Signature.ed25519(SIG, KEY, "\115"), "another message")
ok(not Signature.ed25519("\0" .. SIG:sub(2), KEY, "\114"), "another R")
-- S + L is the same number mod L, but not a valid signature
local L = bin("edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010")
local carry, malleable = 0, SIG:sub(1, 32)
for i = 1, 32 do
    local v = SIG:byte(32 + i) + L:byte(i) + carry
    malleable, carry = malleable .. string.char(v % 256), math.floor(v / 256)
end
ok(not Signature.ed25519(malleable, KEY, "\114"), "S must be below L")

ok(Libraries.open(json, minisig, 3), "the list of the author")
ok(not Libraries.open(json, minisig, 4), "not newer")
ok(not Libraries.open(json:gsub("mestskakniznica", "mestskakniznicA", 1), minisig, 0), "changed list")
ok(not Libraries.open(json, minisig:gsub("json 4", "json 5"), 0), "changed serial")
ok(not Libraries.open(json, minisig, 0, { Libraries.KEYS[2] }), "another key")
ok(not Libraries.open(json, "", 0), "no signature")
ok(not Libraries.open("", minisig, 0), "no list")

-- the list
local list = Libraries.parse(json)
eq(list.serial, 4, "serial")
eq(#list.items, 331, "all the libraries")
eq(#Libraries.regions(list, false), 8, "Slovak regions")
eq(list.by_url["https://opac.mestskakniznica.sk"].limit, 3, "limit")
local dawinci = 0
for _, lib in ipairs(list.items) do
    dawinci = dawinci + (lib.system == "dawinci" and 1 or 0)
end
eq(dawinci, 26, "DaWinci libraries")

local function entry(name, url, system, more)
    return string.format('{"name":"%s","url":"%s","system":"%s"%s}', name, url, system, more or "")
end
local function made(entries, serial)
    return Libraries.parse('{"serial":' .. (serial or "7") .. ',"slovak":[{"region":"R","libraries":[' .. entries .. "]}]}")
end
local good = entry("A", "https://a.example.sk", "tritius")
eq(#made(good).items, 1, "one library")
eq(#made(good .. "," .. entry("N", "https://n.example.sk", "new")).items, 1, "unknown system left out")
eq(#made(good .. "," .. entry("N", "https://n.example.sk", "new", ',"webOnly":true')).items, 2, "unknown, web only")
for _, bad in ipairs({ "0", "-1", "2.5", "100", '"3"', "true", "null" }) do
    eq(made(entry("A", "https://a.example.sk", "dawinci", ',"eloanLimit":' .. bad)).items[1].limit, nil, "limit " .. bad)
end
for name, bad in pairs({
    http = entry("A", "http://a.example.sk", "tritius"), slash = entry("A", "https://a.example.sk/", "tritius"),
    case = entry("A", "https://A.example.sk", "tritius"), twice = good .. "," .. good,
    nameless = entry("", "https://a.example.sk", "tritius"), no_system = '{"name":"A","url":"https://a.example.sk"}',
    not_arl = entry("A", "https://a.example.sk", "arl"), not_portal = entry("A", "https://a.example.sk", "portal"),
    is_arl = entry("A", "https://www.library.sk/arl-ruz", "tritius"),
    is_dawinci = entry("A", "https://a.dawinci.sk", "tritius"), nothing = entry("A", "https://a.example.sk", "new"),
    empty = "",
}) do
    eq(made(bad), nil, "refused: " .. name)
end
for _, serial in ipairs({ "0", "-3", "1.5", '"7"', "null" }) do
    eq(made(good, serial), nil, "refused serial " .. serial)
end
eq(Libraries.parse("<html>404"), nil, "not a list")
eq(Libraries.parse("[]"), nil, "empty list")

-- finding
local function found(query)
    local urls = {}
    for _, lib in ipairs(Libraries.find(list, query)) do
        urls[#urls + 1] = lib.url
    end
    return table.concat(urls, " ")
end
eq(Util.fold("Žilina, ĽUBOVŇA-Třebíč"), "zilina  lubovna trebic", "fold")
eq(found("zil"), "https://zsk.tritius.sk", "zil")
eq(found(" BRNO "), "https://katalog.kjm.cz/arl-kjm", "BRNO")
eq(found("kladno"), "https://mkkl.tritius.cz https://ipac.svkkl.cz/arl-kl", "kladno")
eq(found("nove mesto nad vahom"), "https://nmnv.dawinci.sk", "words")
eq(found(" ., "), "", "no words")
eq(found("xyzabc"), "", "no such town")
for _, lib in ipairs(list.items) do
    local n = #Libraries.find(list, lib.name)
    ok(n >= 1 and n <= 10, "found by its name: " .. lib.name)
end
eq(Libraries.label(list, "https://zsk.tritius.sk"), list.by_url["https://zsk.tritius.sk"].name, "label")
eq(Libraries.label(list, "https://x.example.sk"), "x.example.sk", "label of a custom address")
eq(Libraries.webSearchUrl(list, "https://katalog.kjm.cz/arl-kjm", '"Kde je?"'),
    "https://katalog.kjm.cz/arl-kjm/cs/vysledky/?op=result&field=G&term=Kde%20je&limv_AVAIL=g", "web search")
eq(Libraries.webSearchUrl(list, "https://zsk.tritius.sk", " "), "https://zsk.tritius.sk", "web search of nothing")

-- addresses
for input, text in pairs({
    ["https://katalog.tsk.sk/library/vkmr"] = "https://katalog.tsk.sk/library/vkmr",
    ["  katalog.tsk.sk/library/vkmr/search?q=x  "] = "https://katalog.tsk.sk/library/vkmr",
    ["http://Tritius.KnihovnaTrinec.cz/"] = "https://tritius.knihovnatrinec.cz",
    ["https://a.cz/library/Obk_bocanovice"] = "https://a.cz/library/Obk_bocanovice",
    ["www.library.sk/arl-ruz/sk/vysledky/?op=result"] = "https://www.library.sk/arl-ruz",
    ["https://a.sk/arl-/"] = "https://a.sk", ["knihovny.cz"] = "https://www.knihovny.cz",
    ["opac.mestskakniznica.sk/?fn=searchform"] = "https://opac.mestskakniznica.sk",
}) do
    eq((Address.parse(input) or {}).text, text, input)
end
for _, input in ipairs({ "", "knihy", "ftp://a.sk", "https://a.sk/library/", "https://a.sk:8080/", "https://a@b.sk",
    ".sk", "a." }) do
    eq(Address.parse(input), nil, "no address: " .. input)
end
local function system(input) return Address.system(Address.parse(input)) end
eq(system("https://kpoh.dawinci.sk"), "dawinci", "dawinci")
eq(system("https://dawinci.sk"), nil, "not a catalogue")
eq(system("https://dawinci.sk.example.com"), nil, "another domain")
eq(system("https://most.tritius.cz"), nil, "tritius")

-- logins: they belong to one library
local s = Libraries.migrate("hnkpd", "tajne")
eq(s.url, "https://katalog.tsk.sk/library/hnkpd", "0.3.0: library")
eq(s.password, "tajne", "0.3.0: password")
eq(Libraries.migrate(nil, "x").url, "https://katalog.tsk.sk/library/vkmr", "0.3.0: the default library")
eq(Libraries.migrate(nil, "").url, nil, "nothing was set")
Libraries.choose(s, "https://kpoh.dawinci.sk", "dawinci")
eq(s.password, nil, "the password stays with its library")
s.card, s.password = "123", "druhe"
Libraries.choose(s, "https://katalog.tsk.sk/library/hnkpd", "tritius")
eq(s.password, "tajne", "and comes back with it")
eq(s.card, nil, "without the card of the other one")
eq(#s.saved, 1, "one saved")
eq(s.saved[1].card, "123", "saved card")
Libraries.choose(s, "https://most.tritius.cz", "tritius")
Libraries.choose(s, "https://zsk.tritius.sk", "tritius")
eq(#s.saved, 2, "a library without a login is not kept")
Libraries.forget(s, "https://kpoh.dawinci.sk")
Libraries.forget(s, "https://zsk.tritius.sk")
eq(#s.saved, 1, "forgotten")
eq(s.url, nil, "nothing is chosen")
for i = 1, 12 do
    Libraries.choose(s, "https://k" .. i .. ".example.sk", "tritius")
    s.password = "p" .. i
end
eq(#s.saved, Libraries.SAVED_MAX, "at most so many")
eq(s.saved[1].password, "p11", "the last one first")
local w = { url = "https://zsk.tritius.sk", system = "dawinci" }
ok(Libraries.sync(w, list) and w.system == "tritius", "the list knows better")
ok(not Libraries.sync(w, list), "no change")

-- a new list from GitHub
local Http = require("nk_http")
local dir = os.getenv("TEMP") or os.getenv("TMPDIR") or "/tmp"
local saved = dir .. "/knihovnicek-test-kniznice.json"
local answers
Http.transport = function(reqt)
    local a = table.remove(answers, 1)
    if not a then return nil, "timeout" end
    reqt.sink(a)
    return 1, 200, {}
end
answers = { minisig, json }
eq(Libraries.fetch(3, saved).serial, 4, "newer list")
eq(Libraries.load(".", saved).serial, 4, "loaded")
answers = { minisig }
eq(Libraries.fetch(4, saved), false, "the same list")
answers = { minisig, json .. " " }
eq(select(2, Libraries.fetch(3, saved)), "bad libraries", "changed on the way")
answers = {}
eq(select(2, Libraries.fetch(3, saved)), "net: timeout", "offline")
os.remove(saved)
os.remove(saved .. ".minisig")
Http.transport = nil
