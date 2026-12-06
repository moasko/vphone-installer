# Rend le logo vectoriel (installer/assets/logo.xaml) en PNG et en ICO multi-tailles.
#   powershell -ExecutionPolicy Bypass -STA -File tools\Export-Logo.ps1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$assets = Join-Path (Split-Path -Parent $PSScriptRoot) 'installer\assets'
$logo = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $assets 'logo.xaml')))

function Get-PngBytes([int]$size) {
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawImage($logo, (New-Object Windows.Rect(0, 0, $size, $size)))
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap($size, $size, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $ms = New-Object IO.MemoryStream
    $enc.Save($ms)
    return $ms.ToArray()
}

foreach ($s in 256, 512) { [IO.File]::WriteAllBytes((Join-Path $assets "logo-$s.png"), (Get-PngBytes $s)) }

# ICO avec images PNG (Windows Vista et plus) : en-tête, répertoire, puis les PNG.
$sizes = 16, 24, 32, 48, 64, 128, 256
$images = New-Object 'System.Collections.Generic.List[byte[]]'
foreach ($s in $sizes) { $images.Add([byte[]](Get-PngBytes $s)) }
$ms = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter($ms)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $d = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
    $bw.Write([byte]$d); $bw.Write([byte]$d); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32)
    $bw.Write([uint32]$images[$i].Length); $bw.Write([uint32]$offset)
    $offset += $images[$i].Length
}
foreach ($img in $images) { $bw.Write($img) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $assets 'vphone-installer.ico'), $ms.ToArray())
"logo exporté dans $assets"
