-- Small JSON decoder standing in for KOReader's "json" module. null becomes a function, as in KOReader.
local JSON = {}
local ESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
local function null() end

local value
local function skip(s, p) return s:find("[^ \t\r\n]", p) or #s + 1 end

local function str(s, p)
    local out = {}
    p = p + 1
    while true do
        local c = s:sub(p, p)
        if c == "" then error("unterminated string") end
        if c == '"' then return table.concat(out), p + 1 end
        if c == "\\" then
            c = s:sub(p + 1, p + 1)
            if c == "u" then
                out[#out + 1] = require("nk_util").decodeEntities("&#x" .. s:sub(p + 2, p + 5) .. ";")
                p = p + 6
            else
                out[#out + 1] = ESC[c] or c
                p = p + 2
            end
        else
            local e = s:find('["\\]', p) or error("unterminated string")
            out[#out + 1] = s:sub(p, e - 1)
            p = e
        end
    end
end

value = function(s, p)
    p = skip(s, p)
    local c = s:sub(p, p)
    if c == '"' then return str(s, p) end
    if c == "{" or c == "[" then
        local t, close = {}, c == "{" and "}" or "]"
        p = skip(s, p + 1)
        if s:sub(p, p) == close then return t, p + 1 end
        while true do
            local k, v
            if c == "{" then
                k, p = str(s, skip(s, p))
                p = skip(s, p)
                assert(s:sub(p, p) == ":", "expected :")
                p = p + 1
            end
            v, p = value(s, p)
            t[k or #t + 1] = v
            p = skip(s, p)
            local d = s:sub(p, p)
            p = p + 1
            if d == close then return t, p end
            assert(d == ",", "expected ,")
            p = skip(s, p)
        end
    end
    for word, v in pairs({ ["true"] = true, ["false"] = false, null = null }) do
        if s:sub(p, p + #word - 1) == word then return v, p + #word end
    end
    local n = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", p)
    return assert(tonumber(n or ""), "bad value"), p + #n
end

function JSON.decode(s)
    local v, p = value(s, 1)
    assert(skip(s, p) > #s, "trailing data")
    return v
end


--- Only a flat table of texts, all that the plugin sends.
function JSON.encode(data)
    local parts = {}
    for k, v in pairs(data) do
        parts[#parts + 1] = string.format('"%s":"%s"', k, (v:gsub('[\\"]', "\\%0")))
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

return JSON
