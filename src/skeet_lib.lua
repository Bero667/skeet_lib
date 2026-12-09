--[[
    skeet_lib - a gamesense-style menu for the Matcha Luau VM.
    by panikew - https://github.com/panikew/skeet_lib

    Written from scratch. Geometry, colours and widget behaviour follow the
    measurements documented in github.com/NotOnii/gamesense-menu (a DX9 study of
    the original menu); no code or assets from it are included.

    Matcha draws through the Drawing library only, so:
      - flat fills are pooled Squares, vertical gradients are 1px rows,
      - text is rendered into PNGs from glyphs baked at build time (GDI Verdana),
      - wide gradients and the dithered background are generated PNGs.
    The library exposes itself as _G.SkeetLib (loadstring return values are lost).
]]

local FONTS = __FONTS__

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local band, bor, bxor, rshift, lshift = bit32.band, bit32.bor, bit32.bxor, bit32.rshift, bit32.lshift
local schar, sbyte, ssub, srep, concat = string.char, string.byte, string.sub, string.rep, table.concat

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

local Library = {
    Windows = {},
    Accent = 0x9ECA2A,
    LayoutLocked = false,
    Capturing = false,
    Unloaded = false,
    Name = "skeet",
}

local function clamp(v, a, b) if v < a then return a elseif v > b then return b end return v end
local function now() return os.clock() end

---------------------------------------------------------------- colour helpers
-- colours are 0xRRGGBB integers, alpha is a separate 0..255 value

local function chan(c) return rshift(c, 16) % 256, rshift(c, 8) % 256, c % 256 end
local function rgb(r, g, b) return clamp(floor(r + 0.5), 0, 255) * 65536 + clamp(floor(g + 0.5), 0, 255) * 256 + clamp(floor(b + 0.5), 0, 255) end
local function gray(v) return v * 65793 end
local function csub(c, n) local r, g, b = chan(c) return rgb(max(r - n, 0), max(g - n, 0), max(b - n, 0)) end
local function cadd(c, n) local r, g, b = chan(c) return rgb(min(r + n, 255), min(g + n, 255), min(b + n, 255)) end
local function fromColor3(c) return rgb(c.R * 255, c.G * 255, c.B * 255) end

local C3 = {}
local function c3(c)
    local v = C3[c]
    if not v then
        local r, g, b = chan(c)
        v = Color3.fromRGB(r, g, b)
        C3[c] = v
    end
    return v
end

---------------------------------------------------------------- PNG encoder
-- stored (uncompressed) deflate; small images are built on demand and cached

local CRC = {}
for i = 0, 255 do
    local c = i
    for _ = 1, 8 do
        if band(c, 1) == 1 then c = bxor(0xEDB88320, rshift(c, 1)) else c = rshift(c, 1) end
    end
    CRC[i] = c
end

local function crc32(s)
    local c = 0xFFFFFFFF
    for i = 1, #s do
        c = bxor(CRC[band(bxor(c, sbyte(s, i)), 255)], rshift(c, 8))
    end
    return bxor(c, 0xFFFFFFFF)
end

local function be32(n)
    return schar(band(rshift(n, 24), 255), band(rshift(n, 16), 255), band(rshift(n, 8), 255), band(n, 255))
end

local function pngChunk(kind, data)
    return be32(#data) .. kind .. data .. be32(crc32(kind .. data))
end

-- raw = scanlines already prefixed with filter byte 0; ctype 6 = RGBA, 0 = gray
local function pngEncode(w, h, ctype, raw)
    local a, b = 1, 0
    for i = 1, #raw do
        a = (a + sbyte(raw, i)) % 65521
        b = (b + a) % 65521
    end
    local parts = { "\120\1" }
    local pos, len = 1, #raw
    repeat
        local n = min(65535, len - pos + 1)
        local last = (pos + n > len) and 1 or 0
        local nn = bxor(n, 0xFFFF)
        parts[#parts + 1] = schar(last, band(n, 255), rshift(n, 8), band(nn, 255), rshift(nn, 8)) .. ssub(raw, pos, pos + n - 1)
        pos = pos + n
    until pos > len
    parts[#parts + 1] = be32(b * 65536 + a)
    return "\137PNG\r\n\26\n"
        .. pngChunk("IHDR", be32(w) .. be32(h) .. schar(8, ctype, 0, 0, 0))
        .. pngChunk("IDAT", concat(parts))
        .. pngChunk("IEND", "")
end

-- pixel(x, y) -> r, g, b, a (0..255)
local function pngFrom(w, h, pixel)
    local rows = {}
    for y = 0, h - 1 do
        local row = { "\0" }
        for x = 0, w - 1 do
            local r, g, b, a = pixel(x, y)
            if a <= 0 then
                row[x + 2] = "\0\0\0\0"
            else
                row[x + 2] = schar(clamp(floor(r + 0.5), 0, 255), clamp(floor(g + 0.5), 0, 255), clamp(floor(b + 0.5), 0, 255), clamp(floor(a + 0.5), 0, 255))
            end
        end
        rows[y + 1] = concat(row)
    end
    return pngEncode(w, h, 6, concat(rows))
end

---------------------------------------------------------------- fonts

local Font = {}
for style, set in pairs(FONTS) do
    local glyphs = {}
    for code, a, b, c, hex in string.gmatch(set.data, "(%d+),(%-?%d+),(%d+),(%-?%d+),(%x*);") do
        glyphs[tonumber(code)] = { a = tonumber(a), b = tonumber(b), c = tonumber(c), hex = hex }
    end
    Font[style] = { h = set.h, g = glyphs }
end
-- fonts baked before the indicator font existed: fall back to bold Verdana
Font.indicator = Font.indicator or Font.bold

local function glyph(f, code)
    local g = f.g[code] or f.g[63]
    if not g.al then
        local al, hex = {}, g.hex
        for i = 1, #hex / 2 do
            al[i] = tonumber(ssub(hex, i * 2 - 1, i * 2), 16)
        end
        g.al = al
    end
    return g
end

local function textWidth(s, style)
    local f = Font[style or "regular"]
    local w = 0
    for i = 1, #s do
        local g = f.g[sbyte(s, i)] or f.g[63]
        w = w + g.a + g.b + g.c
    end
    return w
end

-- cut a string the way the menu does when it has a pixel limit
local function textFit(s, style, limit)
    local f = Font[style or "regular"]
    local pen = 0
    for i = 1, #s do
        local g = f.g[sbyte(s, i)] or f.g[63]
        if pen + g.a + g.b >= limit then return ssub(s, 1, i - 1) end
        pen = pen + g.a + g.b + g.c
    end
    return s
end

-- text image with its effect baked in. fx: nil, "shadow" (+1,+1 at min(a,128)),
-- "outline4" (four diagonal copies of 0x0c0c0c), "outline" (flat 0xDC ring, hotkey font)
local function buildText(s, style, col, alpha, fx)
    local f = Font[style]
    local H = f.h
    local pen, minx, maxx = 0, 0, 0
    local placed = {}
    for i = 1, #s do
        local g = glyph(f, sbyte(s, i))
        local gx = pen + g.a
        placed[#placed + 1] = g
        placed[#placed + 1] = gx
        if gx < minx then minx = gx end
        if gx + g.b > maxx then maxx = gx + g.b end
        pen = pen + g.a + g.b + g.c
    end
    if pen > maxx then maxx = pen end
    local e = fx and 1 or 0
    local W, Ht = max(maxx - minx + e * 2, 1), H + e * 2
    local cov = {}
    for i = 1, #placed, 2 do
        local g, gx = placed[i], placed[i + 1]
        local gw, al = g.b, g.al
        local ox = gx - minx + e
        for y = 0, H - 1 do
            local base, row = y * gw, (y + e) * W + ox
            for x = 0, gw - 1 do
                local v = al[base + x + 1]
                if v > 0 then
                    local k = row + x
                    if (cov[k] or 0) < v then cov[k] = v end
                end
            end
        end
    end
    local cr, cg, cb = chan(col)
    local ta = alpha / 255
    local data = pngFrom(W, Ht, function(x, y)
        local v = cov[y * W + x] or 0
        local at = v / 255 * ta
        local r, g, b, a = 0, 0, 0, 0
        if fx == "shadow" then
            local sv = (x > 0 and y > 0) and (cov[(y - 1) * W + x - 1] or 0) or 0
            a = sv / 255 * (min(alpha, 128) / 255)
            r, g, b = 1, 1, 1
        elseif fx == "outline4" then
            for _, d in ipairs({ { 1, 1 }, { -1, -1 }, { -1, 1 }, { 1, -1 } }) do
                local sx, sy = x - d[1], y - d[2]
                local sv = (sx >= 0 and sx < W and sy >= 0 and sy < Ht) and (cov[sy * W + sx] or 0) or 0
                local sa = sv / 255 * ta
                if sa > 0 then
                    local na = sa + a * (1 - sa)
                    r = (12 * sa + r * a * (1 - sa)) / na
                    g, b = r, r
                    a = na
                end
            end
        elseif fx == "outline" then
            if v == 0 then
                for oy = -1, 1 do
                    for ox = -1, 1 do
                        local sx, sy = x + ox, y + oy
                        if sx >= 0 and sx < W and sy >= 0 and sy < Ht and (cov[sy * W + sx] or 0) > 0 then a = 0xDC / 255 * ta end
                    end
                end
            end
        end
        if at > 0 then
            local na = at + a * (1 - at)
            r = (cr * at + r * a * (1 - at)) / na
            g = (cg * at + g * a * (1 - at)) / na
            b = (cb * at + b * a * (1 - at)) / na
            a = na
        end
        return r, g, b, a * 255
    end)
    return data, minx - e, -e, W, Ht
end

---------------------------------------------------------------- draw pool
-- immediate mode over pooled Drawing objects; only changed properties are written

local Draw = {
    rects = {}, nr = 0,
    sets = {}, touched = {}, prevTouched = {},
    data = {}, dataCount = 0,
    meta = {},
    frame = 0, z = 0, alpha = 1,
    clip = nil, dead = false,
}

local function drawBegin()
    Draw.frame = Draw.frame + 1
    Draw.nr = 0
    Draw.z = 0
    Draw.prevTouched, Draw.touched = Draw.touched, {}
end

local function drawEnd()
    local rects = Draw.rects
    for i = Draw.nr + 1, #rects do
        local o = rects[i]
        if o.v then o.d.Visible = false o.v = false end
    end
    local frame = Draw.frame
    for set in pairs(Draw.prevTouched) do
        local n = set.frame == frame and set.n or 0
        for i = n + 1, #set do
            local o = set[i]
            if o.v then o.d.Visible = false o.v = false end
        end
    end
    if frame % 300 == 0 then
        -- drop image objects nobody drew for a while, and cached data past the cap
        for key, set in pairs(Draw.sets) do
            if frame - set.frame > 600 then
                for i = 1, #set do pcall(function() set[i].d:Remove() end) end
                Draw.sets[key] = nil
            end
        end
        if Draw.dataCount > 900 then
            local n = 0
            for key in pairs(Draw.data) do
                local set = Draw.sets[key]
                if not set or frame - set.frame > 120 then
                    Draw.data[key] = nil
                    Draw.meta[key] = nil
                else
                    n = n + 1
                end
            end
            Draw.dataCount = n
        end
    end
end

local function rect(x, y, w, h, c, a)
    if w <= 0 or h <= 0 then return end
    local cl = Draw.clip
    if cl then
        local x2, y2 = min(x + w, cl[3]), min(y + h, cl[4])
        x, y = max(x, cl[1]), max(y, cl[2])
        w, h = x2 - x, y2 - y
        if w <= 0 or h <= 0 then return end
    end
    local op = (a or 255) / 255 * Draw.alpha
    if op <= 0 then return end
    local n = Draw.nr + 1
    Draw.nr = n
    local o = Draw.rects[n]
    if not o then
        local d = Drawing.new("Square")
        d.Visible = false
        d.Filled = true
        d.Thickness = 1
        o = { d = d, v = false }
        Draw.rects[n] = o
    end
    local d = o.d
    if o.x ~= x or o.y ~= y then d.Position = Vector2.new(x, y) o.x, o.y = x, y end
    if o.w ~= w or o.h ~= h then d.Size = Vector2.new(w, h) o.w, o.h = w, h end
    if o.c ~= c then d.Color = c3(c) o.c = c end
    if o.a ~= op then d.Transparency = op o.a = op end
    local z = Draw.z + 1
    Draw.z = z
    if o.z ~= z then d.ZIndex = z o.z = z end
    if not o.v then d.Visible = true o.v = true end
end

local function outline(x, y, w, h, c, a)
    rect(x, y, w, 1, c, a)
    rect(x, y + h - 1, w, 1, c, a)
    rect(x, y + 1, 1, h - 2, c, a)
    rect(x + w - 1, y + 1, 1, h - 2, c, a)
end

-- vertical gradient as rows, sampled at pixel centres like a vertex-coloured quad
local function gradV(x, y, w, h, ct, cb, at, ab)
    if w <= 0 or h <= 0 then return end
    at, ab = at or 255, ab or at or 255
    local r1, g1, b1 = chan(ct)
    local r2, g2, b2 = chan(cb)
    for i = 0, h - 1 do
        local t = (i + 0.5) / h
        rect(x, y + i, w, 1, rgb(r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t), floor(at + (ab - at) * t + 0.5))
    end
end

-- generated image; build() returns png, ox, oy, w, h (offset/size relative to x, y)
-- sw, sh stretch the image instead of drawing it at its own size
local function image(key, build, x, y, a, sw, sh)
    local data = Draw.data[key]
    local meta = Draw.meta[key]
    if not data then
        local ok, d, ox, oy, w, h = pcall(build)
        if not ok or not d then return end
        data = d
        meta = { ox, oy, w, h }
        Draw.data[key] = data
        Draw.meta[key] = meta
        Draw.dataCount = Draw.dataCount + 1
    end
    x, y = x + meta[1], y + meta[2]
    local w, h = sw or meta[3], sh or meta[4]
    local cl = Draw.clip
    if cl and (x < cl[1] or y < cl[2] or x + w > cl[3] or y + h > cl[4]) then return end
    local op = (a or 255) / 255 * Draw.alpha
    if op <= 0 then return end
    local set = Draw.sets[key]
    if not set then
        set = { frame = 0, n = 0 }
        Draw.sets[key] = set
    end
    if set.frame ~= Draw.frame then set.frame = Draw.frame set.n = 0 end
    Draw.touched[set] = true
    local n = set.n + 1
    set.n = n
    local o = set[n]
    if not o then
        local d = Drawing.new("Image")
        d.Visible = false
        local ok = pcall(function() d.Data = data end)
        if not ok then d:Remove() set.n = n - 1 return end
        o = { d = d, v = false }
        set[n] = o
    end
    local d = o.d
    if o.x ~= x or o.y ~= y then d.Position = Vector2.new(x, y) o.x, o.y = x, y end
    if o.w ~= w or o.h ~= h then d.Size = Vector2.new(w, h) o.w, o.h = w, h end
    if o.a ~= op then d.Transparency = op o.a = op end
    local z = Draw.z + 1
    Draw.z = z
    if o.z ~= z then d.ZIndex = z o.z = z end
    if not o.v then d.Visible = true o.v = true end
end

-- text at (x, y) = top of the glyph cell, like GDI TextOut
local function text(x, y, s, style, col, alpha, fx, limit)
    if s == nil then return end
    s = tostring(s)
    if limit then s = textFit(s, style, limit - x) end
    if s == "" then return end
    alpha = alpha or 255
    local key = "t\0" .. style .. "\0" .. col .. "\0" .. alpha .. "\0" .. (fx or "") .. "\0" .. s
    image(key, function() return buildText(s, style, col, alpha, fx) end, x, y)
end

-- flags like the original backend: centre both axes, or right-align
local function textCentered(x, y, s, style, col, alpha, fx)
    s = tostring(s)
    local w = textWidth(s, style)
    text(x - floor(w / 2), y - floor(Font[style].h / 2), s, style, col, alpha, fx)
end

-- everything is hidden now and removed a few frames later: removing Drawings that
-- are still on screen can crash Matcha
local function destroyDrawings()
    Draw.dead = true
    local list = {}
    for _, o in ipairs(Draw.rects) do list[#list + 1] = o.d end
    for _, set in pairs(Draw.sets) do
        for i = 1, #set do list[#list + 1] = set[i].d end
    end
    Draw.rects, Draw.sets = {}, {}
    for _, d in ipairs(list) do pcall(function() d.Visible = false end) end
    -- task.delay never fires in Matcha, so spawn + wait
    task.spawn(function()
        task.wait(0.25)
        for _, d in ipairs(list) do pcall(function() d:Remove() end) end
    end)
end

---------------------------------------------------------------- generated images

-- 4x4 dither of the window background, phase locked to the window origin
local BG_ROWS = { "..x.", "x.x.", "x...", "x.x." }

local function bgImage(w, h, phx, phy)
    return function()
        local rowsPat = {}
        for r = 0, 3 do
            local pat = BG_ROWS[r + 1]
            local seq = {}
            for i = 0, 3 do
                local ch = ssub(pat, (i + phx) % 4 + 1, (i + phx) % 4 + 1)
                seq[i + 1] = ch == "x" and "\12" or "\20"
            end
            local unit = concat(seq)
            local full = srep(unit, floor(w / 4) + 1)
            rowsPat[r] = "\0" .. ssub(full, 1, w)
        end
        local rows = {}
        for y = 0, h - 1 do rows[y + 1] = rowsPat[(y + phy) % 4] end
        return pngEncode(w, h, 0, concat(rows)), 0, 0, w, h
    end
end

-- the background is laid out in 64px tiles: one PNG serves every full tile and a
-- resize only builds the thin edge tiles, instead of re-encoding the whole fill.
-- 64 is a multiple of the 4px pattern, so every tile keeps the same phase
local BG_TILE = 64
local tileBuilders = {}

local function bgTiles(x, y, w, h, phx, phy)
    for oy = 0, h - 1, BG_TILE do
        local th = min(BG_TILE, h - oy)
        for ox = 0, w - 1, BG_TILE do
            local tw = min(BG_TILE, w - ox)
            local key = "bg\0" .. tw .. "\0" .. th .. "\0" .. phx .. "\0" .. phy
            local build = tileBuilders[key]
            if not build then
                build = bgImage(tw, th, phx, phy)
                tileBuilders[key] = build
            end
            image(key, build, x + ox, y + oy)
        end
    end
end

-- the coloured bar under the top edge: two horizontal gradients, darkened bottom row
local function rainbowImage(bw)
    return function()
        local half = floor(bw / 2)
        local A, B, C = { 55, 177, 218 }, { 204, 70, 205 }, { 204, 227, 53 }
        local function at(x)
            local l, r, t
            if x < half then l, r, t = A, B, (x + 0.5) / half
            else l, r, t = B, C, (x - half + 0.5) / (bw - half) end
            return l[1] + (r[1] - l[1]) * t, l[2] + (r[2] - l[2]) * t, l[3] + (r[3] - l[3]) * t
        end
        local k = 1 - 0x77 / 255
        return pngFrom(bw, 3, function(x, y)
            local r, g, b = at(x)
            if y == 0 then return r, g, b, 255 end
            if y == 1 then return r * k, g * k, b * k, 255 end
            return 12 * k, 12 * k, 12 * k, 255
        end), 0, 0, bw, 3
    end
end

local function hsv(h, s, v)
    local c = v * s
    local hp = (h % 360) / 60
    local x = c * (1 - abs(hp % 2 - 1))
    local m = v - c
    local r, g, b = 0, 0, 0
    if hp < 1 then r, g = c, x
    elseif hp < 2 then r, g = x, c
    elseif hp < 3 then g, b = c, x
    elseif hp < 4 then g, b = x, c
    elseif hp < 5 then r, b = x, c
    else r, b = c, x end
    return rgb((r + m) * 255, (g + m) * 255, (b + m) * 255)
end

local function toHsv(c)
    local r, g, b = chan(c)
    r, g, b = r / 255, g / 255, b / 255
    local mx, mn = max(r, g, b), min(r, g, b)
    local d = mx - mn
    local h = 0
    if d > 0 then
        if mx == r then h = (g - b) / d
        elseif mx == g then h = 2 + (b - r) / d
        else h = 4 + (r - g) / d end
        h = h * 60
        if h < 0 then h = h + 360 end
    end
    return h, mx > 0 and d / mx or 0, mx
end

local function svImage(hue, size)
    return function()
        local hr, hg, hb = chan(hsv(hue, 1, 1))
        return pngFrom(size, size, function(x, y)
            local s = (x + 0.5) / size
            local v = 1 - (y + 0.5) / size
            return (255 + (hr - 255) * s) * v, (255 + (hg - 255) * s) * v, (255 + (hb - 255) * s) * v, 255
        end), 0, 0, size, size
    end
end

local HUE_STOPS = { 0xDC1E1E, 0xDC1EDC, 0x1E1EDC, 0x1EDCDC, 0x1EDC1E, 0xDCBE1E, 0xDC1E1E }

local function hueImage(w, h)
    return function()
        return pngFrom(w, h, function(_, y)
            local seg = 0
            for i = 0, 5 do
                if y >= floor(h * i / 6) then seg = i end
            end
            local y0, y1 = floor(h * seg / 6), floor(h * (seg + 1) / 6)
            local t = (y - y0 + 0.5) / max(y1 - y0, 1)
            local r1, g1, b1 = chan(HUE_STOPS[seg + 1])
            local r2, g2, b2 = chan(HUE_STOPS[seg + 2])
            return r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t, 255
        end), 0, 0, w, h
    end
end

---------------------------------------------------------------- input

local I = { mx = 0, my = 0, m1 = false, m2 = false, keys = {}, active = true }
local mouseObj

local function pollInput()
    I.active = isrbxactive() == true
    if not mouseObj then
        local lp = Players.LocalPlayer
        mouseObj = lp and lp:GetMouse()
    end
    if mouseObj then I.mx, I.my = mouseObj.X or 0, mouseObj.Y or 0 end
    local d1 = I.active and ismouse1pressed() == true
    local d2 = I.active and ismouse2pressed() == true
    I.m1p, I.m1r, I.m1 = d1 and not I.m1, (not d1) and I.m1, d1
    I.m2p, I.m2r, I.m2 = d2 and not I.m2, (not d2) and I.m2, d2
end

-- Matcha exposes no wheel input, but Roblox zooms the camera on every wheel
-- step (x0.79 per step). While a scroll box is hovered the zoom change is read
-- as wheel steps, and once the wheel stops the same number of steps is sent
-- back with mousescroll so the camera ends where it was. Can't read anything
-- in first person or at the game's max zoom (writing CameraMaxZoomDistance in
-- memory doesn't help: the camera scripts keep their cached copy).
local WHEEL_STEP = 0.231 -- |ln| of one zoom step
local WH = { prev = nil, res = 0, pend = 0, lastAt = 0, mute = 0, head = nil, headAt = -1 }

local function camZoom()
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local t = now()
    if t - WH.headAt > 0.5 then
        WH.headAt = t
        local lp = Players.LocalPlayer
        local ch = lp and lp.Character
        WH.head = ch and (ch:FindFirstChild("Head") or ch:FindFirstChild("HumanoidRootPart"))
    end
    local h = WH.head
    if not h then return nil end
    local ok, d = pcall(function() return (cam.Position - h.Position).Magnitude end)
    return ok and d or nil
end

-- the distance also wobbles a few % while the character moves, so the change is
-- summed into a residual that leaks away: a step's quick jump crosses the
-- threshold, slow wobble never does
local WHEEL_HIT, WHEEL_LEAK = WHEEL_STEP * 0.6, 0.25
-- the undo waits for a pause in the wheel: steps that land while the camera
-- tweens back are ignored, so undoing mid-scroll would eat them
local WHEEL_UNDO_AFTER, WHEEL_MUTE = 0.8, 0.35

local function wheelRestore()
    local steps = WH.pend
    WH.pend, WH.res = 0, 0
    if steps ~= 0 and mousescroll then
        pcall(mousescroll, -steps)
        WH.mute = WHEEL_MUTE -- the camera tweens back; that isn't the user scrolling
    end
end

-- wheel steps since last frame, + = wheel up. Call only while a scroll box is
-- hovered; call wheelLeave() otherwise.
local function wheelSteps(dt)
    if WH.pend ~= 0 and now() - WH.lastAt > WHEEL_UNDO_AFTER then wheelRestore() end
    local d = camZoom()
    if not d or d < 1.5 then WH.prev = nil return 0 end
    local prev = WH.prev
    WH.prev = d
    if WH.mute > 0 then WH.mute = WH.mute - dt return 0 end
    if not prev then return 0 end
    local r = math.log(d / prev)
    if abs(r) > 0.7 then WH.res = 0 return 0 end -- respawn or teleport
    local res = WH.res * math.exp(-dt / WHEEL_LEAK) + r
    local n = 0
    if res <= -WHEEL_HIT then -- zoomed in = wheel up
        n, res = 1, res + WHEEL_STEP
    elseif res >= WHEEL_HIT then
        n, res = -1, res - WHEEL_STEP
    end
    WH.res = res
    if n ~= 0 then
        WH.pend = WH.pend + n
        WH.lastAt = now()
    end
    return n
end

local function wheelLeave()
    if WH.pend ~= 0 then wheelRestore() end
    WH.prev, WH.res = nil, 0
end

-- first person locks the cursor to the screen centre, and Matcha can't touch
-- MouseBehavior. One wheel step out of first person frees it, so with a menu
-- open the camera is stepped out, and stepped back in when the last one closes.
-- Does nothing in games that force first person.
local FM = { out = 0, busy = false, state = false }
Library.FreeMouse = true

local function freeMouseSync(want)
    if FM.busy or FM.state == want or not mousescroll then return end
    FM.busy, FM.state = true, want
    task.spawn(function()
        if want then
            for _ = 1, 4 do
                local d = camZoom()
                if not d or d >= 1 then break end
                WH.prev, WH.mute = nil, 0.6
                pcall(mousescroll, -1)
                FM.out = FM.out + 1
                task.wait(0.2)
            end
        elseif FM.out > 0 then
            WH.prev, WH.mute = nil, 0.6
            pcall(mousescroll, FM.out)
            FM.out = 0
        end
        FM.busy = false
    end)
end

local function keyDown(vk)
    if not I.active then return false end
    if vk == 1 then return I.m1 end
    if vk == 2 then return I.m2 end
    return iskeypressed(vk) == true
end

local KEY_NAMES = {
    [1] = "M1", [2] = "M2", [4] = "M3", [5] = "M4", [6] = "M5",
    [8] = "BCK", [9] = "TAB", [13] = "ENT", [16] = "SHF", [17] = "CTR", [18] = "ALT", [19] = "PAU", [20] = "CAP",
    [27] = "ESC", [32] = "SPC", [33] = "PGU", [34] = "PGD", [35] = "END", [36] = "HOM",
    [37] = "LEF", [38] = "UP", [39] = "RIG", [40] = "DOW", [44] = "PS", [45] = "INS", [46] = "DEL",
    [91] = "WIN", [92] = "WIN", [106] = "KP*", [107] = "KP+", [109] = "KP-", [110] = "KP.", [111] = "KP/",
    [144] = "NUM", [145] = "SCR", [160] = "SHF", [161] = "SHF", [162] = "CTR", [163] = "CTR", [164] = "ALT", [165] = "ALT",
    [186] = ";", [187] = "=", [188] = ",", [189] = "-", [190] = ".", [191] = "/", [192] = "`",
    [219] = "[", [220] = "\\", [221] = "]", [222] = "'",
}

local function keyName(vk)
    if not vk or vk == 0 then return "-" end
    if KEY_NAMES[vk] then return KEY_NAMES[vk] end
    if (vk >= 0x30 and vk <= 0x39) or (vk >= 0x41 and vk <= 0x5A) then return schar(vk) end
    if vk >= 0x60 and vk <= 0x69 then return "KP" .. (vk - 0x60) end
    if vk >= 0x70 and vk <= 0x87 then return "F" .. (vk - 0x6F) end
    return string.format("%X", vk)
end

-- names accepted by the API ("Insert", "F1", "A", "RightShift" ...) -> virtual key
local NAME_VK = {
    insert = 0x2D, delete = 0x2E, home = 0x24, ["end"] = 0x23, pageup = 0x21, pagedown = 0x22,
    rightshift = 0xA1, leftshift = 0xA0, shift = 0x10, rightcontrol = 0xA3, leftcontrol = 0xA2, control = 0x11, ctrl = 0x11,
    rightalt = 0xA5, leftalt = 0xA4, alt = 0x12, tab = 0x09, capslock = 0x14, space = 0x20, enter = 0x0D, ["return"] = 0x0D,
    backspace = 0x08, escape = 0x1B, up = 0x26, down = 0x28, left = 0x25, right = 0x27,
    mouse1 = 1, mouse2 = 2, mouse3 = 4, mouse4 = 5, mouse5 = 6, m1 = 1, m2 = 2, m3 = 4, m4 = 5, m5 = 6,
    numlock = 0x90, scrolllock = 0x91, pause = 0x13, none = 0, ["-"] = 0,
}

local function toVk(k)
    if type(k) == "number" then return k end
    if type(k) == "string" then
        local s = string.lower((k:gsub("^Enum%.KeyCode%.", ""):gsub("%s", "")))
        if NAME_VK[s] then return NAME_VK[s] end
        if #s == 1 then
            local b = sbyte(string.upper(s))
            if (b >= 0x30 and b <= 0x39) or (b >= 0x41 and b <= 0x5A) then return b end
        end
        local f = s:match("^f(%d+)$")
        if f then return 0x6F + tonumber(f) end
        local kp = s:match("^keypad(%d)$") or s:match("^kp(%d)$")
        if kp then return 0x60 + tonumber(kp) end
    end
    if typeof and typeof(k) == "EnumItem" then return toVk(tostring(k)) end
    return 0
end

Library.KeyName = keyName
Library.ToVk = toVk

-- typed characters for text boxes (US layout)
local SHIFTED = { [0x30] = ")", [0x31] = "!", [0x32] = "@", [0x33] = "#", [0x34] = "$", [0x35] = "%", [0x36] = "^", [0x37] = "&", [0x38] = "*", [0x39] = "(",
    [186] = ":", [187] = "+", [188] = "<", [189] = "_", [190] = ">", [191] = "?", [219] = "{", [220] = "|", [221] = "}", [222] = "\"" }
local PLAIN = { [186] = ";", [187] = "=", [188] = ",", [189] = "-", [190] = ".", [191] = "/", [219] = "[", [220] = "\\", [221] = "]", [222] = "'",
    [0x6A] = "*", [0x6B] = "+", [0x6D] = "-", [0x6E] = ".", [0x6F] = "/" }
local TYPE_KEYS = {}
for vk = 0x30, 0x39 do TYPE_KEYS[#TYPE_KEYS + 1] = vk end
for vk = 0x41, 0x5A do TYPE_KEYS[#TYPE_KEYS + 1] = vk end
for vk = 0x60, 0x6F do TYPE_KEYS[#TYPE_KEYS + 1] = vk end
for vk in pairs(PLAIN) do if vk > 0x6F then TYPE_KEYS[#TYPE_KEYS + 1] = vk end end
TYPE_KEYS[#TYPE_KEYS + 1] = 0x20
TYPE_KEYS[#TYPE_KEYS + 1] = 0x08
TYPE_KEYS[#TYPE_KEYS + 1] = 0x1B
TYPE_KEYS[#TYPE_KEYS + 1] = 0x0D

-- edge + auto-repeat for one key
local function keyPress(vk)
    local st = I.keys[vk]
    if not st then st = {} I.keys[vk] = st end
    local d = keyDown(vk)
    local fire = false
    if d and not st.d then
        fire = true
        st.t = now() + 0.4
    elseif d and st.t and now() >= st.t then
        fire = true
        st.t = now() + 0.035
    end
    st.d = d
    return fire
end

local function typedChars()
    local out = {}
    local shift = keyDown(0x10)
    for _, vk in ipairs(TYPE_KEYS) do
        if keyPress(vk) then
            if vk == 0x08 then out[#out + 1] = "\b"
            elseif vk == 0x1B then out[#out + 1] = "\27"
            elseif vk == 0x0D then out[#out + 1] = "\r"
            elseif vk == 0x20 then out[#out + 1] = " "
            elseif vk >= 0x41 and vk <= 0x5A then out[#out + 1] = shift and schar(vk) or schar(vk + 32)
            elseif vk >= 0x30 and vk <= 0x39 then out[#out + 1] = shift and SHIFTED[vk] or schar(vk)
            elseif vk >= 0x60 and vk <= 0x69 then out[#out + 1] = schar(vk - 0x30)
            else out[#out + 1] = (shift and SHIFTED[vk]) or PLAIN[vk] end
        end
    end
    return out
end

---------------------------------------------------------------- shared UI state

local UI = {
    overlays = {},
    focused = nil,  -- element taking the keyboard
    popup = nil,    -- element with an open popup (gets the mouse first)
    notes = {},
}

local function accent() return Library.Accent end

local TEXT = 0xFFFFFF
local TEXT_A = 200

-- label text alpha, dimmed when the element is disabled
local function labelAlpha(e) return e.enabled and TEXT_A or 0x46 end

local function setPopup(e, open)
    if open then
        if UI.popup and UI.popup ~= e and UI.popup.closePopup then UI.popup:closePopup() end
        UI.popup = e
    elseif UI.popup == e then
        UI.popup = nil
    end
end

local function setFocus(e)
    if UI.focused and UI.focused ~= e and UI.focused.blur then UI.focused:blur() end
    UI.focused = e
end

local function fire(e, ...)
    local cb = e.callback
    if cb then
        local ok, err = pcall(cb, ...)
        if not ok then warn("[skeet_lib] callback error: " .. tostring(err)) end
    end
end

---------------------------------------------------------------- elements

local Element = {}
Element.__index = Element

local function newElement(kind, group, opts, w, h, lp)
    local e = setmetatable({
        kind = kind, group = group, opts = opts or {},
        x = 0, y = 0, w = w or 0, h = h or 0, lp = lp or 20,
        visible = true, enabled = true, hovered = false, same = false,
        callback = opts and opts.Callback,
    }, Element)
    return e
end

function Element:resize() end
function Element:mouse() return false end
function Element:render() end
function Element:reset() end
function Element:hit(px, py) return px >= self.x and px <= self.x + self.w and py >= self.y and py <= self.y + self.h end

function Element:SetVisible(v)
    v = v and true or false
    if self.visible == v then return end
    self.visible = v
    if not v then self:reset() end
    for _, a in ipairs(self.attached or {}) do a.visible = v if not v then a:reset() end end
    self.group:layout()
end

function Element:SetEnabled(v)
    self.enabled = v and true or false
    if not self.enabled then self:reset() end
end

local function sizeLimited(e, cw)
    local w = cw - 100
    e.w = clamp(w, 40, 200)
end

-- checkbox: 8px square at y+3, label 20px to the right
local Checkbox = setmetatable({}, { __index = Element })
Checkbox.__index = Checkbox

local function drawCheck(bx, by, on, hov)
    outline(bx, by, 8, 8, gray(0x0C))
    if on then
        local top = accent()
        local bot = csub(top, 0x28)
        if hov then top, bot = cadd(top, 0x0A), cadd(bot, 0x0A) end
        gradV(bx + 1, by + 1, 6, 6, top, bot)
    else
        local h = hov and 10 or 0
        local rows = { 77, 72, 67, 63, 57, 52 }
        for i = 1, 6 do rect(bx + 1, by + i, 6, 1, gray(rows[i] + h)) end
    end
end

function Checkbox:mouse(ev, px, py)
    if ev == "move" then
        self.hovered = self:hit(px, py)
    elseif ev == "down" then
        if self:hit(px, py) then self.latched = true return true end
    elseif ev == "up" and self.latched then
        self.latched = false
        if self:hit(px, py) then self:Set(not self.value) end
        return true
    end
    return false
end

function Checkbox:reset() self.latched = false self.hovered = false end

function Checkbox:render(ox, oy)
    drawCheck(ox + self.x, oy + self.y + 3, self.value, self.hovered and self.enabled)
    text(ox + self.x + 20, oy + self.y, self.name, "regular", TEXT, labelAlpha(self))
end

function Checkbox:Get() return self.value end
function Checkbox:Set(v)
    v = v and true or false
    if self.value == v then return end
    self.value = v
    fire(self, v)
end

-- label
local Label = setmetatable({}, { __index = Element })
Label.__index = Label

function Label:render(ox, oy)
    text(ox + self.x, oy + self.y, self.name, "regular", self.color or TEXT, self.color and 255 or labelAlpha(self))
end

function Label:Set(s) self.name = tostring(s) end
function Label:Get() return self.name end
function Label:SetColor(c) self.color = c and (type(c) == "number" and c or fromColor3(c)) or nil end

-- slider: integer steps internally, display = Min + steps * Step
local Slider = setmetatable({}, { __index = Element })
Slider.__index = Slider

function Slider:resize(cw) sizeLimited(self, cw) end

function Slider:value()
    return self.min + self.steps * self.step
end

function Slider:format()
    local v = self:value()
    if self.tips then
        local t = self.tips[v] or self.tips[self.steps]
        if t then return t end
    end
    local s
    if self.decimals > 0 then
        s = string.format("%." .. self.decimals .. "f", v)
    else
        s = tostring(floor(v + 0.5))
    end
    return s .. self.suffix
end

function Slider:setSteps(n)
    n = clamp(n, 0, self.range)
    if n == self.steps then return end
    self.steps = n
    fire(self, self:value())
end

function Slider:fromMouse(px)
    local v = floor(self.range / self.w * (px - self.x))
    return clamp(v, 0, self.range)
end

function Slider:hit(px, py)
    local by = self.y + self.barY
    return px >= self.x - 8 and px <= self.x + self.w + 8 and py >= by - 2 and py <= by + 9
end

function Slider:mouse(ev, px, py)
    if ev == "move" then
        self.hovered = self:hit(px, py)
        if self.dragging then self:setSteps(self:fromMouse(px)) return true end
        return false
    end
    if ev == "up" then
        if self.dragging then self.dragging = false return true end
        return false
    end
    if ev ~= "down" or not self:hit(px, py) then return false end
    setFocus(self)
    if px < self.x then self:setSteps(self.steps - 1)
    elseif px > self.x + self.w then self:setSteps(self.steps + 1)
    else
        self.dragging = true
        UI.grab = self
        self:setSteps(self:fromMouse(px))
    end
    return true
end

function Slider:keys()
    local stepN = keyDown(0x10) and 5 or 1
    if keyPress(0x25) then self:setSteps(self.steps - stepN) end
    if keyPress(0x27) then self:setSteps(self.steps + stepN) end
end

function Slider:reset() self.dragging = false self.hovered = false end

function Slider:render(ox, oy)
    local bx, by = ox + self.x, oy + self.y + self.barY
    local w, bh = self.w, 6
    if self.name ~= "" then text(bx, oy + self.y, self.name, "regular", TEXT, labelAlpha(self)) end
    if self.hovered and self.enabled and w < self.range then
        local mark = gray(0x64)
        if self.steps > 0 then rect(bx - 5, by + 3, 3, 1, mark) end
        if self.steps < self.range then
            rect(bx + w + 2, by + 3, 3, 1, mark)
            rect(bx + w + 3, by + 2, 1, 3, mark)
        end
    end
    outline(bx, by, w, bh + 1, gray(0x0C))
    local t1, t2 = gray(0x14), gray(0x28)
    if self.enabled then
        t1 = self.hovered and gray(0x3C) or gray(0x32)
        t2 = self.hovered and gray(0x50) or gray(0x46)
    end
    gradV(bx + 1, by + 1, w - 2, bh - 1, t1, t2)
    local fill = floor((1 / (self.range / w)) * self.steps)
    local a = self.enabled and 255 or 85
    gradV(bx + 1, by + 1, fill, bh - 1, accent(), csub(accent(), 0x3C), a, a)
    textCentered(bx + fill, by + bh, self:format(), "bold", TEXT, self.enabled and 0xBB or 0x50, "outline4")
end

function Slider:Get() return self:value() end
function Slider:Set(v)
    self:setSteps(floor(((tonumber(v) or self.min) - self.min) / self.step + 0.5))
end

-- button
local Button = setmetatable({}, { __index = Element })
Button.__index = Button

function Button:resize(cw) sizeLimited(self, cw) end

function Button:mouse(ev, px, py)
    if ev == "move" then
        self.hovered = self:hit(px, py)
        if not self.hovered then self.pressed = false end
        return false
    end
    if ev == "down" then
        if not self:hit(px, py) then return false end
        self.pressed = true
        return true
    end
    if ev == "up" and self.pressed then
        self.pressed = false
        if self:hit(px, py) then fire(self) end
        return true
    end
    return false
end

function Button:reset() self.pressed = false self.hovered = false end

function Button:render(ox, oy)
    local bx, by, w, bh = ox + self.x, oy + self.y, self.w, self.h - 3
    outline(bx, by, w, bh, gray(0x0C))
    outline(bx + 1, by + 1, w - 2, bh - 2, gray(0x32))
    local t, b
    if self.pressed then t, b = gray(0x1E), gray(0x14)
    elseif self.hovered then t, b = gray(0x27), gray(0x23)
    else t, b = gray(0x22), gray(0x1E) end
    gradV(bx + 2, by + 2, w - 4, bh - 4, t, b)
    local s = textFit(self.name, "regular", w - 10)
    if self.enabled then
        textCentered(bx + floor(w / 2), by + floor(bh / 2), s, "regular", TEXT, TEXT_A, "shadow")
    else
        textCentered(bx + floor(w / 2), by + floor(bh / 2), s, "regular", gray(0x3C), 255, "shadow")
    end
end

function Button:Fire() fire(self) end

-- popup scrollbar shared by combo lists
local function popupScrollbar(x, y, w, listH, contentH, scroll)
    if contentH <= listH then return end
    local tx, ty, th = x + w - 8, y + 1, listH - 2
    rect(tx, ty, 7, th, gray(0x28))
    local len = floor(listH * listH / contentH)
    local travel, maxScroll = th - 2 - len, contentH - listH
    local off = maxScroll > 0 and floor(travel * scroll / maxScroll) or 0
    rect(tx + 1, ty + 1 + off, 5, len, gray(0x41))
end

-- combo box / multi-select
local Combo = setmetatable({}, { __index = Element })
Combo.__index = Combo

local ITEM_H = 20

function Combo:resize(cw) sizeLimited(self, cw) end
function Combo:shown() return min(#self.options, 8) end
function Combo:boxY() return self.y + self.labelH end

function Combo:isSel(i)
    if self.multi then return self.sel[self.options[i]] == true end
    return self.index == i
end

function Combo:shownText()
    if not self.multi then return self.options[self.index] or "" end
    local out = {}
    for i, o in ipairs(self.options) do if self.sel[o] then out[#out + 1] = o end end
    return #out > 0 and concat(out, ", ") or "-"
end

function Combo:hit(px, py)
    local hh = self.h - self.labelH + (self.open and 1 + self:shown() * ITEM_H or 0)
    return px >= self.x and px <= self.x + self.w and py >= self:boxY() and py <= self:boxY() + hh
end

function Combo:listRow(py)
    local ry = py - (self.h - self.labelH) - self:boxY()
    if ry < 0 then return nil end
    return floor(ry / ITEM_H)
end

function Combo:closePopup()
    self.open = false
    self.pressed = false
    self.hoverItem = nil
    self.sbDrag = nil
    setPopup(self, false)
end

function Combo:mouse(ev, px, py)
    if ev == "move" then
        if self.sbDrag then
            local n = self:shown()
            local listH = n * ITEM_H
            local contentH = #self.options * ITEM_H
            local len = floor(listH * listH / contentH)
            local travel = listH - 4 - len
            local maxScroll = contentH - listH
            local rel = py - self.sbDrag
            self.scroll = clamp(floor(rel / max(travel, 1) * maxScroll / ITEM_H + 0.5) * ITEM_H, 0, maxScroll)
            return true
        end
        if not self:hit(px, py) then self.hoverItem = nil self.hovered = false return false end
        self.hovered = true
        if self.open then
            local r = self:listRow(py)
            self.hoverItem = r
        end
        return true
    end
    if ev == "down" then
        if not self:hit(px, py) then
            if self.open then self:closePopup() end
            return false
        end
        local r = self.open and self:listRow(py)
        if r and #self.options > 8 and px >= self.x + self.w - 8 then
            -- scrollbar: drag the thumb or page the list
            local listTop = self:boxY() + (self.h - self.labelH) + 1
            local n = self:shown()
            local listH = n * ITEM_H
            local contentH = #self.options * ITEM_H
            local len = floor(listH * listH / contentH)
            local maxScroll = contentH - listH
            local off = floor((listH - 4 - len) * self.scroll / maxScroll)
            local thumbTop = listTop + 2 + off
            if py >= thumbTop and py <= thumbTop + len then
                self.sbDrag = py - off
                UI.grab = self
            else
                self.scroll = clamp(self.scroll + (py < thumbTop and -listH or listH), 0, maxScroll)
            end
            return true
        end
        self.pressed = true
        return true
    end
    if ev == "up" then
        if self.sbDrag then self.sbDrag = nil return true end
        if not self.pressed then return false end
        self.pressed = false
        if not self:hit(px, py) then return false end
        if not self.open then
            self.open = true
            setPopup(self, true)
            return true
        end
        local r = self:listRow(py)
        if not r then self:closePopup() return true end
        local i = floor(self.scroll / ITEM_H) + r + 1
        if i >= 1 and i <= #self.options then
            if self.multi then
                local o = self.options[i]
                self.sel[o] = not self.sel[o] or nil
                fire(self, self:Get())
            else
                if self.index ~= i then
                    self.index = i
                    fire(self, self.options[i])
                end
                self:closePopup()
            end
        end
        return true
    end
    if ev == "rdown" or ev == "rup" then return self:hit(px, py) end
    return false
end

function Combo:reset()
    if self.open then self:closePopup() end
    self.pressed = false
    self.hovered = false
end

function Combo:render(ox, oy)
    local bx, ly = ox + self.x, oy + self.y
    local by = ly + (self.labelH > 0 and self.labelH - 1 or 0)
    local w = self.w
    if self.labelH > 0 then text(bx, ly, self.name, "regular", TEXT, labelAlpha(self)) end
    local t, b, a = gray(0x1F), gray(0x24), 255
    if (self.hovered or self.open) and self.enabled then t, b = gray(0x29), gray(0x2E)
    elseif not self.enabled then a = 0x50 end
    gradV(bx + 1, by + 1, w - 2, ITEM_H - 2, t, b, a, a)
    outline(bx, by, w, ITEM_H, gray(0x0C))
    local va = self.enabled and 0x88 or 0x32
    text(bx + 7, by + 4, self:shownText(), "regular", TEXT, va, nil, bx + w - 20)
    local ax, ay = bx + w - 12, by + 8
    rect(ax, ay - 1, 5, 1, 0)
    rect(ax, ay, 5, 1, TEXT, va)
    rect(ax + 1, ay + 1, 3, 1, TEXT, va)
    rect(ax + 2, ay + 2, 1, 1, TEXT, va)
    if self.open and self.enabled then
        local lyy, n, scroll, hv = by + ITEM_H + 1, self:shown(), self.scroll, self.hoverItem
        local opts = self.options
        UI.overlays[#UI.overlays + 1] = function()
            rect(bx + 1, lyy + 1, w - 2, ITEM_H * n - 2, gray(0x23))
            outline(bx, lyy, w, ITEM_H * n, gray(0x0C))
            local first = floor(scroll / ITEM_H)
            for r = 0, n - 1 do
                local i = first + r + 1
                if not opts[i] then break end
                local ry = lyy + ITEM_H * r
                if r == hv then rect(bx + 1, ry + 1, w - 2, ITEM_H - 2, gray(0x19)) end
                if self:isSel(i) then
                    text(bx + 7, ry + 4, opts[i], "bold", accent(), 255, nil, bx + w - 10)
                else
                    text(bx + 7, ry + 4, opts[i], "regular", TEXT, TEXT_A, nil, bx + w - 10)
                end
            end
            popupScrollbar(bx, lyy, w, ITEM_H * n, #opts * ITEM_H, scroll)
        end
    end
end

function Combo:Get()
    if not self.multi then return self.options[self.index] end
    local out = {}
    for _, o in ipairs(self.options) do if self.sel[o] then out[#out + 1] = o end end
    return out
end

function Combo:GetIndex() return self.index end

function Combo:Set(v)
    if self.multi then
        self.sel = {}
        for _, o in ipairs(type(v) == "table" and v or { v }) do self.sel[o] = true end
        fire(self, self:Get())
        return
    end
    local idx = type(v) == "number" and v or table.find(self.options, v)
    if idx and self.options[idx] and idx ~= self.index then
        self.index = idx
        fire(self, self.options[idx])
    end
end

function Combo:SetOptions(list)
    self.options = list or {}
    self.scroll = 0
    if not self.multi and not self.options[self.index] then self.index = 1 end
end

-- hotkey tag [KEY] on the right of a row; right click picks the mode
local Hotkey = setmetatable({}, { __index = Element })
Hotkey.__index = Hotkey

local HOTKEY_MODES = { "Always on", "On hotkey", "Toggle", "Off hotkey" }
local POP_W, POP_ROW = 100, 20

function Hotkey:popPos() return self.x + self.w - POP_W, self.y + 12 end

function Hotkey:popHit(px, py)
    if not self.popOpen then return false end
    local qx, qy = self:popPos()
    return px >= qx and px <= qx + POP_W and py >= qy and py <= qy + POP_ROW * 4
end

function Hotkey:hit(px, py)
    return self:popHit(px, py) or (px >= self.x - self.w and px <= self.x + 25 and py >= self.y and py <= self.y + self.h)
end

function Hotkey:tagHit(px, py)
    return px >= self.x and px <= self.x + self.w and py >= self.y and py <= self.y + self.h
end

function Hotkey:closePopup()
    self.popOpen = false
    self.popLatched = false
    self.popHover = nil
    setPopup(self, false)
end

function Hotkey:blur()
    self.waiting = false
end

function Hotkey:mouse(ev, px, py)
    if self.popOpen then
        local qx, qy = self:popPos()
        if ev == "move" then
            if self:popHit(px, py) then self.popHover = floor((py - qy) / POP_ROW) return true end
            self.popHover = nil
        elseif ev == "down" then
            if self:popHit(px, py) then self.popLatched = true return true end
            self:closePopup()
            return false
        elseif ev == "up" and self.popLatched then
            self.popLatched = false
            if self:popHit(px, py) then
                local i = floor((py - qy) / POP_ROW)
                if i >= 0 and i < 4 and i ~= self.mode then
                    self.mode = i
                    if self.onMode then
                        local ok, err = pcall(self.onMode, i, HOTKEY_MODES[i + 1])
                        if not ok then warn("[skeet_lib] hotkey mode error: " .. tostring(err)) end
                    end
                end
                self:closePopup()
                return true
            end
        end
        return false
    end
    if self.waiting then return false end
    if ev == "move" then self.hovered = self:hit(px, py) return false end
    if ev == "down" then
        if not self:hit(px, py) then return false end
        self.latched = true
        return true
    end
    if ev == "up" then
        if not self.latched then return false end
        self.latched = false
        if not self:hit(px, py) then return false end
        self.waiting = true
        self.waitAt = now()
        setFocus(self)
        return true
    end
    if ev == "rdown" then
        if not self:tagHit(px, py) then return false end
        self.rlatched = true
        return true
    end
    if ev == "rup" then
        if not self.rlatched then return false end
        self.rlatched = false
        if not self:tagHit(px, py) then return false end
        self.popOpen = true
        self.popHover = nil
        setPopup(self, true)
        return true
    end
    return false
end

-- while waiting, the next key or mouse button binds; escape clears
function Hotkey:keys()
    if not self.waiting then return end
    if now() - self.waitAt < 0.05 then return end
    for vk = 1, 254 do
        if vk ~= 3 and vk ~= 7 then
            local d = keyDown(vk)
            if d and not self.held[vk] then
                self.waiting = false
                if UI.focused == self then UI.focused = nil end
                UI.swallow = vk
                self:Set(vk == 0x1B and 0 or vk)
                return
            end
            self.held[vk] = d
        end
    end
end

function Hotkey:reset()
    self.hovered = false
    if self.popOpen then self:closePopup() end
end

function Hotkey:render(ox, oy)
    local c, a = TEXT, 0x64
    if self.waiting then c, a = 0xFF0000, 255 elseif self.hovered then a = 0x82 end
    local s = "[" .. keyName(self.vk) .. "]"
    text(ox + self.x + self.w - textWidth(s, "small") + 1, oy + self.y + 2, s, "small", c, a, "outline")
    if self.popOpen then
        local qx, qy = self:popPos()
        local px, py, cur, hv = ox + qx, oy + qy, self.mode, self.popHover
        UI.overlays[#UI.overlays + 1] = function()
            rect(px + 1, py + 1, POP_W - 2, POP_ROW * 4 - 2, gray(0x23))
            outline(px, py, POP_W, POP_ROW * 4, gray(0x0C))
            for i = 0, 3 do
                if i == hv then rect(px + 1, py + POP_ROW * i + 1, POP_W - 2, POP_ROW - 2, gray(0x19)) end
                if i == cur then
                    text(px + 10, py + POP_ROW * i + 4, HOTKEY_MODES[i + 1], "bold", accent(), 255)
                else
                    text(px + 10, py + POP_ROW * i + 4, HOTKEY_MODES[i + 1], "regular", TEXT, TEXT_A)
                end
            end
        end
    end
end

function Hotkey:poll()
    -- keys pressed while binding (or typing) belong to the binding, not the action
    local d = self.vk ~= 0 and not Library.Capturing and self.vk ~= UI.swallow and keyDown(self.vk) or false
    local pressed = d and not self.down
    self.down = d
    local act
    if self.mode == 0 then act = true
    elseif self.mode == 1 then act = d
    elseif self.mode == 2 then
        if pressed then self.toggled = not self.toggled end
        act = self.toggled
    else act = not d end
    if pressed and self.onPress then
        local ok, err = pcall(self.onPress, self.vk)
        if not ok then warn("[skeet_lib] hotkey error: " .. tostring(err)) end
    end
    if act ~= self.active then
        self.active = act
        fire(self, act)
    end
end

function Hotkey:Get() return self.vk end
function Hotkey:GetName() return keyName(self.vk) end
function Hotkey:Active() return self.active end
function Hotkey:GetMode() return self.mode end
function Hotkey:SetMode(m) self.mode = clamp(tonumber(m) or 1, 0, 3) end
function Hotkey:Set(k)
    local vk = toVk(k)
    if vk == self.vk then return end
    self.vk = vk
    if self.onChange then
        local ok, err = pcall(self.onChange, vk, keyName(vk))
        if not ok then warn("[skeet_lib] hotkey error: " .. tostring(err)) end
    end
end

-- colour swatch with HSV panel; right click copies / pastes
local ColorPicker = setmetatable({}, { __index = Element })
ColorPicker.__index = ColorPicker

local CP = { SVX = 5, SVY = 16, SVS = 150, HX = 160, HY = 16, HW = 15, HH = 150, AX = 5, AY = 171, AW = 150, AH = 10, PY = 11, PW = 180, PH = 175 }
local CTX_ITEMS = { "Copy", "Paste" }
local clipboardColor

function ColorPicker:swatchHit(px, py) return px >= self.x and px <= self.x + self.w and py >= self.y and py <= self.y + self.h end
function ColorPicker:panelHit(px, py) return self.open and px >= self.x and px <= self.x + CP.PW and py >= self.y + CP.PY and py <= self.y + CP.PY + CP.PH end
function ColorPicker:ctxHit(px, py) return self.ctxOpen and px >= self.x + self.w - 100 and px <= self.x + self.w and py >= self.y + 12 and py <= self.y + 52 end
function ColorPicker:hit(px, py) return self:swatchHit(px, py) or self:panelHit(px, py) or self:ctxHit(px, py) end

function ColorPicker:region(px, py)
    if self:swatchHit(px, py) then return 1 end
    local lx, ly = px - self.x, py - self.y
    if lx >= CP.SVX and lx <= CP.SVX + CP.SVS and ly >= CP.SVY and ly <= CP.SVY + CP.SVS then return 2 end
    if lx >= CP.HX and lx <= CP.HX + CP.HW and ly >= CP.HY and ly <= CP.HY + CP.HH then return 3 end
    if lx >= CP.AX and lx <= CP.AX + CP.AW and ly >= CP.AY and ly <= CP.AY + CP.AH then return 4 end
    return 0
end

function ColorPicker:drag(px, py, r)
    local function c01(f) return clamp(f, 0, 1) end
    if r == 2 then
        self.sat = c01((px - CP.SVX - self.x) / CP.SVS)
        self.val = 1 - c01((py - CP.SVY - self.y) / CP.SVS)
    elseif r == 3 then
        self.hue = 360 - c01((py - CP.HY - self.y) / CP.HH) * 360
    elseif r == 4 then
        local v = floor((px - CP.AX - self.x) / CP.AW * 255 + 0.5)
        self.alpha = v >= 0xFB and 255 or clamp(v, 0, 255)
    end
    self.color = hsv(self.hue, self.sat, self.val)
    self:changed()
end

function ColorPicker:changed()
    if self.isAccent then Library.Accent = self.color end
    fire(self, c3(self.color), self.alpha / 255)
end

function ColorPicker:closePopup()
    self.open = false
    self.ctxOpen = false
    self.latched = false
    self.ctxLatched = false
    setPopup(self, false)
end

function ColorPicker:mouse(ev, px, py)
    if self.ctxOpen then
        local top = self.y + 12
        if ev == "move" then
            if self:ctxHit(px, py) then self.ctxHover = floor((py - top) / 20) return true end
            self.ctxHover = nil
        elseif ev == "down" then
            if self:ctxHit(px, py) then self.ctxLatched = true return true end
            self:closePopup()
            return false
        elseif ev == "up" and self.ctxLatched then
            self.ctxLatched = false
            if not self:ctxHit(px, py) then return false end
            local i = floor((py - top) / 20)
            self:closePopup()
            if i == 0 then
                clipboardColor = { self.color, self.alpha }
                local r, g, b = chan(self.color)
                pcall(setclipboard, string.format("%02X%02X%02X%02X", r, g, b, self.alpha))
            elseif i == 1 and clipboardColor then
                self.color, self.alpha = clipboardColor[1], clipboardColor[2]
                self.hue, self.sat, self.val = toHsv(self.color)
                self:changed()
            end
            return true
        end
        return false
    end
    if ev == "move" then
        if self.latched and self.open and self.reg and self.reg > 1 then self:drag(px, py, self.reg) return true end
        return self.open and self:hit(px, py)
    end
    if ev == "down" then
        if not self:hit(px, py) then
            if self.open then self:closePopup() end
            return false
        end
        self.latched = true
        self.reg = self:region(px, py)
        if self.open and self.reg >= 2 then
            self:drag(px, py, self.reg)
            UI.grab = self
        end
        return true
    end
    if ev == "up" then
        if not self.latched then return false end
        self.latched = false
        if not self:hit(px, py) then return false end
        if self.reg == 1 then
            if self.open then
                self:closePopup()
            else
                self.open = true
                self.hue, self.sat, self.val = toHsv(self.color)
                setPopup(self, true)
            end
        end
        return true
    end
    if ev == "rdown" then
        if self:swatchHit(px, py) then self.rlatched = true return true end
        return false
    end
    if ev == "rup" then
        if not self.rlatched then return false end
        self.rlatched = false
        if not self:swatchHit(px, py) then return false end
        self.open = false
        self.ctxOpen = true
        self.ctxHover = nil
        setPopup(self, true)
        return true
    end
    return false
end

function ColorPicker:reset()
    if self.open or self.ctxOpen then self:closePopup() end
end

function ColorPicker:render(ox, oy)
    local c = self.color
    local sx, sy = ox + self.x + 1, oy + self.y + 1
    outline(sx, sy, self.w, self.h - 2, gray(0x0C))
    gradV(sx + 1, sy + 1, self.w - 2, self.h - 4, cadd(c, 0x14), csub(c, 0x14))
    local bx, by = ox + self.x, oy + self.y
    if self.open then
        local hue, sat, val, al = self.hue, self.sat, self.val, self.alpha
        -- the hue square is rebuilt at most every 60 ms while dragging
        local hk = floor(hue + 0.5) % 360
        if self.svHue ~= hk and (not self.svAt or now() - self.svAt > 0.06) then
            self.svHue, self.svAt = hk, now()
        end
        local svh = self.svHue or hk
        UI.overlays[#UI.overlays + 1] = function()
            local px, py = bx, by + CP.PY
            outline(px, py, CP.PW, CP.PH, gray(0x0C))
            outline(px + 1, py + 1, CP.PW - 2, CP.PH - 2, gray(0x28))
            rect(px + 2, py + 2, CP.PW - 4, CP.PH - 4, gray(0x17))
            local qx, qy = bx + CP.SVX, by + CP.SVY
            outline(qx - 1, qy - 1, CP.SVS + 2, CP.SVS + 2, gray(0x0C))
            image("sv\0" .. svh, svImage(svh, CP.SVS), qx, qy)
            local cx, cy = qx + floor(sat * CP.SVS), qy + floor((1 - val) * CP.SVS)
            rect(cx - 1, cy - 1, 2, 2, TEXT, 0x78)
            outline(cx - 2, cy - 2, 4, 4, gray(0x0C))
            local hx, hy = bx + CP.HX, by + CP.HY
            outline(hx - 1, hy - 1, CP.HW + 2, CP.HH + 2, gray(0x0C))
            image("hue", hueImage(CP.HW, CP.HH), hx, hy)
            local hc = hy + floor((360 - hue) / 360 * CP.HH)
            rect(hx - 1, hc - 1, CP.HW + 2, 2, TEXT, 0x78)
            outline(hx - 2, hc - 2, CP.HW + 4, 4, 0, 0x96)
            local ax, ay = bx + CP.AX, by + CP.AY
            outline(ax - 1, ay - 1, CP.AW + 2, CP.AH + 2, gray(0x0C))
            rect(ax, ay, CP.AW, CP.AH, gray(0x28))
            rect(ax, ay, CP.AW, CP.AH, hsv(hue, sat, val), al)
            local ac = ax + floor(al / 255 * CP.AW)
            rect(ac - 1, ay - 1, 2, CP.AH + 2, TEXT, 0x78)
            outline(ac - 2, ay - 2, 4, CP.AH + 4, 0, 0x96)
        end
    end
    if self.ctxOpen then
        local px, py, hv = bx + self.w - 100, by + 12, self.ctxHover
        UI.overlays[#UI.overlays + 1] = function()
            rect(px + 1, py + 1, 98, 38, gray(0x23))
            outline(px, py, 100, 40, gray(0x0C))
            for i = 0, 1 do
                if i == hv then rect(px + 1, py + 20 * i + 1, 98, 18, gray(0x19)) end
                text(px + 10, py + 20 * i + 4, CTX_ITEMS[i + 1], "regular", TEXT, TEXT_A)
            end
        end
    end
end

function ColorPicker:Get() return c3(self.color), self.alpha / 255 end
function ColorPicker:Set(c, a)
    if c then self.color = type(c) == "number" and c or fromColor3(c) end
    if a then self.alpha = clamp(floor(a * 255 + 0.5), 0, 255) end
    self.hue, self.sat, self.val = toHsv(self.color)
    self:changed()
end

-- text input frame
local function inputFrame(x, y, w, h, a)
    outline(x, y, w, h, gray(0x32), a)
    outline(x + 1, y + 1, w - 2, h - 2, gray(0x10), a)
    rect(x + 2, y + 2, w - 4, h - 4, gray(0x19), a)
end

local Textbox = setmetatable({}, { __index = Element })
Textbox.__index = Textbox

function Textbox:resize(cw) sizeLimited(self, cw) end

function Textbox:mouse(ev, px, py)
    if ev ~= "down" then return false end
    if not self:hit(px, py) then
        if UI.focused == self then setFocus(nil) end
        return false
    end
    setFocus(self)
    return true
end

function Textbox:blur()
    if UI.focused == self then UI.focused = nil end
    fire(self, self.value, false)
end

function Textbox:keys()
    for _, ch in ipairs(typedChars()) do
        if ch == "\b" then
            if keyDown(0x11) then self.value = "" else self.value = ssub(self.value, 1, -2) end
            fire(self, self.value, true)
        elseif ch == "\27" or ch == "\r" then
            setFocus(nil)
            if ch == "\r" then fire(self, self.value, false) end
            return
        elseif #self.value < 63 then
            self.value = self.value .. ch
            fire(self, self.value, true)
        end
    end
end

function Textbox:render(ox, oy)
    local bx, by, w, h = ox + self.x, oy + self.y, self.w, self.h
    rect(bx + 1, by + 1, w - 2, h - 2, gray(0x23), self.enabled and 255 or 0x50)
    outline(bx, by, w, h, gray(0x0C))
    if not self.enabled then return end
    inputFrame(bx + 1, by + 1, w - 2, h - 2)
    local focused = UI.focused == self
    local s = self.value
    local shownS = s .. "_"
    if self.placeholder and s == "" and not focused then
        text(bx + 6, by + 4, self.placeholder, "regular", TEXT, 0x50, nil, bx + w - 10)
        return
    end
    -- keep the caret visible: show the tail when the text is wider than the box
    while #shownS > 1 and textWidth(shownS, "regular") > w - 16 do shownS = ssub(shownS, 2) end
    text(bx + 6, by + 4, shownS, "regular", focused and accent() or TEXT, focused and 255 or TEXT_A)
end

function Textbox:Get() return self.value end
function Textbox:Set(s) self.value = tostring(s or "") end

-- list box with optional search row
local Listbox = setmetatable({}, { __index = Element })
Listbox.__index = Listbox
local ROW_H = 18

function Listbox:resize(cw) sizeLimited(self, cw) end

function Listbox:filtered()
    if not self.search or self.query == "" then return self.options end
    local out, q = {}, string.lower(self.query)
    for _, o in ipairs(self.options) do
        if string.find(string.lower(o), q, 1, true) then out[#out + 1] = o end
    end
    return out
end

function Listbox:listTop() return self.y + (self.search and ROW_H + 1 or 0) end
function Listbox:rows() return floor((self.h - (self.search and ROW_H + 1 or 0)) / ROW_H) end

function Listbox:mouse(ev, px, py)
    local list = self:filtered()
    local rows = self:rows()
    local maxScroll = max(#list - rows, 0) * ROW_H
    if ev == "move" then
        if self.sbDrag then
            local th = rows * ROW_H
            local len = max(floor(th * th / (#list * ROW_H)), 8)
            local rel = py - self.sbDrag
            self.scroll = clamp(floor(rel / max(th - len, 1) * maxScroll / ROW_H + 0.5) * ROW_H, 0, maxScroll)
            return true
        end
        return false
    end
    if ev == "up" and self.sbDrag then self.sbDrag = nil return true end
    if ev ~= "down" or not self:hit(px, py) then
        if ev == "down" and UI.focused == self then setFocus(nil) end
        return false
    end
    local ly = py - self:listTop()
    if ly < 0 then setFocus(self) return true end
    if maxScroll > 0 and px >= self.x + self.w - 8 then
        local th = rows * ROW_H
        local len = max(floor(th * th / (#list * ROW_H)), 8)
        local off = floor((th - len) * self.scroll / maxScroll)
        if ly >= off and ly <= off + len then
            self.sbDrag = py - off
            UI.grab = self
        else
            self.scroll = clamp(self.scroll + (ly < off and -th or th), 0, maxScroll)
        end
        return true
    end
    local i = floor((ly + self.scroll) / ROW_H) + 1
    if list[i] then
        self.value = list[i]
        fire(self, list[i])
    end
    return true
end

function Listbox:keys()
    for _, ch in ipairs(typedChars()) do
        if ch == "\b" then self.query = ssub(self.query, 1, -2)
        elseif ch == "\27" or ch == "\r" then setFocus(nil) return
        elseif ch ~= "`" and #self.query < 63 then self.query = self.query .. ch end
        self.scroll = 0
    end
end

function Listbox:blur() if UI.focused == self then UI.focused = nil end end

function Listbox:render(ox, oy)
    local bx, by, w, h = ox + self.x, oy + self.y, self.w, self.h
    local a = self.enabled and 255 or 0x50
    rect(bx + 1, by + 1, w - 2, h - 2, gray(0x23), a)
    outline(bx, by, w, h, gray(0x0C))
    if self.search then
        inputFrame(bx + 1, by + 1, w - 2, ROW_H, a)
        local focused = UI.focused == self
        text(bx + 6, by + 1 + 3, self.query .. "_", "regular", focused and accent() or TEXT, focused and 255 or TEXT_A, nil, bx + w - 5)
        by = by + ROW_H + 1
    end
    local list = self:filtered()
    local rows = self:rows()
    local first = floor(self.scroll / ROW_H)
    for r = 0, rows - 1 do
        local o = list[first + r + 1]
        if not o then break end
        local ry = by + ROW_H * r
        local cur = o == self.value
        if cur then rect(bx + 1, ry + 1, w - 2, ROW_H - 2, gray(0x1A)) end
        text(bx + 10, ry + 3, o, "regular", cur and accent() or TEXT, cur and 255 or TEXT_A, nil, bx + w - 10)
    end
    if #list > rows then
        local th = rows * ROW_H
        local maxScroll = (#list - rows) * ROW_H
        local len = max(floor(th * th / (#list * ROW_H)), 8)
        local off = floor((th - len) * self.scroll / maxScroll)
        rect(bx + w - 8, by, 7, th, gray(0x28))
        rect(bx + w - 7, by + off + 1, 5, len - 2, gray(0x41))
    end
end

function Listbox:Get() return self.value end
function Listbox:Set(v) self.value = v end
function Listbox:SetOptions(list) self.options = list or {} self.scroll = 0 end

---------------------------------------------------------------- groupbox

local Group = {}
Group.__index = Group

local GRID = 24
local PAD_X, PAD_Y = 20, 10
local GRIP = 15
local SB_GRIP = 12
local GROUP_MIN_W, GROUP_MIN_H = 90, 45

-- smoothing rates (per second) for the window and for groupboxes settling in the grid
local WIN_SPEED, GROUP_SPEED = 32, 18
Library.Smooth = true

local function ease(f, g, k)
    local d = g - f
    if d < 0.5 and d > -0.5 then return g end
    return f + d * k
end

-- pixel size of one grid block, the step a group moves or resizes by
local function blockSize(win)
    return (win.w - 0x69) / GRID, (win.h - 0x23) / GRID
end

local function overlaps(self, x, w, y, h)
    for _, o in ipairs(self.tab.groups) do
        local og = o.grid
        if o ~= self and o.visible and x < og[1] + og[2] and og[1] < x + w and y < og[3] + og[4] and og[3] < y + h then
            return o
        end
    end
end

function Group:layout()
    local cur, row = PAD_X, PAD_X
    local w = self.w
    for _, e in ipairs(self.items) do
        if e.visible then
            if not e.same then
                e.y = cur
                e.x = e.lp + PAD_X
                if e.h > 0 then
                    row = cur
                    cur = cur + 5 + e.h
                end
            else
                e.x = e.lp - e.w + w - PAD_X * 2
                e.y = row + 1
                row = row + 5 + e.h
            end
            e:resize(w)
        end
    end
    self.scrollable = #self.items >= 2 and cur > self.h - 5
    self.content = self.scrollable and PAD_X + cur or 0
    if not self.scrollable then self.scroll = 0 end
    self:scrollBy(0)
end

function Group:maxScroll() return self.content > self.h and self.content - self.h or 0 end
function Group:scrollBy(d) self.scroll = clamp(self.scroll + d, 0, self:maxScroll()) end
function Group:thumbLen()
    local track = self.h - 2
    return self.content > 0 and floor(track * self.h / self.content + 0.5) + 1 or track
end
function Group:thumbTop()
    local ms = self:maxScroll()
    return ms > 0 and floor((self.h - 2 - self:thumbLen()) * self.scroll / ms) or 0
end

function Group:resetItems()
    for _, e in ipairs(self.items) do e:reset() end
end

function Group:scrollbarMouse(ev, lx, ly)
    local tl, tt, view = self:thumbLen(), 2 + self:thumbTop(), self.h - 2
    if ev == "move" and self.sbDrag then
        local d = ly - self.sbGrab
        if d < 1 then self.scroll = 0
        elseif view < tl + 1 + d then self.scroll = self:maxScroll()
        elseif tl < view then self.scroll = floor(self:maxScroll() * (d - 1) / (view - tl)) end
        return true
    end
    if ev == "down" then
        if lx < self.w - 7 or lx > self.w - 1 or ly < 1 or ly > view then return false end
        if ly >= tt and ly <= tt + tl then
            self.sbDrag = true
            self.sbGrab = ly - tt
            UI.grab = self
        else
            self:scrollBy(ly < tt and 1 - view or view - 1)
        end
        return true
    end
    return false
end

function Group:mouse(ev, px, py, win)
    local lx, ly0 = px - self.x, py - self.y
    local ly = ly0
    local outside = false
    if self.scrollable then
        outside = lx < 5 or lx > self.w - 10 or ly0 < 20 or ly0 > self.h - 10
        ly = ly + self.scroll
    end
    if ev == "up" then
        local was = self.status
        self.status = 0
        if was ~= 0 then win:layoutChanged() end
        if self.sbDrag then self.sbDrag = false return true end
    end
    local locked = Library.LayoutLocked or not self.movable
    -- a scrollable group keeps its grip left of the scrollbar, checked before the
    -- items, otherwise shrinking it past its content would lock its size for good
    if ev == "down" and self.scrollable and not locked
        and lx >= self.w - 7 - SB_GRIP and lx < self.w - 7 and ly0 >= self.h - SB_GRIP and ly0 <= self.h then
        self.status = 2
        UI.grab = self
        self.ax, self.ay = px, py
        self.mx0, self.my0, self.mdx, self.mdy = px, py, 0, 0
        self.sx0, self.sy0, self.sw0, self.sh0 = self.fx, self.fy, self.fw, self.fh
        local g = self.grid
        self.start = { g[1], g[2], g[3], g[4] }
        return true
    end
    if self.scrollable and self:scrollbarMouse(ev, lx, ly0) then
        if ev ~= "move" then self:resetItems() end
        return true
    end
    for _, e in ipairs(self.items) do
        if e.enabled and e.visible and e ~= UI.popup and (not outside) and e:mouse(ev, lx, ly) then return true end
    end
    if ev == "down" and px >= self.x and px <= self.x + self.w and py >= self.y and py <= self.y + self.h then
        if not locked then
            local st = 0
            if self.w - GRIP < lx and self.h - GRIP < ly0 and not self.scrollable then st = 2
            elseif ly0 < GRIP then st = 1 end
            if st ~= 0 then
                -- the box follows the cursor freely; the grid slot under it is
                -- picked by rounding, and the box eases into it on release
                self.status = st
                UI.grab = self
                self.ax, self.ay = px, py
                self.mx0, self.my0, self.mdx, self.mdy = px, py, 0, 0
                self.sx0, self.sy0, self.sw0, self.sh0 = self.fx, self.fy, self.fw, self.fh
                local g = self.grid
                self.start = { g[1], g[2], g[3], g[4] }
                return true
            end
        end
    elseif ev == "move" and not locked and self.status ~= 0 then
        self.mdx, self.mdy = px - self.mx0, py - self.my0
        local bw, bh = blockSize(win)
        local dx, dy = px - self.ax, py - self.ay
        local ox, oy = floor(dx / bw + 0.5), floor(dy / bh + 0.5)
        local g, s = self.grid, self.start
        if self.status == 1 then
            local nbx, nby = clamp(s[1] + ox, 0, GRID - g[2]), clamp(s[3] + oy, 0, GRID - g[4])
            if nbx ~= g[1] or nby ~= g[3] then
                local hit = overlaps(self, nbx, g[2], nby, g[4])
                if hit then
                    -- swap only once the cursor is well into the other box, so
                    -- the pair does not flip back and forth around the seam
                    if abs(dx) >= bw * 0.75 or abs(dy) >= bh * 0.75 then
                        self.grid, hit.grid = hit.grid, g
                        local ng = self.grid
                        self.start = { ng[1], ng[2], ng[3], ng[4] }
                        self.ax, self.ay = px, py
                        self.tab:place(true)
                    end
                else
                    self.grid = { nbx, g[2], nby, g[4] }
                    self.tab:place(true)
                end
            end
        else
            -- a box never gets smaller than its title plus a row, so its grip stays reachable
            local mbw = min(GRID - g[1], max(1, ceil((GROUP_MIN_W + PAD_Y * 2) / bw)))
            local mbh = min(GRID - g[3], max(1, ceil((GROUP_MIN_H + PAD_Y * 2) / bh)))
            local nbw, nbh = clamp(s[2] + ox, mbw, GRID - g[1]), clamp(s[4] + oy, mbh, GRID - g[3])
            if nbw ~= g[2] or nbh ~= g[4] then
                -- growing into a neighbour is refused per axis instead of overlapping it
                if overlaps(self, g[1], nbw, g[3], g[4]) then nbw = g[2] end
                if overlaps(self, g[1], nbw, g[3], nbh) then nbh = g[4] end
                if nbw ~= g[2] or nbh ~= g[4] then
                    self.grid = { g[1], nbw, g[3], nbh }
                    self.tab:place(true)
                end
            end
        end
        return true
    end
    return false
end

-- moves the drawn rect toward its grid slot (or under the cursor while held)
function Group:animate(k, win)
    local fx, fy, fw, fh = self.fx, self.fy, self.fw, self.fh
    if self.status == 1 then
        fw, fh = ease(fw, self.tw, k), ease(fh, self.th, k)
        local x0, y0 = 75 + 10 + 7 + PAD_Y, 10 + 10 + PAD_Y
        local x1, y1 = win.w - (7 + 10) - PAD_Y, win.h - (6 + 10) - PAD_Y
        fx = clamp(self.sx0 + self.mdx, x0, max(x0, x1 - fw))
        fy = clamp(self.sy0 + self.mdy, y0, max(y0, y1 - fh))
    elseif self.status == 2 then
        -- the edge tracks the cursor but stays within 3/4 of a block of the
        -- slot, so a refused grow stretches a little and springs back
        local bw, bh = blockSize(win)
        fx, fy = ease(fx, self.tx, k), ease(fy, self.ty, k)
        fw = clamp(self.sw0 + self.mdx, max(self.tw - bw * 0.75, 20), self.tw + bw * 0.75)
        fh = self.autoH and ease(fh, self.th, k) or clamp(self.sh0 + self.mdy, max(self.th - bh * 0.75, 20), self.th + bh * 0.75)
    else
        fx, fy = ease(fx, self.tx, k), ease(fy, self.ty, k)
        fw, fh = ease(fw, self.tw, k), ease(fh, self.th, k)
    end
    self.fx, self.fy, self.fw, self.fh = fx, fy, fw, fh
    self.x, self.y = floor(fx + 0.5), floor(fy + 0.5)
    local w, h = floor(fw + 0.5), floor(fh + 0.5)
    if w ~= self.w or h ~= self.h then
        self.w, self.h = w, h
        self:layout()
    end
end

function Group:render(wx, wy)
    local X, Y, W, H = wx + self.x, wy + self.y, self.w + 1, self.h + 1
    local edge = self.status == 2 and accent() or gray(0x28)
    outline(X, Y, W, H, gray(0x0C))
    outline(X + 1, Y + 1, W - 2, H - 2, edge)
    rect(X + 2, Y + 2, W - 4, H - 4, gray(0x17))
    -- title sits on the frame; a strip of the background pattern cuts the border under it
    local tw = textWidth(self.name, "bold")
    local sx, sy = X + 11, Y
    local phx, phy = (sx - wx) % 4, (sy - wy) % 4
    image("strip\0" .. (tw + 6) .. "\0" .. phx .. "\0" .. phy, bgImage(tw + 6, 2, phx, phy), sx, sy)
    text(X + 15, Y - 5, self.name, "bold", 0, 120)
    if self.status == 1 then
        text(X + 14, Y - 6, self.name, "bold", accent(), 253)
    else
        text(X + 14, Y - 6, self.name, "bold", gray(0xCD), 253)
    end
    local prevClip = Draw.clip
    Draw.clip = { X + 2, self.scrollable and Y + 7 or Y + 2, X + W - 2, Y + H - 2 }
    local ox, oy = X, Y - self.scroll
    for _, e in ipairs(self.items) do
        if e.visible then e:render(ox, oy) end
    end
    Draw.clip = prevClip
    if self.scrollable then
        if self.scroll > 0 then
            gradV(X + 2, Y + 7, self.w - 9, 20, gray(0x17), gray(0x17), 255, 0)
            local ax, ay = X + self.w - 17, Y + 10
            rect(ax + 2, ay, 1, 1, TEXT, TEXT_A)
            rect(ax + 1, ay + 1, 3, 1, TEXT, TEXT_A)
            rect(ax, ay + 2, 5, 1, TEXT, TEXT_A)
            rect(ax, ay + 3, 5, 1, 0)
        end
        if self.scroll < self:maxScroll() then
            gradV(X + 2, Y + self.h - 21, self.w - 9, 20, gray(0x17), gray(0x17), 0, 255)
            local ax, ay = X + self.w - 17, Y + self.h - 10
            rect(ax, ay, 5, 1, 0)
            rect(ax, ay + 1, 5, 1, TEXT, TEXT_A)
            rect(ax + 1, ay + 2, 3, 1, TEXT, TEXT_A)
            rect(ax + 2, ay + 3, 1, 1, TEXT, TEXT_A)
        end
        local track, tl, ty = self.h - 2, self:thumbLen(), self:thumbTop()
        rect(X + self.w - 7, Y + 2, 6, track, gray(0x28))
        rect(X + self.w - 6, Y + 2 + ty, 5, tl, gray(0x41))
    end
    -- drawn last so the scroll fade doesn't cover it
    if self.movable and not Library.LayoutLocked then
        local rx, by2 = X + W - 2 - (self.scrollable and 7 or 0), Y + H - 2
        for k = 0, 4 do
            rect(rx - k, by2 - 5 + k, k + 1, 1, edge)
            rect(rx - k - 1, by2 - 5 + k, 1, 1, edge, 0xB3)
        end
    end
end

-- element constructors ------------------------------------------------------

function Group:add(e)
    self.items[#self.items + 1] = e
    self:layout()
    return e
end

local function attach(parent, e)
    local g = parent.group
    e.same = true
    parent.attached = parent.attached or {}
    -- attachments go after the parent and its earlier attachments
    local idx = table.find(g.items, parent)
    idx = idx + #parent.attached
    parent.attached[#parent.attached + 1] = e
    table.insert(g.items, idx + 1, e)
    g:layout()
    return e
end

local function makeHotkey(parent, opts)
    opts = opts or {}
    local e = newElement("hotkey", parent.group, opts, 17, 11, 20)
    setmetatable(e, Hotkey)
    e.vk = toVk(opts.Default or opts.Key or 0)
    e.mode = clamp(tonumber(opts.Mode) or 1, 0, 3)
    e.onPress = opts.OnPress
    e.onChange = opts.OnChange
    e.onMode = opts.OnModeChange
    e.held = {}
    e.active = e.mode == 0 or e.mode == 3
    e.toggled = false
    Library.hotkeys[#Library.hotkeys + 1] = e
    return attach(parent, e)
end

local function makeColor(parent, opts)
    opts = opts or {}
    local e = newElement("color", parent.group, opts, 17, 11, 20)
    setmetatable(e, ColorPicker)
    local d = opts.Default or Color3.new(1, 1, 1)
    e.color = type(d) == "number" and d or fromColor3(d)
    e.alpha = clamp(floor((opts.Alpha or 1) * 255 + 0.5), 0, 255)
    e.hue, e.sat, e.val = toHsv(e.color)
    e.isAccent = opts.Accent == true
    if e.isAccent then Library.Accent = e.color end
    return attach(parent, e)
end

local function withAttachments(e)
    e.Hotkey = makeHotkey
    e.Keybind = makeHotkey
    e.ColorPicker = makeColor
    e.Colorpicker = makeColor
    return e
end

function Group:Checkbox(o)
    o = o or {}
    local e = newElement("checkbox", self, o, 150, 13, 0)
    setmetatable(e, Checkbox)
    e.name = tostring(o.Name or "Checkbox")
    e.value = o.Default == true
    return withAttachments(self:add(e))
end
Group.Toggle = Group.Checkbox

function Group:Label(o)
    o = type(o) == "string" and { Name = o } or (o or {})
    local e = newElement("label", self, o, 150, 12, 20)
    setmetatable(e, Label)
    e.name = tostring(o.Name or o.Text or o.Message or "")
    if o.Color then e:SetColor(o.Color) end
    return withAttachments(self:add(e))
end

function Group:Slider(o)
    o = o or {}
    local e = newElement("slider", self, o, 160, 25, 20)
    setmetatable(e, Slider)
    e.name = tostring(o.Name or "")
    if e.name == "" then e.h = 10 end
    e.barY = e.name == "" and 2 or 16
    e.min = tonumber(o.Min) or 0
    e.step = tonumber(o.Step or o.Decimal) or 1
    if e.step <= 0 then e.step = 1 end
    local mx = tonumber(o.Max) or 100
    e.range = max(floor((mx - e.min) / e.step + 0.5), 1)
    local dec = 0
    local sstep = tostring(e.step)
    local frac = sstep:match("%.(%d+)$")
    if frac then dec = #frac end
    e.decimals = tonumber(o.Decimals) or dec
    e.suffix = tostring(o.Suffix or o.Ending or "")
    e.tips = o.Tips
    e.steps = clamp(floor(((tonumber(o.Default) or e.min) - e.min) / e.step + 0.5), 0, e.range)
    return self:add(e)
end

function Group:Button(o)
    o = o or {}
    local e = newElement("button", self, o, 160, 28, 20)
    setmetatable(e, Button)
    e.name = tostring(o.Name or "Button")
    return self:add(e)
end

function Group:Combo(o)
    o = o or {}
    local e = newElement("combo", self, o, 160, 35, 20)
    setmetatable(e, Combo)
    e.name = tostring(o.Name or "")
    e.labelH = e.name == "" and 0 or 15
    if e.name == "" then e.h = 20 end
    e.options = o.Options or o.Content or {}
    e.multi = o.Multi == true
    e.scroll = 0
    e.sel = {}
    e.index = 1
    if e.multi then
        for _, v in ipairs(type(o.Default) == "table" and o.Default or {}) do e.sel[v] = true end
    elseif o.Default ~= nil then
        e.index = type(o.Default) == "number" and o.Default or table.find(e.options, o.Default) or 1
    end
    return self:add(e)
end
Group.Dropdown = Group.Combo

function Group:Textbox(o)
    o = o or {}
    if o.Name then self:Label({ Name = o.Name }) end
    local e = newElement("textbox", self, o, 158, 20, 20)
    setmetatable(e, Textbox)
    e.value = tostring(o.Default or "")
    e.placeholder = o.Placeholder
    return self:add(e)
end

function Group:Listbox(o)
    o = o or {}
    local e = newElement("listbox", self, o, 160, tonumber(o.Height) or 150, 20)
    setmetatable(e, Listbox)
    e.options = o.Options or {}
    e.search = o.Search == true
    e.query = ""
    e.scroll = 0
    e.value = o.Default
    return self:add(e)
end

function Group:SetVisible(v)
    self.visible = v and true or false
    self.tab:place(true)
end

---------------------------------------------------------------- tab

local Tab = {}
Tab.__index = Tab

-- works out each group's slot; anim = ease toward it instead of jumping there
function Tab:place(anim)
    local win = self.win
    local x0, x1 = 75 + 10 + 7, win.w - (7 + 10)
    local y0, y1 = 10 + 10, win.h - (6 + 10)
    local col = {}
    for _, c in ipairs(self.groups) do
        if c.visible then
            local g = c.grid
            local top = (col[min(g[1], 23)] or 0) + y0
            local p = PAD_Y
            local cw = floor(g[2] / GRID * (x1 - x0))
            local nx = floor(g[1] * ((x1 - x0) / GRID) + x0)
            local ny, ch
            if c.autoH then
                ch = c.autoH + p * 2
                for i = g[1], g[2] - 1 do col[i] = ch end
                ny = floor((y1 - top) / GRID * g[3] + top)
            else
                ch = floor(g[4] / GRID * (y1 - top))
                ny = floor(g[3] * ((y1 - top) / GRID) + top)
            end
            local tx, ty, tw, th = nx + p, ny + p, cw - 2 * p, ch - 2 * p
            if g[1] + g[2] > 23 then tw = (x1 - p) - tx end
            if not c.autoH and g[3] + g[4] > 23 then th = (y1 - p) - ty end
            c.tx, c.ty, c.tw, c.th = tx, ty, tw, th
            if not anim or not c.fx then
                c.fx, c.fy, c.fw, c.fh = tx, ty, tw, th
                c.x, c.y, c.w, c.h = tx, ty, tw, th
                c:layout()
            end
        end
    end
end

function Tab:Group(o)
    o = type(o) == "string" and { Name = o } or (o or {})
    local grid = o.Grid
    if not grid then
        -- default: left / right column alternating
        local n = #self.groups
        grid = { (n % 2) * 12, 12, 0, 24 }
    end
    local c = setmetatable({
        name = tostring(o.Name or "Group"),
        tab = self, items = {},
        grid = { grid[1], grid[2], grid[3], grid[4] },
        default = { grid[1], grid[2], grid[3], grid[4] },
        autoH = o.AutoHeight,
        movable = o.Movable ~= false,
        visible = true,
        x = 0, y = 0, w = 100, h = 100,
        scroll = 0, content = 0, status = 0,
        scrollable = false,
    }, Group)
    self.groups[#self.groups + 1] = c
    self:place()
    return c
end
Tab.Section = Tab.Group

---------------------------------------------------------------- window

local Window = {}
Window.__index = Window

local TAB_W, TAB_H, TAB_X, TAB_Y0 = 75, 64, 6, 20

function Window:inside(mx, my)
    return mx >= self.x and mx <= self.x + self.w and my >= self.y and my <= self.y + self.h
end

function Window:currentTab() return self.tabs[self.current] end

function Window:relayout()
    for _, t in ipairs(self.tabs) do t:place() end
end

-- jump straight to the goal rect (layout restore, creation)
function Window:snap()
    self.gx, self.gy, self.gw, self.gh = self.x, self.y, self.w, self.h
    self.fx, self.fy, self.fw, self.fh = self.x, self.y, self.w, self.h
end

function Window:animate(dt)
    local k = Library.Smooth and 1 - math.exp(-dt * WIN_SPEED) or 1
    self.fx, self.fy = ease(self.fx, self.gx, k), ease(self.fy, self.gy, k)
    self.fw, self.fh = ease(self.fw, self.gw, k), ease(self.fh, self.gh, k)
    self.x, self.y = floor(self.fx + 0.5), floor(self.fy + 0.5)
    local w, h = floor(self.fw + 0.5), floor(self.fh + 0.5)
    if w ~= self.w or h ~= self.h then
        self.w, self.h = w, h
        self:relayout()
    end
    local tab = self:currentTab()
    if tab then
        local gk = Library.Smooth and 1 - math.exp(-dt * GROUP_SPEED) or 1
        for _, g in ipairs(tab.groups) do
            if g.visible then g:animate(gk, self) end
        end
    end
end

function Window:layoutChanged()
    self.layoutDirtyAt = now()
end

function Window:resetInput()
    local t = self:currentTab()
    if t then for _, g in ipairs(t.groups) do g:resetItems() end end
    UI.popup = nil
    UI.grab = nil
end

function Window:forward(ev)
    local px, py = I.mx - self.x, I.my - self.y
    local tab = self:currentTab()
    -- an open popup gets the mouse first, wherever its list hangs
    -- whatever is being dragged keeps the mouse until release
    local grab = UI.grab
    if grab and (ev == "move" or ev == "up") then
        if ev == "up" then UI.grab = nil end
        if grab.items then
            grab:mouse(ev, px, py, self)
        else
            local g = grab.group
            grab:mouse(ev, px - g.x, py - g.y + g.scroll)
        end
        return true
    end
    local pop = UI.popup
    if pop and pop.group and pop.group.tab == tab and pop.visible then
        local g = pop.group
        if pop:mouse(ev, px - g.x, py - g.y + g.scroll) then return true end
    end
    if ev == "down" then
        for i, t in ipairs(self.tabs) do
            local ty = TAB_Y0 + TAB_H * (i - 1)
            if px >= TAB_X and px <= TAB_X + TAB_W and py >= ty and py <= ty + TAB_H then
                self:SetTab(i)
                return true
            end
        end
    end
    if ev == "move" then
        self.hoverTab = nil
        for i in ipairs(self.tabs) do
            local ty = TAB_Y0 + TAB_H * (i - 1)
            if px >= TAB_X and px <= TAB_X + TAB_W and py >= ty and py <= ty + TAB_H then self.hoverTab = i end
        end
    end
    if tab then
        local used = false
        for _, g in ipairs(tab.groups) do
            if g.visible and g:mouse(ev, px, py, self) then used = true break end
        end
        return used
    end
    return false
end

function Window:handle(ev)
    if ev == "move" then
        local used = self:forward("move")
        -- drag and resize only move the goal; animate() brings the window there
        if self.status == "drag" then
            local nx, ny = I.mx - self.ax, I.my - self.ay
            local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
            if vp then
                local qw, qh = floor(self.gw / 3), floor(self.gh / 3)
                nx = max(-qw, min(nx, vp.X - qw))
                ny = max(-qh, min(ny, vp.Y - qh))
            end
            self.gx, self.gy = nx, ny
        elseif self.status == "resize" then
            self.gw = max(I.mx - self.ax, self.minW)
            self.gh = max(I.my - self.ay, self.minH)
        end
        return used or self:inside(I.mx, I.my)
    end
    if ev == "down" then
        if self:forward("down") then return true end
        if not self:inside(I.mx, I.my) then
            setFocus(nil)
            return false
        end
        self:resetInput()
        setFocus(nil)
        -- ax, ay = where the cursor holds the goal rect (offset or size)
        if self.w - GRIP < I.mx - self.x and self.h - GRIP < I.my - self.y then
            self.status = "resize"
            self.ax, self.ay = I.mx - self.gw, I.my - self.gh
        else
            self.status = "drag"
            self.ax, self.ay = I.mx - self.gx, I.my - self.gy
        end
        return true
    end
    if ev == "up" then
        if self.status then self:layoutChanged() end
        self.status = nil
        return self:forward("up")
    end
    return self:forward(ev)
end

function Window:renderFrame()
    local x, y, w, h = self.x, self.y, self.w, self.h
    outline(x, y, w, h, gray(0x0C))
    outline(x + 1, y + 1, w - 2, h - 2, gray(0x3C))
    rect(x + 2, y + 2, w - 4, h - 4, gray(0x28))
    outline(x + 5, y + 5, w - 10, h - 10, gray(0x3C))
    rect(x + 6, y + 6, w - 12, h - 12, gray(0x0C))
    bgTiles(x + 6, y + 10, w - 12, h - 16, 2, 2)
    -- sidebar, notched around the active tab
    local sx, top, bot = x + 6, y + 10, y + h - 6
    local ay = y + TAB_Y0 + TAB_H * (self.current - 1)
    local tw, th = TAB_W, TAB_H
    rect(sx, top, tw - 2, ay - 2 - top, gray(0x0C))
    rect(sx + tw - 2, top, 1, ay - 1 - top, 0)
    rect(sx + tw - 1, top, 1, ay - top, gray(0x28))
    rect(sx, ay - 2, tw - 1, 1, 0)
    rect(sx, ay - 1, tw, 1, gray(0x28))
    rect(sx, ay + th, tw, 1, gray(0x28))
    rect(sx, ay + th + 1, tw - 1, 1, 0)
    rect(sx, ay + th + 2, tw - 2, bot - ay - th - 2, gray(0x0C))
    rect(sx + tw - 2, ay + th + 1, 1, bot - ay - th - 1, 0)
    rect(sx + tw - 1, ay + th, 1, bot - ay - th, gray(0x28))
    -- while the size is moving the last exact bar is stretched; it is rebuilt
    -- at the real width once the window settles
    local barW = w - 14
    if self.rbW ~= barW and self.status ~= "resize" and w == self.gw then self.rbW = barW end
    local rw = self.rbW or barW
    image("rb\0" .. rw, rainbowImage(rw), x + 7, y + 7, nil, barW, 3)
end

function Window:render()
    local x, y = self.x, self.y
    self:renderFrame()
    for i, t in ipairs(self.tabs) do
        local active = i == self.current
        local a = active and 255 or (self.hoverTab == i and 0xC8 or 0x64)
        local tx, ty = x + TAB_X, y + TAB_Y0 + TAB_H * (i - 1)
        if t.icon then
            local iw, ih = t.iconW, t.iconH
            image("icon\0" .. t.id, function() return t.icon, 0, 0, iw, ih end, tx + floor((TAB_W - iw) / 2), ty + floor((TAB_H - ih) / 2), a)
        else
            local s = textFit(t.name, "bold", TAB_W - 8)
            textCentered(tx + floor(TAB_W / 2), ty + floor(TAB_H / 2), s, "bold", TEXT, a)
        end
    end
    local tab = self:currentTab()
    if tab then
        -- a box being dragged is painted last so it passes over the others
        local held
        for _, g in ipairs(tab.groups) do
            if g.visible then
                if g.status == 1 then held = g else g:render(x, y) end
            end
        end
        if held then held:render(x, y) end
    end
    for _, f in ipairs(UI.overlays) do f() end
    UI.overlays = {}
end

function Window:Tab(o)
    o = type(o) == "string" and { Name = o } or (o or {})
    Library.tabSeq = (Library.tabSeq or 0) + 1
    local t = setmetatable({
        name = tostring(o.Name or "Tab"),
        id = Library.tabSeq,
        win = self, groups = {},
        icon = o.Icon,
        iconW = o.IconSize and o.IconSize[1] or 48,
        iconH = o.IconSize and o.IconSize[2] or 48,
    }, Tab)
    self.tabs[#self.tabs + 1] = t
    return t
end
Window.CreateTab = Window.Tab

function Window:SetTab(i)
    if type(i) == "table" then i = table.find(self.tabs, i) end
    if not i or not self.tabs[i] or i == self.current then return end
    self:resetInput()
    self.current = i
end

function Window:SetOpen(v)
    v = v and true or false
    if v == self.open and not self.fade then return end
    self.fadeAt = now()
    if v then
        self.open = true
        self.fade = "in"
    else
        self.fade = "out"
    end
end

function Window:Toggle() self:SetOpen(not (self.open and self.fade ~= "out")) end
function Window:IsOpen() return self.open and self.fade ~= "out" end
function Window:SetKey(k) self.key = toVk(k) end

function Window:GetLayout()
    local groups = {}
    for _, t in ipairs(self.tabs) do
        for _, g in ipairs(t.groups) do groups[#groups + 1] = concat(g.grid, ",") end
    end
    return { x = self.gx, y = self.gy, w = self.gw, h = self.gh, groups = concat(groups, ";") }
end

function Window:SetLayout(l)
    if type(l) ~= "table" then return end
    if tonumber(l.w) and tonumber(l.h) then
        self.w, self.h = max(floor(l.w), self.minW), max(floor(l.h), self.minH)
    end
    if tonumber(l.x) and tonumber(l.y) then self.x, self.y = floor(l.x), floor(l.y) end
    if type(l.groups) == "string" then
        local list = {}
        for part in string.gmatch(l.groups, "[^;]+") do
            local a, b, c, d = part:match("^(%d+),(%d+),(%d+),(%d+)$")
            if not a then list = nil break end
            list[#list + 1] = { tonumber(a), tonumber(b), tonumber(c), tonumber(d) }
        end
        local all = {}
        for _, t in ipairs(self.tabs) do for _, g in ipairs(t.groups) do all[#all + 1] = g end end
        if list and #list == #all then
            for i, g in ipairs(all) do g.grid = list[i] end
        end
    end
    self:snap()
    self:relayout()
end

function Window:ResetLayout()
    for _, t in ipairs(self.tabs) do
        for _, g in ipairs(t.groups) do g.grid = { g.default[1], g.default[2], g.default[3], g.default[4] } g.scroll = 0 end
        t:place(true)
    end
    self:layoutChanged()
end

function Library:Window(o)
    o = o or {}
    local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
    local size = o.Size or { 669, 564 }
    local minS = o.MinSize or size
    local w = setmetatable({
        name = tostring(o.Name or "skeet"),
        w = size[1], h = size[2],
        minW = minS[1], minH = minS[2],
        tabs = {}, current = 1,
        open = o.Open ~= false,
        key = toVk(o.Key or o.CloseBind or 0x2D),
        onLayout = o.OnLayout,
    }, Window)
    w.x = o.Position and o.Position[1] or (vp and floor(vp.X / 2 - w.w / 2) or 100)
    w.y = o.Position and o.Position[2] or (vp and floor(vp.Y / 2 - w.h / 2) or 100)
    w:snap()
    self.Windows[#self.Windows + 1] = w
    return w
end

---------------------------------------------------------------- notifications

function Library:Notify(msg, secs)
    if type(msg) == "table" then secs = msg.Delay or msg.Time msg = msg.Message or msg.Text end
    UI.notes[#UI.notes + 1] = { text = tostring(msg), t = now(), life = tonumber(secs) or 4 }
    while #UI.notes > 8 do table.remove(UI.notes, 1) end
end

local function drawNotes()
    local t = now()
    local y = 5
    local prefix = "[" .. Library.Name .. "] "
    local pw = textWidth(prefix, "regular")
    local i = 1
    while i <= #UI.notes do
        local n = UI.notes[i]
        local age = t - n.t
        if age > n.life then
            table.remove(UI.notes, i)
        else
            local a = 1
            if age > n.life - 0.5 then a = (n.life - age) / 0.5 end
            if age < 0.15 then a = age / 0.15 end
            local A = floor(255 * a)
            if A > 0 then
                text(8, y, prefix, "regular", accent(), A, "shadow")
                text(8 + pw, y, n.text, "regular", TEXT, A, "shadow")
            end
            y = y + 14
            i = i + 1
        end
    end
end

---------------------------------------------------------------- overlays
-- scripts draw their own panels (HUDs, indicators) in the menu's style; overlays
-- are painted every frame under the menu windows

local function toColor(c)
    if c == nil then return TEXT end
    if type(c) == "number" then return c end
    return fromColor3(c)
end

local Painter = {}
function Painter.rect(x, y, w, h, c, a) rect(floor(x), floor(y), floor(w), floor(h), toColor(c), a) end
function Painter.outline(x, y, w, h, c, a) outline(floor(x), floor(y), floor(w), floor(h), toColor(c), a) end
function Painter.gradient(x, y, w, h, top, bottom, at, ab) gradV(floor(x), floor(y), floor(w), floor(h), toColor(top), toColor(bottom), at, ab) end
-- style: "regular" | "bold" | "small"; fx: nil | "shadow" | "outline"
function Painter.text(x, y, s, c, a, style, fx, limit)
    style = style or "regular"
    text(floor(x), floor(y), s, style, toColor(c), a or TEXT_A, fx, limit and floor(limit) or nil)
end
function Painter.width(s, style) return textWidth(tostring(s), style or "regular") end
function Painter.fit(s, style, w) return textFit(tostring(s), style or "regular", w) end
function Painter.height(style) return Font[style or "regular"].h end
-- dithered menu background; ox, oy = origin the pattern is locked to
function Painter.background(x, y, w, h, ox, oy)
    x, y, w, h = floor(x), floor(y), floor(w), floor(h)
    if w <= 0 or h <= 0 then return end
    bgTiles(x, y, w, h, (x - (ox or x)) % 4, (y - (oy or y)) % 4)
end
function Painter.rainbow(x, y, w)
    w = floor(w)
    image("rb\0" .. w, rainbowImage(w), floor(x), floor(y))
end
function Painter.accent() return Library.Accent end

-- the window frame: borders, coloured bar, dithered fill (content starts at y + 10)
function Painter.frame(x, y, w, h)
    x, y, w, h = floor(x), floor(y), floor(w), floor(h)
    outline(x, y, w, h, gray(0x0C))
    outline(x + 1, y + 1, w - 2, h - 2, gray(0x3C))
    rect(x + 2, y + 2, w - 4, h - 4, gray(0x28))
    outline(x + 5, y + 5, w - 10, h - 10, gray(0x3C))
    rect(x + 6, y + 6, w - 12, h - 12, gray(0x0C))
    Painter.background(x + 6, y + 10, w - 12, h - 16, x, y)
    Painter.rainbow(x + 7, y + 7, w - 14)
end

-- a groupbox with its title cut into the top border
function Painter.group(x, y, w, h, title, ox, oy, edge)
    x, y, w, h = floor(x), floor(y), floor(w), floor(h)
    outline(x, y, w, h, gray(0x0C))
    outline(x + 1, y + 1, w - 2, h - 2, edge and toColor(edge) or gray(0x28))
    rect(x + 2, y + 2, w - 4, h - 4, gray(0x17))
    if title and title ~= "" then
        local tw = textWidth(title, "bold")
        Painter.background(x + 11, y, tw + 6, 2, ox or x, oy or y)
        text(x + 15, y - 5, title, "bold", 0, 120)
        text(x + 14, y - 6, title, "bold", gray(0xCD), 253)
    end
end

-- skeet's feature indicators (esp/indicators.cpp): big Calibri text on a black
-- horizontal fade (clear -> 0x33 -> clear), stacked upward from 350px above the
-- bottom of the screen; each row is text height + 2*2 tall with 8px between rows
local IND_START, IND_PAD, IND_SPACE, IND_EDGE, IND_GAP = 350, 2, 4, 25, 8
local indCursor = IND_START

local function indicatorFade(w, h)
    return function()
        local half = floor(w / 2)
        return pngFrom(w, h, function(x)
            local t
            if x < half then t = (x + 0.5) / half else t = 1 - (x - half + 0.5) / (w - half) end
            return 0, 0, 0, 0x33 * t
        end), 0, 0, w, h
    end
end

-- call from an overlay, once per indicator per frame; the first call is the lowest row
function Painter.indicator(s, c, a)
    s = tostring(s or "")
    if s == "" then return end
    local th = Font.indicator.h
    local tw = textWidth(s, "indicator")
    local rowH = th + IND_PAD * 2
    local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
    local y = floor((vp and vp.Y or 1080) - indCursor)
    local tx = IND_EDGE + IND_SPACE
    local w = tx + tw + IND_SPACE + IND_EDGE
    image("ind\0" .. w .. "\0" .. rowH, indicatorFade(w, rowH), 0, y)
    text(tx, y + floor((rowH - th) / 2), s, "indicator", c == nil and TEXT or toColor(c), a or 200)
    indCursor = indCursor + rowH + IND_GAP
end

Library.overlays = {}

function Library:AddOverlay(fn)
    local h = { fn = fn }
    self.overlays[#self.overlays + 1] = h
    function h.Remove()
        local i = table.find(Library.overlays, h)
        if i then table.remove(Library.overlays, i) end
    end
    return h
end
Library.Painter = Painter

---------------------------------------------------------------- main loop

Library.hotkeys = {}

function Library:SetAccent(c) self.Accent = type(c) == "number" and c or fromColor3(c) end
function Library:SetLayoutLocked(v) self.LayoutLocked = v and true or false end

local keyWasDown = {}
local lastStep = now()

function Library:SetSmooth(v) self.Smooth = v and true or false end

local WHEEL_PX = 30
Library.WheelScroll = true

-- the scrollable group under the cursor, if nothing else holds the mouse
local function scrollTarget()
    if UI.popup or UI.grab or not I.active then return nil end
    for _, win in ipairs(Library.Windows) do
        if win.open and not win.fade and not win.status then
            local tab = win:currentTab()
            if tab then
                local mx, my = I.mx - win.x, I.my - win.y
                for _, g in ipairs(tab.groups) do
                    if g.visible and g.scrollable and g.status == 0
                        and mx >= g.x and mx <= g.x + g.w and my >= g.y and my <= g.y + g.h then
                        return g
                    end
                end
            end
        end
    end
    return nil
end

local function step()
    local t = now()
    local dt = clamp(t - lastStep, 0, 0.1)
    lastStep = t
    pollInput()
    -- keyboard focus
    local f = UI.focused
    if f and not f.visible then setFocus(nil) f = nil end
    if f and f.keys then f:keys() end
    Library.Capturing = UI.focused ~= nil and (UI.focused.kind == "hotkey" or UI.focused.kind == "textbox" or UI.focused.kind == "listbox")

    if UI.swallow and not keyDown(UI.swallow) then UI.swallow = nil end
    for _, hk in ipairs(Library.hotkeys) do hk:poll() end

    drawBegin()
    Draw.alpha = 1
    indCursor = IND_START
    for _, ov in ipairs(Library.overlays) do
        local ok, err = pcall(ov.fn, Painter)
        if not ok and not ov.warned then
            ov.warned = true
            warn("[skeet_lib] overlay error: " .. tostring(err))
        end
    end
    for _, win in ipairs(Library.Windows) do
        local d = win.key ~= 0 and keyDown(win.key) or false
        if d and not keyWasDown[win] and not Library.Capturing and win.key ~= UI.swallow then win:Toggle() end
        keyWasDown[win] = d
        if win.fade then
            local t = (now() - win.fadeAt) / 0.15
            if win.fade == "in" then
                Draw.alpha = min(t, 1)
                if t >= 1 then win.fade = nil end
            else
                Draw.alpha = max(1 - t, 0)
                if t >= 1 then
                    win.fade = nil
                    win.open = false
                    win:resetInput()
                    win.status = nil
                    setFocus(nil)
                end
            end
        else
            Draw.alpha = 1
        end
        if win.open then
            if not win.fade then
                win:handle("move")
                if I.m1p then win:handle("down") end
                if I.m1r then win:handle("up") end
                if I.m2p then win:handle("rdown") end
                if I.m2r then win:handle("rup") end
            end
            win:animate(dt)
            win:render()
        end
        if win.layoutDirtyAt and now() - win.layoutDirtyAt > 0.4 and not win.status and win.w == win.gw and win.h == win.gh then
            win.layoutDirtyAt = nil
            if win.onLayout then
                local ok, err = pcall(win.onLayout, win:GetLayout())
                if not ok then warn("[skeet_lib] layout callback error: " .. tostring(err)) end
            end
        end
    end
    Draw.alpha = 1
    local anyOpen = false
    for _, win in ipairs(Library.Windows) do
        if win.open and win.fade ~= "out" then anyOpen = true break end
    end
    freeMouseSync(Library.FreeMouse and anyOpen)
    local hover = Library.WheelScroll and scrollTarget()
    if hover then
        local n = wheelSteps(dt)
        if n ~= 0 then
            hover:scrollBy(-n * WHEEL_PX)
            hover:resetItems()
        end
    else
        wheelLeave()
    end
    drawNotes()
    drawEnd()
end

local conn
function Library:Init()
    if self.Running then return end
    self.Running = true
    self.Unloaded = false
    Draw.dead = false
    local busy = false
    conn = RunService.RenderStepped:Connect(function()
        if busy or Library.Unloaded then return end
        busy = true
        local ok, err = pcall(step)
        busy = false
        if not ok then
            warn("[skeet_lib] " .. tostring(err))
            UI.popup, UI.overlays = nil, {}
            Draw.clip, Draw.alpha = nil, 1
        end
    end)
end

function Library:Unload()
    if self.Unloaded then return end
    self.Unloaded = true
    self.Running = false
    if conn then pcall(function() conn:Disconnect() end) conn = nil end
    wheelLeave()
    if FM.out > 0 and mousescroll then pcall(mousescroll, FM.out) end
    FM.out, FM.state = 0, false
    destroyDrawings()
    if _G.SkeetLib == self then _G.SkeetLib = nil end
end

-- for scripts that measure or draw text with the menu font
Library.TextWidth = function(s, bold) return textWidth(tostring(s), bold and "bold" or "regular") end
Library.Internal = { UI = UI, Input = I, Draw = Draw }

if _G.SkeetLib and _G.SkeetLib.Unload then pcall(_G.SkeetLib.Unload, _G.SkeetLib) end
_G.SkeetLib = Library
return Library
