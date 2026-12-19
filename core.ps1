# md2pdf 核心：把单个 Markdown 文件转成 PDF
# 依赖：系统自带的 Edge / Chrome（无头打印）+ assets 里的 markdown-it、MathJax（离线）

$script:ToolDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:AssetsDir = Join-Path $script:ToolDir 'assets'

function Get-BrowserExe {
    $cands = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
        "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
    )
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

function Get-FileUri {
    param([string]$Path)
    $full = [System.IO.Path]::GetFullPath($Path)
    return ([System.Uri]$full).AbsoluteUri
}

function Get-SafeFileName {
    param([string]$Name)
    $bad = [System.IO.Path]::GetInvalidFileNameChars()
    foreach ($ch in $bad) { $Name = $Name.Replace($ch, '_') }
    $Name = $Name.Trim().TrimEnd('.')
    if ([string]::IsNullOrWhiteSpace($Name)) { $Name = '未命名' }
    if ($Name.Length -gt 80) { $Name = $Name.Substring(0, 80).TrimEnd() }
    return $Name
}

function Get-UniquePath {
    param([string]$Dir, [string]$Base)
    $p = Join-Path $Dir ($Base + '.pdf')
    if (-not (Test-Path -LiteralPath $p)) { return $p }
    $i = 2
    while ($true) {
        $p = Join-Path $Dir ("{0} ({1}).pdf" -f $Base, $i)
        if (-not (Test-Path -LiteralPath $p)) { return $p }
        $i++
    }
}

function New-HtmlDocument {
    param([string]$Markdown, [string]$Title)

    $json = ConvertTo-Json -InputObject $Markdown -Compress
    # 防止极端情况下 </script> 提前闭合（ConvertTo-Json 已把 < > 转成 \u003c，这里再兜一层）
    $json = $json -replace '</', '<\/'

    $css = Get-FileUri (Join-Path $script:AssetsDir 'style.css')
    $mdit = Get-FileUri (Join-Path $script:AssetsDir 'markdown-it.min.js')
    $mj = Get-FileUri (Join-Path $script:AssetsDir 'tex-svg.js')
    $rjs = Get-FileUri (Join-Path $script:AssetsDir 'render.js')
    $safeTitle = [System.Net.WebUtility]::HtmlEncode($Title)

    $tpl = @'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<title>__TITLE__</title>
<link rel="stylesheet" href="__CSS__">
<script>
window.MathJax = {
  tex: {
    inlineMath: [['$', '$']],
    displayMath: [['$$', '$$']],
    processEscapes: true,
    processEnvironments: true
  },
  svg: { fontCache: 'local' },
  options: {
    skipHtmlTags: ['script', 'noscript', 'style', 'textarea', 'pre', 'code'],
    ignoreHtmlClass: 'no-typeset'
  },
  startup: { typeset: false }
};
</script>
<script src="__MDIT__"></script>
<script src="__MJ__"></script>
<script>window.__MD_SRC = __MDJSON__;</script>
</head>
<body>
<div id="content"></div>
<script src="__RJS__"></script>
</body>
</html>
'@
    $tpl = $tpl.Replace('__TITLE__', $safeTitle)
    $tpl = $tpl.Replace('__CSS__', $css)
    $tpl = $tpl.Replace('__MDIT__', $mdit)
    $tpl = $tpl.Replace('__MJ__', $mj)
    $tpl = $tpl.Replace('__RJS__', $rjs)
    $tpl = $tpl.Replace('__MDJSON__', $json)
    return $tpl
}

# ---------- 打印 ----------
# 用 SumatraPDF 的命令行静默打印（系统里已经装了，而且是 .pdf 的默认打开程序）。
# 找不到它的时候，退回系统文件关联的「打印」动词。

function Get-SumatraExe {
    $cands = New-Object System.Collections.ArrayList
    if ($env:LOCALAPPDATA) {
        [void]$cands.Add((Join-Path $env:LOCALAPPDATA 'SumatraPDF\SumatraPDF.exe'))
        [void]$cands.Add((Join-Path $env:LOCALAPPDATA 'Programs\SumatraPDF\SumatraPDF.exe'))
    }
    if ($env:ProgramFiles) { [void]$cands.Add((Join-Path $env:ProgramFiles 'SumatraPDF\SumatraPDF.exe')) }
    if (${env:ProgramFiles(x86)}) { [void]$cands.Add((Join-Path ${env:ProgramFiles(x86)} 'SumatraPDF\SumatraPDF.exe')) }
    foreach ($c in $cands) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    foreach ($k in @('Registry::HKEY_CLASSES_ROOT\SumatraPDF.pdf\shell\open\command',
                     'Registry::HKEY_CLASSES_ROOT\Applications\SumatraPDF.exe\shell\open\command')) {
        if (Test-Path -LiteralPath $k) {
            try {
                $cmd = (Get-ItemProperty -LiteralPath $k -ErrorAction Stop).'(default)'
                if ($cmd -and ($cmd -match '"([^"]*SumatraPDF\.exe)"')) {
                    if (Test-Path -LiteralPath $matches[1]) { return $matches[1] }
                }
            } catch { }
        }
    }
    return $null
}

function Get-Printers {
    param([switch]$Refresh)
    if ($script:Printers -and -not $Refresh) { return @($script:Printers) }

    $list = New-Object System.Collections.ArrayList
    try {
        foreach ($p in @(Get-CimInstance -ClassName Win32_Printer -ErrorAction Stop)) {
            [void]$list.Add([pscustomobject]@{
                Name    = [string]$p.Name
                Default = [bool]$p.Default
                Offline = [bool]$p.WorkOffline
                Status  = [string]$p.PrinterStatus
            })
        }
    } catch { }

    if ($list.Count -eq 0) {
        # WMI 不可用时退回 .NET 的打印机列表
        try {
            Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
            $def = ''
            try { $def = (New-Object System.Drawing.Printing.PrinterSettings).PrinterName } catch { }
            foreach ($n in [System.Drawing.Printing.PrinterSettings]::InstalledPrinters) {
                [void]$list.Add([pscustomobject]@{
                    Name    = [string]$n
                    Default = ($n -eq $def)
                    Offline = $false
                    Status  = ''
                })
            }
        } catch { }
    }

    $script:Printers = @($list)
    return @($list)
}

function Get-PrinterByName {
    param([string]$Name)
    foreach ($p in (Get-Printers)) {
        if ($p.Name -eq $Name) { return $p }
    }
    return $null
}

function Get-DefaultPrinterName {
    foreach ($p in (Get-Printers)) {
        if ($p.Default) { return $p.Name }
    }
    $all = @(Get-Printers)
    if ($all.Count -gt 0) { return $all[0].Name }
    return ''
}

function Get-PrintHint {
    param([int]$Code)
    switch ($Code) {
        0 { return '成功' }
        1 { return '打印失败：打印机没接通，或者驱动报错' }
        2 { return '打不开这个 PDF 文件' }
        3 { return '这个 PDF 不允许打印' }
        4 { return '系统里找不到这台打印机' }
        5 { return '打印机驱动 / 设备出错' }
        6 { return '打印被系统策略禁用' }
        default { return ('打印失败（错误码 ' + $Code + '）') }
    }
}

# 静默打印一个 PDF。返回 @{ Ok; ExitCode; Method; Message }
function Invoke-PdfPrint {
    param(
        [Parameter(Mandatory = $true)][string]$PdfPath,
        [Parameter(Mandatory = $true)][string]$PrinterName,
        [int]$Copies = 1,
        [switch]$Duplex,
        [int]$TimeoutSec = 300
    )

    $res = @{ Ok = $false; ExitCode = -1; Method = ''; Message = '' }
    if (-not (Test-Path -LiteralPath $PdfPath)) { $res.Message = '找不到这个 PDF 文件'; return $res }
    if ([string]::IsNullOrWhiteSpace($PrinterName)) { $res.Message = '还没有选打印机'; return $res }
    if ($Copies -lt 1) { $Copies = 1 }

    # fit = 内容按可打印区域缩放，不会被切边；duplexlong = 双面长边翻转（像翻书）
    $settings = @('fit')
    if ($Duplex) { $settings += 'duplexlong' }
    $setStr = $settings -join ','
    $safePrinter = $PrinterName.Replace('"', '')

    $exe = Get-SumatraExe
    if ($exe) {
        for ($n = 1; $n -le $Copies; $n++) {
            $argLine = '-print-to "{0}" -print-settings "{1}" -silent "{2}"' -f $safePrinter, $setStr, $PdfPath
            $proc = $null
            try {
                $proc = Start-Process -FilePath $exe -ArgumentList $argLine -PassThru `
                    -WindowStyle Hidden -ErrorAction Stop
            } catch {
                $res.Message = '启动打印程序失败：' + $_.Exception.Message
                $res.Method = 'SumatraPDF'
                return $res
            }
            if (-not $proc.WaitForExit([int]($TimeoutSec * 1000))) {
                try { $proc.Kill() } catch { }
                $res.Message = '打印超时：打印机一直没响应'
                $res.Method = 'SumatraPDF'
                return $res
            }
            if ($proc.ExitCode -ne 0) {
                $res.ExitCode = $proc.ExitCode
                $res.Method = 'SumatraPDF'
                $res.Message = Get-PrintHint -Code $proc.ExitCode
                return $res
            }
        }
        $res.Ok = $true
        $res.ExitCode = 0
        $res.Method = 'SumatraPDF'
        return $res
    }

    # 没有 SumatraPDF：交给系统默认的 PDF 程序打印
    try {
        $proc = Start-Process -FilePath $PdfPath -Verb PrintTo -ArgumentList ('"{0}"' -f $safePrinter) `
            -PassThru -WindowStyle Hidden -ErrorAction Stop
        if ($proc) { [void]$proc.WaitForExit(120000) }
        $res.Ok = $true
        $res.Method = '系统打印'
        return $res
    } catch { }

    try {
        Start-Process -FilePath $PdfPath -Verb Print -WindowStyle Hidden -ErrorAction Stop
        $res.Ok = $true
        $res.Method = '系统打印（默认打印机）'
        return $res
    } catch {
        $res.Message = '没法调用系统打印：' + $_.Exception.Message
        return $res
    }
}

function Convert-MdToPdf {
    param(
        [Parameter(Mandatory = $true)][string]$MdPath,
        [Parameter(Mandatory = $true)][string]$OutPath,
        [string]$Browser,
        [int]$TimeoutSec = 180
    )

    if (-not $Browser) { $Browser = Get-BrowserExe }
    if (-not $Browser) { throw '找不到 Edge 或 Chrome，无法生成 PDF。' }

    $MdPath = (Resolve-Path -LiteralPath $MdPath).Path
    $md = [System.IO.File]::ReadAllText($MdPath, [System.Text.Encoding]::UTF8)
    $html = New-HtmlDocument -Markdown $md -Title ([System.IO.Path]::GetFileNameWithoutExtension($MdPath))

    $work = Join-Path $env:TEMP ('md2pdf_' + [guid]::NewGuid().ToString('N'))
    $profile = Join-Path $work 'profile'
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    New-Item -ItemType Directory -Path $profile -Force | Out-Null

    $htmlPath = Join-Path $work 'doc.html'
    $pdfPath = Join-Path $work 'doc.pdf'
    [System.IO.File]::WriteAllText($htmlPath, $html, (New-Object System.Text.UTF8Encoding($false)))

    $browserArgs = @(
        '--headless=new',
        '--disable-gpu',
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-extensions',
        '--disable-sync',
        '--disable-background-networking',
        '--allow-file-access-from-files',
        '--no-pdf-header-footer',
        '--run-all-compositor-stages-before-draw',
        '--virtual-time-budget=15000',
        "--user-data-dir=$profile",
        "--print-to-pdf=$pdfPath",
        (Get-FileUri $htmlPath)
    )

    $stderr = Join-Path $work 'err.txt'
    try {
        $p = Start-Process -FilePath $Browser -ArgumentList $browserArgs -PassThru -Wait `
            -RedirectStandardError $stderr -RedirectStandardOutput (Join-Path $work 'out.txt') `
            -NoNewWindow -ErrorAction Stop
    }
    catch {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        throw ('调用浏览器失败：' + $_.Exception.Message)
    }

    # 等 PDF 落地（个别版本会晚一点写完）
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while (-not (Test-Path -LiteralPath $pdfPath)) {
        if ((Get-Date) -gt $deadline) {
            $msg = ''
            if (Test-Path -LiteralPath $stderr) { $msg = (Get-Content -LiteralPath $stderr -Raw -ErrorAction SilentlyContinue) }
            Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
            throw ('浏览器没有产出 PDF。' + $(if ($msg) { ' ' + $msg.Trim() } else { '' }))
        }
        Start-Sleep -Milliseconds 200
    }

    $len = (Get-Item -LiteralPath $pdfPath).Length
    if ($len -lt 1000) {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        throw ('生成的 PDF 异常（' + $len + ' 字节）。')
    }

    Move-Item -LiteralPath $pdfPath -Destination $OutPath -Force
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    return $OutPath
}
