# Renders the Kväll website favicon (cream square, italic Georgia "K")
# as a multi-size Windows .ico (PNG-compressed entries).
Add-Type -AssemblyName System.Drawing

$sizes = @(16, 24, 32, 48, 64, 128, 256)
$pngs = @()

foreach ($size in $sizes) {
    $bitmap = New-Object System.Drawing.Bitmap($size, $size)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAlias
    $graphics.Clear([System.Drawing.Color]::FromArgb(244, 243, 239))

    $font = New-Object System.Drawing.Font(
        "Georgia", [float]($size * 0.59),
        [System.Drawing.FontStyle]::Italic,
        [System.Drawing.GraphicsUnit]::Pixel)
    $brush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(30, 58, 47))
    $format = New-Object System.Drawing.StringFormat
    $format.Alignment = [System.Drawing.StringAlignment]::Center
    $format.LineAlignment = [System.Drawing.StringAlignment]::Center
    $rect = New-Object System.Drawing.RectangleF(0, 0, $size, $size)
    $graphics.DrawString("K", $font, $brush, $rect, $format)

    $stream = New-Object System.IO.MemoryStream
    $bitmap.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png)
    $pngs += , @{ Size = $size; Bytes = $stream.ToArray() }

    $graphics.Dispose()
    $bitmap.Dispose()
}

$out = [System.IO.File]::Create((Join-Path $PSScriptRoot "app.ico"))
$writer = New-Object System.IO.BinaryWriter($out)
$writer.Write([uint16]0)          # reserved
$writer.Write([uint16]1)          # icon type
$writer.Write([uint16]$pngs.Count)

$offset = 6 + 16 * $pngs.Count
foreach ($png in $pngs) {
    $dimension = if ($png.Size -ge 256) { 0 } else { $png.Size }
    $writer.Write([byte]$dimension)
    $writer.Write([byte]$dimension)
    $writer.Write([byte]0)        # palette
    $writer.Write([byte]0)        # reserved
    $writer.Write([uint16]1)      # color planes
    $writer.Write([uint16]32)     # bits per pixel
    $writer.Write([uint32]$png.Bytes.Length)
    $writer.Write([uint32]$offset)
    $offset += $png.Bytes.Length
}
foreach ($png in $pngs) {
    $writer.Write($png.Bytes)
}
$writer.Close()
$out.Close()
Write-Host "app.ico written"
