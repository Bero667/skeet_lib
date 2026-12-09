# skeet_lib for Matcha

A patch for the [gamesense UI library](https://github.com/Interception-m/Matcha-UI-Shit) by Interception-m that gives it skeet's real menu font: **Verdana 9pt**, grid-fitted, drawn pixel-for-pixel.

Matcha's Drawing API can't load system fonts. This patch bakes each Verdana glyph as 4-bit coverage, renders menu text as generated PNG images (cached per string/color), and replaces the library's fixed 7px character width with real proportional widths.

**This repo doesn't include the gamesense library or any font data.** `build.ps1` downloads the library from its author and bakes the glyphs from the Verdana installed on your own Windows.

## What the patch changes

- Menu text is drawn in Verdana 9pt (regular and bold) instead of Matcha's built-in font.
- Proportional text measurement for section titles, labels, buttons, dropdowns, keybinds, the watermark and truncation.
- Resizing a section is refused if it would grow into another section.
- Falls back to normal Drawing text for non-menu fonts or sizes, or when UI scale isn't 1.

## Build

Windows, PowerShell 5.1+:

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```

This writes `skeet_lib.lua`. To build from a local copy of the library instead of downloading it, pass `-Source path\to\gamesense_lib.lua`.

If the upstream library changes in a way the patch anchors no longer match, the build stops and lists the anchors that failed instead of writing a broken file.

## Use

Copy `skeet_lib.lua` to `C:\matcha\workspace\`. The API is identical to gamesense:

```lua
loadstring(readfile("skeet_lib.lua"))()
local Library = _G.Library -- Matcha drops loadstring return values; the lib sets _G.Library
local win = Library:Window({ Name = "my script", Size = { 600, 470 } })
local tab = win:CreateTab({ Name = "Main" })
local sec = tab:Section({ Name = "Section", Side = "Left" })
sec:Toggle({ Name = "Enabled", Default = false, Callback = function(v) print(v) end })
Library:Init()
```

The first time a string is shown, it costs one PNG encode (a tab's labels take about 100ms to build). After that, text is served from the cache.

## Credits

- UI library: [Interception-m/Matcha-UI-Shit](https://github.com/Interception-m/Matcha-UI-Shit). All of its code stays theirs.
- Verdana is a Microsoft font. It isn't redistributed here; glyphs are generated locally from your system's copy.