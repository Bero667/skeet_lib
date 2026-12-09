
-- text as images: one PNG per (string, style, color, outline), cached; alpha goes
-- through Transparency so fades don't rebuild anything
local function vtextSrc(s, style, c, outline)
    local src = "gen:vt:" .. style .. ":" .. c .. ":" .. (outline and 1 or 0) .. ":" .. s
    if Img.builders[src] then return src end
    VFONT.made = VFONT.made + 1
    if VFONT.made > 600 then
        -- slider values and counters keep minting strings, drop the old ones
        VFONT.made = 1
        for k in pairs(Img.builders) do
            if sub(k, 1, 7) == "gen:vt:" then
                Img.builders[k] = nil
                Img.cache[k] = nil
            end
        end
    end
    Img.builders[src] = function()
        local g = VFONT.glyph[style]
        local fallback = g[63]
        local H = VFONT.h
        local pad = outline and 1 or 0
        local width = 0
        for i = 1, #s do width = width + (g[string.byte(s, i)] or fallback).w end
        local Wd, Ht = width + pad * 2, H + pad * 2
        local cov = {}
        local ox = pad
        for i = 1, #s do
            local e = g[string.byte(s, i)] or fallback
            local gw, hex = e.w, e.hex
            for y = 0, H - 1 do
                local base = y * gw
                local row = (y + pad) * Wd + ox
                for x = 0, gw - 1 do
                    local v = string.byte(hex, base + x + 1)
                    if v ~= 48 then
                        cov[row + x] = (v < 58) and (v - 48) or (v - 87)
                    end
                end
            end
            ox = ox + gw
        end
        local r, gg, b = unrgb(c)
        return Png.encode(math.max(Wd, 1), Ht, function(x, y)
            local ct = cov[y * Wd + x] or 0
            if not outline then
                if ct == 0 then return 0, 0, 0, 0 end
                return r, gg, b, ct * 17
            end
            local m = 0
            for oy = -1, 1 do
                for oxx = -1, 1 do
                    local v = cov[(y + oy) * Wd + x + oxx]
                    if v and v > m and x + oxx >= 0 and x + oxx < Wd then m = v end
                end
            end
            local at = ct / 15
            local ao = m / 15 * 0.85
            local out = at + ao * (1 - at)
            if out <= 0 then return 0, 0, 0, 0 end
            local k = at / out
            return r * k + 0.5, gg * k + 0.5, b * k + 0.5, out * 255 + 0.5
        end)
    end
    return src
end

local drawingText = D.text
D.nvt, D.vtk = 0, {}
function D.text(x, y, s, c, a, outline, size, font)
    if D.dead or s == nil or s == "" then return end
    local style
    if font == nil or font == FONT then
        style = (D.font == nil or D.font == FONT) and "regular" or nil
    elseif font == VBOLD then
        style = "bold"
    end
    if not style or (size and size ~= CH) or UI.sc ~= 1 then
        if font == VBOLD then font = nil end
        return drawingText(x, y, s, c, a, outline, size, font)
    end
    s = tostring(s)
    local n = D.nvt + 1
    D.nvt = n
    local id = D.vtk[n]
    if not id then
        id = "vt" .. n
        D.vtk[n] = id
    end
    local pad = outline and 1 or 0
    local src = vtextSrc(s, style, c or 16777215, outline)
    if not D.image(id, src, floor(x) - pad, floor(y) + VFONT.dy - pad, TW(s, style == "bold") + pad * 2, VFONT.h + pad * 2, nil, a) then
        return drawingText(x, y, s, c, a, outline, size, nil)
    end
end
D.boldFont = VBOLD
