-- The screens of the plugin over stand-ins for KOReader: what the reader taps and what is sent to the network.
local t = require("helper")
local eq, ok = t.eq, t.ok

local shown = {} -- widgets on the screen, the last one on top
local opened -- address opened in the browser
local can_open = false
local saved -- the settings file
local online = true
local tasks = {} -- what UIManager runs later
local dir = os.getenv("TEMP") or os.getenv("TMPDIR") or "/tmp"
local read_book -- file opened in the reader

local function widget(kind)
    return { new = function(_, o)
        o.kind = kind
        o.switchItemTable = function(w, title, items) w.title, w.item_table = title, items end
        o.getInputText = function(w) return w.input end
        o.onShowKeyboard = function() end
        return o
    end }
end
local UIManager = {}
function UIManager:show(w) shown[#shown + 1] = w end
function UIManager:close(w)
    for i, x in ipairs(shown) do
        if x == w then
            table.remove(shown, i)
            if w.dismiss_callback then w.dismiss_callback() end
            return
        end
    end
end
function UIManager:isWidgetShown(w)
    for _, x in ipairs(shown) do
        if x == w then return true end
    end
    return false
end
function UIManager:forceRePaint() end
function UIManager:scheduleIn(_, fn) tasks[#tasks + 1] = fn end

local stubs = {
    ["ui/uimanager"] = UIManager,
    ["ui/widget/buttondialog"] = widget("buttons"), ["ui/widget/confirmbox"] = widget("confirm"),
    ["ui/widget/infomessage"] = widget("info"), ["ui/widget/inputdialog"] = widget("input"),
    ["ui/widget/menu"] = widget("menu"), ["ui/widget/textviewer"] = widget("viewer"),
    ["ui/widget/qrmessage"] = widget("qr"),
    ["ui/network/manager"] = { runWhenOnline = function(_, fn) if online then fn() end end,
        isConnected = function() return online end, isOnline = function() return online end },
    datastorage = { getSettingsDir = function() return "tests/none" end, getDataDir = function() return dir end },
    device = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end },
        model = "Kobo_x", canOpenLink = function() return can_open end, openLink = function(_, url) opened = url end },
    dispatcher = { registerAction = function() end },
    ["libs/libkoreader-lfs"] = { mkdir = function() end, attributes = function(path, what)
        local fh = path:find("neknihy", 1, true) == nil and io.open(path, "rb")
        if not fh then return nil end
        local size = fh:seek("end")
        fh:close()
        return what == "size" and size or "file"
    end },
    ["ui/widget/container/widgetcontainer"] = { extend = function(_, o) o.__index = o return o end },
    luasettings = { open = function()
        return { data = saved, readSetting = function(s, k) return s.data[k] end, flush = function() end,
            saveSetting = function(s, k, v) s.data[k] = v end, delSetting = function(s, k) s.data[k] = nil end }
    end },
}
stubs["ffi/util"] = { sleep = function() end }
stubs["apps/reader/readerui"] = { showReader = function(_, path) read_book = path end }
stubs["ui/renderimage"] = { renderImageData = function(_, data) return data:sub(1, 2) == "\255\216" and {} or nil end }
stubs["ui/widget/imageviewer"] = widget("image")
stubs.version = { getCurrentRevision = function() return "v2026.10" end }
for name, stub in pairs(stubs) do
    package.loaded[name] = stub
end
_G.G_reader_settings = { readSetting = function() end, isTrue = function() return false end }

local Plugin = dofile("main.lua")
local L = require("nk_i18n").T
local State = require("nk_stav")

local function start(settings)
    saved, shown, tasks, online = settings, {}, {}, true
    State.quota, State.pending, State.pages, State.loans_known, State.synced, State.resume = nil, {}, {}, false, false, nil
    require("nk_palmknihy").forgetSession()
    local p = setmetatable({ path = ".", ui = { menu = { registerToMainMenu = function() end } } }, Plugin)
    p:init()
    return p
end
local function top() return shown[#shown] or {} end
local function item(items, text)
    for _, i in ipairs(items) do
        if (i.text or i.text_func()):find(text, 1, true) then return i end
    end
    error("no item " .. text)
end
local function tap(i)
    if i.callback then i.callback(nil) end
end
local function button(text)
    local w = top()
    for _, row in ipairs(w.buttons or w.buttons_table or {}) do
        for _, b in ipairs(row) do
            if b.text == text then return b.callback() end
        end
    end
    error("no button " .. text .. " in " .. tostring(w.kind))
end
local function write(text) -- the input dialog on top
    eq(top().kind, "input", "asks for a text: " .. text)
    top().input = text
    local ok_button = top().buttons[1][2]
    ok_button.callback()
end
local function runTasks()
    local now = tasks
    tasks = {}
    for _, fn in ipairs(now) do fn() end
end
local function detail(menu, i) -- a book from a list, offline: without its description
    online = false
    menu.item_table[i].callback()
    online = true
    eq(top().kind, "viewer", "detail of a book")
end
local function confirm() -- KOReader closes the box and then runs the callback
    local w = top()
    eq(w.kind, "confirm", "asks for a confirmation")
    UIManager:close(w)
    w.ok_callback()
end
local function row(menu, i) -- a tap in a list, as Menu:onMenuSelect does it
    menu.item_table[i].callback()
    if menu.close_callback then menu.close_callback() end
end

-- settings of version 0.3.0 are kept
local p = start({ email = "me@x.sk", password = "palm", library = "hnkpd", cat_pass = "tajne" })
eq(p:library().url, "https://katalog.tsk.sk/library/hnkpd", "0.3.0 library")
eq(p:library().password, "tajne", "0.3.0 password")
ok(saved.cat_pass == nil and saved.library == nil, "old settings are removed")
ok(p:hasCatLogin(), "0.3.0 login works")
ok(start({ email = "me@x.sk" }):library().url == nil, "a new reader has no library")
p:openSearch()

p = start({ email = "me@x.sk", password = "palm" })
p:openSearch()
eq(top().text, L("no_cat_url"), "no library yet")
UIManager:close(top())

-- choosing by the town: Prešov (DaWinci) asks for the card and the password
local settings = item(p:menuItems(), L("settings")).sub_item_table_func()
local library = item(settings, L("library") .. ":")
tap(item(library.sub_item_table_func(), L("cat_find")))
write("presov")
eq(top().kind, "menu", "found libraries")
local index
for i, x in ipairs(top().item_table) do
    index = x.text:find("Prešov", 1, true) and not index and i or index
end
row(top(), index)
eq(p:library().system, "dawinci", "DaWinci")
write("12345")
write("karta")
eq(p:library().card .. p:library().password, "12345karta", "card and password")
eq(#shown, 0, "nothing is left on the screen")
local presov = p:library().url
item(settings, L("cat_card") .. ": 12345")
ok(item(settings, L("cat_card") .. ": 12345").enabled_func(), "card can be changed")

-- borrowing: the price first, then the loan
local function recordPage(notice)
    return '<a id="anRecordEbooks" onclick="javascript:createCustomAlertPosCallFnc(&#39;anRecordEbooks&#39;,&#39;'
        .. notice .. '&#39;,&#39;imgRecordEbooksClickAjax&#39;);">x</a><input name="fc" value="1" />'
end
local LOGIN = '<input name="editPassword" /><input name="fc" value="2" />'
local n = t.net()
n.page('window.location.assign("?fn=resultform")')
n.page("")
n.page(t.read("tests/fixtures/katalog-dawinci-presov.html"))
p:openSearch()
write("remarque")
local results = top()
eq(results.kind .. #results.item_table, "menu2", "results")
n.page(LOGIN)
n.page("ok")
n.page(recordPage("Poplatok 1,50 €"))
detail(results, 1)
button(L("borrow"))
eq(top().kind, "viewer", "asks before borrowing")
ok(top().text:find("Poplatok 1,50 €", 1, true), "shows the price")
eq(n.count("POST", "recview"), 0, "nothing is borrowed yet")
button(L("cancel"))
eq(n.count("POST", "recview"), 0, "cancelled")
eq(top(), p.detail, "back in the detail")
n.page(recordPage("Poplatok 1,50 €"))
button(L("borrow"))
n.page(recordPage("Poplatok 1,50 €"))
n.page("$('#w').replaceWith('<p>E-kniha bola úspešne požičaná.</p>');")
button(L("borrow"))
ok(top().text:find(L("loan_waiting"), 1, true), "borrowed, waiting for it")
eq(n.count("POST", "recview"), 1, "once")
UIManager:close(top()) -- a tap stops the waiting
eq(top(), results, "back in the results")
ok(results.item_table[1].mandatory:find(L("borrowed_mark"), 1, true), "marked")
runTasks()
eq(n.count("POST", "users/login") + n.count("GET", "rents"), 0, "and it has really stopped")
detail(results, 2)
n.page(recordPage("A"))
button(L("borrow"))
n.page(recordPage("A"))
n.fail("timeout")
button(L("borrow"))
eq(top().text, L("borrow_unknown"), "cut off: the reader learns that the loan may exist")
UIManager:close(top())
p:closeDetail()

-- a new search replaces the results, also after a book was tapped
n.page('window.location.assign("?fn=resultform")')
n.page("")
n.page(t.read("tests/fixtures/katalog-dawinci-presov.html"))
p:runSearch("remarque", 1)
eq(#shown, 1, "one list of results")
UIManager:close(top())

-- a region: Tritius asks for the password only; the login of Prešov is put aside
n = t.net()
library = item(p:settingsItems(), L("library") .. ":")
local mine = library.sub_item_table_func()
eq(#mine, 2, "my library and adding another one")
local regions = item(mine[2].sub_item_table_func(), L("cat_czech")).sub_item_table_func()
tap(regions[1].sub_item_table_func()[1])
local czech = p:library().url
if top().kind == "input" then
    eq(top().text_type, "password", "only the password")
    button(L("cancel"))
end
ok(czech ~= presov and p:library().password == nil, "no password of another library")
eq(#n.calls, 0, "choosing sends nothing")

-- my libraries: back to Prešov
local own = item(p:menuItems(), L("my_libraries")).sub_item_table_func()
for _, i in ipairs(own) do
    if i.library_url == presov then
        tap(i)
    end
end
eq(p:library().url .. p:library().password, presov .. "karta", "switched back with the password")
eq(#shown, 0, "and nothing is asked")

-- ARL: searching, borrowing on the web
p:chooseLibrary("https://www.library.sk/arl-ruz", "arl")
eq(#shown, 0, "ARL needs no login")
n = t.net()
n.page(t.read("tests/fixtures/katalog-arl-ruzinov.html"))
p:openSearch()
eq(top().item_table[2].text, "remarque", "the last search")
top().item_table[1].callback()
write("mat")
results = top()
local book
for i, x in ipairs(results.item_table) do
    book = x.text:find("Pat a Mat", 1, true) and i or book
end
detail(results, book)
button(L("borrow"))
eq(top().kind, "buttons", "address of the book")
button(L("qr_code"))
eq(top().kind, "qr", "QR code")
ok(top().text:find("^https://www%.library%.sk/arl%-ruz/sk/ebook/%?idx="), "of the book")
eq(#n.calls, 1, "nothing was sent to borrow")
shown = {}

-- a library that a program cannot search: its web page
local captcha
for _, lib in ipairs(p:libraries().items) do
    captcha = lib.web_only and lib.system == "tritius" and lib or captcha
end
p:chooseLibrary(captcha.url, captcha.system, true)
eq(top().kind, "buttons", "web page of the library")
shown, can_open = {}, true
p:openSearch()
button(L("web_search"))
write("Kde je")
eq(opened, captcha.url .. "/search?field=0&q=Kde%20je&area=-1&src=-6", "search in the browser")
eq(#shown, 0, "closed")

-- a typed address
n = t.net()
n.page('<title>Tritius</title><input name="_csrf" value="x">')
p:editCatalogUrl()
write("kniznica.example.sk")
eq(p:library().url .. p:library().system, "https://kniznica.example.sktritius", "recognised")
button(L("cancel"))
n.page("<html>e-shop</html>")
p:editCatalogUrl()
write("obchod.example.sk")
eq(top().text, L("cat_unknown_system"), "unknown system")
eq(p:library().url, "https://kniznica.example.sk", "kept until the reader confirms")
UIManager:close(top())
p:editCatalogUrl()
write("nezmysel")
eq(top().text, L("bad_cat_url"), "not an address")
UIManager:close(top())

-- removing a library with its login
own = p:myLibraryItems()
for _, i in ipairs(own) do
    if i.library_url == presov then
        i.hold_callback({ item_table = own, updateItems = function() end })
    end
end
confirm()
for _, lib in ipairs(p:library().saved) do
    ok(lib.url ~= presov, "removed")
end
for _, i in ipairs(own) do
    ok(i.library_url ~= presov, "also from the open menu")
end

-- --- a loan from the library to the reader ------------------------------------------
local TSK = "https://katalog.tsk.sk/library/vkmr"
local HOME = "<meta name='_csrf' content='T'>"
local function settingsOf(more)
    local x = { email = "me@x.sk", password = "palm", dir = dir, catalog = { url = TSK, system = "tritius", password = "x" } }
    for k, v in pairs(more or {}) do x[k] = v end
    return x
end
local function rents(...)
    local list = {}
    for _, r in ipairs({ ... }) do
        list[#list + 1] = string.format('{"palm_id":%d,"title":"%s","end_time":"%s","files":[{"mime":"application/pdf","size":2097152}]}',
            r[1], r[2], os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() + r[3] * 86400))
    end
    return '{"results":[' .. table.concat(list, ",") .. "]}"
end
local function file(name) return '{"status":true,"file":"https://x/y?filename=' .. name .. '"}' end
local PDF = { ["content-type"] = "application/pdf" }
local function book(name) return dir .. "/" .. name .. ".pdf" end

p = start(settingsOf())
n = t.net()
n.page(t.read("tests/fixtures/katalog-tsk-search.html"))
p:searchDialog()
write("x")
results = p.results_menu
local title = results.item_table[1].text
n.page('<script type="application/ld+json">{"description":"O knihe."}</script><li data-cy="detail-formats"><ul><li>epub</li></ul>')
results.item_table[1].callback()
ok(top().text:find("O knihe.", 1, true) and top().text:find("EPUB", 1, true), "description and format")
n.page("\255\216\255\224")
button(L("cover"))
eq(top().kind, "image", "cover")
UIManager:close(top())
n.page("<html>", 404)
button(L("cover"))
eq(top().text, L("cover_none"), "no cover")
UIManager:close(top())
button(L("later_add"))
eq(#p:laterBooks(), 1, "kept for later")
item(p:menuItems(), L("for_later") .. " (1)").callback()
local calls = #n.calls
p.later_menu.item_table[1].callback()
eq(#n.calls, calls, "the description is not asked for again")
button(L("borrow"))
n.page(HOME) n.redirect(TSK .. "/") n.page(HOME) n.redirect(TSK .. "/eborrow-success")
State.quota = { active = 1, limit = 10, works = {} }
confirm()
eq(p:quotaText(), L("quota_borrowed", 2, 10), "one more is borrowed")
eq(#p:laterBooks(), 0, "a borrowed book leaves the list for later")
eq(top().kind, "info", "waiting")
n.page('{"token":"T"}') n.page(rents({ 1, "Iná", 5 }))
runTasks()
eq(top().kind, "info", "not there yet")
n.fail("timeout")
runTasks()
n.page(rents({ 1, "Iná", 5 }, { 2, title, 31 })) n.page('{"status":false}')
runTasks()
eq(top().kind, "info", "Palmknihy is still preparing the file")
n.page(rents({ 1, "Iná", 5 }, { 2, title, 31 })) n.page(file("nk-test-a")) n.page("%PDF", 200, PDF)
runTasks()
eq(top().kind, "confirm", "downloaded")
ok(top().text:find("PDF", 1, true), "its format")
eq(#tasks, 0, "the waiting is over")
confirm()
eq(read_book, book("nk-test-a"), "opened")
eq(#shown, 0, "nothing is left on the screen")
p.results_menu = nil
p:showResults(p.results)
p.results_menu.item_table[1].callback()
button(L("open"))
eq(n.count("POST", "request-eborrow"), 1, "borrowed once")
local kept = saved.books

-- --- loans --------------------------------------------------------------------------
-- offline: the stored list
p = start(settingsOf({ books = kept, loans_updated = os.time() }))
n, online = t.net(), false
p:openLoans()
eq(#n.calls, 0, "nothing is asked offline")
local loans = p.loans_menu
ok(item(loans.item_table, "✓ " .. title), "the downloaded one")
eq(loans.item_table[2].text, L("download_all") .. " (1)", "one to download")
online = true
-- a connection lost in the middle: once more, then it waits for the network
n.page('{"token":"T"}') n.page(file("nk-test-b")) n.fail("closed")
n.page(file("nk-test-b"))
local transport = require("nk_http").transport
require("nk_http").transport = function(r)
    if #n.answers == 0 then online = false end
    return transport(r)
end
loans.item_table[2].callback()
eq(top().kind, "confirm", "the rest waits")
ok(top().text:find("closed", 1, true) == nil, "no technical words")
online = true
n.page(file("nk-test-b")) n.page("%PDF", 200, PDF)
p:onNetworkConnected()
runTasks()
eq(top().text:sub(1, #L("downloaded_n", 1)), L("downloaded_n", 1), "it has gone on by itself")
eq(p:fileExists(kept["1"]), true, "saved")
UIManager:close(top())
eq(top(), p.loans_menu, "back in the list")
eq(State.resume, nil, "nothing is left")
require("nk_http").transport = transport

-- deleting hides the loan, it can be downloaded again
item(p.loans_menu.item_table, title).callback()
button(L("delete_file"))
confirm()
ok(not io.open(book("nk-test-a")), "file deleted")
ok(item(p.loans_menu.item_table, L("deleted_again", 1)), "offered again")
n.page(rents({ 1, "Iná", 5 }, { 2, title, 31 }))
n.page(HOME) n.redirect(TSK .. "/")
n.page(t.read("tests/fixtures/katalog-tsk-eborrowings.html"))
n.page(t.read("tests/fixtures/katalog-tsk-search.html")) n.page(t.read("tests/fixtures/katalog-tsk-eborrow.html"))
p:downloadNew()
eq(top().text, L("nothing_new_deleted", 1), "nothing new")
eq(saved.cat_limit.limit, 10, "the limit is remembered")
ok(item(p:menuItems(), L("quota_borrowed", 1, 10)), "borrowed 1 of 10")
UIManager:close(top())
UIManager:close(p.loans_menu)

-- a wrong password stops the download, other errors do not
n = t.net()
require("nk_palmknihy").forgetSession()
n.page("", 401)
p:downloadBooks({ kept["2"] })
eq(top().text, L("bad_login"), "wrong password")
UIManager:close(top())
n.page('{"token":"T"}') n.page('{"status":false}') n.page(file("nk-test-a")) n.page("%PDF", 200, PDF)
p:downloadBooks({ kept["1"], kept["2"] })
ok(top().text:find(L("downloaded_n", 1), 1, true) and top().text:find(L("pending"), 1, true), "one of two")
shown = {}

-- a short cut: the same book is tried again by itself
n = t.net()
kept["2"].filename = ""
n.fail("closed") n.fail("closed") n.page(file("nk-test-a")) n.page("%PDF", 200, PDF)
p:downloadBooks({ kept["2"] })
eq(top().text:sub(1, #L("downloaded_n", 1)), L("downloaded_n", 1), "tried again without asking")
ok(p:fileExists(kept["2"]), "and it is there")
shown = {}

-- ending soon and ended
kept["1"].end_time = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() + 86400)
ok(p:menuItems()[1].text:find("Iná", 1, true), "ends soon")
kept["1"].end_time = "2026-01-01T00:00:00Z"
p:showLoans()
item(p.loans_menu.item_table, "Iná").callback()
n = t.net()
n.page(t.read("tests/fixtures/katalog-tsk-empty.html"))
button(L("borrow_again"))
eq(top().text, L("no_results"), "not found")
confirm()
eq(top().input, "Iná", "the search can be edited")
button(L("cancel"))
p:cleanExpired()
eq(top().text, L("deleted_n", 1), "cleaned")
ok(not io.open(book("nk-test-b")), "file of the ended loan")
os.remove(book("nk-test-a"))
UIManager:close(top())

-- the download at the start
p = start(settingsOf({ books = {}, auto_download = true, update_checked = os.time(), libraries_checked = os.time() }))
n, online = t.net(), false
runTasks()
eq(#n.calls, 0, "offline: nothing")
online = true
p:onNetworkConnected()
p:onCloseWidget()
runTasks()
eq(#n.calls, 0, "a book was opened meanwhile: nothing")
p.closed = nil
p:onNetworkConnected()
n.page('{"token":"T"}') n.page('{"results":[]}') n.fail("timeout")
runTasks()
eq(n.count("GET", "rents"), 1, "when online")
eq(#shown, 0, "nothing new: silent")
p:onNetworkConnected()
eq(#tasks, 0, "only once")
p = start({ auto_download = true, update_checked = os.time(), libraries_checked = os.time() })
eq(#tasks, 0, "never without a login")

-- reporting a problem
p = start(settingsOf({ later = { { catalog = TSK, work_id = 1, title = "L" } }, search_history = { "tajne" } }))
p:reportBug()
button(L("qr_code"))
local url = top().text
ok(url:find("Kobo_x", 1, true) and url:find("v2026.10", 1, true), "reader and version")
ok(not url:find("me%40x", 1, true) and not url:find("tsk", 1, true) and #url < 1200, "nothing about the person")
shown = {}

-- forgetting the logins
p.settings.file = dir .. "/nk-test-settings.lua"
local old = io.open(p.settings.file .. ".old", "w")
old:write("palm")
old:close()
item(p:settingsItems(), L("logout")).callback()
ok(top().text:find("me@x.sk", 1, true) and top().text:find(L("later_logout"), 1, true), "asks first")
eq(saved.password, "palm", "nothing is forgotten yet")
confirm()
ok(not saved.email and not saved.password and not saved.later and not saved.search_history, "forgotten")
ok(saved.catalog.url == TSK and not saved.catalog.password and not saved.catalog.saved, "the library stays without a login")
ok(not io.open(p.settings.file .. ".old"), "also in the backup")
ok(not p:hasAnyLogin(), "no login")
require("nk_http").transport = nil

-- every text exists in the three languages and has the same placeholders
local source = t.read("nk_i18n.lua")
local texts, lang = {}, nil
for line in source:gmatch("[^\n]+") do
    lang = line:match("^    (%l%l) = {$") or lang
    local key, value = line:match('^        %[?"?([%w_]+)"?%]? = (".*"),$')
    if key and lang then
        texts[key] = texts[key] or {}
        texts[key][lang] = value:gsub("%%%%", ""):gsub("[^%%]*(%%?%a?)[^%%]*", "%1")
    end
end
for key, x in pairs(texts) do
    ok(x.en and x.cs and x.sk, "in three languages: " .. key)
    ok(x.en == x.cs and x.cs == x.sk, "the same placeholders: " .. key)
end
for _, file in ipairs({ "main.lua", "nk_ui_kniznice.lua", "nk_ui_hladanie.lua", "nk_ui_vypozicky.lua" }) do
    for key in t.read(file):gmatch('L%("([%w_]+)"') do
        ok(texts[key], "text exists: " .. key)
    end
end
