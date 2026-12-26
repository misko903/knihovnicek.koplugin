-- DaWinci library catalogues (about twenty-five Slovak libraries): everything that needs no network.
--
-- A loan is: log in (card number and password) -> GET the record -> POST the click on its button. The click borrows
-- the book at once and the library may charge for it, so the reader has to agree with the library's notice first and
-- the click is never repeated unless the catalogue answered it with the login window.
--
-- One search is: POST the form -> POST the page size (and the page) -> GET the list. The answer to the form is a page
-- with a script that opens the list, or the form again when nothing was found.
local Util = require("nk_util")

local Dw = {}

local BRATISLAVA = "https://opac.mestskakniznica.sk"
local contains = Util.contains

function Dw.formUrl(u) return u.host .. "/?fn=searchform" end
function Dw.listUrl(u) return u.host .. "/?fn=resultform" end
function Dw.loanUrl(u) return u.host .. "/?fn=recview" end
function Dw.loginUrl(u) return u.host .. "/?fn=login_userPswd" end
function Dw.loginPageUrl(u) return u.host .. "/?fn=*login_userPswd&btnResName=ERR&pageId=*borrows" end

--- The record's own page; only there is the link to Palmknihy.
function Dw.recordUrl(u, work_id)
    return string.format("%s/?fn=*recview&uid=%d&pageId=resultform&full=0", u.host, work_id)
end

function Dw.parsePalmId(html)
    return tonumber(html:match("palmknihy%.cz/kniha/(%d+)"))
end

-- --- search ---------------------------------------------------------------------

--- Forms to send to find e-books with the words of query; the results of all of them belong together. Bratislava has
--- an older form and needs two, for authors and for titles.
function Dw.searchBodies(u, query)
    if u.host ~= BRATISLAVA then -- every Palmknihy e-book has the subject "E-knihy"
        return { Util.formEncode({ { "fn", "searchform" }, { "fo", "anchSearch" }, { "fa", "performSearch" },
            { "googleedit", query .. " E-knihy" }, { "googlecombo", "allwords" } }) }
    end
    local bodies = {}
    for _, field in ipairs({ "3", "4" }) do -- author, title
        -- 13 = "Palmknihy ebooky": it needs some text, any will do
        bodies[#bodies + 1] = Util.formEncode({ { "fn", "searchform" }, { "fo", "anchSearch" },
            { "fa", "performSearch" }, { "condCombo1", "13" }, { "srchEdit1", "*" }, { "boolCombo1", "AND" },
            { "condCombo2", field }, { "srchEdit2", query }, { "boolCombo2", "AND" }, { "condCombo3", "5" },
            { "srchEdit3", "" } })
    end
    return bodies
end

function Dw.pageSizeBody(page_size)
    return Util.formEncode({ { "fn", "resultform" }, { "fo", "clbc" }, { "fa", "" }, { "aa", "ShowEntryAjax" },
        { "dwcall", "ajax" }, { "clbc", page_size } })
end

function Dw.pageBody(page, page_size)
    return Util.formEncode({ { "fn", "resultform" }, { "fo", "DWNavigator1" }, { "fa", "" },
        { "aa", "navigator:DWNavigator1_" .. page }, { "dwcall", "ajax" }, { "clbc", page_size } })
end

--- Answer to one of searchBodies: "found", "nothing" or nil.
function Dw.classifySearch(html)
    if contains(html, 'location.assign("?fn=resultform') then
        return "found"
    elseif contains(html, 'id="fn" type="hidden" value="searchform"') then
        return "nothing"
    end
    return nil
end

-- Texts of the links whose address has the parameter, no duplicates.
local function links(block, parameter)
    local out = {}
    for text in block:gmatch(parameter .. "[^>]*>(.-)</a>") do
        text = Util.text(text)
        if text ~= "" then
            Util.addUnique(out, text)
        end
    end
    return out
end

-- Text after the title, in one of three layouts (Bratislava, Prešov, Trnava):
--   <b><i>Title</i></b> / Author : Publisher, 2021. - ISBN 978...<br />
--   <i><b>Title</b></i> / Author. Publisher, 2021. - ISBN 978...<br />
--   <a ...><b>Title</b></a><br /><a ...>Author</a><br /><br />2021, Publisher, language<br />
local function parsePublisher(after, w)
    local br = after:find("<br", 1, true)
    local line = Util.text(after:sub(1, (br or 0) - 1))
    if line == "" then
        for i, part in ipairs(Util.blocks(after, "<br")) do -- the first line that is not a link
            if i > 4 then
                return
            end
            if not contains(part, "<a ") then
                w.publish_info = Util.text(part)
                if w.publish_info ~= "" then
                    return
                end
            end
        end
        return
    end
    line = line:gsub("%. %- ISBN.*$", "")
    local publisher = line:match("^.* : (.*)$")
    if publisher then
        w.publish_info = publisher
        return
    end
    local head, tail = line:match("^(.*)%. (.*)$")
    if tail then
        w.publish_info = tail
        -- the links have the names the other way round ("Maria Remarque Erich")
        local author = head:match("^/ (.+)$")
        if author then
            w.authors = { author }
        end
    end
end

local function parseRecord(block)
    local w = { work_id = tonumber(block:match("uid=(%d+)")) or 0, title = "", publish_info = "",
        authors = links(block, "&amp;author="), ebook = contains(block, 'id="anEbook'), audiobook = false }
    local col = block:find('class="col-8"', 1, true)
    local open = col and block:find("<b>", col, true)
    local close = open and block:find("</b>", open, true)
    if close then
        w.title = Util.text(block:sub(open, close - 1))
        parsePublisher(block:sub(close), w)
    end
    return w
end

--- { total, results }; nil when the html is not a list of results.
function Dw.parse(html)
    -- "Počet zobrazených / nájdených záznamov: <b>1000 / 1535</b>": only the first number can be listed
    local count = html:find("nájdených záznamov:", 1, true)
    local bold = count and html:find("<b>", count, true)
    if not bold then
        return nil
    end
    local results = {}
    for _, block in ipairs(Util.blocks(html, '<div id="divChck_')) do
        local w = parseRecord(block)
        if w.work_id > 0 then
            results[#results + 1] = w
        end
    end
    return { total = tonumber(html:match("^%d+", bold + 3)) or 0, results = results }
end

--- The same page of every search as one: { total, longest (records of the longest search), results }, every book once.
function Dw.merge(found, page, page_size)
    local all = { total = 0, longest = 0, results = {} }
    local seen = {}
    for _, p in ipairs(found) do
        all.longest = math.max(all.longest, p.total)
        all.total = all.total + p.total
        -- asked for a page after its last one the catalogue shows another page
        if (page - 1) * page_size < p.total then
            for _, w in ipairs(p.results) do
                if not seen[w.work_id] then
                    seen[w.work_id] = true
                    all.results[#all.results + 1] = w
                end
            end
        end
    end
    return all
end

-- --- login ----------------------------------------------------------------------

-- Value of the hidden field fc: the catalogue numbers its pages with it.
local function pageNumber(html)
    return html:match('<input name="fc"[^>]-value="([^"]*)"') or ""
end

function Dw.isLoginPage(html)
    return contains(html, 'name="editPassword"')
end

function Dw.loginBody(login_page, card, password)
    return Util.formEncode({ { "editID", card }, { "editPassword", password }, { "fn", "login_userPswd" },
        { "fo", "" }, { "fc", pageNumber(login_page) }, { "fa", "loginProcess" }, { "aa", "loginProcess" } })
end

--- The answer to loginBody is the form again.
function Dw.loginRefused(html)
    return contains(html, 'location.assign("?fn=login_userPswd') or Dw.isLoginPage(html)
end

function Dw.accountUrl(u) return u.host .. "/?fn=*borrows" end

--- Number of e-loans on the account page, nil when it does not say. The tabs before are "Požičané / Upomienky (0 / 0)":
--- only one number in the brackets is a count of e-loans.
function Dw.parseEloans(html)
    local tab = html:match('id="page8_link"[^>]*>(.-)</')
    local count = tab and Util.text(tab):match("^Výpožičky.*%(%s*(%d+)%s*%)$")
    return count and #count <= 4 and tonumber(count) or nil
end

-- --- loan -----------------------------------------------------------------------

-- Contents of the JavaScript string in quotes that starts at pos.
local function scriptString(s, pos)
    local quote, out = s:sub(pos, pos), {}
    pos = pos + 1
    while pos <= #s do
        local c = s:sub(pos, pos)
        if c == quote then
            break
        end
        if c == "\\" and pos < #s then
            pos = pos + 1
            c = s:sub(pos, pos)
            c = (c == "n" or c == "r" or c == "t") and " " or c
        end
        out[#out + 1] = c
        pos = pos + 1
    end
    return table.concat(out)
end

-- Strings that the script gives to a function: call is "replaceWith(", "alert("...
local function scriptStrings(body, call)
    local list, pos, stop = {}, 1, nil
    while true do
        pos, stop = body:find(call, pos, true)
        if not pos then
            return list
        end
        local quote = body:sub(stop + 1, stop + 1)
        if quote == "'" or quote == '"' then
            list[#list + 1] = scriptString(body, stop + 1)
        end
        pos = pos + 1
    end
end

local function plainQuotes(s)
    return (s:gsub("&#39;", "'"))
end

-- The html that the script in an answer puts in the page: $('#id').replaceWith('<html>').
local function replacedHtml(body)
    return plainQuotes(table.concat(scriptStrings(body, "replaceWith(")))
end

local function without(html, tag)
    html = html:gsub("<" .. tag .. ".-</" .. tag .. ">", "")
    return (html:gsub("<" .. tag .. ".*$", ""))
end

-- Text of the element whose tag has the attribute (id="..." or name="...").
local function elementText(html, attribute, close)
    local pos = html:find(attribute, 1, true)
    local open = pos and html:find(">", pos, true)
    local stop = open and html:find(close, open, true)
    return stop and Util.text(html:sub(open + 1, stop - 1)) or ""
end

--- What the reader agrees with by the button "borrow the e-book" on the record's page (a fee, a limit), "" when the
--- library says nothing; nil when there is no button that this code knows.
function Dw.parseNotice(html)
    local pos = html:find('id="anRecordEbooks"', 1, true)
    local stop = pos and html:find("</a>", pos, true)
    local click = stop and html:sub(pos, stop):match('onclick="([^"]*)"')
    local script = plainQuotes(click or "")
    if not contains(script, "'imgRecordEbooksClickAjax'") then
        return nil
    end
    local _, last = script:find("createCustomAlertPosCallFnc('anRecordEbooks',", 1, true)
    -- the text is HTML escaped once more for the attribute
    return last and Util.text(Util.text(scriptString(script, last + 1))) or ""
end

function Dw.loanBody(record_page)
    return Util.formEncode({ { "fn", "recview" }, { "fo", "anRecordEbooks" }, { "fc", pageNumber(record_page) },
        { "fa", "" }, { "aa", "imgRecordEbooksClickAjax" }, { "dwcall", "ajax" } })
end

--- Mestská knižnica v Bratislave does not lend by the click: it opens a window with the terms of Palmknihy. Ticking the
--- agreement adds the button that orders the book. { prefix (of the names of its fields), text } or nil.
function Dw.parseTerms(answer)
    local html = replacedHtml(answer)
    local stop = html:find("checkTerms','checkTermsChangeAjax'", 1, true)
    local prefix = stop and html:sub(1, stop - 1):match("'([^']*)$")
    if not prefix or prefix == "" then
        return nil
    end
    local text = elementText(html, 'name="' .. prefix .. 'txtAreaTerms"', "</textarea>")
    return text ~= "" and { prefix = prefix, text = text } or nil
end

local function termsBody(record_page, terms, field, action)
    return Util.formEncode({ { "fn", "recview" }, { "fo", terms.prefix .. field }, { "fc", pageNumber(record_page) },
        { "fa", "" }, { "aa", action }, { terms.prefix .. "txtAreaTerms", terms.text },
        { terms.prefix .. "checkTerms", "" }, { "dwcall", "ajax" } })
end

function Dw.agreeBody(record_page, terms)
    return termsBody(record_page, terms, "checkTerms", "checkTermsChangeAjax")
end

--- Has the answer to agreeBody the known button?
function Dw.canSend(answer, terms)
    return contains(replacedHtml(answer), "ae('" .. terms.prefix .. "btnSend','btnSendClickNFAjax')")
end

--- Orders the book: never repeated.
function Dw.sendBody(record_page, terms)
    return termsBody(record_page, terms, "btnSend", "btnSendClickNFAjax")
end

local function any(s, words)
    for _, word in ipairs(words) do
        if contains(s, word) then
            return true
        end
    end
    return false
end

local REFUSAL = "nie je možné uskutočniť"
local ALREADY = "Tento titul už máte vypožičaný" -- Bratislava, in the window with the terms

--- Answer to loanBody or sendBody: "ok", "login", "refused" or "unknown", and the text for the reader. Only words
--- about success are ok and only the known refusal is refused.
function Dw.classifyLoan(body)
    if contains(body, "edPassword") or contains(body, "fn=*login_user") then
        return "login", ""
    end
    local message = ""
    for _, call in ipairs({ "replaceWith(", "createCustomAlert(", "alert(", ".html(", ".append(" }) do
        for _, s in ipairs(scriptStrings(body, call)) do
            local text = Util.text(without(without(s, "script"), "textarea"))
            if text ~= "" and not contains(message, text) then
                message = message .. (message ~= "" and " " or "") .. text
            end
        end
    end
    local low = message:lower()
    if any(low, { "úspešne", "Úspešne", "úspešnom vypožičaní", "úspešná" }) then
        local bad = any(low, { "neúspešn", "nepodaril", "chyb", "nie je", "nemôže" })
        return bad and "unknown" or "ok", message
    end
    if contains(message, ALREADY) then
        return "refused", ALREADY
    end
    if not contains(low, REFUSAL) then
        return "unknown", message
    end
    -- only the reason, without the rest of the window with the terms
    local reason = elementText(replacedHtml(body), 'lblInfo"', "</label>")
    return "refused", contains(reason, REFUSAL) and reason or message
end

return Dw
