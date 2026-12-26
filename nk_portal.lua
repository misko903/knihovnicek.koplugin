-- Knihovny.cz, the common portal of Czech libraries: only searching, through its public API. The book is borrowed
-- from the reader's own library, so the plugin neither logs in nor borrows here.
local Util = require("nk_util")

local Portal = {}

function Portal.searchUrl(u, query, page, page_size)
    local parts = { string.format("%s/api/v1/search?type=AllFields&lookfor=%s&limit=%d&page=%d", u.host,
        Util.urlencode(Util.searchWords(query)), page_size, page) }
    for _, filter in ipairs({ 'region_institution_facet_mv:"2/Others/ebook/PALMKNIHY/"',
        'record_format_facet_mv:"0/EBOOK/"', 'statuses_facet_mv:"member"' }) do
        parts[#parts + 1] = "filter%5B%5D=" .. Util.urlencode(filter)
    end
    for _, field in ipairs({ "id", "title", "primaryAuthors", "publishers", "publicationDates" }) do
        parts[#parts + 1] = "field%5B%5D=" .. field
    end
    return table.concat(parts, "&")
end

local function text(v)
    return type(v) == "string" and Util.trim(v) or ""
end

local function withoutComma(s)
    return Util.trim((s:gsub(",$", "")))
end

local function first(v)
    return withoutComma(text(type(v) == "table" and v[1] or nil))
end

--- { total, results }; nil when the answer is not a list of results.
function Portal.parse(json)
    local ok, root = pcall(require("json").decode, json)
    if not ok or type(root) ~= "table" or type(root.resultCount) ~= "number" then
        return nil
    end
    local results = {}
    for _, record in ipairs(type(root.records) == "table" and root.records or {}) do
        local id = tonumber(text(record.id):match("^palmknihy%.(%d+)"))
        local title = text(record.title)
        if id and title ~= "" then
            local authors = {}
            for _, name in ipairs(type(record.primaryAuthors) == "table" and record.primaryAuthors or {}) do
                -- "Andrzej Sapkowski, 1948-" -> "Andrzej Sapkowski"
                name = withoutComma((text(name):gsub(", %d.*$", "")))
                if name ~= "" then
                    authors[#authors + 1] = name
                end
            end
            local info, year = first(record.publishers), first(record.publicationDates)
            if year ~= "" then
                info = info .. (info ~= "" and ", " or "") .. year
            end
            results[#results + 1] = { work_id = id, palm_id = id, title = title, authors = authors,
                publish_info = info, ebook = true, audiobook = false }
        end
    end
    return { total = root.resultCount, results = results }
end

--- Web page of the book, where the reader chooses the library.
function Portal.recordUrl(u, palm_id)
    return string.format("%s/Record/palmknihy.%d", u.host, palm_id)
end

return Portal
