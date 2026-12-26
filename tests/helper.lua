-- Checks and a fake network for the tests.
local t = { failed = 0, count = 0 }

function t.eq(actual, expected, name)
    t.count = t.count + 1
    if actual ~= expected then
        t.failed = t.failed + 1
        print(string.format("FAIL %s: expected %s, got %s", name, tostring(expected), tostring(actual)))
    end
end

function t.ok(value, name)
    t.eq(value and true or false, true, name)
end

function t.read(path)
    local fh = assert(io.open(path, "rb"))
    local data = fh:read("*a")
    fh:close()
    return data
end

--- Answers of the network in their order; calls = { { method, url, body, cookie }, ... }
function t.net()
    local n = { calls = {}, answers = {} }
    function n.page(body, code, headers) n.answers[#n.answers + 1] = { body, code or 200, headers or {} } end
    function n.redirect(location) n.page("", 302, { location = location }) end
    function n.fail(err) n.answers[#n.answers + 1] = { err = err } end
    function n.count(method, part)
        local c = 0
        for _, call in ipairs(n.calls) do
            c = c + ((call.method == method and call.url:find(part, 1, true)) and 1 or 0)
        end
        return c
    end
    function n.last() return n.calls[#n.calls] end
    require("nk_http").transport = function(reqt)
        n.calls[#n.calls + 1] = { method = reqt.method, url = reqt.url, body = reqt.source and reqt.source() or "",
            cookie = reqt.headers["Cookie"] }
        local a = table.remove(n.answers, 1)
        if not a or a.err then
            return nil, a and a.err or "no answer"
        end
        reqt.sink(a[1])
        return 1, a[2], a[3]
    end
    return n
end

return t
