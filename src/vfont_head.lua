
-- Verdana 9pt, the skeet menu font. Matcha can't load system fonts, so each glyph
-- is baked from GDI (grid-fitted, same hinting skeet gets) as 4-bit coverage and
-- text is drawn as generated images. Widths are proportional, not CW-based.
local VFONT = { h = 15, dy = -1, glyph = {}, made = 0 }
do
    local data = __VERDANA_DATA__
    VFONT.h = data.h
    for _, style in ipairs({ "regular", "bold" }) do
        local g = {}
        for code, gw, hex in string.gmatch(data[style], "(%d+),(%d+),(%x+)") do
            g[tonumber(code)] = { w = tonumber(gw), hex = hex }
        end
        VFONT.glyph[style] = g
    end
end
local VBOLD = "verdana-bold"

local function TW(s, bold)
    s = tostring(s)
    local g = VFONT.glyph[bold and "bold" or "regular"]
    local fallback = g[63]
    local w = 0
    for i = 1, #s do
        local e = g[string.byte(s, i)] or fallback
        w = w + e.w
    end
    return w
end
