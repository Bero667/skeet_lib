param([Parameter(Mandatory = $true)][string]$Out)
# Bakes the menu fonts from this machine's Windows fonts with GDI, the same way the
# original menu renders them: Verdana at a 9px em (ClearType natural, coverage turned
# into alpha), Verdana bold, Small Fonts 7 (no AA) for hotkey tags, and Calibri 24
# bold for the feature indicators.
# Output is a Lua table; nothing from the font files is stored in the repo.

$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;

public static class GlyphBaker {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct LOGFONT {
        public int lfHeight, lfWidth, lfEscapement, lfOrientation, lfWeight;
        public byte lfItalic, lfUnderline, lfStrikeOut, lfCharSet, lfOutPrecision, lfClipPrecision, lfQuality, lfPitchAndFamily;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string lfFaceName;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct BITMAPINFOHEADER {
        public int biSize, biWidth, biHeight; public short biPlanes, biBitCount;
        public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant;
    }
    [StructLayout(LayoutKind.Sequential)] struct ABC { public int a; public uint b; public int c; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct TEXTMETRIC {
        public int tmHeight, tmAscent, tmDescent, tmInternalLeading, tmExternalLeading, tmAveCharWidth, tmMaxCharWidth,
            tmWeight, tmOverhang, tmDigitizedAspectX, tmDigitizedAspectY;
        public char tmFirstChar, tmLastChar, tmDefaultChar, tmBreakChar;
        public byte tmItalic, tmUnderlined, tmStruckOut, tmPitchAndFamily, tmCharSet;
    }
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateDIBSection(IntPtr dc, ref BITMAPINFOHEADER bi, uint usage, out IntPtr bits, IntPtr sec, uint off);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateFontIndirectW(ref LOGFONT lf);
    [DllImport("gdi32.dll")] static extern int SetTextColor(IntPtr dc, int c);
    [DllImport("gdi32.dll")] static extern int SetBkMode(IntPtr dc, int m);
    [DllImport("gdi32.dll")] static extern uint SetTextAlign(IntPtr dc, uint a);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern bool GetTextMetricsW(IntPtr dc, out TEXTMETRIC tm);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern bool GetCharABCWidthsW(IntPtr dc, uint a, uint b, [Out] ABC[] abc);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern bool ExtTextOutW(IntPtr dc, int x, int y, uint opt, IntPtr rc, string s, uint n, IntPtr dx);
    [DllImport("gdi32.dll")] static extern bool GdiFlush();
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern int GetTextFaceW(IntPtr dc, int n, StringBuilder sb);

    const int BW = 96, BH = 48, PAD = 16;

    static int CtAlpha(int r, int g, int b) {
        int[] lv = { 0, 58, 102, 144, 182, 219, 255 };
        bool kr = Array.IndexOf(lv, r) >= 0, kg = Array.IndexOf(lv, g) >= 0, kb = Array.IndexOf(lv, b) >= 0;
        if (!kr || !kg || !kb) return (int)(0.2126 * r + 0.7152 * g + 0.0722 * b);
        return (54 * r + 183 * g + 19 * b) >> 8;
    }

    // returns "h|face|code,a,b,c,hex;code,a,b,c,hex;..." (hex = 2 digits of alpha per pixel, abcB x h)
    public static string Bake(string face, int px, int weight, int quality) {
        IntPtr dc = CreateCompatibleDC(IntPtr.Zero);
        var bi = new BITMAPINFOHEADER { biSize = 40, biWidth = BW, biHeight = -BH, biPlanes = 1, biBitCount = 32 };
        IntPtr bits;
        IntPtr bm = CreateDIBSection(dc, ref bi, 0, out bits, IntPtr.Zero, 0);
        SelectObject(dc, bm);
        var lf = new LOGFONT { lfHeight = -px, lfWeight = weight, lfQuality = (byte)quality, lfFaceName = face };
        IntPtr hf = CreateFontIndirectW(ref lf);
        SelectObject(dc, hf);
        SetTextAlign(dc, 0);
        SetTextColor(dc, 0xffffff);
        SetBkMode(dc, 1);
        TEXTMETRIC tm; GetTextMetricsW(dc, out tm);
        var got = new StringBuilder(64); GetTextFaceW(dc, 64, got);
        int h = tm.tmHeight;
        var sb = new StringBuilder();
        sb.Append(h).Append('|').Append(got.ToString()).Append('|');
        var buf = new int[BW * BH];
        var abc = new ABC[1];
        for (int code = 32; code <= 126; code++) {
            GetCharABCWidthsW(dc, (uint)code, (uint)code, abc);
            for (int i = 0; i < buf.Length; i++) buf[i] = 0;
            Marshal.Copy(buf, 0, bits, buf.Length);
            ExtTextOutW(dc, PAD - abc[0].a, 0, 0, IntPtr.Zero, ((char)code).ToString(), 1, IntPtr.Zero);
            GdiFlush();
            Marshal.Copy(bits, buf, 0, buf.Length);
            int gw = (int)abc[0].b;
            sb.Append(code).Append(',').Append(abc[0].a).Append(',').Append(gw).Append(',').Append(abc[0].c).Append(',');
            for (int y = 0; y < h; y++)
                for (int x = 0; x < gw; x++) {
                    int p = buf[y * BW + PAD + x];
                    int r = (p >> 16) & 255, g = (p >> 8) & 255, b = p & 255;
                    int a = quality == 3 ? (g != 0 ? 255 : 0) : CtAlpha(r, g, b);
                    sb.Append(a.ToString("x2"));
                }
            sb.Append(';');
        }
        DeleteObject(hf); DeleteObject(bm); DeleteDC(dc);
        return sb.ToString();
    }
}
'@

$sets = [ordered]@{
    regular = [GlyphBaker]::Bake('Verdana', 9, 400, 6)
    bold    = [GlyphBaker]::Bake('Verdana', 9, 700, 6)
    small   = [GlyphBaker]::Bake('Small Fonts', 7, 400, 3)
    # feature indicators (bottom left): Calibri 24 bold, ClearType natural
    indicator = [GlyphBaker]::Bake('Calibri', 24, 700, 6)
}
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('return {')
foreach ($k in $sets.Keys) {
    $parts = $sets[$k].Split('|', 3)
    if ($k -eq 'small' -and $parts[1] -ne 'Small Fonts') { Write-Warning "Small Fonts not installed, got '$($parts[1])'" }
    elseif ($k -eq 'indicator' -and $parts[1] -ne 'Calibri') { Write-Warning "Calibri not installed, got '$($parts[1])'" }
    elseif ($k -ne 'small' -and $k -ne 'indicator' -and $parts[1] -ne 'Verdana') { throw "Verdana is not installed (got '$($parts[1])')" }
    $lines.Add("  $k = { h = $($parts[0]), data = `"$($parts[2])`" },")
}
$lines.Add('}')
[IO.File]::WriteAllText($Out, ($lines -join "`n") + "`n")
"baked fonts -> $Out"
