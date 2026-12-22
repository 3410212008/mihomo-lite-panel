# Generates the two original preset cover images (no third-party artwork).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tools\generate-art.ps1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $root 'assets'
if (!(Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

function New-Cover([string]$Path, [string]$Kind) {
    $W = 1600; $H = 1000
    $bmp = New-Object System.Drawing.Bitmap($W, $H)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $rect = New-Object System.Drawing.Rectangle(0, 0, $W, $H)

    if ($Kind -eq 'night') {
        $c1 = [System.Drawing.Color]::FromArgb(255, 6, 14, 34)
        $c2 = [System.Drawing.Color]::FromArgb(255, 18, 48, 92)
        $c3 = [System.Drawing.Color]::FromArgb(255, 40, 96, 150)
        $glow = [System.Drawing.Color]::FromArgb(150, 120, 210, 255)
        $glow2 = [System.Drawing.Color]::FromArgb(90, 90, 120, 220)
    } else {
        $c1 = [System.Drawing.Color]::FromArgb(255, 12, 10, 36)
        $c2 = [System.Drawing.Color]::FromArgb(255, 46, 22, 84)
        $c3 = [System.Drawing.Color]::FromArgb(255, 16, 80, 110)
        $glow = [System.Drawing.Color]::FromArgb(140, 190, 130, 255)
        $glow2 = [System.Drawing.Color]::FromArgb(100, 80, 230, 210)
    }

    $bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, $c1, $c2, 90)
    $g.FillRectangle($bg, $rect)

    # soft horizon glow
    for ($i = 0; $i -lt 7; $i++) {
        $r = 520 - $i * 62
        $b = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb([int]($i * 9 + 8), $glow))
        $g.FillEllipse($b, [int]($W * 0.30 - $r * 0.7), [int]($H * 0.78 - $r * 0.55), [int]($r * 1.6), [int]($r * 0.78))
        $b.Dispose()
    }
    for ($i = 0; $i -lt 5; $i++) {
        $r = 330 - $i * 40
        $b = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(10, $glow2))
        $g.FillEllipse($b, [int]($W * 0.66 - $r / 2), [int]($H * 0.22 - $r / 2), [int]$r, [int]$r)
        $b.Dispose()
    }

    # aurora ribbons
    $rand = New-Object System.Random(20261222)
    $penW = if ($Kind -eq 'night') { 140 } else { 110 }
    for ($b = 0; $b -lt 3; $b++) {
        $pts = New-Object System.Collections.Generic.List[System.Drawing.PointF]
        $baseY = 180 + $b * 110
        $amp = 90 + $rand.Next(0, 60)
        for ($x = -40; $x -le $W + 40; $x += 80) {
            $y = $baseY + [Math]::Sin(($x / 320.0) + $b * 1.7) * $amp + $rand.Next(-18, 19)
            $pts.Add([System.Drawing.PointF]::new($x, $y))
        }
        $col = if ($Kind -eq 'night') { [System.Drawing.Color]::FromArgb(26, 130, 235, 255) } else { [System.Drawing.Color]::FromArgb(30, 200, 140, 255) }
        $pen = New-Object System.Drawing.Pen($col, $penW)
        $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        $g.DrawCurve($pen, [System.Drawing.PointF[]]$pts.ToArray(), 0.65)
        $pen.Dispose()
    }

    # stars
    for ($i = 0; $i -lt 260; $i++) {
        $x = $rand.Next(0, $W); $y = $rand.Next(0, [int]($H * 0.82))
        $size = $rand.Next(1, 4)
        $alpha = $rand.Next(70, 235)
        $star = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($alpha, 255, 255, 255))
        $g.FillEllipse($star, $x, $y, $size, $size)
        $star.Dispose()
    }
    # a few glints
    for ($i = 0; $i -lt 10; $i++) {
        $x = $rand.Next(40, $W - 40); $y = $rand.Next(40, [int]($H * 0.7))
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(150, 235, 248, 255), 2)
        $g.DrawLine($pen, $x - 9, $y, $x + 9, $y)
        $g.DrawLine($pen, $x, $y - 9, $x, $y + 9)
        $pen.Dispose()
    }

    # distant hills silhouette
    $hill = New-Object System.Drawing.Drawing2D.GraphicsPath
    $hill.AddLine(-10, $H, -10, [int]($H * 0.88))
    $hill.AddBezier(-10, [int]($H * 0.88), [int]($W * 0.22), [int]($H * 0.80), [int]($W * 0.34), [int]($H * 0.95), [int]($W * 0.55), [int]($H * 0.92))
    $hill.AddBezier([int]($W * 0.55), [int]($H * 0.92), [int]($W * 0.72), [int]($H * 0.88), [int]($W * 0.82), [int]($H * 0.96), $W + 10, [int]($H * 0.90))
    $hill.AddLine($W + 10, $H, $W + 10, $H)
    $hill.CloseFigure()
    $hillBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(235, 6, 12, 26))
    $g.FillPath($hillBrush, $hill)
    $hillBrush.Dispose(); $hill.Dispose()

    # vignette
    $vag = New-Object System.Drawing.Drawing2D.GraphicsPath
    $vag.AddEllipse(-[int]($W * 0.25), -[int]($H * 0.35), [int]($W * 1.5), [int]($H * 1.9))
    $vb = New-Object System.Drawing.Drawing2D.PathGradientBrush($vag)
    $vb.CenterColor = [System.Drawing.Color]::FromArgb(0, 0, 0, 0)
    $vb.SurroundColors = [System.Drawing.Color[]]@([System.Drawing.Color]::FromArgb(120, 2, 5, 14))
    $g.FillRectangle($vb, $rect)
    $vb.Dispose(); $vag.Dispose()

    $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}

New-Cover (Join-Path $outDir 'cover-night.png') 'night'
New-Cover (Join-Path $outDir 'cover-stars.png') 'stars'
Write-Output ('generated: ' + (Join-Path $outDir 'cover-night.png'))
Write-Output ('generated: ' + (Join-Path $outDir 'cover-stars.png'))
