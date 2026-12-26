-- Address of a library catalogue: what the reader typed or pasted -> the part that the plugin works with.
local Util = require("nk_util")

local Address = {}

local function ends(s, tail)
    return #s > #tail and s:sub(-#tail) == tail
end

--- "katalog.tsk.sk/library/vkmr/search?q=x" -> { host = "https://katalog.tsk.sk" (always https), path = "/library/vkmr"
--- or "", code = "vkmr" or "" (sent as "wd" at login), text = host .. path }; nil when it is not a catalogue address.
function Address.parse(input)
    local s = Util.trim(input)
    local scheme, after = s:match("^(.-)://(.*)$")
    if scheme then
        scheme = scheme:lower()
        if scheme ~= "http" and scheme ~= "https" then
            return nil
        end
        s = after
    end
    local host, rest = s:match("^([^/?#]*)(.*)$")
    host = host:lower()
    if not host:match("^[%w.-]+$") or not host:find(".", 1, true) or host:match("^%.") or host:match("%.$") then
        return nil
    end
    if host == "knihovny.cz" then
        host = "www." .. host
    end
    local u = { host = "https://" .. host, path = "", code = "" }
    if rest:match("^/library/") then
        u.code = rest:match("^/library/([%w_-]+)")
        if not u.code then
            return nil
        end
        u.path = "/library/" .. u.code
    else
        u.path = rest:match("^/arl%-[%w_-]+") or "" -- ARL: several libraries share a host
    end
    u.text = u.host .. u.path
    return u
end

local PORTAL = "https://www.knihovny.cz"
Address.PORTAL = PORTAL

local DAWINCI_DOMAINS = {
    ["https://opac.mestskakniznica.sk"] = true,
    ["https://opac.kbnm.sk"] = true,
    ["https://catalog.kskls.sk"] = true,
    ["https://opac.kmh.sk"] = true,
    ["https://katalog.hnk-vk.sk"] = true,
    ["https://katalog.kjkk.sk"] = true,
}

--- System that the address itself tells: "portal", "arl", "dawinci", or nil (then most likely Tritius).
function Address.system(u)
    if u.host == PORTAL then
        return "portal"
    elseif u.path:match("^/arl%-") then
        return "arl"
    elseif ends(u.host, ".dawinci.sk") or DAWINCI_DOMAINS[u.host] then
        return "dawinci"
    end
    return nil
end

return Address
