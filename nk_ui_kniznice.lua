-- Screens of the plugin for the library: choosing it, logging in, its web page. They are methods of the plugin object,
-- added by main.lua.
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")

local Address = require("nk_adresa")
local Katalog = require("nk_katalog")
local L = require("nk_i18n").T
local Libraries = require("nk_kniznice")
local State = require("nk_stav")
local Util = require("nk_util")

local Screen = Device.screen
local FIND_MAX = 30 -- more found libraries than this: a more exact name is needed

local list -- the list of libraries, read when it is needed for the first time (once per KOReader session)

local M = {}

-- --- the chosen library -----------------------------------------------------------

local function savedListPath()
    return DataStorage:getSettingsDir() .. "/knihovnicek-kniznice.json"
end

function M:libraries()
    if not list then
        list = Libraries.load(self:pluginDir(), savedListPath())
        self:followLibraries()
    end
    return list
end

--- The chosen library with its login (see nk_kniznice); changes are kept by saveLibrary.
function M:library()
    local state = self:get("catalog")
    if type(state) ~= "table" then -- version 0.3.0 kept a code of katalog.tsk.sk
        state = Libraries.migrate(self:get("library"), self:get("cat_pass"))
        self.settings:saveSetting("catalog", state)
        self.settings:delSetting("library")
        self.settings:delSetting("cat_pass")
        self.settings:flush()
    end
    return state
end

function M:saveLibrary()
    self:set("catalog", self:library())
    self.katalog = nil
    State.quota = nil
end

--- The list may know better now what the chosen library runs on.
function M:followLibraries()
    if Libraries.sync(self:library(), list) then
        self:saveLibrary()
    end
end

function M:libraryLabel()
    local url = self:library().url
    return url and Libraries.label(self:libraries(), url) or L("unset")
end

local function filled(value)
    return value ~= nil and value ~= ""
end

-- DaWinci logs in with the number of the library card, Tritius with the same e-mail as Palmknihy.
function M:catUser()
    local lib = self:library()
    return lib.system == "dawinci" and (lib.card or "") or self:get("email", "")
end

function M:hasCatLogin()
    return filled(self:catUser()) and filled(self:library().password)
end

function M:katalogClient()
    local lib = self:library()
    local user, k = self:catUser(), self.katalog
    if not k or k.u.text ~= lib.url or k.user ~= user or k.password ~= (lib.password or "") then
        k = Katalog.new(lib.url, lib.system, user, lib.password or "")
        self.katalog = k
    end
    return k
end

function M:catalogErrorText(err)
    err = tostring(err)
    if err == "cat_bad_login" then
        return L(self:library().system == "dawinci" and "bad_card_login" or "bad_cat_login")
    end
    local key = ({
        cat_bot_check = "err_bot_check", cat_captcha = "err_captcha", cat_country = "err_country",
        cat_borrow = "err_borrow", cat_notice = "err_notice", cat_session = "err_session",
        cat_no_csrf = "err_catalog",
    })[err]
    if key then
        return L(key)
    elseif err:match("^net: ") then
        return L("err_no_catalog") .. "\n(" .. err:sub(6) .. ")"
    elseif err:match("^Katalog: ") then
        return L("err_catalog") .. "\n(" .. err:sub(10) .. ")"
    end
    return L("error", err)
end

-- --- choosing a library -------------------------------------------------------------

local function refresh(touchmenu)
    if touchmenu then
        touchmenu:updateItems()
    end
end

--- Asks for what the library needs to borrow and is not known yet: the card number, the password.
function M:askCatLogin(touchmenu)
    local lib = self:library()
    if not Libraries.needsLogin(lib) then
        return
    end
    local dawinci = lib.system == "dawinci"
    local function save(key, value)
        if value ~= "" then
            lib[key] = value
            self:saveLibrary()
            refresh(touchmenu)
            self:askCatLogin(touchmenu)
        end
    end
    if dawinci and not filled(lib.card) then
        self:askText(L("cat_card"), "", false, function(text) save("card", text) end)
    elseif not filled(lib.password) then
        self:askText(L(dawinci and "cat_card_pass" or "cat_pass_hint"), "", true, function(text)
            save("password", text)
        end)
    end
end

function M:chooseLibrary(url, system, web_only, touchmenu)
    Libraries.choose(self:library(), url, system, web_only)
    self:saveLibrary()
    refresh(touchmenu)
    if web_only then
        self:showWebCatalog()
    else
        self:askCatLogin(touchmenu)
    end
end

function M:libraryItem(lib)
    return {
        text = lib.name,
        radio = true,
        keep_menu_open = true,
        checked_func = function()
            return self:library().url == lib.url
        end,
        callback = function(touchmenu)
            self:chooseLibrary(lib.url, lib.system, lib.web_only, touchmenu)
        end,
    }
end

function M:libraryItems(libs)
    local items = {}
    for _i, lib in ipairs(libs) do
        items[#items + 1] = self:libraryItem(lib)
    end
    return items
end

function M:regionItems(czech)
    local items = {}
    for _i, region in ipairs(Libraries.regions(self:libraries(), czech)) do
        items[#items + 1] = {
            text = region.name,
            sub_item_table_func = function()
                return self:libraryItems(region.libraries)
            end,
        }
    end
    return items
end

function M:findLibrary(text, touchmenu)
    self:askText(L("cat_find_title"), text, false, function(query)
        if query == "" then
            return
        end
        local found = Libraries.find(self:libraries(), query)
        if #found == 0 or #found > FIND_MAX then
            UIManager:show(ConfirmBox:new{
                text = L(#found == 0 and "cat_find_none" or "cat_find_many"),
                ok_text = L("continue"),
                cancel_text = L("cancel"),
                ok_callback = function() self:findLibrary(query, touchmenu) end,
            })
            return
        end
        local menu
        local items = {}
        for _i, lib in ipairs(found) do
            items[#items + 1] = { text = lib.name, mandatory = lib.region, callback = function()
                UIManager:close(menu)
                self:chooseLibrary(lib.url, lib.system, lib.web_only, touchmenu)
            end }
        end
        menu = self:fullscreenMenu(query, items)
    end)
end

function M:editCatalogUrl(touchmenu)
    self:askText(L("cat_address"), self:library().url or "", false, function(text)
        if text == "" then
            return
        end
        local u = Address.parse(text)
        if not u then
            self:showMessage(L("bad_cat_url"))
            return
        end
        local known = self:libraries().by_url[u.text]
        if known then
            self:chooseLibrary(known.url, known.system, known.web_only, touchmenu)
        elseif Address.system(u) then
            self:chooseLibrary(u.text, Address.system(u), nil, touchmenu)
        else
            self:detectCatalog(u.text, touchmenu)
        end
    end)
end

--- A typed address: Tritius or DaWinci?
function M:detectCatalog(url, touchmenu)
    self:work(L("cat_checking"), function()
        return Katalog.new(url):detect()
    end, function(system, err)
        if system == "tritius" or system == "dawinci" then
            self:chooseLibrary(url, system, nil, touchmenu)
            return
        end
        if err == "cat_captcha" then -- only Tritius has it
            self:chooseLibrary(url, "tritius", true, touchmenu)
            return
        end
        UIManager:show(ConfirmBox:new{
            text = system and L("cat_unknown_system") or L("cat_not_checked") .. "\n" .. self:catalogErrorText(err),
            ok_text = L("cat_save_anyway"),
            cancel_text = L("cancel"),
            ok_callback = function() self:chooseLibrary(url, "tritius", nil, touchmenu) end,
        })
    end)
end

--- The chosen library and the saved ones: a tap switches, a long press removes with the login.
function M:myLibraryItems()
    local state = self:library()
    local own = {}
    if state.url then
        own[1] = state.url
    end
    for _i, lib in ipairs(state.saved or {}) do
        own[#own + 1] = lib.url
    end
    local items = {}
    for _i, url in ipairs(own) do
        items[#items + 1] = {
            text = Libraries.label(self:libraries(), url),
            radio = true,
            keep_menu_open = true,
            checked_func = function()
                return self:library().url == url
            end,
            callback = function(touchmenu)
                local now = self:library()
                local lib = now.url == url and now or nil
                for _j, saved in ipairs(now.saved or {}) do
                    lib = saved.url == url and saved or lib
                end
                if lib then -- it may have been removed meanwhile
                    self:chooseLibrary(url, lib.system, lib.web_only, touchmenu)
                end
            end,
            hold_callback = function(touchmenu)
                UIManager:show(ConfirmBox:new{
                    text = L("library_forget_q", Libraries.label(self:libraries(), url)),
                    ok_text = L("library_forget"),
                    cancel_text = L("cancel"),
                    ok_callback = function()
                        Libraries.forget(self:library(), url)
                        self:saveLibrary()
                        if touchmenu and touchmenu.item_table then
                            for i, item in ipairs(touchmenu.item_table) do
                                if item.library_url == url then
                                    table.remove(touchmenu.item_table, i)
                                    break
                                end
                            end
                        end
                        refresh(touchmenu)
                    end,
                })
            end,
            library_url = url,
        }
    end
    items[#items + 1] = { text = L("library_add"), sub_item_table_func = function() return self:chooserItems() end }
    return items
end

--- Menu for choosing a library: by its town, from the regions, the portal or an address.
function M:chooserItems()
    return {
        { text = L("cat_find"), keep_menu_open = true,
            callback = function(touchmenu) self:findLibrary("", touchmenu) end },
        { text = L("cat_slovak"), sub_item_table_func = function() return self:regionItems(false) end },
        { text = L("cat_czech"), sub_item_table_func = function() return self:regionItems(true) end },
        self:libraryItem({ name = L("cat_portal"), url = Address.PORTAL, system = "portal" }),
        { text = L("cat_custom"), keep_menu_open = true, help_text = L("cat_custom_info"),
            callback = function(touchmenu) self:editCatalogUrl(touchmenu) end, separator = true },
        { text = L("libraries_refresh"), keep_menu_open = true,
            callback = function() self:refreshLibraries(false) end },
    }
end

function M:hasMoreLibraries()
    return #(self:library().saved or {}) > 0
end

--- silent: the daily check, no messages.
function M:refreshLibraries(silent)
    local function fetch()
        return Libraries.fetch(self:libraries().serial, savedListPath())
    end
    local function handle(new, err)
        if new == nil then
            if not silent then
                self:showMessage(tostring(err):match("^net: ") and L("timeout") or L("err_libraries"))
            end
            return
        end
        self:set("libraries_checked", os.time())
        if new then
            list = new
            self:followLibraries()
        end
        if not silent then
            self:showMessage(new and L("libraries_updated", #new.items) or L("libraries_current"))
        end
    end
    if silent then
        local ok, new, err = pcall(fetch)
        if ok then
            handle(new, err)
        end
    else
        self:work(L("libraries_checking"), fetch, handle)
    end
end

-- --- web pages ----------------------------------------------------------------------

--- The text with an address, its QR code for a phone and the browser of the reader when it has one.
--- web_search: the browser opens the results of a search in the catalogue instead of the address.
function M:showAddress(text, url, web_search)
    local dialog
    local buttons = {}
    local function button(label, action)
        buttons[#buttons + 1] = { { text = label, callback = function()
            UIManager:close(dialog)
            action()
        end } }
    end
    if Device:canOpenLink() then
        button(L(web_search and "web_search" or "web_open"), function()
            if not web_search then
                NetworkMgr:runWhenOnline(function() Device:openLink(url) end)
                return
            end
            self:askText(L("search_title"), self.last_query or "", false, function(query)
                NetworkMgr:runWhenOnline(function()
                    Device:openLink(Libraries.webSearchUrl(self:libraries(), url, query))
                end)
            end)
        end)
    end
    button(L("qr_code"), function()
        local QRMessage = require("ui/widget/qrmessage")
        UIManager:show(QRMessage:new{ text = url, width = Screen:getWidth(), height = Screen:getHeight() })
    end)
    button(L("close"), function() end)
    dialog = ButtonDialog:new{ title = text, buttons = buttons }
    UIManager:show(dialog)
end

function M:showWebCatalog()
    local url = self:library().url
    self:showAddress(L("cat_web_only", url), url, true)
end

-- --- lists ----------------------------------------------------------------------

--- A list over the whole screen. KOReader calls close_callback also after each tapped item, so it is not used to find
--- out that the list was closed.
function M:fullscreenMenu(title, items)
    local menu = Menu:new{
        title = title,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        covers_fullscreen = true,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
    }
    UIManager:show(menu)
    return menu
end

--- Closes a list from fullscreenMenu when it is still open.
function M:closeMenu(menu)
    if menu and UIManager:isWidgetShown(menu) then
        UIManager:close(menu)
    end
end

--- Shows the rows in the list old when it is still open (keep_page: on the same page), else in a new one.
function M:listMenu(old, title, items, keep_page)
    if old and UIManager:isWidgetShown(old) then
        old:switchItemTable(title, items, keep_page and -1 or nil)
        return old
    end
    return self:fullscreenMenu(title, items)
end

-- --- settings -----------------------------------------------------------------------

--- Rows of Settings for the library; icon(name, text) adds the icon.
function M:librarySettings(icon)
    local function secret(value)
        return filled(value) and "●●●●" or L("unset")
    end
    local function row(key, name, label, show, enabled)
        return {
            text_func = function()
                return icon(name, label()) .. ": " .. show(self:library()[key])
            end,
            enabled_func = enabled,
            keep_menu_open = true,
            callback = function(touchmenu)
                self:askText(label(), key == "card" and self:library().card or "", key == "password", function(text)
                    self:library()[key] = text ~= "" and text or nil
                    self:saveLibrary()
                    refresh(touchmenu)
                end)
            end,
        }
    end
    local function isDawinci()
        return self:library().system == "dawinci" and Libraries.needsLogin(self:library())
    end
    return {
        text_func = function()
            return icon("library", L("library")) .. ": " .. self:libraryLabel()
        end,
        sub_item_table_func = function()
            return self:library().url and self:myLibraryItems() or self:chooserItems()
        end,
    }, row("card", "cat_pass", function() return L("cat_card") end, function(value)
        return filled(value) and value or L("unset")
    end, isDawinci), row("password", "cat_pass", function()
        return L(isDawinci() and "cat_card_pass" or "cat_pass_hint")
    end, secret, function() return Libraries.needsLogin(self:library()) end)
end

return M
