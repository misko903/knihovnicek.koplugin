-- ARL library catalogues (Ružinov, Malacky, Brno, Liberec, Kladno, ...): only searching. One search is a GET; the
-- catalogue keeps the found set in the session and gives its other pages by the number of the set.
local Util = require("nk_util")

local Arl = {}

-- code of the address (/arl-<code>) -> language, base of the records, display of records with a table that names the
-- author (nil when the usual one has it)
local LIBRARIES = {
    ruz = { "sk", "ruz_un_cat", "TF_UN_CAT_FULL_RUZ" },
    mal = { "sk", "mal_un_cat" },
    kjm = { "cs", "kjm_us_cat", "TF_KUF_KJM" },
    li = { "cs", "li_us_cat", "TF_KUF_LI" },
    kl = { "cs", "kl_us_cat", "TF_US_U_KL" },
    lir = { "cs", "lir_us_cat", "TF_KUF_LIR" }, -- villages near Liberec
    ["vy-p3"] = { "cs", "vy_us_cat-slavkov", "TF_KUF_VY" },
}

local function library(u)
    local code = u.path:match("^/arl%-(.*)$")
    return LIBRARIES[code] or { "sk", code .. "_un_cat" }, LIBRARIES[code] ~= nil
end

local function resultsUrl(u)
    return u.text .. "/" .. library(u)[1] .. "/vysledky/?"
end

function Arl.searchUrl(u, query, page_size)
    local lib = library(u)
    return resultsUrl(u) .. "op=result&src=" .. lib[2] .. "&field=G&term=" .. Util.urlencode(Util.searchWords(query))
        .. "&pagesize=" .. page_size .. "&limv_AVAIL=g" -- "Dostupnosť: e-výpožička"
        .. (lib[3] and "&zf=" .. lib[3] or "")
end

--- Number of the found set, nil when the page has no links to other pages.
function Arl.parseSet(html)
    -- "/vysledky/?pg=2&amp;iset=1" or "/vysledky/?iset=1&amp;pg=2"
    for link in html:gmatch('/vysledky/%?([^"]*)') do
        local set = link:match("iset=(%d+)")
        if set and Util.contains(link, "pg=") then
            return set
        end
    end
    return nil
end

function Arl.pageUrl(u, set, page)
    return resultsUrl(u) .. "pg=" .. page .. "&iset=" .. set
end

--- The page where the reader logs in and borrows the e-book; the catalogue itself when the numbering of its records
--- is not known (a custom address).
function Arl.loanUrl(u, work_id)
    local lib, known = library(u)
    if not known or work_id <= 0 then
        return u.text
    end
    return string.format("%s/%s/ebook/?idx=%s*%07d", u.text, lib[1], lib[2], work_id)
end

-- The tags leave a space before the punctuation: "Lindeni , 2020 . - 72 s."
local function cellText(cell)
    return (Util.text(cell):gsub(" ,", ","):gsub(" %.", "."):gsub(" : ", ": "))
end

-- "Sapkowski Andrzej 1948-" -> "Sapkowski Andrzej", "Skopová, Kamila," -> "Skopová, Kamila"
local function withoutYears(name)
    return (Util.trim((name:gsub(" [%d-]*$", ""))):gsub(",$", ""))
end

local function addAuthors(cell, authors)
    if not Util.contains(cell, "<a ") then -- a name without a link
        local name = withoutYears(cellText(cell))
        if name ~= "" then
            authors[#authors + 1] = name
        end
        return
    end
    for part in cell:gmatch('field=AU.-">(.-)</a>') do -- AU, AUK or AUP
        local name = withoutYears(cellText(part))
        if name ~= "" then
            Util.addUnique(authors, name)
        end
    end
end

local PUBLISHER = { ["Vyd.údaje"] = true, ["Nakladatel"] = true, ["Nakl.údaje"] = true }
local AUTHOR = { ["Autor"] = true, ["Spoluautori"] = true, ["Osobní jméno"] = true, ["Záhlaví-jméno"] = true }

local function parseRecord(block)
    local w = { work_id = tonumber(block:match("%*(%d+)")) or 0, title = "", authors = {}, publish_info = "",
        ebook = false, audiobook = false }
    -- rows <th>label</th><td>value</td>; a row without a label continues the one before
    local label = ""
    for _, row in ipairs(Util.blocks(Util.between(block, "<table", "</table>"), '<th scope="row"')) do
        local own = Util.text(Util.between(row, ">", "</th>"))
        local cell = Util.between(row, "<td>", "</td>")
        if own ~= "" then
            label = own
        end
        if label == "Názov" and own ~= "" then
            w.title = cellText(cell)
        elseif (label == "Název" or label == "Údaje o názvu") and own ~= "" then
            w.title = cellText(cell):gsub(" / .*$", "") -- "Title / Author ; translated by ..."
        elseif PUBLISHER[label] then
            w.publish_info = w.publish_info ~= "" and w.publish_info or cellText(cell)
        elseif AUTHOR[label] then
            addAuthors(cell, w.authors)
        end
    end
    if w.title == "" then
        w.title = Util.text(Util.between(Util.between(block, "<h2", "/h2>"), "</span>", "<"))
    end
    for _, item in ipairs(Util.blocks(block, '<li class="ebook ')) do
        if Util.contains(item:match("^(.-)</li>") or item, "type=eaudio") then
            w.audiobook = true
        else
            w.ebook = true
        end
    end
    w.audiobook = w.audiobook and not w.ebook -- both: the e-book can be borrowed
    w.palm_id = tonumber(block:match("palmknihy%.cz/api/books/(%d+)"))
    return w
end

--- { total, results }; nil when the html is not a list of results.
function Arl.parse(html)
    local total = html:match("Nájdených záznamov: (%d*)") or html:match("Nalezeno záznamů: (%d*)")
    if not total then
        return nil
    end
    local results = {}
    for _, block in ipairs(Util.blocks(html, '<li data-idx="')) do
        local w = parseRecord(block)
        if w.work_id > 0 then
            results[#results + 1] = w
        end
    end
    return { total = tonumber(total) or 0, results = results }
end

return Arl
