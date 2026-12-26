-- The stored loans: a table keyed by the Palmknihy number (as a string) with
-- { palm_id, variant_palm_id, title, authors, end_time, formats, size, status, filename, dir, work_id, catalog }
-- status: "new" (not downloaded), "ok" (downloaded), "deleted" (hidden; it can be downloaded again until it ends).
-- work_id and catalog tell which record of which library the loan is, when it was borrowed in the plugin.
local Util = require("nk_util")

local Loans = {}

local function endOf(book)
    return Util.parseTime(book.end_time)
end

function Loans.isExpired(book, now)
    local t = endOf(book)
    return t ~= nil and t < now
end

--- Takes over the loans as Palmknihy lists them now.
function Loans.merge(books, rents, now)
    local listed = {}
    for _, rent in ipairs(rents) do
        listed[tostring(rent.palm_id)] = true
    end
    -- a deleted loan stays while Palmknihy lists it, also after its end, so that it does not come back as a new one
    for key, book in pairs(books) do
        if book.status == "deleted" and not listed[key] and Loans.isExpired(book, now) then
            books[key] = nil
        end
    end
    for _, rent in ipairs(rents) do
        local key = tostring(rent.palm_id)
        local book = books[key] or { status = "new", filename = "" }
        books[key] = book
        if Loans.isExpired(book, now) and endOf(rent) and not Loans.isExpired(rent, now) then
            -- borrowed again under the same number: the old file stays until the download replaces it
            book.status, book.filename = "new", ""
        end
        book.palm_id, book.variant_palm_id = rent.palm_id, rent.variant_palm_id
        book.title = rent.title or book.title or "?"
        book.authors = rent.authors or ""
        book.end_time = rent.end_time or book.end_time
        if rent.formats then
            book.formats, book.size = rent.formats, rent.size
        end
    end
end

local function sorted(list, key)
    local keys = {}
    for _, book in ipairs(list) do
        keys[book] = { key(book), Util.fold(book.title or ""), tostring(book.palm_id) }
    end
    table.sort(list, function(a, b)
        a, b = keys[a], keys[b]
        for i = 1, 3 do
            if a[i] ~= b[i] then
                return a[i] < b[i]
            end
        end
        return false
    end)
    return list
end

--- Active loans by their end, then those without a date, then the ended ones from the latest.
function Loans.visible(books, now)
    local list = {}
    for _, book in pairs(books) do
        if book.status ~= "deleted" then
            list[#list + 1] = book
        end
    end
    return sorted(list, function(book)
        local t = endOf(book)
        return not t and 1e12 or t < now and 2e12 - t or t
    end)
end

--- Deleted loans that have not ended.
function Loans.deleted(books, now)
    local list = {}
    for _, book in pairs(books) do
        if book.status == "deleted" and not Loans.isExpired(book, now) then
            list[#list + 1] = book
        end
    end
    return sorted(list, function() return 0 end)
end

--- exists(book): is its file in the reader?
function Loans.toDownload(books, now, exists)
    local list = {}
    for _, book in ipairs(Loans.visible(books, now)) do
        if not Loans.isExpired(book, now) and not exists(book) then
            list[#list + 1] = book
        end
    end
    return list
end

--- Active loans that end within the days, the first one to end first.
function Loans.expiring(books, now, days)
    local list = {}
    for _, book in ipairs(Loans.visible(books, now)) do
        local t = endOf(book)
        if t and t >= now and t - now <= days * 86400 then
            list[#list + 1] = book
        end
    end
    return list
end

local function sameTitle(a, b)
    a = Util.fold(a or ""):gsub(" ", "")
    return a ~= "" and a == Util.fold(b or ""):gsub(" ", "")
end

function Loans.endTimes(books)
    local out = {}
    for key, book in pairs(books) do
        out[key] = book.end_time or ""
    end
    return out
end

--- Which of the rents is the loan just made: pending = { title, before = Loans.endTimes before it, or nil when the
--- loans were not known }. Returns the rent, or nil when it is not there or not certain.
function Loans.match(rents, pending, now)
    local before = pending.before
    local titled, added = {}, {}
    for _, rent in ipairs(rents) do
        local old = before and before[tostring(rent.palm_id)]
        if not Loans.isExpired(rent, now) and not (old and old == (rent.end_time or "")) then
            if sameTitle(rent.title, pending.title) then
                titled[#titled + 1] = rent
            end
            if before and not old then
                added[#added + 1] = rent
            end
        end
    end
    if #titled == 1 then
        return titled[1]
    elseif #titled == 0 and #added == 1 then
        return added[1]
    end
    if not before then
        pending.before = {}
        for _, rent in ipairs(rents) do
            pending.before[tostring(rent.palm_id)] = rent.end_time or ""
        end
    end
    return nil
end

--- The active loan of a library record: the one remembered for it, else the only one with its title.
function Loans.forWork(books, work_id, catalog, title, now)
    local titled, count = nil, 0
    for _, book in pairs(books) do
        if not Loans.isExpired(book, now) then
            if book.work_id and book.work_id == work_id and book.catalog == catalog then
                return book
            elseif not book.work_id and title and sameTitle(book.title, title) then
                titled, count = book, count + 1
            end
        end
    end
    return count == 1 and titled or nil
end

--- 20294828 -> "19,4 MB"
function Loans.sizeText(bytes, decimal_point)
    if not bytes or bytes <= 0 then
        return ""
    end
    local kb = math.ceil(bytes / 1024)
    if kb < 1024 then
        return kb .. " kB"
    end
    return (string.format("%.1f MB", bytes / 1048576):gsub("%.", decimal_point))
end

--- "kniha.epub" -> "EPUB"
function Loans.fileFormat(filename)
    return ((filename or ""):match("%.(%w+)$") or ""):upper()
end

--- "2× EPUB, 1× PDF"
function Loans.formatCounts(filenames)
    local counts, names = {}, {}
    for _, filename in ipairs(filenames) do
        local format = Loans.fileFormat(filename)
        if format ~= "" and not counts[format] then
            names[#names + 1] = format
        end
        counts[format] = (counts[format] or 0) + 1
    end
    table.sort(names)
    for i, name in ipairs(names) do
        names[i] = counts[name] .. "× " .. name
    end
    return table.concat(names, ", ")
end

--- Records kept for later, the newest first: { { catalog, work_id, palm_id, title, authors, publish_info }, ... }
Loans.LATER_MAX = 100

function Loans.laterHas(later, catalog, work_id)
    for i, w in ipairs(later) do
        if w.work_id == work_id and w.catalog == catalog then
            return i
        end
    end
    return nil
end

--- false when the list is full; nothing is dropped.
function Loans.laterAdd(later, catalog, w)
    if not Loans.laterHas(later, catalog, w.work_id) then
        if #later >= Loans.LATER_MAX then
            return false
        end
        table.insert(later, 1, { catalog = catalog, work_id = w.work_id, palm_id = w.palm_id, title = w.title,
            authors = w.authors, publish_info = w.publish_info, ebook = true })
    end
    return true
end

function Loans.laterRemove(later, catalog, work_id)
    local i = Loans.laterHas(later, catalog, work_id)
    if i then
        table.remove(later, i)
    end
    return i ~= nil
end

function Loans.laterOf(later, catalog)
    local list = {}
    for _, w in ipairs(later) do
        if w.catalog == catalog then
            list[#list + 1] = w
        end
    end
    return list
end

--- The last searches, the newest first, each once.
Loans.HISTORY_MAX = 8

function Loans.remember(history, query)
    for i = #history, 1, -1 do
        if Util.fold(history[i]) == Util.fold(query) then
            table.remove(history, i)
        end
    end
    table.insert(history, 1, query)
    history[Loans.HISTORY_MAX + 1] = nil
end

return Loans
