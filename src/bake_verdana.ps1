param([string]$Out)
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

# skeet: Verdana 9 (pt) -> 12px em at 96 dpi. Cell height fixed so every glyph shares a baseline.
$H = 15
$result = @{}
foreach ($style in @('Regular', 'Bold')) {
    $font = New-Object System.Drawing.Font('Verdana', 9, [System.Drawing.FontStyle]::$style, [System.Drawing.GraphicsUnit]::Point)
    $flags = [System.Windows.Forms.TextFormatFlags]::NoPadding
    $big = New-Object System.Drawing.Size(1000, 100)
    $pair = [System.Windows.Forms.TextRenderer]::MeasureText('ll', $font, $big, $flags).Width
    $entries = New-Object System.Collections.Generic.List[string]
    for ($code = 32; $code -le 126; $code++) {
        $ch = [string][char]$code
        $adv = [System.Windows.Forms.TextRenderer]::MeasureText("l$($ch)l", $font, $big, $flags).Width - $pair
        if ($adv -lt 1) { $adv = 1 }
        $bmp = New-Object System.Drawing.Bitmap($adv, $H)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.Clear([System.Drawing.Color]::Black)
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $fmt = [System.Drawing.StringFormat]::GenericTypographic
        $g.DrawString($ch, $font, [System.Drawing.Brushes]::White, 0, 0, $fmt)
        $g.Dispose()
        $sb = New-Object System.Text.StringBuilder
        for ($y = 0; $y -lt $H; $y++) {
            for ($x = 0; $x -lt $adv; $x++) {
                $v = [int][math]::Floor($bmp.GetPixel($x, $y).R / 17)
                [void]$sb.Append('0123456789abcdef'[$v])
            }
        }
        $bmp.Dispose()
        $entries.Add("$code,$adv,$($sb.ToString())")
    }
    $result[$style] = ($entries -join ';')
    $font.Dispose()
}
$lua = "return { h = $H,`n  regular = `"$($result['Regular'])`",`n  bold = `"$($result['Bold'])`",`n}`n"
[IO.File]::WriteAllText($Out, $lua)
"ok " + $lua.Length
