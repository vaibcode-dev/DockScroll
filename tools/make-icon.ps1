# Генерирует иконки DockScroll.app без внешних ассетов.
# Запуск: powershell -ExecutionPolicy Bypass -File tools\make-icon.ps1
Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $root "app\Resources"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

function New-RoundedPath([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $path.AddArc($x, $y, $d, $d, 180, 90)
    $path.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $path.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $path.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

function New-DockScrollIcon([int]$size, [string]$path) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)

    $r = [float]($size * 0.225)
    $bgPath = New-RoundedPath 0 0 $size $size $r
    $rect = New-Object System.Drawing.RectangleF(0, 0, $size, $size)
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        $rect,
        [System.Drawing.Color]::FromArgb(255, 24, 36, 92),
        [System.Drawing.Color]::FromArgb(255, 50, 140, 255),
        45.0)
    $g.FillPath($brush, $bgPath)

    # Мягкий блик сверху.
    $glowPath = New-Object System.Drawing.Drawing2D.GraphicsPath
    $glowPath.AddEllipse([float](-$size * 0.35), [float](-$size * 0.65), [float]($size * 1.7), [float]($size * 1.25))
    $glowBrush = New-Object System.Drawing.Drawing2D.PathGradientBrush($glowPath)
    $glowBrush.CenterColor = [System.Drawing.Color]::FromArgb(70, 255, 255, 255)
    $glowBrush.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 255, 255, 255))
    $g.FillPath($glowBrush, $glowPath)

    # Панель дока.
    $dockX = [float]($size * 0.12)
    $dockY = [float]($size * 0.60)
    $dockW = [float]($size * 0.76)
    $dockH = [float]($size * 0.22)
    $dockPath = New-RoundedPath $dockX $dockY $dockW $dockH ([float]($dockH * 0.34))
    $dockBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(90, 255, 255, 255))
    $g.FillPath($dockBrush, $dockPath)

    # Три иконки в доке.
    $iconS = [float]($dockH * 0.58)
    $gap = [float](($dockW - 3 * $iconS) / 4.0)
    $colors = @(
        [System.Drawing.Color]::FromArgb(255, 82, 210, 140),
        [System.Drawing.Color]::FromArgb(255, 255, 170, 64),
        [System.Drawing.Color]::FromArgb(255, 255, 99, 132)
    )
    for ($i = 0; $i -lt 3; $i++) {
        $x = $dockX + $gap + $i * ($iconS + $gap)
        $y = $dockY + ($dockH - $iconS) / 2.0
        $iconPath = New-RoundedPath $x $y $iconS $iconS ([float]($iconS * 0.28))
        $iconBrush = New-Object System.Drawing.SolidBrush($colors[$i])
        $g.FillPath($iconBrush, $iconPath)
        $iconBrush.Dispose()
        $iconPath.Dispose()
    }

    # Стрелка прокрутки справа от дока.
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(210, 255, 255, 255), [float]($size * 0.035))
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $ax = [float]($size * 0.79)
    $ay = [float]($size * 0.30)
    $g.DrawLines($pen, @(
        (New-Object System.Drawing.PointF($ax, ($ay + $size * 0.10))),
        (New-Object System.Drawing.PointF(($ax + $size * 0.10), ($ay + $size * 0.16))),
        (New-Object System.Drawing.PointF($ax, ($ay + $size * 0.22)))
    ))

    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)

    $pen.Dispose()
    $dockBrush.Dispose()
    $glowBrush.Dispose()
    $glowPath.Dispose()
    $brush.Dispose()
    $bgPath.Dispose()
    $dockPath.Dispose()
    $g.Dispose()
    $bmp.Dispose()
}

New-DockScrollIcon 120 (Join-Path $outDir "AppIcon60x60@2x.png")
New-DockScrollIcon 180 (Join-Path $outDir "AppIcon60x60@3x.png")

Write-Host "Готово: $outDir"
