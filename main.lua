--[[
Knihovnicek for KOReader: borrow e-books from Czech and Slovak libraries that
lend through Palmknihy, download them to the reader and delete expired ones.
Standalone: it talks to Palmknihy and the library catalogue directly.
]]

local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")

local L = require("nk_i18n").T
local Palm = require("nk_palmknihy")
local State = require("nk_stav")
local Update = require("nk_update")
local Util = require("nk_util")

local Knihovnicek = WidgetContainer:extend{
    name = "knihovnicek",
    is_doc_only = false,
}

for _i, part in ipairs({ "nk_ui_kniznice", "nk_ui_hladanie", "nk_ui_vypozicky" }) do
    for name, method in pairs(require(part)) do
        Knihovnicek[name] = method
    end
end

-- --- settings and state -----------------------------------------------------

function Knihovnicek:init()
    local dir = DataStorage:getSettingsDir()
    local path = dir .. "/knihovnicek.lua"
    -- the plugin used to be called "neknihy": keep its settings and loans
    if not lfs.attributes(path, "mode") and lfs.attributes(dir .. "/neknihy.lua", "mode") then
        local old = LuaSettings:open(dir .. "/neknihy.lua")
        self.settings = LuaSettings:open(path)
        for key, value in pairs(old.data) do
            self.settings:saveSetting(key, value)
        end
        self.settings:flush()
    else
        self.settings = LuaSettings:open(path)
    end
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    self:scheduleUpdateCheck()
    self:scheduleAutoClean()
    self:scheduleAutoDownload()
end

function Knihovnicek:get(key, default)
    local value = self.settings:readSetting(key)
    if value == nil then
        return default
    end
    return value
end

function Knihovnicek:set(key, value)
    self.settings:saveSetting(key, value)
    self.settings:flush()
end

-- --- helpers ------------------------------------------------------------------

--- Text for an error of Palmknihy or GitHub.
function Knihovnicek:errorText(err)
    err = tostring(err)
    if err == "bad_login" or err == "pending" then
        return L(err)
    end
    local lost = err:match("^net: (.*)$") or err
    if lost == "wantread" or lost == "timeout" or lost == "sink timeout" then
        return L("timeout")
    elseif lost ~= err then
        return L("err_no_server")
    elseif err:match("^write: ") then
        return L("err_storage") .. "\n(" .. err:sub(8) .. ")"
    elseif err:match("^Palmknihy: ") then
        return L("err_server") .. "\n(" .. err:sub(12) .. ")"
    end
    return L("error", err)
end

function Knihovnicek:showMessage(text)
    UIManager:show(InfoMessage:new{ text = text })
end

--- Event of KOReader: a book is being opened or the reader closed. The next plugin object reads the settings again,
--- so what is still scheduled here must not write them.
function Knihovnicek:onCloseWidget()
    self.closed = true
end

--- Is the internet there now? Never switches Wi-Fi on.
function Knihovnicek:isOnline()
    return NetworkMgr:isConnected() and NetworkMgr:isOnline()
end

--- Run fn() (it returns result, error) with a "busy" message once the network
--- is up, then call done(result, error).
function Knihovnicek:work(message, fn, done)
    NetworkMgr:runWhenOnline(function()
        local info = InfoMessage:new{ text = message, dismissable = false }
        UIManager:show(info)
        UIManager:forceRePaint()
        local ok, result, err = pcall(fn)
        UIManager:close(info)
        if not ok then
            result, err = nil, tostring(result)
        end
        done(result, err)
    end)
end

function Knihovnicek:askText(title, value, is_password, callback, ok_text)
    local dialog
    dialog = InputDialog:new{
        title = title,
        input = value or "",
        text_type = is_password and "password" or nil,
        buttons = { {
            { text = L("cancel"), id = "close", callback = function()
                UIManager:close(dialog)
            end },
            { text = ok_text or L("save"), is_enter_default = true, callback = function()
                local text = Util.trim(dialog:getInputText())
                UIManager:close(dialog)
                callback(text)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Knihovnicek:palm()
    return Palm.new(self:get("email", ""), self:get("password", ""))
end

function Knihovnicek:hasLogin()
    return self:get("email", "") ~= "" and self:get("password", "") ~= ""
end

function Knihovnicek:requireLogin()
    if not self:hasLogin() then
        self:showMessage(L("no_login"))
        return false
    end
    return true
end

-- --- updates ------------------------------------------------------------------

local UPDATE_INTERVAL = 24 * 3600
local update_checked = false -- once per KOReader session

function Knihovnicek:pluginDir()
    if self.path then
        return self.path
    end
    return (debug.getinfo(1, "S").source:match("^@(.*)/main%.lua$")) or "."
end

--- Version of the files on disk (they change right after an update).
function Knihovnicek:installedVersion()
    local ok, meta = pcall(dofile, self:pluginDir() .. "/_meta.lua")
    return ok and type(meta) == "table" and meta.version or "0.0.0"
end

--- Once a day check for a newer release, which asks before installing, and for
--- a newer list of libraries. Only when already online, so it never wakes the
--- Wi-Fi.
function Knihovnicek:scheduleUpdateCheck()
    if update_checked or not self:get("auto_update", true) then
        return
    end
    update_checked = true
    local function due(key)
        return os.time() - self:get(key, 0) >= UPDATE_INTERVAL
    end
    if not due("update_checked") and not due("libraries_checked") then
        return
    end
    UIManager:scheduleIn(10, function()
        if not NetworkMgr:isConnected() then
            return
        end
        if due("libraries_checked") then
            self:refreshLibraries(true)
        end
        if due("update_checked") then
            self:checkUpdate(true)
        end
    end)
end

--- silent: no messages unless a newer version is found.
function Knihovnicek:checkUpdate(silent)
    local function fetch()
        local release, err = Update.latest()
        self:set("update_checked", os.time())
        return release, err
    end
    local function handle(release, err)
        if not release then
            if not silent then
                self:showMessage(self:errorText(err))
            end
            return
        end
        local current = self:installedVersion()
        if not Update.isNewer(release.version, current) then
            if not silent then
                self:showMessage(L("up_to_date", current))
            end
            return
        end
        if not release.url then
            if not silent then
                self:showMessage(L("update_no_file", release.version))
            end
            return
        end
        UIManager:show(ConfirmBox:new{
            text = L("update_available", release.version, current),
            ok_text = L("update_install"),
            cancel_text = L("later"),
            ok_callback = function()
                self:installUpdate(release)
            end,
        })
    end
    if silent then
        local ok, release, err = pcall(fetch)
        if ok then
            handle(release, err)
        end
    else
        self:work(L("update_checking"), fetch, handle)
    end
end

function Knihovnicek:installUpdate(release)
    self:work(L("update_installing"), function()
        return Update.install(release.url, self:pluginDir())
    end, function(ok, err)
        if not ok then
            self:showMessage(self:errorText(err))
            return
        end
        UIManager:show(ConfirmBox:new{
            text = L("update_done", release.version),
            ok_text = L("restart"),
            cancel_text = L("later"),
            ok_callback = function()
                UIManager:restartKOReader()
            end,
        })
    end)
end

-- --- menu ---------------------------------------------------------------------

--- Menu icons: Font Awesome glyphs from the Nerd Fonts symbols font that
--- KOReader ships as a fallback font.
local ICON = {
    loans = "\u{F02D}",    -- book
    download = "\u{F019}", -- download
    clean = "\u{F1F8}",    -- trash
    search = "\u{F002}",   -- magnifier
    settings = "\u{F013}", -- cog
    version = "\u{F021}",  -- refresh
    email = "\u{F0E0}",    -- envelope
    password = "\u{F084}", -- key
    library = "\u{F19C}",  -- institution
    cat_pass = "\u{F2C2}", -- id card
    folder = "\u{F07B}",   -- folder
    expiring = "\u{F017}", -- clock
    later = "\u{F02E}",    -- bookmark
    bug = "\u{F188}",      -- bug
    logout = "\u{F08B}",   -- sign out
}

local function withIcon(name, text)
    return ICON[name] .. "  " .. text
end

local function secret(value)
    return (value and value ~= "") and "●●●●" or L("unset")
end

function Knihovnicek:textSetting(key, label, is_password)
    return {
        text_func = function()
            local value = self:get(key, "")
            return withIcon(key, label) .. ": " .. (is_password and secret(value)
                or (value ~= "" and value or L("unset")))
        end,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            self:askText(label, is_password and "" or self:get(key, ""), is_password,
                function(text)
                    self:set(key, text)
                    self.katalog = nil
                    State.loans_known = false -- they may be of another account
                    if touchmenu_instance then
                        touchmenu_instance:updateItems()
                    end
                end)
        end,
    }
end

function Knihovnicek:settingsItems()
    local library, card, cat_password = self:librarySettings(withIcon)
    return {
        self:textSetting("email", L("email"), false),
        self:textSetting("password", L("password"), true),
        library,
        card,
        cat_password,
        {
            text_func = function()
                return withIcon("folder", L("folder")) .. ": " .. self:downloadDir()
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local PathChooser = require("ui/widget/pathchooser")
                UIManager:show(PathChooser:new{
                    title = L("folder"),
                    select_directory = true,
                    select_file = false,
                    path = self:downloadDir(),
                    onConfirm = function(path)
                        self:set("dir", path)
                        if touchmenu_instance then
                            touchmenu_instance:updateItems()
                        end
                    end,
                })
            end,
        },
        {
            text = L("auto_updates"),
            checked_func = function()
                return self:get("auto_update", true)
            end,
            callback = function()
                self:set("auto_update", not self:get("auto_update", true))
            end,
        },
        {
            text = L("auto_clean"),
            checked_func = function()
                return self:get("auto_clean", false)
            end,
            callback = function()
                self:set("auto_clean", not self:get("auto_clean", false))
            end,
        },
        {
            text = L("auto_download"),
            checked_func = function()
                return self:get("auto_download", false)
            end,
            callback = function()
                self:set("auto_download", not self:get("auto_download", false))
            end,
            separator = true,
        },
        {
            text = withIcon("bug", L("report_bug")),
            keep_menu_open = true,
            callback = function() self:reportBug() end,
        },
        {
            text = withIcon("logout", L("logout")),
            keep_menu_open = true,
            enabled_func = function() return self:hasAnyLogin() end,
            callback = function(touchmenu_instance)
                self:confirmLogout(touchmenu_instance)
            end,
        },
    }
end

--- The form for reporting a problem, filled in for a phone. Nothing is sent by the plugin.
function Knihovnicek:reportBug()
    local ok, version = pcall(function() return require("version"):getCurrentRevision() end)
    local body = L("bug_body", tostring(Device.model), ok and version or "?", self:installedVersion())
    self:showAddress(L("bug_text"), "https://github.com/misko903/knihovnicek.koplugin/issues/new?body="
        .. Util.urlencode(body))
end

function Knihovnicek:hasAnyLogin()
    local lib = self:library()
    return self:get("email", "") ~= "" or self:get("password", "") ~= "" or lib.card ~= nil or lib.password ~= nil
        or #(lib.saved or {}) > 0
end

function Knihovnicek:confirmLogout(touchmenu_instance)
    local text = L("confirm_logout", self:get("email", ""))
    if #self:get("later", {}) > 0 then
        text = text .. "\n" .. L("later_logout")
    end
    UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = L("forget"),
        cancel_text = L("cancel"),
        ok_callback = function()
            self:forgetLogins()
            if touchmenu_instance then
                touchmenu_instance:updateItems()
            end
        end,
    })
end

--- Forgets every login with the searches and the list for later. The chosen library and the loans stay.
function Knihovnicek:forgetLogins()
    local lib = self:library()
    self.settings:saveSetting("catalog", { url = lib.url, system = lib.system, web_only = lib.web_only })
    for _i, key in ipairs({ "email", "password", "search_history", "later", "loans_updated", "cat_limit" }) do
        self.settings:delSetting(key)
    end
    self.settings:flush()
    -- LuaSettings keeps the previous file, with the passwords, as a backup
    if self.settings.file then
        os.remove(self.settings.file .. ".old")
    end
    self.katalog = nil
    Palm.forgetSession()
    State.quota, State.pending, State.loans_known, State.resume = nil, {}, false, nil
end

-- --- gesture / profile actions ------------------------------------------------

local ACTIONS = {
    { id = "knihovnicek_loans", event = "KnihovnicekLoans", text = "my_loans" },
    { id = "knihovnicek_download", event = "KnihovnicekDownload", text = "download_new" },
    { id = "knihovnicek_clean", event = "KnihovnicekClean", text = "clean_expired" },
    { id = "knihovnicek_search", event = "KnihovnicekSearch", text = "search" },
}

--- Make the actions assignable to gestures, profiles and the quick menu.
function Knihovnicek:onDispatcherRegisterActions()
    for _i, action in ipairs(ACTIONS) do
        Dispatcher:registerAction(action.id, {
            category = "none",
            event = action.event,
            title = L("title") .. ": " .. L(action.text),
            general = true,
        })
    end
end

function Knihovnicek:onKnihovnicekLoans() self:openLoans() return true end
function Knihovnicek:onKnihovnicekDownload() self:downloadNew() return true end
function Knihovnicek:onKnihovnicekClean() self:cleanExpired() return true end
function Knihovnicek:onKnihovnicekSearch() self:openSearch() return true end

function Knihovnicek:addToMainMenu(menu_items)
    menu_items.knihovnicek = {
        text = L("title"),
        sorting_hint = "tools",
        sub_item_table_func = function() return self:menuItems() end,
    }
end

function Knihovnicek:menuItems()
    local function hasLogin() return self:hasLogin() end
    local items = {}
    local function add(icon, text, callback, enabled_func)
        items[#items + 1] = { text = withIcon(icon, text), callback = callback, enabled_func = enabled_func }
    end
    local soon = self:expiringText()
    if soon ~= "" then
        add("expiring", soon, function() self:openLoans() end)
    end
    -- the stored books open also without the login
    add("loans", self:withQuota(L("my_loans")), function() self:openLoans() end, function()
        return self:hasLogin() or #self:visibleBooks() > 0
    end)
    add("download", L("download_new"), function() self:downloadNew() end, hasLogin)
    add("clean", L("clean_expired"), function() self:cleanExpired() end)
    add("search", L("search"), function() self:openSearch() end)
    local later = #self:laterBooks()
    if later > 0 then
        add("later", L("for_later") .. " (" .. later .. ")", function() self:showLater() end)
    end
    if self:hasMoreLibraries() then
        items[#items + 1] = { text = withIcon("library", L("my_libraries")),
            sub_item_table_func = function() return self:myLibraryItems() end }
    end
    items[#items + 1] = { text = withIcon("settings", L("settings")),
        sub_item_table_func = function() return self:settingsItems() end }
    items[#items + 1] = {
        -- tapping the version checks for updates
        text_func = function()
            return withIcon("version", L("installed_version", self:installedVersion()))
        end,
        callback = function() self:checkUpdate(false) end,
    }
    return items
end

return Knihovnicek
