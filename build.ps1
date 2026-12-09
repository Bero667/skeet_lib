param([string]$Out = (Join-Path $PSScriptRoot 'skeet_lib.lua'))
# Builds skeet_lib.lua: bakes the menu fonts from this machine's Windows fonts and
# inlines them into src\skeet_lib.lua. Fonts are not redistributed with the repo.
$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'src'
$tmp = Join-Path $PSScriptRoot 'build'
New-Item -ItemType Directory -Force $tmp | Out-Null
$fonts = Join-Path $tmp 'fonts.lua'

& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $src 'bake_fonts.ps1') -Out $fonts
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $fonts)) { throw 'font bake failed' }

$lib = [IO.File]::ReadAllText((Join-Path $src 'skeet_lib.lua')).Replace("`r`n", "`n")
$data = [IO.File]::ReadAllText($fonts).Trim()
if ($data.StartsWith('return ')) { $data = $data.Substring(7) }
if (-not $lib.Contains('__FONTS__')) { throw 'placeholder __FONTS__ missing in src\skeet_lib.lua' }
$lib = $lib.Replace('__FONTS__', $data)
[IO.File]::WriteAllText($Out, $lib, (New-Object System.Text.UTF8Encoding($false)))
"wrote $Out ($((Get-Item $Out).Length) bytes)"
