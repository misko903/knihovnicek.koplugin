-- Minisign signatures (https://jedisct1.github.io/minisign/), only verifying: BLAKE2b-512 of the data signed with
-- Ed25519. Needs LuaJIT (KOReader has it) and no other library, so it works the same on every reader.
-- The curve arithmetic follows TweetNaCl (public domain); numbers mod 2^255-19 are 16 limbs of 16 bits.
local bit = require("bit")
local ffi = require("ffi")

local band, bor, bxor, bnot = bit.band, bit.bor, bit.bxor, bit.bnot
local rshift, lshift, ror, bswap = bit.rshift, bit.lshift, bit.ror, bit.bswap
local floor = math.floor

local Signature = {}

local u64 = ffi.typeof("uint64_t[?]")

-- --- hashes -------------------------------------------------------------------

local K = u64(80, {
    0x428a2f98d728ae22ULL, 0x7137449123ef65cdULL, 0xb5c0fbcfec4d3b2fULL,
    0xe9b5dba58189dbbcULL, 0x3956c25bf348b538ULL, 0x59f111f1b605d019ULL,
    0x923f82a4af194f9bULL, 0xab1c5ed5da6d8118ULL, 0xd807aa98a3030242ULL,
    0x12835b0145706fbeULL, 0x243185be4ee4b28cULL, 0x550c7dc3d5ffb4e2ULL,
    0x72be5d74f27b896fULL, 0x80deb1fe3b1696b1ULL, 0x9bdc06a725c71235ULL,
    0xc19bf174cf692694ULL, 0xe49b69c19ef14ad2ULL, 0xefbe4786384f25e3ULL,
    0x0fc19dc68b8cd5b5ULL, 0x240ca1cc77ac9c65ULL, 0x2de92c6f592b0275ULL,
    0x4a7484aa6ea6e483ULL, 0x5cb0a9dcbd41fbd4ULL, 0x76f988da831153b5ULL,
    0x983e5152ee66dfabULL, 0xa831c66d2db43210ULL, 0xb00327c898fb213fULL,
    0xbf597fc7beef0ee4ULL, 0xc6e00bf33da88fc2ULL, 0xd5a79147930aa725ULL,
    0x06ca6351e003826fULL, 0x142929670a0e6e70ULL, 0x27b70a8546d22ffcULL,
    0x2e1b21385c26c926ULL, 0x4d2c6dfc5ac42aedULL, 0x53380d139d95b3dfULL,
    0x650a73548baf63deULL, 0x766a0abb3c77b2a8ULL, 0x81c2c92e47edaee6ULL,
    0x92722c851482353bULL, 0xa2bfe8a14cf10364ULL, 0xa81a664bbc423001ULL,
    0xc24b8b70d0f89791ULL, 0xc76c51a30654be30ULL, 0xd192e819d6ef5218ULL,
    0xd69906245565a910ULL, 0xf40e35855771202aULL, 0x106aa07032bbd1b8ULL,
    0x19a4c116b8d2d0c8ULL, 0x1e376c085141ab53ULL, 0x2748774cdf8eeb99ULL,
    0x34b0bcb5e19b48a8ULL, 0x391c0cb3c5c95a63ULL, 0x4ed8aa4ae3418acbULL,
    0x5b9cca4f7763e373ULL, 0x682e6ff3d6b2b8a3ULL, 0x748f82ee5defb2fcULL,
    0x78a5636f43172f60ULL, 0x84c87814a1f0ab72ULL, 0x8cc702081a6439ecULL,
    0x90befffa23631e28ULL, 0xa4506cebde82bde9ULL, 0xbef9a3f7b2c67915ULL,
    0xc67178f2e372532bULL, 0xca273eceea26619cULL, 0xd186b8c721c0c207ULL,
    0xeada7dd6cde0eb1eULL, 0xf57d4f7fee6ed178ULL, 0x06f067aa72176fbaULL,
    0x0a637dc5a2c898a6ULL, 0x113f9804bef90daeULL, 0x1b710b35131c471bULL,
    0x28db77f523047d84ULL, 0x32caab7b40c72493ULL, 0x3c9ebe0a15c9bebcULL,
    0x431d67c49c100d4cULL, 0x4cc5d4becb3e42b6ULL, 0x597f299cfc657e2aULL,
    0x5fcb6fab3ad6faecULL, 0x6c44198c4a475817ULL,
})
local IV = u64(8, {
    0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL, 0x3c6ef372fe94f82bULL,
    0xa54ff53a5f1d36f1ULL, 0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL,
    0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL,
})

function Signature.sha512(data)
    local len = #data
    local pad = (111 - len) % 128
    data = data .. "\128" .. ("\0"):rep(pad + 8)
        .. string.char(0, 0, 0, floor(len / 0x20000000) % 256, floor(len / 0x200000) % 256,
            floor(len / 0x2000) % 256, floor(len / 0x20) % 256, len * 8 % 256)
    local h, w = u64(8), u64(80)
    ffi.copy(h, IV, 64)
    for pos = 0, #data - 128, 128 do
        ffi.copy(w, data:sub(pos + 1, pos + 128), 128)
        for i = 0, 15 do
            w[i] = bswap(w[i])
        end
        for i = 16, 79 do
            local x, y = w[i - 15], w[i - 2]
            w[i] = w[i - 16] + bxor(ror(x, 1), ror(x, 8), rshift(x, 7)) + w[i - 7]
                + bxor(ror(y, 19), ror(y, 61), rshift(y, 6))
        end
        local a, b, c, d, e, f, g, hh = h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7]
        for i = 0, 79 do
            local t1 = hh + bxor(ror(e, 14), ror(e, 18), ror(e, 41)) + bxor(band(e, f), band(bnot(e), g)) + K[i] + w[i]
            local t2 = bxor(ror(a, 28), ror(a, 34), ror(a, 39)) + bxor(band(a, b), band(a, c), band(b, c))
            hh, g, f, e, d, c, b, a = g, f, e, d + t1, c, b, a, t1 + t2
        end
        h[0], h[1], h[2], h[3] = h[0] + a, h[1] + b, h[2] + c, h[3] + d
        h[4], h[5], h[6], h[7] = h[4] + e, h[5] + f, h[6] + g, h[7] + hh
    end
    for i = 0, 7 do
        h[i] = bswap(h[i])
    end
    return ffi.string(h, 64)
end

local SIGMA = {
    { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
    { 14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3 },
    { 11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4 },
    { 7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8 },
    { 9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13 },
    { 2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9 },
    { 12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11 },
    { 13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10 },
    { 6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5 },
    { 10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0 },
}

local function mix(v, a, b, c, d, x, y)
    v[a] = v[a] + v[b] + x
    v[d] = ror(bxor(v[d], v[a]), 32)
    v[c] = v[c] + v[d]
    v[b] = ror(bxor(v[b], v[c]), 24)
    v[a] = v[a] + v[b] + y
    v[d] = ror(bxor(v[d], v[a]), 16)
    v[c] = v[c] + v[d]
    v[b] = ror(bxor(v[b], v[c]), 63)
end

function Signature.blake2b(data)
    local h, v, m = u64(8), u64(16), u64(16)
    ffi.copy(h, IV, 64)
    h[0] = bxor(h[0], 0x01010040ULL)
    local len, pos = #data, 0
    repeat
        local size = math.min(128, len - pos)
        local last = pos + size >= len
        ffi.fill(m, 128)
        ffi.copy(m, data:sub(pos + 1, pos + size), size)
        pos = pos + size
        ffi.copy(v, h, 64)
        ffi.copy(v + 8, IV, 64)
        v[12] = bxor(v[12], ffi.cast("uint64_t", pos))
        if last then
            v[14] = bnot(v[14])
        end
        for round = 0, 11 do
            local s = SIGMA[round % 10 + 1]
            mix(v, 0, 4, 8, 12, m[s[1]], m[s[2]])
            mix(v, 1, 5, 9, 13, m[s[3]], m[s[4]])
            mix(v, 2, 6, 10, 14, m[s[5]], m[s[6]])
            mix(v, 3, 7, 11, 15, m[s[7]], m[s[8]])
            mix(v, 0, 5, 10, 15, m[s[9]], m[s[10]])
            mix(v, 1, 6, 11, 12, m[s[11]], m[s[12]])
            mix(v, 2, 7, 8, 13, m[s[13]], m[s[14]])
            mix(v, 3, 4, 9, 14, m[s[15]], m[s[16]])
        end
        for i = 0, 7 do
            h[i] = bxor(h[i], v[i], v[i + 8])
        end
    until last
    return ffi.string(h, 64)
end

-- --- Ed25519 --------------------------------------------------------------------

local function gf(init)
    local r = {}
    for i = 1, 16 do
        r[i] = init and init[i] or 0
    end
    return r
end

local GF0 = gf()
local GF1 = gf({ 1 })
local D = { 0x78a3, 0x1359, 0x4dca, 0x75eb, 0xd8ab, 0x4141, 0x0a4d, 0x0070,
    0xe898, 0x7779, 0x4079, 0x8cc7, 0xfe73, 0x2b6f, 0x6cee, 0x5203 }
local D2 = { 0xf159, 0x26b2, 0x9b94, 0xebd6, 0xb156, 0x8283, 0x149a, 0x00e0,
    0xd130, 0xeef3, 0x80f2, 0x198e, 0xfce7, 0x56df, 0xd9dc, 0x2406 }
local X = { 0xd51a, 0x8f25, 0x2d60, 0xc956, 0xa7b2, 0x9525, 0xc760, 0x692c,
    0xdc5c, 0xfdd6, 0xe231, 0xc0a4, 0x53fe, 0xcd6e, 0x36d3, 0x2169 }
local Y = { 0x6658, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666,
    0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666 }
local I = { 0xa0b0, 0x4a0e, 0x1b27, 0xc4ee, 0xe478, 0xad2f, 0x1806, 0x2f43,
    0xd7a7, 0x3dfb, 0x0099, 0x2b4d, 0xdf0b, 0x4fc1, 0x2480, 0x2b83 }

local function carry(o)
    for i = 1, 16 do
        local c = floor(o[i] / 65536)
        o[i] = o[i] - c * 65536
        if i < 16 then
            o[i + 1] = o[i + 1] + c
        else
            o[1] = o[1] + 38 * c
        end
    end
end

local function add(a, b)
    local o = {}
    for i = 1, 16 do
        o[i] = a[i] + b[i]
    end
    return o
end

local function sub(a, b)
    local o = {}
    for i = 1, 16 do
        o[i] = a[i] - b[i]
    end
    return o
end

-- Every limb stays far below 2^53, so doubles are exact.
local function mul(a, b)
    local t = {}
    for i = 1, 31 do
        t[i] = 0
    end
    for i = 1, 16 do
        local x = a[i]
        for j = 1, 16 do
            t[i + j - 1] = t[i + j - 1] + x * b[j]
        end
    end
    local o = {}
    for i = 1, 15 do
        o[i] = t[i] + 38 * t[i + 16]
    end
    o[16] = t[16]
    carry(o)
    carry(o)
    return o
end

local function pack(n)
    local t = gf(n)
    carry(t)
    carry(t)
    carry(t)
    for _ = 1, 2 do
        local m = { t[1] - 0xffed }
        for i = 2, 15 do
            m[i] = t[i] - 0xffff - floor(m[i - 1] / 65536) % 2
            m[i - 1] = m[i - 1] % 65536
        end
        m[16] = t[16] - 0x7fff - floor(m[15] / 65536) % 2
        m[15] = m[15] % 65536
        if m[16] >= 0 then
            t = m
        end
    end
    local bytes = {}
    for i = 1, 16 do
        bytes[i] = string.char(t[i] % 256, floor(t[i] / 256))
    end
    return table.concat(bytes)
end

local function unpack25519(s)
    local o = {}
    for i = 1, 16 do
        o[i] = s:byte(2 * i - 1) + 256 * s:byte(2 * i)
    end
    o[16] = o[16] % 32768
    return o
end

local function power(a, last, skip)
    local c = gf(a)
    for i = last, 0, -1 do
        c = mul(c, c)
        if not skip[i] then
            c = mul(c, a)
        end
    end
    return c
end

local function inverse(a) return power(a, 253, { [2] = true, [4] = true }) end
local function pow2523(a) return power(a, 250, { [1] = true }) end
local function parity(a) return pack(a):byte(1) % 2 end

-- points are { X, Y, Z, T }
local function addPoints(p, q)
    local a = mul(sub(p[2], p[1]), sub(q[2], q[1]))
    local b = mul(add(p[1], p[2]), add(q[1], q[2]))
    local c = mul(mul(p[4], q[4]), D2)
    local d = mul(p[3], q[3])
    d = add(d, d)
    local e, f, g, h = sub(b, a), sub(d, c), add(d, c), add(b, a)
    return { mul(e, f), mul(h, g), mul(g, f), mul(e, h) }
end

-- Only public values are used here, so the time may depend on them.
local function multiply(q, scalar)
    local p = { GF0, GF1, GF1, GF0 }
    for i = 255, 0, -1 do
        p = addPoints(p, p)
        if floor(scalar[floor(i / 8) + 1] / 2 ^ (i % 8)) % 2 == 1 then
            p = addPoints(p, q)
        end
    end
    return p
end

local function packPoint(p)
    local zi = inverse(p[3])
    local s = pack(mul(p[2], zi))
    return s:sub(1, 31) .. string.char(s:byte(32) + 128 * parity(mul(p[1], zi)))
end

-- The point -A of a public key, or nil when the key is not a point.
local function unpackNegative(key)
    local y = unpack25519(key)
    local num = mul(y, y)
    local den = mul(num, D)
    num = sub(num, GF1)
    den = add(GF1, den)
    local den2 = mul(den, den)
    local den4 = mul(den2, den2)
    local t = mul(mul(mul(den4, den2), num), den)
    t = mul(mul(mul(pow2523(t), num), den), den)
    local x = mul(t, den)
    if pack(mul(mul(x, x), den)) ~= pack(num) then
        x = mul(x, I)
    end
    if pack(mul(mul(x, x), den)) ~= pack(num) then
        return nil
    end
    if parity(x) == floor(key:byte(32) / 128) then
        x = sub(GF0, x)
    end
    return { x, y, GF1, mul(x, y) }
end

local L = { 0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10 }

-- 64 bytes, little endian -> 32 bytes mod L
local function reduce(hash)
    local r = {}
    for i = 1, 32 do
        r[i] = 0
    end
    for i = 64, 1, -1 do
        -- r = r * 256 + byte, then minus the multiple of L that its top byte estimates
        for j = 33, 2, -1 do
            r[j] = r[j - 1]
        end
        r[1] = hash:byte(i)
        for _ = 1, 3 do
            local q = floor((r[33] * 256 + r[32]) / 0x11)
            if q > 0 then
                local c = 0
                for j = 1, 33 do
                    local v = r[j] - q * (L[j] or 0) + c
                    c = floor(v / 256)
                    r[j] = v - c * 256
                end
            end
        end
        r[33] = r[33] or 0
    end
    return r
end

local function belowL(s)
    for i = 32, 1, -1 do
        if s:byte(i) ~= L[i] then
            return s:byte(i) < L[i]
        end
    end
    return false
end

function Signature.ed25519(signature, key, message)
    if #signature ~= 64 or #key ~= 32 or not belowL(signature:sub(33)) then
        return false
    end
    local a = unpackNegative(key)
    if not a then
        return false
    end
    local r = signature:sub(1, 32)
    local p = multiply(a, reduce(Signature.sha512(r .. key .. message)))
    local base = { X, Y, GF1, mul(X, Y) }
    return packPoint(addPoints(p, multiply(base, { signature:byte(33, 64) }))) == r
end

-- --- minisign -------------------------------------------------------------------

local ABC = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

--- Standard base64 with padding; nil for anything else.
function Signature.decode64(s)
    if #s == 0 or #s % 4 ~= 0 then
        return nil
    end
    local out, bits, have = {}, 0, 0
    for c in s:gsub("==?$", ""):gmatch(".") do
        local v = ABC:find(c, 1, true)
        if not v then
            return nil
        end
        bits, have = bor(lshift(band(bits, 0xffff), 6), v - 1), have + 6
        if have >= 8 then
            have = have - 8
            out[#out + 1] = string.char(band(rshift(bits, have), 0xff))
        end
    end
    return table.concat(out)
end

--- Is data signed in minisig with one of the keys (second lines of .pub files) and exactly this trusted comment?
function Signature.verify(data, minisig, keys, comment)
    local lines = {}
    for line in (minisig .. "\n"):gmatch("(.-)\r?\n") do
        lines[#lines + 1] = line
    end
    local sig, global = Signature.decode64(lines[2] or ""), Signature.decode64(lines[4] or "")
    if not sig or #sig ~= 74 or sig:sub(1, 2) ~= "ED" or not global or #global ~= 64
        or lines[3] ~= "trusted comment: " .. comment then
        return false
    end
    local hash
    for _, text in ipairs(keys) do
        local key = Signature.decode64(text)
        if key and #key == 42 and key:sub(1, 2) == "Ed" and key:sub(3, 10) == sig:sub(3, 10) then
            hash = hash or Signature.blake2b(data)
            local public = key:sub(11)
            if Signature.ed25519(sig:sub(11), public, hash)
                and Signature.ed25519(global, public, sig:sub(11) .. comment) then
                return true
            end
        end
    end
    return false
end

return Signature
