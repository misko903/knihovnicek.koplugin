-- Screens of the plugin for searching: the last searches, results, detail of a book, the list for later and borrowing.
-- They are methods of the plugin object, added by main.lua.
local ConfirmBox = require("ui/widget/confirmbox")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")

local L = require("nk_i18n").T
local Libraries = require("nk_kniznice")
local Loans = require("nk_vypozicky")
local Palm = require("nk_palmknihy")
local State = require("nk_stav")
local Util = require("nk_util")

local M = {}

-- --- searching ----------------------------------------------------------------------

--- Else says why: no library is chosen, or it has to be searched on the web.
function M:canSearch()
    local lib = self:library()
    if not lib.url then
        self:showMessage(L("no_cat_url"))
        return false
    elseif lib.web_only then
        self:showWebCatalog()
        return false
    end
    return true
end

--- The last searches (a tap repeats one, a long press edits it), or the question when there are none.
function M:openSearch()
    if not self:canSearch() then
        return
    end
    local history = self:get("search_history", {})
    if #history == 0 then
        self:searchDialog("")
        return
    end
    local menu
    local items = { { text = L("search_new"), callback = function()
        UIManager:close(menu)
        self:searchDialog("")
    end } }
    for _i, query in ipairs(history) do
        items[#items + 1] = { text = query, query = query, callback = function()
            UIManager:close(menu)
            self:runSearch(query, 1)
        end }
    end
    items[#items + 1] = { text = L("search_clear"), callback = function()
        UIManager:close(menu)
        self:set("search_history", {})
    end }
    menu = self:fullscreenMenu(L("search"), items)
    menu.onMenuHold = function(_menu, item)
        if item.query then
            UIManager:close(menu)
            self:searchDialog(item.query)
        end
        return true
    end
end

function M:searchDialog(text)
    self:askText(L("search_title"), text or "", false, function(query)
        if query ~= "" then
            self:runSearch(query, 1)
        end
    end, L("search_go"))
end

--- step: the direction in which pages without e-books are passed over.
function M:runSearch(query, page, step)
    if page == 1 then
        local history = self:get("search_history", {})
        Loans.remember(history, query)
        self:set("search_history", history)
    end
    self:work(L("searching"), function()
        return self:katalogClient():search(query, page, step)
    end, function(data, err)
        if not data then
            self:showMessage(self:catalogErrorText(err))
        elseif #data.results == 0 and data.first == 1 and data.last >= data.pages then
            UIManager:show(ConfirmBox:new{
                text = L("no_results"),
                ok_text = L("search_edit"),
                cancel_text = L("close"),
                ok_callback = function() self:searchDialog(query) end,
            })
        else
            self:showResults(data)
        end
    end)
end

--- "borrowed 1 of 10", "" when it is not known.
function M:quotaText()
    local q = State.quota
    if not q then
        return ""
    end
    return q.limit and L("quota_borrowed", q.active, q.limit) or L("quota_active", q.active)
end

function M:quotaQuestion()
    local q = State.quota
    if not q or not q.limit then
        return ""
    end
    return "\n" .. L("quota_left_q", math.max(0, q.limit - q.active), q.limit)
end

local function withNote(title, note)
    return note ~= "" and title .. " · " .. note or title
end

function M:withQuota(title)
    return withNote(title, self:quotaText())
end

local function pendingLoan(url, work_id)
    for i, p in ipairs(State.pending) do
        if p.work_id == work_id and p.catalog == url then
            return p, i
        end
    end
end

--- Is the book borrowed for certain? The title alone is not enough here.
function M:isBorrowed(book)
    local url = self:library().url
    if pendingLoan(url, book.work_id) or Loans.forWork(self:books(), book.work_id, url, nil, os.time()) then
        return true
    end
    for _i, id in ipairs(State.quota and State.quota.works or {}) do
        if id == book.work_id then
            return true
        end
    end
    return false
end

function M:workRow(book)
    local authors = Palm.joinAuthors(book.authors or {})
    if self:isBorrowed(book) then
        authors = authors ~= "" and L("borrowed_mark") .. " · " .. authors or L("borrowed_mark")
    end
    return {
        text = book.title ~= "" and book.title or "?",
        mandatory = authors,
        callback = function() self:openDetail(book) end,
    }
end

function M:showResults(data, keep_page)
    self.results = data
    local items = {}
    if data.first > 1 then
        items[#items + 1] = { text = L("prev_page"), callback = function()
            self:runSearch(data.query, data.first - 1, -1)
        end }
    end
    if #data.results == 0 then
        items[#items + 1] = { text = L("no_ebooks_page"), select_enabled = false }
    end
    for _i, book in ipairs(data.results) do
        items[#items + 1] = self:workRow(book)
    end
    if data.last < data.pages then
        items[#items + 1] = { text = L("next_page"), callback = function()
            self:runSearch(data.query, data.last + 1, 1)
        end }
    end
    self.results_menu = self:listMenu(self.results_menu, self:withQuota(L("results", data.total)), items, keep_page)
end

--- After a loan or a change of the list for later: the lists that are open show it.
function M:refreshLists()
    if self.results_menu and UIManager:isWidgetShown(self.results_menu) then
        self:showResults(self.results, true)
    end
    if self.later_menu and UIManager:isWidgetShown(self.later_menu) then
        self:showLater()
    end
end

-- --- for later ----------------------------------------------------------------------

--- Books of the chosen library kept for later.
function M:laterBooks()
    return Loans.laterOf(self:get("later", {}), self:library().url)
end

function M:showLater()
    local items = {}
    for _i, book in ipairs(self:laterBooks()) do
        items[#items + 1] = self:workRow(book)
    end
    if #items == 0 then
        self:closeMenu(self.later_menu)
        return
    end
    self.later_menu = self:listMenu(self.later_menu, L("for_later"), items, true)
end

function M:toggleLater(book)
    local later, url = self:get("later", {}), self:library().url
    if not Loans.laterRemove(later, url, book.work_id) and not Loans.laterAdd(later, url, book) then
        self:showMessage(L("later_full", Loans.LATER_MAX))
        return
    end
    self:set("later", later)
    self:refreshLists()
end

-- --- detail of a book ---------------------------------------------------------------

--- What Palmknihy says about the book, once for each book until KOReader is closed; nil, error.
function M:bookPage(book)
    local key = self:library().url .. " " .. book.work_id
    local page = State.pages[key]
    if page then
        return page
    end
    local palm_id, err = self:katalogClient():palmId(book)
    if palm_id then
        page, err = Palm.bookPage(palm_id)
        if page then
            page.palm_id = palm_id
        end
    elseif not err then
        page = { description = "" } -- no such book at Palmknihy
    end
    State.pages[key] = page
    return page, err
end

--- Shows the book; its description only when the reader is online, Wi-Fi is not switched on for it.
function M:openDetail(book)
    if State.pages[self:library().url .. " " .. book.work_id] or not self:isOnline() then
        self:showDetail(book)
        return
    end
    self:work(L("desc_loading"), function()
        return self:bookPage(book)
    end, function()
        self:showDetail(book)
    end)
end

function M:closeDetail()
    self:closeMenu(self.detail)
    self.detail = nil
end

function M:showDetail(book)
    local page = State.pages[self:library().url .. " " .. book.work_id]
    local lines = {}
    local function add(line)
        if line and line ~= "" then
            lines[#lines + 1] = line
        end
    end
    add(Palm.joinAuthors(book.authors or {}))
    add(book.publish_info)
    add(page and page.formats and L("format_line", page.formats))
    add("")
    local description = not page and L(self:isOnline() and "desc_none" or "desc_offline")
        or page.description ~= "" and page.description or L("desc_none")
    local text = table.concat(lines, "\n") .. "\n\n" .. description

    local later = Loans.laterHas(self:get("later", {}), self:library().url, book.work_id)
    local label, action = self:detailAction(book)
    local buttons = {
        {
            { text = L(later and "later_remove" or "later_add"), callback = function()
                self:closeDetail()
                self:toggleLater(book)
            end },
            { text = label, callback = action },
        },
        {
            { text = L("cover"), enabled = page ~= nil and page.palm_id ~= nil,
                callback = function() self:showCover(page.palm_id) end },
            { text = L("close"), callback = function() self:closeDetail() end },
        },
    }
    self:closeDetail()
    self.detail = TextViewer:new{
        title = book.title,
        title_multilines = true,
        text = Util.trim(text),
        text_type = "book_info",
        buttons_table = buttons,
    }
    UIManager:show(self.detail)
end

--- The main button of the detail: its text and what it does.
function M:detailAction(book)
    if not self:isBorrowed(book) then
        return L("borrow"), function() self:confirmBorrow(book) end
    end
    local url = self:library().url
    local pending = pendingLoan(url, book.work_id)
    if pending then
        return L("download"), function()
            self:closeDetail()
            self:awaitLoan(pending)
        end
    end
    local loan = Loans.forWork(self:books(), book.work_id, url, book.title, os.time())
    if not loan then -- a loan that the stored list does not have
        return L("my_loans"), function()
            self:closeDetail()
            self:refreshLoans()
        end
    elseif self:fileExists(loan) then
        return L("open"), function() self:openBook(loan) end
    end
    return L("download"), function()
        self:closeDetail()
        self:downloadBooks({ loan })
    end
end

function M:showCover(palm_id)
    self:work(L("loading_cover"), function()
        return Palm.cover(palm_id)
    end, function(data)
        local ok, picture = pcall(function()
            return data and require("ui/renderimage"):renderImageData(data, #data)
        end)
        if not ok or not picture then
            self:showMessage(L("cover_none"))
            return
        end
        UIManager:show(require("ui/widget/imageviewer"):new{
            image = picture,
            fullscreen = true,
            with_title_bar = false,
        })
    end)
end

-- --- borrowing ----------------------------------------------------------------------

function M:confirmBorrow(book)
    local lib = self:library()
    if Libraries.searchOnly(lib) then
        local url = self:katalogClient():loanPage(book)
        local text = L(lib.system == "portal" and "borrow_portal" or "borrow_on_web", url)
        if lib.system == "arl" and url ~= lib.url then
            text = text .. "\n" .. L("loan_link_beta")
        end
        self:showAddress(text, url)
    elseif not self:hasCatLogin() then
        self:showMessage(L(lib.system == "dawinci" and "no_card_login" or "no_cat_login"))
    elseif lib.system == "dawinci" then
        self:askDawinci(book)
    else
        UIManager:show(ConfirmBox:new{
            text = L("borrow_q", book.title) .. self:quotaQuestion(),
            ok_text = L("borrow"),
            cancel_text = L("cancel"),
            ok_callback = function()
                self:order(book, function(k) return k:borrow(book.work_id) end)
            end,
        })
    end
end

--- Sends a request for a loan; fn(client) -> ok, error, posted, message as Katalog:borrow and borrowDawinci.
function M:order(book, fn)
    self:work(L("borrowing"), function()
        local r = {}
        r.ok, r.err, r.posted, r.message = fn(self:katalogClient())
        return r
    end, function(r, err)
        if not r then
            -- the program itself failed in the middle: the request may have been sent
            self:showMessage(L("borrow_unknown") .. "\n(" .. tostring(err) .. ")")
        elseif r.ok then
            self:borrowed(book)
        elseif r.err == "cat_terms" then
            self:askTerms(book, r.message)
        elseif r.err == "cat_answer" or r.err == "cat_refused" then
            local result = L(r.err == "cat_refused" and "not_borrowed" or "borrow_unknown")
            self:showMessage((r.message or "") ~= "" and L("borrow_answer", r.message) .. "\n\n" .. result or result)
        elseif r.posted and tostring(r.err):match("^net: ") then
            self:showMessage(L("borrow_unknown"))
        else
            self:showMessage(self:catalogErrorText(r.err))
        end
    end)
end

--- A question whose text may be longer than the screen.
function M:askLong(title, text, ok_text, ok_callback)
    local viewer
    viewer = TextViewer:new{
        title = title,
        title_multilines = true,
        text = text,
        buttons_table = { {
            { text = L("cancel"), callback = function() UIManager:close(viewer) end },
            { text = ok_text, callback = function()
                UIManager:close(viewer)
                ok_callback()
            end },
        } },
    }
    UIManager:show(viewer)
end

--- DaWinci: shows what the library charges; the loan is made only as the reader agrees.
function M:askDawinci(book)
    self:work(L("loading"), function()
        return self:katalogClient():dawinciNotice(book.work_id)
    end, function(notice, err)
        if not notice then
            self:showMessage(self:catalogErrorText(err))
            return
        end
        local text = notice == "" and L("borrow_no_notice") or L("borrow_notice", notice)
        text = L("borrow_ask", book.title) .. "\n\n" .. text .. self:quotaQuestion()
        self:askLong(book.title, text, L("borrow"), function()
            self:order(book, function(k) return k:borrowDawinci(book.work_id, notice) end)
        end)
    end)
end

--- The library asks for an agreement with its terms before it lends the book.
function M:askTerms(book, terms)
    self:askLong(book.title, L("borrow_terms", terms), L("borrow_agree"), function()
        self:order(book, function(k) return k:acceptTerms(book.work_id) end)
    end)
end

--- The library has lent the book: it is marked and the plugin waits for it at Palmknihy.
function M:borrowed(book)
    local url = self:library().url
    if State.quota then
        State.quota.active = State.quota.active + 1
        table.insert(State.quota.works, book.work_id)
    end
    local later = self:get("later", {})
    if Loans.laterRemove(later, url, book.work_id) then
        self:set("later", later)
    end
    local page = State.pages[url .. " " .. book.work_id]
    local pending = { work_id = book.work_id, catalog = url, title = book.title, formats = page and page.formats,
        before = State.loans_known and Loans.endTimes(self:books()) or nil }
    table.insert(State.pending, pending)
    self:closeDetail()
    self:refreshLists()
    if self:hasLogin() then
        self:awaitLoan(pending)
    else
        self:showMessage(L("borrowed"))
    end
end

return M
