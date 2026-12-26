-- Library catalogues over the network: search, login and e-loans. The pages of Tritius are read here, the other
-- systems have modules of their own (nk_dawinci, nk_arl, nk_portal).
--
-- Errors: "cat_bad_login", "cat_bot_check", "cat_captcha", "cat_country", "cat_borrow", "cat_no_csrf", "cat_notice",
-- "cat_terms", "cat_answer", "cat_refused", "cat_session", "Katalog: ..." (an unexpected answer) and "net: ..." (no
-- answer at all).
local Address = require("nk_adresa")
local Arl = require("nk_arl")
local Dw = require("nk_dawinci")
local Http = require("nk_http")
local Portal = require("nk_portal")
local Util = require("nk_util")

local Katalog = {}
Katalog.__index = Katalog

local PAGE_SIZE = 100
local MAX_REDIRECTS = 5
local MAX_SKIPPED_PAGES = 5 -- pages without e-books one search passes over
local FORM = "application/x-www-form-urlencoded"

local contains = Util.contains

local function isRedirect(code)
    return code == 301 or code == 302 or code == 303 or code == 307 or code == 308
end

local function isBotCheck(location)
    return contains(location, "i-am-not-a-robot") or contains(location, "i-am-a-robot")
end

-- The CAPTCHA page, which only a person in a web browser can pass.
local function isCaptcha(location)
    return location:gsub("[?;].*$", ""):match("/challenge$") ~= nil
end

local function httpError(code)
    return "Katalog: HTTP " .. code
end

--- url: text of the address (nk_adresa); system: "tritius", "dawinci", ... when it is known;
--- user: the e-mail, for DaWinci the number of the library card.
function Katalog.new(url, system, user, password)
    local u = Address.parse(url)
    return setmetatable({
        u = u, system = Address.system(u) or (system == "dawinci" and "dawinci") or "tritius",
        user = user, password = password, session = Http.newSession(), logged_in = false,
    }, Katalog)
end

-- Redirects are never followed here: the result of a loan is in one. Cookies go only to the catalogue itself.
function Katalog:_request(opts)
    opts.redirect = false
    if self.hurry then
        opts.timeout, opts.total_timeout = 10, 15
    end
    local rest = opts.url:sub(#self.u.host + 1, #self.u.host + 1)
    local own = opts.url:sub(1, #self.u.host) == self.u.host and (rest == "" or rest == "/" or rest == "?")
    local r, err = Http.request(own and self.session or nil, opts)
    if not r then
        return nil, "net: " .. err
    end
    if r.code == 403 and contains(r.body, "Access from your country is blocked") then
        return nil, "cat_country"
    end
    r.location = r.headers["location"] or ""
    return r
end

function Katalog:_post(url, body)
    return self:_request({ url = url, body = body, type = FORM })
end

-- The anti-bot page only runs a tiny script: it fetches a token and keeps it
-- in the AuthToken cookie. There is no proof of work to compute.
function Katalog:_passBotCheck()
    local r, err = self:_request({ url = self.u.host .. "/jsapi/pow/token", headers = { Accept = "application/json" } })
    if not r then
        return nil, err
    end
    local ok, data = pcall(require("json").decode, r.body)
    local token = ok and type(data) == "table" and data.token
    if r.code ~= 200 or type(token) ~= "string" or token == "" then
        return nil, "cat_bot_check"
    end
    self.session.cookies["AuthToken"] = token
    return true
end

--- GET that passes the anti-bot check once and follows redirects.
function Katalog:_get(url)
    local next_url, passed, r, err = url, false, nil, nil
    for _ = 0, MAX_REDIRECTS do
        r, err = self:_request({ url = next_url })
        if not r then
            return nil, err
        end
        if not isRedirect(r.code) then
            return r
        end
        if isBotCheck(r.location) then
            if passed then
                return nil, "cat_bot_check"
            end
            passed, err = self:_passBotCheck()
            if not passed then
                return nil, err
            end
            next_url = url -- the original page again
        elseif isCaptcha(r.location) then
            return nil, "cat_captcha"
        elseif r.location:match("^/[^/]") or r.location == "/" then
            next_url = self.u.host .. r.location
        elseif r.location:match("^https://") then
            next_url = r.location
        else
            break
        end
    end
    return nil, httpError(r.code)
end

-- GET of a page that has to be there.
function Katalog:_page(url)
    local r, err = self:_get(url)
    if r and r.code ~= 200 then
        return nil, httpError(r.code)
    end
    return r, err
end

-- --- login ----------------------------------------------------------------------

--- _csrf token from <input> or <meta> of a catalogue page.
function Katalog.findCsrf(html)
    for _, kind in ipairs({ { "<input[^>]*>", "value" }, { "<meta[^>]*>", "content" } }) do
        for tag in html:gmatch(kind[1]) do
            local token = Util.attr(tag, "name") == "_csrf" and Util.attr(tag, kind[2])
            if token and token ~= "" then
                return token
            end
        end
    end
    return nil
end

function Katalog:_csrf()
    local r, err = self:_page(self.u.text .. "/")
    if not r then
        return nil, err
    end
    local token = Katalog.findCsrf(r.body)
    if not token then
        return nil, "cat_no_csrf"
    end
    return token
end

function Katalog:_loginDawinci()
    local r, err = self:_page(Dw.loginPageUrl(self.u))
    if not r then
        return nil, err
    end
    if not Dw.isLoginPage(r.body) then
        return nil, "Katalog: no login form"
    end
    r, err = self:_post(Dw.loginUrl(self.u), Dw.loginBody(r.body, self.user, self.password))
    if not r then
        return nil, err
    end
    if Dw.loginRefused(r.body) then
        return nil, "cat_bad_login"
    end
    if r.code ~= 200 and not isRedirect(r.code) then
        return nil, httpError(r.code)
    end
    self.logged_in = true -- the answer to a loan shows the login window when this is wrong
    return true
end

--- true or nil, error
function Katalog:login()
    if self.system == "dawinci" then
        return self:_loginDawinci()
    elseif self.system ~= "tritius" then
        return nil, "cat_borrow" -- not known how: the password must not go to a page made up for Tritius
    end
    local token, err = self:_csrf()
    if not token then
        return nil, err
    end
    -- the form posts to /process-login at the site root, the library goes in "wd"
    local r
    r, err = self:_post(self.u.host .. "/process-login", Util.formEncode({ { "wd", self.u.code },
        { "target_url", "" }, { "username", self.user }, { "password", self.password }, { "_csrf", token } }))
    if not r then
        return nil, err
    end
    if not isRedirect(r.code) then
        return nil, httpError(r.code)
    elseif isBotCheck(r.location) then
        return nil, "cat_bot_check"
    elseif isCaptcha(r.location) then
        return nil, "cat_captcha"
    end
    local loc = r.location:lower()
    if contains(loc, "login") or contains(loc, "error") then
        return nil, "cat_bad_login"
    end
    self.logged_in = true
    return true
end

--- What runs at the address, by its home page: "dawinci", "tritius" or "unknown"; nil, error.
function Katalog:detect()
    local r, err = self:_page(self.u.text .. "/")
    if not r then
        return nil, err
    end
    if contains(r.body, "/dwjava/") then -- the scripts of every DaWinci page
        return "dawinci"
    end
    -- a library's website may only link to its Tritius: the catalogue itself has forms with the token
    return contains(r.body:lower(), "tritius") and Katalog.findCsrf(r.body) and "tritius" or "unknown"
end

-- --- loans ----------------------------------------------------------------------

--- Borrow an e-book from Tritius. Returns ok, error, posted: whether the request for the loan was sent, so that after
--- "net: ..." the loan may exist anyway.
function Katalog:borrow(work_id)
    if self.system ~= "tritius" then -- in DaWinci the reader has to agree first: borrowDawinci
        return false, "cat_borrow", false
    end
    for _ = 1, 2 do
        local ok, err = self.logged_in, nil
        if not ok then
            ok, err = self:login()
            if not ok then
                return false, err, false
            end
        end
        local token
        token, err = self:_csrf()
        if not token then
            return false, err, false
        end
        local r
        r, err = self:_post(self.u.text .. "/request-eborrow", Util.formEncode({ { "workId", work_id },
            { "providerId", "-1" }, { "agree", "on" }, { "_csrf", token } }))
        if not r then
            return false, err, true
        end
        if not isRedirect(r.code) then
            return false, "cat_borrow", true
        elseif contains(r.location, "eborrow-success") then
            return true, nil, true
        elseif isBotCheck(r.location) then
            return false, "cat_bot_check", true
        elseif isCaptcha(r.location) then
            return false, "cat_captcha", true
        elseif not contains(r.location:lower(), "login") then
            return false, "cat_borrow", true
        end
        self.logged_in = false -- the session has expired: log in once more and try again
    end
    return false, "cat_bad_login", false
end

-- The record's page and the library's notice on it, or nil, error.
function Katalog:_dawinciRecord(work_id)
    if not self.logged_in then
        local ok, err = self:login()
        if not ok then
            return nil, err
        end
    end
    local r, err = self:_page(Dw.recordUrl(self.u, work_id))
    if not r then
        return nil, err
    end
    local notice = Dw.parseNotice(r.body)
    if not notice then
        return nil, "cat_borrow"
    end
    return r.body, notice
end

--- DaWinci: what the reader agrees with by borrowing the book, "" when the library says nothing; nil, error.
function Katalog:dawinciNotice(work_id)
    local html, notice = self:_dawinciRecord(work_id)
    if not html then
        return nil, notice
    end
    return notice
end

local function classifyLoan(r)
    if r.code ~= 200 then
        return "unknown", ""
    end
    return Dw.classifyLoan(r.body)
end

--- DaWinci: agreed is the notice the reader has confirmed, "cat_notice" when the library shows another one now.
--- Returns ok, error, posted, message. "cat_answer": the request was sent, but the answer does not say that the book is
--- lent (it may be). "cat_refused": it is not lent, message says why. "cat_terms": nothing is lent yet, the reader has
--- to agree with message first: acceptTerms.
function Katalog:borrowDawinci(work_id, agreed)
    self.terms = nil
    if self.system ~= "dawinci" then
        return false, "cat_borrow", false, ""
    end
    for _ = 1, 2 do
        local html, notice = self:_dawinciRecord(work_id)
        if not html then
            return false, notice, false, ""
        end
        if notice ~= agreed then
            return false, "cat_notice", false, ""
        end
        local r, err = self:_post(Dw.loanUrl(self.u), Dw.loanBody(html))
        if not r then
            return false, err, true, ""
        end
        local result, message = classifyLoan(r)
        local terms = result == "unknown" and r.code == 200 and Dw.parseTerms(r.body)
        if terms then -- the click has only opened the window
            self.terms = { work_id = work_id, record = html, terms = terms }
            return false, "cat_terms", false, terms.text
        elseif result == "ok" then
            return true, nil, true, message
        elseif result == "refused" then
            return false, "cat_refused", false, message
        elseif result == "unknown" then
            return false, "cat_answer", true, message
        end
        self.logged_in = false -- not logged in, so nothing was borrowed: log in once more and try again
    end
    return false, "cat_bad_login", false, ""
end

--- The reader agrees with the terms that borrowDawinci has just returned for the book: orders it, once. Returns as
--- borrowDawinci, plus "cat_session" when nothing was ordered and the reader has to start again.
function Katalog:acceptTerms(work_id)
    local open = self.terms
    self.terms = nil -- an agreement is good for one order
    if not self.logged_in or not open or open.work_id ~= work_id then
        return false, "cat_session", false, ""
    end
    local r, err = self:_post(Dw.loanUrl(self.u), Dw.agreeBody(open.record, open.terms))
    if not r then
        return false, err, false, ""
    end
    if r.code ~= 200 then
        return false, httpError(r.code), false, ""
    end
    local result, message
    if Dw.canSend(r.body, open.terms) then
        r, err = self:_post(Dw.loanUrl(self.u), Dw.sendBody(open.record, open.terms))
        if not r then
            return false, err, true, ""
        end
        result, message = classifyLoan(r)
    else
        result, message = classifyLoan(r)
        if result ~= "login" then
            result = "refused" -- not ordered, whatever it says
        end
    end
    if result == "ok" then
        return true, nil, true, message
    elseif result == "unknown" then
        return false, "cat_answer", true, message
    elseif result == "login" then
        self.logged_in = false
        return false, "cat_session", false, message
    end
    return false, "cat_refused", false, message
end

-- --- search ---------------------------------------------------------------------

local function totalOf(html)
    local info = html:match('class="pagination%-info"[^>]*>(.-)</div>')
    if not info then
        return nil
    end
    local text = Util.text(info)
    local num = text:match("celkom%s+(%d[%d%s%.,]*)") or text:match("celkem%s+(%d[%d%s%.,]*)")
        or text:match("of%s+(%d[%d%s%.,]*)")
    return num and tonumber((num:gsub("%D", ""))) or nil
end

local FIELDS = { Title = "title", Authors = "authors", Publish_info = "publish_info",
    Keywords = "keywords" }

-- The attributes are in single or double quotes, depending on the catalogue.
local function contents(segment)
    local items = {}
    for inner in segment:gmatch('showitem%-content[^>]*>(.-)</span>') do
        local t = Util.text(inner)
        if t ~= "" then
            items[#items + 1] = t
        end
    end
    return items
end

local function isAudio(work_type, keywords)
    local function audio(t)
        t = t:lower()
        return t:find("audio", 1, true) ~= nil and t:find("vizu", 1, true) == nil
    end
    if work_type ~= "" then
        return audio(work_type)
    end
    for _, k in ipairs(keywords) do
        if audio(k) then
            return true
        end
    end
    return false
end

local function parseRecord(block, tag, work_id)
    local r = { work_id = work_id, title = "", authors = {}, publish_info = "", keywords = {},
        work_type = "", ebook = false, audiobook = false, palm_id = nil, source = "" }
    local wt = block:match("<span[^>]*work%-type[^>]*>")
    if wt then
        r.work_type = Util.trim((Util.attr(wt, "data-original-title") or Util.attr(wt, "title")
            or ""):gsub("%-%s*$", ""))
    end
    local avail = block:match('<div[^>]*work%-availability[^>]*>')
    if avail then
        local title = Util.attr(avail, "data-original-title") or Util.attr(avail, "title") or ""
        r.source = Util.trim(title:match(":(.*)$") or "")
    end
    r.ebook = block:find('href="[^"]*/eborrow/') ~= nil
    local palm = block:match("palmknihy%.cz/kniha/(%d+)")
    r.palm_id = palm and tonumber(palm) or nil

    -- field segments: from <div class="Title|Authors|..."> to the next field
    local marks = {}
    for pos, class in block:gmatch('()<div[^>]*class="(%a[%w_]*)"') do
        if FIELDS[class] then
            marks[#marks + 1] = { pos = pos, name = FIELDS[class] }
        end
    end
    local avail_pos = block:find("work%-availability")
    for i, m in ipairs(marks) do
        local stop = marks[i + 1] and marks[i + 1].pos or (avail_pos or #block + 1)
        if avail_pos and avail_pos < m.pos then
            stop = #block + 1
        end
        local segment = block:sub(m.pos, stop - 1)
        if m.name == "title" then
            if r.title == "" then
                r.title = Util.text(segment)
            end
        elseif m.name == "publish_info" then
            r.publish_info = r.publish_info ~= "" and r.publish_info or (contents(segment)[1] or "")
        else
            for _, t in ipairs(contents(segment)) do
                local list = r[m.name]
                local dup = false
                for _, x in ipairs(list) do
                    dup = dup or x == t
                end
                if not dup then
                    list[#list + 1] = t
                end
            end
        end
    end
    r.audiobook = isAudio(r.work_type, r.keywords)
    return r
end

--- Parse a search result page: { total = n, results = { ... } }
function Katalog.parseSearch(html)
    local starts = {}
    local pos = 1
    while true do
        local s, e = html:find('<div[^>]*data%-work%-id="%d+"[^>]*>', pos)
        if not s then
            break
        end
        local tag = html:sub(s, e)
        if Util.hasClass(tag, "result") then
            starts[#starts + 1] = { s = s, tag = tag, id = tonumber(Util.attr(tag, "data-work-id")) }
        end
        pos = e + 1
    end
    local results = {}
    for i, st in ipairs(starts) do
        local stop = starts[i + 1] and starts[i + 1].s - 1 or #html
        results[#results + 1] = parseRecord(html:sub(st.s, stop), st.tag, st.id)
    end
    return { total = totalOf(html) or #results, results = results }
end

-- --- number of loans ------------------------------------------------------------

--- The limit written on the e-loan page of any e-book ("maximálne 10 dokumentov"), nil when it is not there.
function Katalog.parseLoanLimit(html)
    local text = Util.text(html):lower()
    local pos = text:find("maxim", 1, true)
    while pos do
        local number = text:sub(pos, pos + 59):find("%d")
        if number then
            return tonumber(text:match("^%d+", pos + number - 1))
        end
        pos = text:find("maxim", pos + 1, true)
    end
    return nil
end

--- Active e-loans on the account page: their number and records, nil when the page does not say for certain.
function Katalog.parseActiveEloans(html)
    -- the list is only on a page of a logged-in reader (a link to it, no login form) ...
    if not contains(html, "profile/borrowings/eborrowings") or contains(html, "login-form")
        or contains(html, 'name="password"') then
        return nil
    end
    -- ... and it says how many loans it has, or that it has none
    local total = totalOf(html)
    if not total then
        local low = html:lower()
        local empty = contains(low, "žiadne záznamy") or contains(low, "žádné záznamy") or contains(low, "no records")
        return empty and 0 or nil, {}
    end
    -- every loan is there twice: a small table for phones and a row of the wide one; the last cell of the small one is
    -- the state
    local active, rows, works = 0, 0, {}
    for _, block in ipairs(Util.blocks(html, '<table class=" table')) do
        local loan = block:match("^(.-)</table>")
        if loan then
            rows = rows + 1
            local state = Util.text(loan:match(".*<td[^>]*>(.*)$") or ""):lower()
            for _, word in ipairs({ "požičan", "vypůjčen", "borrowed" }) do
                if state:sub(1, #word) == word then
                    active = active + 1
                    works[#works + 1] = tonumber(loan:match("/detail/(%d+)"))
                end
            end
        end
    end
    if rows < total then -- an active one may be on another page
        return nil
    end
    return active, works
end

--- How many e-books the reader has from the library: { active, limit (nil when not known), works } or nil, error.
--- known_limit: from the list of libraries or found before.
function Katalog:loanQuota(known_limit)
    self.hurry = true -- the loans wait for this: a slow catalogue must not hold them up long
    local quota, err = self:_loanQuota(known_limit)
    self.hurry = false
    return quota, err
end

function Katalog:_loanQuota(known_limit)
    local dawinci = self.system == "dawinci"
    local active, works
    for _ = 1, 2 do
        if not self.logged_in then
            local ok, err = self:login()
            if not ok then
                return nil, err
            end
        end
        local r, err = self:_page(dawinci and Dw.accountUrl(self.u)
            or self.u.text .. "/profile/borrowings/eborrowings?s=timeStart&sd=DESC&pageSize=100")
        if not r then
            return nil, err
        end
        if dawinci then
            active, works = Dw.parseEloans(r.body), {}
        else
            active, works = Katalog.parseActiveEloans(r.body)
        end
        if active or dawinci and not Dw.isLoginPage(r.body) then
            break
        end
        self.logged_in = false -- probably the login page: the session has expired
    end
    if not active then
        return nil, "cat_quota"
    end
    if not known_limit and not dawinci then
        local r = self:_page(Katalog.searchUrl(self.u, "*", 1))
        for _, w in ipairs(r and Katalog.parseSearch(r.body).results or {}) do
            if w.ebook then
                r = self:_page(self.u.text .. "/eborrow/" .. string.format("%d", w.work_id))
                known_limit = r and Katalog.parseLoanLimit(r.body)
                break
            end
        end
    end
    return { active = active, limit = known_limit, works = works }
end

-- Catalogue "area" holding only e-books where it is known, otherwise all.
local function ebookArea(u)
    return u.text == "https://katalog.tsk.sk/library/vkmr" and 701 or -1
end

function Katalog.searchUrl(u, query, page)
    return string.format("%s/search?field=0&q=%s&area=%d&allsrc=on&pageSize=%d&page=%d", u.text, Util.urlencode(query),
        ebookArea(u), PAGE_SIZE, page)
end

-- Keeps the e-books that can be borrowed. With one page total counts what is shown, otherwise it is the catalogue's
-- count of all records. longest: records that decide the number of pages, when it is not total.
local function filterBorrowable(found, query, page)
    local r = { query = query, page = page, first = page, last = page, results = {} }
    for _, w in ipairs(found.results) do
        if w.ebook and not w.audiobook then
            r.results[#r.results + 1] = w
        end
    end
    r.pages = math.max(1, math.ceil((found.longest or found.total) / PAGE_SIZE))
    r.total = r.pages == 1 and #r.results or found.total
    return r
end

function Katalog:_searchDawinci(query, page)
    local found = {}
    for _, form in ipairs(Dw.searchBodies(self.u, query)) do
        -- the answers to the page size and the page only redraw the web page: the list is read with a GET
        local posts = { { Dw.formUrl(self.u), form }, { Dw.listUrl(self.u), Dw.pageSizeBody(PAGE_SIZE) } }
        if page > 1 then
            posts[3] = { Dw.listUrl(self.u), Dw.pageBody(page, PAGE_SIZE) }
        end
        local answer = "found"
        for i, post in ipairs(posts) do
            if answer == "found" then
                local r, err = self:_post(post[1], post[2])
                if not r then
                    return nil, err
                end
                if r.code ~= 200 then
                    return nil, httpError(r.code)
                end
                if i == 1 then
                    answer = Dw.classifySearch(r.body)
                end
            end
        end
        if answer == "found" then
            local r, err = self:_page(Dw.listUrl(self.u))
            if not r then
                return nil, err
            end
            local list = Dw.parse(r.body)
            found[#found + 1] = list
            answer = list and answer
        end
        if not answer then
            return nil, "Katalog: unexpected answer"
        end
    end
    return filterBorrowable(Dw.merge(found, page, PAGE_SIZE), query, page)
end

function Katalog:_searchArl(query, page, step)
    local start, skipped, set = page, 0, nil
    local url, shown = Arl.searchUrl(self.u, query, PAGE_SIZE), 1 -- the search itself always answers with page 1
    while true do
        local r, err = self:_page(url)
        if not r then
            return nil, err
        end
        local found = Arl.parse(r.body)
        if not found then
            return nil, "Katalog: unexpected answer"
        end
        set = set or Arl.parseSet(r.body)
        local out = filterBorrowable(found, query, shown)
        if shown == page or not set or page > out.pages then
            out.first, out.last = math.min(start, shown), math.max(start, shown)
            local more = step < 0 and page > 1 or step > 0 and page < out.pages
            if #out.results > 0 or not more or not set or skipped >= MAX_SKIPPED_PAGES then
                return out
            end
            page, skipped = page + step, skipped + 1
        end
        shown, url = page, Arl.pageUrl(self.u, set, page)
    end
end

--- Search e-books, without a login. Pages without e-books are passed over in the direction of step (1 or -1).
--- Returns { query, page, pages, total, first, last, results } (first to last: the pages read) or nil, error.
function Katalog:search(query, page, step)
    page, step = page or 1, step or 1
    if self.system == "dawinci" then
        return self:_searchDawinci(query, page)
    elseif self.system == "arl" then
        return self:_searchArl(query, page, step)
    elseif self.system == "portal" then
        local r, err = self:_page(Portal.searchUrl(self.u, query, page, PAGE_SIZE))
        if not r then
            return nil, err
        end
        local found = Portal.parse(r.body)
        if not found then
            return nil, "Katalog: unexpected answer"
        end
        return filterBorrowable(found, query, page)
    end
    local start = page
    for skipped = 0, MAX_SKIPPED_PAGES do
        local r, err = self:_page(Katalog.searchUrl(self.u, query, page))
        if not r then
            return nil, err
        end
        local out = filterBorrowable(Katalog.parseSearch(r.body), query, page)
        out.first, out.last = math.min(start, page), math.max(start, page)
        local more = step < 0 and page > 1 or step > 0 and page < out.pages
        if #out.results > 0 or not more or skipped == MAX_SKIPPED_PAGES then
            return out
        end
        page = page + step
    end
end

--- Palmknihy number of a record that DaWinci shows only on the record's own page; nil, error.
function Katalog:palmId(work)
    if work.palm_id or self.system ~= "dawinci" then
        return work.palm_id
    end
    local r, err = self:_page(Dw.recordUrl(self.u, work.work_id))
    if not r then
        return nil, err
    end
    return Dw.parsePalmId(r.body)
end

--- Web page where the reader borrows the book when the plugin cannot (ARL, Knihovny.cz).
function Katalog:loanPage(work)
    if self.system == "portal" then
        return Portal.recordUrl(self.u, work.palm_id)
    end
    return Arl.loanUrl(self.u, work.work_id)
end

return Katalog
