-- Palmknihy: the API of its mobile application (login, list of loans, download of e-books) and the public pages of books.
--
-- Errors: "bad_login", "pending" (Palmknihy is still preparing the file), "net: ..." (no answer or a lost connection),
-- "write: ..." (the file cannot be saved), "Palmknihy: ...", "HTTP ...".
local Http = require("nk_http")
local Util = require("nk_util")

local Palm = {}
Palm.__index = Palm

local BASE = "https://prodapp.palmknihy.cz"
local SESSION_S = 600 -- a download right after the list of loans does not log in again

local session = {} -- the last login, only in memory

function Palm.new(email, password)
    return setmetatable({ email = email, password = password, token = nil }, Palm)
end

function Palm.forgetSession()
    session = {}
end

function Palm.isConnectionError(err)
    return type(err) == "string" and err:sub(1, 5) == "net: "
end

local function request(opts)
    local r, err = Http.request(nil, opts)
    if r then
        return r
    end
    err = tostring(err)
    for _, words in ipairs({ "[Nn]o space", "[Rr]ead%-only", "[Dd]enied", "Input/output", "too large" }) do
        if opts.sink and err:find(words) then
            return nil, "write: " .. err
        end
    end
    return nil, "net: " .. err
end

local function decode(body)
    local ok, data = pcall(require("json").decode, body)
    return ok and type(data) == "table" and data or nil
end

local function text(v)
    return type(v) == "string" and v ~= "" and v or nil
end

--- true or nil, error message
function Palm:login()
    local age = os.time() - (session.time or 0)
    if session.email == self.email and session.password == self.password and age >= 0 and age <= SESSION_S then
        self.token, self.reused = session.token, true
        return true
    end
    return self:_newLogin()
end

function Palm:_newLogin()
    self.reused = false
    session = {}
    local r, err = request({
        url = BASE .. "/users/login/",
        method = "POST",
        headers = { ["Content-Type"] = "application/json", ["Accept"] = "application/json" },
        body = require("json").encode({ email = self.email, password = self.password }),
        timeout = 60, total_timeout = 120,
    })
    if not r then
        return nil, err
    end
    if r.code == 400 or r.code == 401 or r.code == 403 then
        return nil, "bad_login"
    elseif r.code >= 300 then
        return nil, "Palmknihy: HTTP " .. r.code
    end
    local data = decode(r.body)
    self.token = data and text(data.token)
    if not self.token then
        return nil, "Palmknihy: invalid answer"
    end
    session = { email = self.email, password = self.password, token = self.token, time = os.time() }
    return true
end

-- GET that expects JSON; an old login that is refused is replaced once.
function Palm:_get(path, timeout, total_timeout)
    for _ = 1, 2 do
        local r, err = request({
            url = BASE .. path, timeout = timeout, total_timeout = total_timeout,
            headers = { ["Content-Type"] = "application/json", ["Accept"] = "application/json",
                ["Authorization"] = "Bearer " .. tostring(self.token) },
        })
        if not r then
            return nil, err
        end
        if self.reused and (r.code == 401 or r.code == 403) then
            local ok
            ok, err = self:_newLogin()
            if not ok then
                return nil, err
            end
        elseif r.code >= 300 then
            return nil, (r.code >= 500 and "Palmknihy: HTTP " or "HTTP ") .. r.code
        else
            local data = decode(r.body)
            if not data then
                return nil, "Palmknihy: invalid answer"
            end
            return data
        end
    end
    return nil, "bad_login"
end

-- --- loans ----------------------------------------------------------------------

local TITLES = { sir = true, dr = true, prof = true, ing = true, mgr = true }

local function nameWords(name)
    local words = {}
    for word in Util.fold(name):gmatch("%S+") do
        if not TITLES[word] then
            words[#words + 1] = word
        end
    end
    return words
end

-- The same person written differently: the surname of one is in the other name and the first names start alike
-- ("Arthur" / "Artur"), or there is no first name at all ("Sir Doyle").
local function samePerson(a, b)
    local function has(words, word)
        for _, w in ipairs(words) do
            if w == word then
                return true
            end
        end
        return false
    end
    if not has(b, a[#a]) and not has(a, b[#b]) then
        return false
    end
    return #a == 1 or #b == 1 or a[1]:sub(1, 3) == b[1]:sub(1, 3)
end

--- Names of the authors, each person once.
function Palm.joinAuthors(names)
    local kept, out = {}, {}
    for _, name in ipairs(names) do
        -- no-break and invisible spaces, byte order mark
        name = name:gsub("\194\160", " "):gsub("\226\128[\139-\143]", " "):gsub("\239\187\191", "")
        name = Util.trim((name:gsub("%s+", " ")))
        local words = nameWords(name)
        local known = #words == 0
        for _, k in ipairs(kept) do
            known = known or samePerson(k, words)
        end
        if not known then
            kept[#kept + 1] = words
            out[#out + 1] = name
        end
    end
    return table.concat(out, ", ")
end

--- "Firstname Surname, ..." from the loan's "persons".
function Palm.authors(book)
    local names = {}
    for _, person in ipairs(type(book.persons) == "table" and book.persons or {}) do
        local a = person.author
        if person.type == "author" and type(a) == "table" then
            names[#names + 1] = (text(a.firstname) or "") .. " " .. (text(a.surname) or "")
        end
    end
    return Palm.joinAuthors(names)
end

-- Formats and, when there is only one file, its size: "files": [{"mime": "application/pdf", "size": 20294828}]
local function filesOf(book)
    local files = type(book.files) == "table" and book.files or {}
    local epub, pdf = false, false
    for _, f in ipairs(files) do
        local mime = (text(f.mime) or ""):lower()
        epub = epub or Util.contains(mime, "/epub")
        pdf = pdf or Util.contains(mime, "/pdf")
    end
    local formats = epub and pdf and "EPUB, PDF" or epub and "EPUB" or pdf and "PDF" or nil
    local size = formats and #files == 1 and tonumber(files[1].size)
    return formats, size and size > 0 and size or nil
end

--- Loaned e-books (KOReader cannot play audiobooks): { palm_id, variant_palm_id, title, authors, end_time, formats, size }
function Palm.parseRents(data)
    local rents = {}
    for _, book in ipairs(type(data.results) == "table" and data.results or {}) do
        local id = (type(book.palm_id) == "number" or type(book.palm_id) == "string") and tonumber(book.palm_id)
        if id and book.item_type ~= "audiobook" then
            local variant = book.variant_palm_id
            variant = (type(variant) == "number" or type(variant) == "string") and tonumber(variant) or 1
            local formats, size = filesOf(book)
            rents[#rents + 1] = { palm_id = id, variant_palm_id = variant, title = text(book.title),
                authors = Palm.authors(book), end_time = text(book.end_time), formats = formats, size = size }
        end
    end
    return rents
end

--- List of loans (see parseRents) or nil, error.
function Palm:rents()
    -- the server refreshes the loans from the libraries first, which can take a while
    local data, err = self:_get("/rents/?refresh", 120, 300)
    if not data then
        return nil, err
    end
    return Palm.parseRents(data)
end

-- --- download -------------------------------------------------------------------

local function extension(headers)
    local ctype = (headers["content-type"] or ""):lower()
    if ctype:find("/epub", 1, true) then
        return ".epub"
    elseif ctype:find("/pdf", 1, true) then
        return ".pdf"
    end
    local disposition = headers["content-disposition"] or ""
    local ext = disposition:match('filename="?[^";]+(%.[^";%.]+)"?')
    if ext then
        return ext:lower()
    end
    return ".epub"
end

--- Download the loan into dir. Returns the file name, or nil, error message.
function Palm:download(book, dir)
    local info, err = self:_get(string.format("/v3/books/file/%s/%s/", book.palm_id, book.variant_palm_id or 1), 30, 60)
    if not info then
        return nil, err
    end
    if info.status ~= true or not text(info.file) then
        return nil, "pending"
    end
    local query = info.file:match("%?(.*)$") or ""
    local params = Util.parseQuery(query)
    local basename = Util.safeName(params.filename, "book-" .. tostring(book.palm_id))
    local url = info.file
    if params.url and params.url:lower():find("^https://cdn%.palmknihy%.cz") then
        url = params.url
    end

    local part = dir .. "/" .. basename .. ".part"
    local fh, ferr = io.open(part, "wb")
    if not fh then
        return nil, "write: " .. tostring(ferr)
    end
    local r, rerr = request({ url = url, sink = Http.fileSink(fh), total_timeout = 600 })
    -- the sink closes the file when the body is complete; closing twice is harmless
    pcall(fh.close, fh)
    if not r then
        os.remove(part)
        return nil, rerr
    end
    if r.code >= 300 then
        os.remove(part)
        return nil, (r.code >= 500 and "Palmknihy: HTTP " or "HTTP ") .. r.code
    end
    local filename = basename .. extension(r.headers)
    local final = dir .. "/" .. filename
    os.remove(final)
    local ok, mverr = os.rename(part, final)
    if not ok then
        os.remove(part)
        return nil, "write: " .. tostring(mverr)
    end
    return filename
end

-- --- public pages of books --------------------------------------------------------

-- A text of the structured data (JSON-LD) of a book page, from the first block that has it. Lines stay lines.
local function pageText(html, key)
    for json in html:gmatch("application/ld%+json[^>]*>(.-)</script") do
        local data = decode(json)
        local value = data and text(data[key])
        if value then
            local lines = {}
            value = value:gsub("<[bB][rR]%s*/?>", "\n"):gsub("</[pP]>", "\n")
            for line in value:gmatch("[^\r\n]+") do
                line = Util.text(line)
                if line ~= "" then
                    lines[#lines + 1] = line
                end
            end
            return table.concat(lines, "\n")
        end
    end
    return ""
end

local function pageFormats(html)
    local list = html:match('data%-cy="detail%-formats".-<ul[^>]*>(.-)</ul>')
    list = list and list:match("<li>(.-)</li>")
    local has = {}
    for word in Util.text(list or ""):lower():gmatch("%w+") do
        has[word] = true
    end
    return has.epub and has.pdf and "EPUB, PDF" or has.epub and "EPUB" or has.pdf and "PDF" or has.mobi and "MOBI" or nil
end

--- { description, title, formats } from the page of a book; formats is nil when the page does not say.
function Palm.parseBookPage(html)
    return { description = pageText(html, "description"), title = pageText(html, "name"), formats = pageFormats(html) }
end

--- What the shop says about the book, without a login. Returns the page (see parseBookPage; empty for a book that the
--- shop does not have) or nil, error.
function Palm.bookPage(palm_id)
    local r, err = request({ url = string.format("https://www.palmknihy.cz/kniha/%d", palm_id),
        timeout = 10, total_timeout = 20 })
    if not r then
        return nil, err
    end
    if r.code ~= 200 and r.code ~= 404 then
        return nil, "HTTP " .. r.code
    end
    return Palm.parseBookPage(r.code == 200 and r.body or "")
end

--- The cover as the data of a picture, or nil, error.
function Palm.cover(palm_id)
    local r, err = request({ url = string.format("https://core.palmknihy.cz/api/books/%d/cover/400", palm_id),
        timeout = 10, total_timeout = 30 })
    if not r then
        return nil, err
    end
    if r.code ~= 200 or #r.body < 4 or r.body:match("^%s*[{<]") then
        return nil, "HTTP " .. r.code
    end
    return r.body
end

return Palm
