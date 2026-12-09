# Builds skeet_lib.lua: the gamesense Matcha UI library with skeet's Verdana 9pt menu font.
# Nothing third-party is shipped in this repo:
#   - gamesense_lib.lua is downloaded from its author's repo (or pass -Source <file>)
#   - Verdana glyphs are baked from the Verdana installed on this Windows machine
param(
    [string]$Source = "",
    [string]$Url = "https://raw.githubusercontent.com/Interception-m/Matcha-UI-Shit/refs/heads/main/gamesense_lib.lua",
    [string]$Out = (Join-Path $PSScriptRoot "skeet_lib.lua")
)
$ErrorActionPreference = "Stop"
$src = Join-Path $PSScriptRoot "src"
$work = Join-Path $PSScriptRoot "build"
New-Item -ItemType Directory -Force $work | Out-Null

if ($Source -ne "") {
    $t = [IO.File]::ReadAllText((Resolve-Path $Source))
} else {
    Write-Host "downloading gamesense_lib.lua"
    $t = (Invoke-WebRequest -UseBasicParsing -Uri $Url).Content
}
$t = $t -replace "`r`n", "`n"

Write-Host "baking Verdana from this machine's fonts"
$glyphs = Join-Path $work "verdana_glyphs.lua"
& (Join-Path $src "bake_verdana.ps1") -Out $glyphs | Out-Null
$data = [IO.File]::ReadAllText($glyphs).Trim().Substring("return ".Length)
$head = [IO.File]::ReadAllText((Join-Path $src "vfont_head.lua")).Replace("__VERDANA_DATA__", $data)
$draw = [IO.File]::ReadAllText((Join-Path $src "vfont_draw.lua"))
$miss = @()
function Swap([string]$old, [string]$new) {
    if (-not $script:t.Contains($old)) { $script:miss += $old; return }
    $idx = $script:t.IndexOf($old)
    if ($script:t.IndexOf($old, $idx + 1) -ge 0) { $script:miss += "DUP: $old"; return }
    $script:t = $script:t.Replace($old, $new)
}

Swap "local FONT = (Drawing.Fonts and Drawing.Fonts.UI) or 0`n" ("local FONT = (Drawing.Fonts and Drawing.Fonts.UI) or 0`n" + $head)
Swap "    D.nsq, D.ntx, D.ntr = 0, 0, 0`n" "    D.nsq, D.ntx, D.ntr = 0, 0, 0`n    D.nvt = 0`n"
Swap "local K = { toVk = {}" ($draw + "`nlocal K = { toVk = {}")
Swap "        return #s * CW + 1`n" "        return TW(s, true) + 1`n"
Swap "    return #s * CW + (bold and 1 or 0)`n" "    return TW(s, bold) + (bold and 1 or 0)`n"
Swap "local function tw(s)`n    return #s * CW`nend" "local function tw(s)`n    return TW(s)`nend"
Swap @"
    local n = floor(maxW / CW)
    if #s <= n then return s end
    if n <= 3 then return sub(s, 1, max(n, 0)) end
    return sub(s, 1, n - 3) .. "..."
"@ @"
    if TW(s) <= maxW then return s end
    local dots = TW("...")
    while #s > 0 and TW(s) + dots > maxW do s = sub(s, 1, #s - 1) end
    return s .. "..."
"@
Swap @"
        local n = 0
        for _, seg in ipairs(line) do n = n + #seg.t end
        line.n = n
        if n > w then w = n end
    end
    lines.w = w * CW
"@ @"
        local n, px = 0, 0
        for _, seg in ipairs(line) do
            n = n + #seg.t
            px = px + TW(seg.t)
        end
        line.n = n
        if px > w then w = px end
    end
    lines.w = w
"@
Swap "            cx = cx + #seg.t * CW`n" "            cx = cx + TW(seg.t)`n"
Swap @"
    local n = floor((maxW - 1 - (bold and 1 or 0)) / CW)
    if n < 0 then n = 0 end
    if #s <= n then return s end
    return sub(s, 1, n)
"@ @"
    local lim = maxW - 1 - (bold and 1 or 0)
    while #s > 0 and TW(s, bold) > lim do s = sub(s, 1, #s - 1) end
    return s
"@
Swap "    if W.WIDE[sub(s, 1, 1)] and not D.font then x = x + 1 end`n    D.text(x, W.top(y), s, c, a)`n    return #s * CW`n" "    D.text(x, W.top(y), s, c, a)`n    return TW(s)`n"
Swap "        local nw = #name * CW + 1`n" "        local nw = TW(name, true) + 1`n"
Swap "tx = x + w - #s * CW - ((#e.addons" "tx = x + w - TW(s) - ((#e.addons"
Swap "tx = x + floor((w - #s * CW) / 2)" "tx = x + floor((w - TW(s)) / 2)"
Swap "floor((W.len(s) * CW + 1) / 2)" "floor((TW(s, true) + 1) / 2)"
Swap "D.label(cx + floor(cw / 2) - floor(#s * CW / 2)" "D.label(cx + floor(cw / 2) - floor(TW(s) / 2)"
Swap "D.text(cx + floor((cell - #s * CW) / 2)" "D.text(cx + floor((cell - TW(s)) / 2)"
Swap "            local n = 0`n            for _, seg in ipairs(WM.lines[1]) do n = n + #seg.t end`n            WM.lines.w = n * CW`n" "            local n = 0`n            for _, seg in ipairs(WM.lines[1]) do n = n + TW(seg.t) end`n            WM.lines.w = n`n"
Swap "D.text(ax + w17 - #label * kw," "D.text(ax + w17 - TW(label),"
Swap "    D.boldFont = id`n" "    D.boldFont = id or VBOLD`n"

# section resize: refuse a span that would run into another section on the same page
Swap "function Grid.resize(s, win)`n" @"
local function gridFree(s, c, cs, r, rs)
    local list = s.page and s.page.list or {}
    for _, o in ipairs(list) do
        if o ~= s and o.Visible ~= false and o.rspan ~= -1
            and c < o.col + o.cspan and o.col < c + cs and r < o.row + o.rspan and o.row < r + rs then
            return false
        end
    end
    return true
end

function Grid.resize(s, win)

"@
Swap "        if n ~= s.cspan then`n            s.cspan = n`n            s.ox = I.mx" "        if n ~= s.cspan and gridFree(s, s.col, n, s.row, s.rspan) then`n            s.cspan = n`n            s.ox = I.mx"
Swap "        if n ~= s.rspan then`n            s.rspan = n`n            s.oy = I.my" "        if n ~= s.rspan and gridFree(s, s.col, s.cspan, s.row, n) then`n            s.rspan = n`n            s.oy = I.my"

if ($miss.Count -gt 0) {
    Write-Host "gamesense_lib changed upstream, these patch anchors no longer match:" -ForegroundColor Red
    $miss | ForEach-Object { Write-Host "  $_" }
    exit 1
}
[IO.File]::WriteAllText($Out, $t)
Write-Host "wrote $Out ($($t.Length) bytes)"