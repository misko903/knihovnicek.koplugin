-- Screens of the plugin for loans: the stored list, downloading, opening and deleting. They are methods of the plugin
-- object, added by main.lua.
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

local L = require("nk_i18n").T
local Libraries = require("nk_kniznice")
local Loans = require("nk_vypozicky")
local Palm = require("nk_palmknihy")
local State = require("nk_stav")
local Util = require("nk_util")

local EXPIRING_DAYS = 3
local FORMATS_TIME_S = 15 -- asking for the formats of new loans; the rest is asked next time
local LOAN_WAIT_S = 180   -- a new loan appears in Palmknihy about a minute after borrowing
local LOAN_PAUSE_S = 10
local RETRY_PAUSE_S = 3   -- before a lost download is tried again
local MAX_RECONNECTS = 2  -- tries in a row without a downloaded book

local M = {}

-- --- the stored loans ---------------------------------------------------------------

--- See nk_vypozicky.
function M:books()
    local books = self:get("books")
    if type(books) ~= "table" then
        books = {}
        self.settings:saveSetting("books", books)
    end
    return books
end

function M:saveBooks()
    self:set("books", self:books())
end

function M:downloadDir()
    local dir = self:get("dir")
    if not dir or dir == "" then
        local home = G_reader_settings:readSetting("home_dir") or DataStorage:getDataDir()
        dir = home:gsub("/$", "") .. "/Knihovnicek"
    end
    lfs.mkdir(dir)
    return dir
end

function M:filePath(book)
    if not book.filename or book.filename == "" then
        return nil
    end
    return (book.dir or self:downloadDir()) .. "/" .. book.filename
end

function M:fileExists(book)
    local path = self:filePath(book)
    return path ~= nil and lfs.attributes(path, "mode") == "file"
end

function M:isExpired(book)
    return Loans.isExpired(book, os.time())
end

function M:removeFile(book)
    if self:fileExists(book) then
        os.remove(self:filePath(book))
    end
    book.filename = ""
end

function M:visibleBooks()
    return Loans.visible(self:books(), os.time())
end

function M:booksToDownload()
    return Loans.toDownload(self:books(), os.time(), function(book) return self:fileExists(book) end)
end

local function refreshFileManager()
    local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
    if ok and FileManager and FileManager.instance then
        pcall(FileManager.instance.onRefresh, FileManager.instance)
    end
end

-- --- texts --------------------------------------------------------------------------

--- "EPUB 1,2 MB": of the file, or what Palmknihy says before the download.
function M:formatText(book)
    local format, size = book.formats, book.size
    if self:fileExists(book) then
        format, size = Loans.fileFormat(book.filename), lfs.attributes(self:filePath(book), "size")
    end
    return Util.trim((format or "") .. " " .. Loans.sizeText(tonumber(size), L("decimal_point")))
end

local function endText(book)
    local t = Util.parseTime(book.end_time)
    return t and os.date("%d.%m.%Y", t)
end

function M:statusText(book, short)
    local parts = {}
    local function add(text)
        if text and text ~= "" then
            parts[#parts + 1] = text
        end
    end
    if not short then
        add(L(self:fileExists(book) and "downloaded" or "not_downloaded"))
    end
    add(self:formatText(book))
    add(self:isExpired(book) and L("expired") or endText(book) and L("expires", endText(book)))
    return table.concat(parts, " · ")
end

--- "Ends 24.12.: Title" for the loans that end within a few days, "" when there are none.
function M:expiringText()
    local soon = Loans.expiring(self:books(), os.time(), EXPIRING_DAYS)
    if #soon == 0 then
        return ""
    end
    local day = os.date("%d.%m.", Util.parseTime(soon[1].end_time))
    if #soon == 1 then
        return L("expiring_one", day, soon[1].title or "?")
    end
    return L("expiring_more", day, #soon - 1, soon[1].title or "?")
end

-- --- refreshing the list ------------------------------------------------------------

--- Takes over the loans that Palmknihy has just listed.
function M:mergeRents(rents)
    local now, books = os.time(), self:books()
    Loans.merge(books, rents, now)
    State.loans_known = true
    for i = #State.pending, 1, -1 do
        local pending = State.pending[i]
        local rent = Loans.match(rents, pending, now)
        if rent then
            local book = books[tostring(rent.palm_id)]
            book.work_id, book.catalog = pending.work_id, pending.catalog
            book.formats = book.formats or pending.formats
            table.remove(State.pending, i)
        end
    end
    self.settings:saveSetting("loans_updated", now)
    self:saveBooks()
end

--- How many e-books the library lends to the reader now. Only nice to know: a failure does not matter.
function M:fetchQuota()
    local lib = self:library()
    if not Libraries.needsLogin(lib) or not self:hasCatLogin() then
        return
    end
    local known, found = self:libraries().by_url[lib.url], self:get("cat_limit", {})
    local limit = known and known.limit or found.url == lib.url and found.limit or nil
    local ok, quota = pcall(function() return self:katalogClient():loanQuota(limit) end)
    State.quota = ok and quota or nil
    if State.quota and State.quota.limit and lib.system ~= "dawinci" and State.quota.limit ~= limit then
        self:set("cat_limit", { url = lib.url, limit = State.quota.limit })
    end
end

-- Formats of new loans that do not say them, from the pages of the books.
function M:fetchFormats(rents)
    local stop = os.time() + FORMATS_TIME_S
    for _i, rent in ipairs(rents) do
        local book = self:books()[tostring(rent.palm_id)]
        if not rent.formats and not (book and (book.formats or self:fileExists(book)))
            and not Loans.isExpired(rent, os.time()) and os.time() < stop then
            local page, err = Palm.bookPage(rent.palm_id)
            if page then
                rent.formats = page.formats
            elseif Palm.isConnectionError(err) then
                return
            end
        end
    end
end

--- Fetches the loans from Palmknihy into the stored list, then calls done().
--- silent: started by itself; only a refused login is reported.
function M:fetchLoans(done, silent)
    self:work(L("loading"), function()
        local api = self:palm()
        local ok, err = api:login()
        if not ok then
            return nil, err
        end
        local rents
        rents, err = api:rents()
        if rents then
            self:fetchFormats(rents)
            self:fetchQuota()
        end
        return rents, err
    end, function(rents, err)
        if rents then
            self:mergeRents(rents)
            self:refreshLists()
            done()
        elseif not silent or err == "bad_login" then
            self:showMessage(self:errorText(err))
        end
    end)
end

-- --- the list -----------------------------------------------------------------------

function M:showLoans()
    local updated = self:get("loans_updated")
    local items = { { text = L("loans_refresh"),
        mandatory = updated and L("loans_updated", os.date("%d.%m.%Y %H:%M", updated)) or "",
        callback = function() self:refreshLoans() end } }
    local new = self:booksToDownload()
    if #new > 0 then
        items[#items + 1] = { text = L("download_all") .. " (" .. #new .. ")",
            callback = function() self:downloadBooks(new) end }
    end
    for _i, book in ipairs(self:visibleBooks()) do
        local text = (self:fileExists(book) and "✓ " or "") .. (book.title or "?")
        if book.authors and book.authors ~= "" then
            text = text .. " — " .. book.authors
        end
        items[#items + 1] = {
            text = text,
            mandatory = self:statusText(book, true),
            callback = function() self:bookDialog(book) end,
        }
    end
    local deleted = Loans.deleted(self:books(), os.time())
    if #deleted > 0 then
        items[#items + 1] = { text = L("deleted_again", #deleted),
            callback = function() self:downloadBooks(deleted) end }
    end
    if #items == 1 then
        items[2] = { text = L("no_loans"), select_enabled = false }
    end
    self.loans_menu = self:listMenu(self.loans_menu, self:withQuota(L("my_loans")), items, true)
end

function M:refreshLoans()
    if self:requireLogin() then
        self:fetchLoans(function() self:showLoans() end)
    end
end

--- The stored list at once, also offline; it is refreshed the first time when the reader is online already.
function M:openLoans()
    if not self:get("loans_updated") and #self:visibleBooks() == 0 then -- nothing to show yet
        self:refreshLoans()
        return
    end
    self:showLoans()
    if not State.loans_known and self:hasLogin() and self:isOnline() then
        self:fetchLoans(function() self:showLoans() end, true)
    end
end

function M:openBook(book)
    self:closeDetail()
    self:closeMenu(self.results_menu)
    self:closeMenu(self.later_menu)
    self:closeMenu(self.loans_menu)
    require("apps/reader/readerui"):showReader(self:filePath(book))
end

function M:bookDialog(book)
    local dialog
    local buttons = {}
    local function button(text, action)
        buttons[#buttons + 1] = { { text = text, callback = function()
            UIManager:close(dialog)
            action()
        end } }
    end
    local file = self:fileExists(book)
    if file then
        button(L("open"), function() self:openBook(book) end)
    elseif not self:isExpired(book) then
        button(L("download"), function() self:downloadBooks({ book }) end)
    end
    if self:isExpired(book) then
        button(L("borrow_again"), function()
            if self:canSearch() then
                self:runSearch(book.title or "", 1)
            end
        end)
    end
    button(L(file and "delete_file" or "remove_from_list"), function()
        UIManager:show(ConfirmBox:new{
            text = L(file and "confirm_delete" or "confirm_remove", book.title or "?"),
            ok_text = L(file and "delete_file" or "remove_from_list"),
            cancel_text = L("cancel"),
            ok_callback = function() self:deleteBook(book) end,
        })
    end)
    button(L("close"), function() end)
    local title = book.title or "?"
    if book.authors and book.authors ~= "" then
        title = title .. "\n" .. book.authors
    end
    dialog = ButtonDialog:new{ title = title .. "\n" .. self:statusText(book), buttons = buttons }
    UIManager:show(dialog)
end

--- Deletes the file and hides the loan; it can be downloaded again until it ends.
function M:deleteBook(book)
    self:removeFile(book)
    book.status = "deleted"
    self:saveBooks()
    refreshFileManager()
    self:showLoans()
end

--- Delete the files of expired loans and hide them.
--- silent: no message unless something was deleted.
function M:cleanExpired(silent)
    local removed, changed = 0, false
    for _key, book in pairs(self:books()) do
        if self:isExpired(book) and book.status ~= "deleted" then
            if self:fileExists(book) then
                removed = removed + 1
            end
            self:removeFile(book)
            book.status, changed = "deleted", true
        end
    end
    if changed then
        self:saveBooks()
        refreshFileManager()
    end
    if removed > 0 then
        self:showMessage(L("deleted_n", removed))
    elseif not silent then
        self:showMessage(L("nothing_expired"))
    end
end

--- Delete expired loans on its own when the file browser opens (not in the
--- reader, so the book that is open is never deleted under it).
function M:scheduleAutoClean()
    if self.ui.document or not self:get("auto_clean", false) then
        return
    end
    UIManager:scheduleIn(2, function()
        if not self.closed then
            self:cleanExpired(true)
        end
    end)
end

-- --- downloading --------------------------------------------------------------------

--- Downloads new loans by itself, once until KOReader is closed: in the file browser, when the reader is online. It
--- never switches Wi-Fi on; when it is off, the download waits for the connection (onNetworkConnected).
function M:scheduleAutoDownload()
    if State.synced or self.ui.document or not self:get("auto_download", false) or not self:hasLogin() then
        return
    end
    UIManager:scheduleIn(5, function()
        if self.closed or State.synced or not self:isOnline() then
            return
        end
        State.synced = true
        self:fetchLoans(function()
            local new = self:booksToDownload()
            if #new > 0 then
                self:downloadBooks(new)
            end
        end, true)
    end)
end

--- Event of KOReader.
function M:onNetworkConnected()
    if State.resume then
        UIManager:scheduleIn(1, function() self:resumeDownload() end)
    else
        self:scheduleAutoDownload()
    end
end

function M:downloadNew()
    if not self:requireLogin() then
        return
    end
    self:fetchLoans(function()
        local new = self:booksToDownload()
        local deleted = Loans.deleted(self:books(), os.time())
        if #new > 0 then
            self:downloadBooks(new)
        elseif #deleted > 0 then
            UIManager:show(ConfirmBox:new{
                text = L("nothing_new_deleted", #deleted),
                ok_text = L("download"),
                cancel_text = L("close"),
                ok_callback = function() self:downloadBooks(deleted) end,
            })
        else
            self:showMessage(L("nothing_new"))
        end
    end)
end

function M:markDownloaded(book, filename, dir)
    -- the list may have been refreshed meanwhile
    book = self:books()[tostring(book.palm_id)] or book
    book.filename, book.dir, book.status = filename, dir, "ok"
    self:saveBooks()
end

local function busy(text)
    local info = InfoMessage:new{ text = text, dismissable = false }
    UIManager:show(info)
    UIManager:forceRePaint()
    return info
end

-- One book, tried twice when the connection is lost. Returns the file name or nil, error.
local function downloadOne(api, book, dir, text)
    local filename, err
    for try = 1, 2 do
        local info = busy(text)
        local ok, a, b = pcall(function()
            if not api.token then
                local logged, lerr = api:login()
                if not logged then
                    return nil, lerr
                end
            end
            return api:download(book, dir)
        end)
        UIManager:close(info)
        filename, err = ok and a or nil, ok and b or not ok and tostring(a) or nil
        if filename or not Palm.isConnectionError(err) or try == 2 then
            break
        end
        info = busy(L("download_retry", book.title or "?"))
        require("ffi/util").sleep(RETRY_PAUSE_S)
        UIManager:close(info)
    end
    return filename, err
end

--- Downloads the loans one by one. After a lost connection it goes on with those that are still missing.
function M:downloadBooks(list)
    if not self:requireLogin() then
        return
    end
    State.resume = nil
    NetworkMgr:runWhenOnline(function()
        self:runBatch({ books = list, next = 1, files = {}, failed = {}, reconnects = 0 })
    end)
end

function M:runBatch(batch)
    local api, dir = self:palm(), self:downloadDir()
    while batch.next <= #batch.books do
        local book = batch.books[batch.next]
        local format = self:formatText(book)
        local title = (book.title or "?") .. (format ~= "" and " (" .. format .. ")" or "")
        local filename, err = downloadOne(api, book, dir, L("downloading", batch.next, #batch.books, title))
        if filename then
            self:markDownloaded(book, filename, dir)
            batch.files[#batch.files + 1], batch.last, batch.reconnects = filename, book, 0
        elseif err == "bad_login" then -- the others would be refused as well
            batch.login_error = err
            break
        elseif Palm.isConnectionError(err) then
            batch.reconnects = batch.reconnects + 1
            if batch.reconnects >= MAX_RECONNECTS or not self:isOnline() then
                self:downloadLost(batch)
                return
            end
            batch.next = batch.next - 1 -- the same book again
        else
            batch.failed[#batch.failed + 1] = (book.title or "?") .. ": " .. self:errorText(err)
        end
        batch.next = batch.next + 1
    end
    self:finishBatch(batch)
end

local function batchText(self, batch)
    local text = L("downloaded_n", #batch.files)
    local formats = #batch.files == 1 and self:formatText(batch.last) or Loans.formatCounts(batch.files)
    if formats ~= "" then
        text = text .. " (" .. formats .. ")"
    end
    if #batch.failed > 0 then
        text = text .. "\n" .. L("failed_n", #batch.failed, table.concat(batch.failed, "\n"))
    end
    return text
end

function M:afterBatch()
    refreshFileManager()
    if self.loans_menu and UIManager:isWidgetShown(self.loans_menu) then
        self:showLoans()
    end
end

function M:finishBatch(batch)
    self:afterBatch()
    if batch.login_error then
        self:showMessage(self:errorText(batch.login_error))
    else
        self:showMessage(batchText(self, batch))
    end
end

--- The network is gone: the rest is downloaded when it is back, or when the reader taps Continue.
function M:downloadLost(batch)
    self:afterBatch()
    local rest = {}
    for i = batch.next, #batch.books do
        rest[#rest + 1] = batch.books[i]
    end
    local resume = { books = rest }
    State.resume = resume
    resume.box = ConfirmBox:new{
        text = batchText(self, batch) .. "\n\n" .. L("download_lost", #rest),
        ok_text = L("continue"),
        cancel_text = L("cancel"),
        ok_callback = function() self:downloadBooks(rest) end,
        cancel_callback = function()
            if State.resume == resume then
                State.resume = nil
            end
        end,
    }
    UIManager:show(resume.box)
end

function M:resumeDownload()
    local resume = State.resume
    if not resume or self.closed then
        return
    end
    State.resume = nil
    self:closeMenu(resume.box)
    self:downloadBooks(resume.books)
end

-- --- a new loan ---------------------------------------------------------------------

--- Waits until Palmknihy lists the loan just made and downloads it. The loan is safe whatever happens here: it can be
--- downloaded later as any other. A tap on the message stops the waiting.
function M:awaitLoan(pending)
    if not self:requireLogin() then
        return
    end
    local stop = os.time() + LOAN_WAIT_S
    local cancelled, closing = false, false
    local info = InfoMessage:new{ text = L("loan_waiting") .. "\n\n" .. L("loan_wait_stop") }
    info.dismiss_callback = function()
        cancelled = not closing
    end
    local function finish(fn)
        closing = true
        UIManager:close(info)
        fn()
    end
    local function fail(err)
        finish(function() self:showMessage(self:errorText(err)) end)
    end
    local function poll()
        if cancelled then
            return
        end
        local api, dir = self:palm(), self:downloadDir()
        local called, filename, err, book = pcall(function()
            local ok, lerr = api:login()
            if not ok then
                return nil, lerr
            end
            local rents, rerr = api:rents()
            if not rents then
                return nil, rerr
            end
            self:mergeRents(rents)
            local loan = Loans.forWork(self:books(), pending.work_id, pending.catalog, nil, os.time())
            if not loan then
                return nil, "pending"
            end
            local name, derr = api:download(loan, dir)
            return name, derr, loan
        end)
        if not called then
            fail(filename)
        elseif filename then
            self:markDownloaded(book, filename, dir)
            finish(function()
                self:afterBatch()
                self:refreshLists()
                self:askOpen(book)
            end)
        elseif err ~= "pending" and not Palm.isConnectionError(err) and not tostring(err):match("^Palmknihy: ") then
            fail(err)
        elseif os.time() >= stop then
            finish(function() self:showMessage(L("borrow_not_yet")) end)
        else
            UIManager:scheduleIn(LOAN_PAUSE_S, poll)
        end
    end
    NetworkMgr:runWhenOnline(function()
        UIManager:show(info)
        UIManager:scheduleIn(1, poll) -- the message is drawn first
    end)
end

function M:askOpen(book)
    local format = self:formatText(book)
    UIManager:show(ConfirmBox:new{
        text = L("loan_ready", (book.title or "?") .. (format ~= "" and " (" .. format .. ")" or "")),
        ok_text = L("open"),
        cancel_text = L("later"),
        ok_callback = function() self:openBook(book) end,
    })
end

return M
