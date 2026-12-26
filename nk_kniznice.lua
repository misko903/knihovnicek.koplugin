-- The list of libraries (kniznice.json, the same one as in Knihovníček for PocketBook) and the choice of the reader.
-- A newer list comes from GitHub; it decides where the reader's password is sent, so it has to be signed.
local Address = require("nk_adresa")
local Util = require("nk_util")

local Libraries = {}

Libraries.URL = "https://raw.githubusercontent.com/misko903/knihovnicek/main/assets/kniznice.json"
-- Public keys of the author: the main one and the spare one.
Libraries.KEYS = {
    "RWQgttTwfmFtCnrRj3R17O7+obqXTP1e2GthTMX6tJ+/CaDJgNyGSNhw",
    "RWTXA8rfMYg7D/GOu6C/sqvMGFNhvtNsBOznDtiQV4kBvow9n7B92GFB",
}
Libraries.SAVED_MAX = 8

local SIGNED_NAME = "kniznice.json "
local MAX_SIZE = 256 * 1024
local SYSTEMS = { tritius = true, dawinci = true, arl = true, portal = true }

-- --- the list -------------------------------------------------------------------

local function text(v)
    return type(v) == "string" and v or ""
end

-- Only a note for the reader: a wrong value is left out, it does not spoil the list.
local function loanLimit(v)
    return type(v) == "number" and v >= 1 and v <= 99 and v % 1 == 0 and v or nil
end

-- The library, false to leave it out (a system this version does not know), nil when it is wrong.
local function parseEntry(item, region, czech)
    if type(item) ~= "table" then
        return nil
    end
    local lib = {
        name = text(item.name), url = text(item.url), town = text(item.town), system = text(item.system),
        web_only = item.webOnly == true, limit = loanLimit(item.eloanLimit), region = region, czech = czech,
    }
    local u = Address.parse(lib.url)
    if lib.name == "" or lib.system == "" or not u or u.text ~= lib.url then
        return nil
    end
    if not SYSTEMS[lib.system] then
        return lib.web_only and lib
    end
    -- the system has to agree with what the address makes the plugin do
    local known = Address.system(u)
    if known ~= lib.system and (known or lib.system == "arl" or lib.system == "portal") then
        return nil
    end
    return lib
end

--- { serial, items = { library, ... }, by_url }; nil when anything in the list is wrong.
function Libraries.parse(json)
    local ok, root = pcall(require("json").decode, json)
    if not ok or type(root) ~= "table" then
        return nil
    end
    local serial = root.serial
    if type(serial) ~= "number" or serial < 1 or serial > 1e12 or serial % 1 ~= 0 then
        return nil
    end
    local list = { serial = serial, items = {}, by_url = {} }
    local seen = {}
    for _, country in ipairs({ "slovak", "czech" }) do
        for _, region in ipairs(type(root[country]) == "table" and root[country] or {}) do
            for _, item in ipairs(type(region) == "table" and type(region.libraries) == "table"
                and region.libraries or {}) do
                local lib = parseEntry(item, text(region.region), country == "czech")
                if lib == nil or seen[item.url] then
                    return nil
                end
                seen[item.url] = true
                if lib then
                    list.items[#list.items + 1] = lib
                    list.by_url[lib.url] = lib
                end
            end
        end
    end
    return #list.items > 0 and list or nil
end

--- The serial from the signed comment "kniznice.json <serial>"; nil when there is none.
function Libraries.signedSerial(minisig)
    local digits = minisig:match("\ntrusted comment: kniznice%.json (%d+)[\r\n]")
    return digits and #digits <= 12 and tonumber(digits) or nil
end

--- A list signed by the author and newer than the serial newer_than; otherwise nil.
function Libraries.open(json, minisig, newer_than, keys)
    local serial = Libraries.signedSerial(minisig)
    if not serial or serial <= newer_than then
        return nil
    end
    -- a reader where the check cannot run keeps the built-in list
    local ok, signed = pcall(function()
        return require("nk_signature").verify(json, minisig, keys or Libraries.KEYS,
            SIGNED_NAME .. string.format("%d", serial))
    end)
    local list = ok and signed and Libraries.parse(json)
    return list and list.serial == serial and list or nil
end

local function readFile(path)
    local fh = io.open(path, "rb")
    if not fh then
        return nil
    end
    local data = fh:read("*a")
    fh:close()
    return data
end

local function writeFile(path, data)
    local fh = io.open(path .. ".new", "wb")
    if not fh then
        return false
    end
    local ok = fh:write(data)
    fh:close()
    if not ok then
        os.remove(path .. ".new")
        return false
    end
    os.remove(path)
    return os.rename(path .. ".new", path) and true or false
end

--- The built-in list of the plugin in plugin_dir, or the downloaded one from saved_path when it is newer.
function Libraries.load(plugin_dir, saved_path)
    local list = Libraries.parse(readFile(plugin_dir .. "/kniznice.json") or "")
        or { serial = 0, items = {}, by_url = {} }
    local json, minisig = readFile(saved_path), readFile(saved_path .. ".minisig")
    return json and minisig and Libraries.open(json, minisig, list.serial) or list
end

--- Asks GitHub for a list newer than serial and keeps it in saved_path.
--- Returns the list, false when there is no newer one, or nil, error.
function Libraries.fetch(serial, saved_path)
    local Http = require("nk_http")
    local function get(url)
        local r, err = Http.request(nil, { url = url, timeout = 15, total_timeout = 30 })
        if not r then
            return nil, "net: " .. err
        end
        if r.code ~= 200 then
            return nil, "GitHub: HTTP " .. r.code
        end
        return #r.body <= MAX_SIZE and r.body or nil, "bad libraries"
    end
    local minisig, err = get(Libraries.URL .. ".minisig")
    if not minisig then
        return nil, err
    end
    local newest = Libraries.signedSerial(minisig)
    if not newest then
        return nil, "bad libraries"
    end
    if newest <= serial then
        return false
    end
    local json
    json, err = get(Libraries.URL)
    if not json then
        return nil, err
    end
    local list = Libraries.open(json, minisig, serial)
    if not list then
        return nil, "bad libraries"
    end
    -- a half-written pair does not pass the check at the next start, the built-in list is used then
    writeFile(saved_path, json)
    writeFile(saved_path .. ".minisig", minisig)
    return list
end

--- Libraries where every word of the query starts a word of the name or of the town ("zil", "BRNO").
function Libraries.find(list, query)
    local found, wanted = {}, {}
    for word in Util.fold(query):gmatch("%S+") do
        wanted[#wanted + 1] = word
    end
    if #wanted == 0 then
        return found
    end
    for _, lib in ipairs(list.items) do
        local own = " " .. Util.fold(lib.name .. " " .. lib.town)
        local all = true
        for _, word in ipairs(wanted) do
            all = all and Util.contains(own, " " .. word)
        end
        if all then
            found[#found + 1] = lib
        end
    end
    return found
end

--- Regions of the Slovak or Czech libraries in the order of the list: { { name, libraries }, ... }
function Libraries.regions(list, czech)
    local regions = {}
    for _, lib in ipairs(list.items) do
        if lib.czech == czech and lib.region ~= "" then
            local last = regions[#regions]
            if not last or last.name ~= lib.region then
                last = { name = lib.region, libraries = {} }
                regions[#regions + 1] = last
            end
            last.libraries[#last.libraries + 1] = lib
        end
    end
    return regions
end

--- The name, or the address without https:// when the library is not in the list.
function Libraries.label(list, url)
    local lib = list.by_url[url]
    return lib and lib.name or (url:gsub("^https://", ""))
end

--- Results of a search on the web page of the catalogue, only e-books where the filter is known.
function Libraries.webSearchUrl(list, url, query)
    local lib = list.by_url[url]
    query = Util.trim(query)
    if not lib or query == "" then
        return url
    end
    local words = Util.urlencode(Util.searchWords(query))
    if lib.system == "tritius" then
        return url .. "/search?field=0&q=" .. Util.urlencode(query) .. "&area=-1&src=-6"
    elseif lib.system == "arl" then
        return url .. (lib.czech and "/cs" or "/sk") .. "/vysledky/?op=result&field=G&term=" .. words .. "&limv_AVAIL=g"
    elseif lib.system == "vufind" then
        return url .. "/Search/Results?lookfor=" .. words .. "&type=AllFields"
    end
    return url
end

-- --- the chosen library -----------------------------------------------------------
-- state: { url, system, web_only, card, password, saved = { { url, system, web_only, card, password }, ... } }
-- The card number and the password belong to one library and are never used for another one.

--- State made from the settings of version 0.3.0: the code of a library at katalog.tsk.sk and its password.
function Libraries.migrate(code, password)
    if not code and (password or "") == "" then
        return {}
    end
    return { url = "https://katalog.tsk.sk/library/" .. (code or "vkmr"), system = "tritius", password = password }
end

function Libraries.searchOnly(state)
    return state.system == "arl" or state.system == "portal"
end

--- Does the plugin log in to this library?
function Libraries.needsLogin(state)
    return (state.url or "") ~= "" and not state.web_only and not Libraries.searchOnly(state)
end

local function pick(from)
    return { url = from.url, system = from.system, web_only = from.web_only, card = from.card,
        password = from.password }
end

local function take(saved, url)
    for i, lib in ipairs(saved) do
        if lib.url == url then
            return table.remove(saved, i)
        end
    end
end

--- Another library: the login of the former one is put aside for a return and the one saved for this one comes back.
function Libraries.choose(state, url, system, web_only)
    local saved = state.saved or {}
    if url ~= state.url then
        local former, back = pick(state), take(saved, url) or {}
        -- one chosen by mistake, without a login, is not worth keeping
        if former.url and (former.card or former.password or former.web_only or Libraries.searchOnly(former)) then
            table.insert(saved, 1, former)
        end
        saved[Libraries.SAVED_MAX + 1] = nil
        state.card, state.password = back.card, back.password
    end
    state.url, state.system, state.web_only, state.saved = url, system, web_only or nil, saved
end

--- Forgets the chosen library or a saved one with its login.
function Libraries.forget(state, url)
    take(state.saved or {}, url)
    if state.url == url then
        state.url, state.system, state.web_only, state.card, state.password = nil, nil, nil, nil, nil
    end
end

--- Takes over what the list says about the chosen library and the saved ones; true when something changed.
function Libraries.sync(state, list)
    local changed = false
    local function update(lib)
        local known = lib.url and list.by_url[lib.url]
        if known and (lib.system ~= known.system or (lib.web_only or false) ~= known.web_only) then
            lib.system, lib.web_only = known.system, known.web_only or nil
            changed = true
        end
    end
    update(state)
    for _, lib in ipairs(state.saved or {}) do
        update(lib)
    end
    return changed
end

return Libraries
