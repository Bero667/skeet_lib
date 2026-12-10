# skeet_lib

A gamesense / skeet style menu library for the **Matcha** Luau executor, by **panikew**.

Pixel-faithful window frame, colour bar, dithered background, sidebar tabs with icons,
24-block groupbox grid (drag to move or swap, resize from the corner), and the classic
widgets: checkbox, slider, combo / multi-combo, button, label, hotkey (with modes),
colour picker, text box and list box. Text is real Verdana, rendered the way the
original menu renders it.

## Loading straight from GitHub

The source keeps a `__FONTS__` placeholder; the baked glyphs live in
`fonts/skeet_fonts.lua`. Pull both and splice them, nothing to build:

```lua
local base = "https://raw.githubusercontent.com/Bero667/skeet_lib/main/"
local src = httpget(base .. "src/skeet_lib.lua")
local fonts = httpget(base .. "fonts/skeet_fonts.lua"):gsub("^%s*return%s+", "")
local at = src:find("__FONTS__", 1, true)
loadstring(src:sub(1, at - 1) .. fonts .. src:sub(at + 9))()
local Lib = _G.SkeetLib
```

## Build (optional)

`build.ps1` re-bakes the glyphs from the Windows fonts (Verdana, Small Fonts, Calibri)
and writes a single-file `skeet_lib.lua` plus `skeet_fonts.lua`, copying both to
`C:\matcha\workspace\` when that folder exists. Only needed to change the fonts or to
run fully offline:

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```

## Use

```lua
loadstring(readfile("skeet_lib.lua"))()
local Lib = _G.SkeetLib -- Matcha drops a chunk's return value, so use the global

local win = Lib:Window({ Name = "example", Key = "Insert", Size = { 669, 564 } })
local tab = win:Tab({ Name = "Main", Icon = pngBytes }) -- 48x48 PNG, optional
local left = tab:Group({ Name = "Features", Grid = { 0, 12, 0, 24 } }) -- x, w, y, h in 24ths
local right = tab:Group({ Name = "Settings", Grid = { 12, 12, 0, 24 } })

local enabled = left:Checkbox({ Name = "Enabled", Callback = function(v) print(v) end })
enabled:Hotkey({ Default = "F", OnPress = function() enabled:Set(not enabled:Get()) end })
left:Slider({ Name = "Speed", Min = 0, Max = 2, Step = 0.05, Default = 1, Suffix = "x" })
left:Combo({ Name = "Mode", Options = { "Off", "Normal", "Fast" } })
left:Combo({ Name = "Targets", Options = { "Head", "Body", "Legs" }, Multi = true })
left:Button({ Name = "Do it", Callback = function() Lib:Notify("done") end })

right:Label("Menu color"):ColorPicker({ Default = Color3.fromRGB(158, 202, 42), Accent = true })
right:Textbox({ Name = "Name", Placeholder = "type here" })
right:Listbox({ Options = { "one", "two", "three" }, Height = 100, Search = true })

Lib:Init()
```

### API

| Call | Notes |
|---|---|
| `Lib:Window{Name, Key, Size, MinSize, Position, OnLayout}` | `OnLayout(layout)` fires after a move / resize settles |
| `win:Tab{Name, Icon, IconSize}` | icon = PNG bytes |
| `tab:Group{Name, Grid = {x, w, y, h}, Movable, AutoHeight}` | grid in 24 blocks |
| `group:Checkbox / Label / Slider / Combo / Button / Textbox / Listbox` | each returns an element with `:Get()` `:Set()` `:SetVisible()` `:SetEnabled()` |
| `element:Hotkey{Default, Mode, OnPress, OnChange, OnModeChange, Callback}` | on checkboxes and labels; right click picks the mode (0 always on, 1 on hotkey/hold, 2 toggle, 3 off hotkey); `Callback(active)` fires when the mode's state changes |
| `element:ColorPicker{Default, Alpha, Accent, Callback}` | `Accent = true` recolours the menu |
| `win:SetTab(i)` `win:SetOpen(b)` `win:IsOpen()` `win:SetKey(k)` | |
| `win:GetLayout()` `win:SetLayout(t)` `win:ResetLayout()` | save and restore window and groups |
| `Lib:Notify(text, seconds)` | console-style log in the top left |
| `Lib:AddOverlay(function(P) ... end)` | draw your own panels in the menu style (`P.frame`, `P.group`, `P.text`, `P.rect` ...) |
| `P.indicator(text, color, alpha)` | skeet's bottom-left feature indicators (big Calibri on a black fade); first call = lowest row, call every frame from an overlay |
| `Lib:SetAccent(c)` `Lib:SetLayoutLocked(b)` `Lib:Unload()` | |
| `Lib:SetSmooth(b)` | eased window drag / resize and groupbox moves (on by default) |
| `Lib.FreeMouse = b` | with a menu open in first person, the camera steps out once so the cursor is free; steps back in on close (on by default) |
| `Lib.WheelScroll = b` | mouse wheel scrolls the hovered groupbox, read from the camera zoom and undone afterwards (on by default) |

Keys can be names (`"Insert"`, `"F1"`, `"RightShift"`, `"M"`) or virtual-key numbers.

## Notes

- Matcha only has the Drawing library: flat fills are pooled Squares, gradients are 1px
  rows, text and wide gradients are generated PNGs (cached).
- The visual reference was the measurements published in NotOnii/gamesense-menu; no code
  or assets from it are used.
