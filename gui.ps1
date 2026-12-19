# MD转PDF 图形界面
# 拖入 .md 文件或整个文件夹 → 点「开始转换」→ 全部 PDF 落到输出目录 → 点「一键打印」直接出纸
param(
    [string[]]$Paths,
    [string]$OutDir,
    [switch]$NoGui,
    [string]$Shot,
    [switch]$PrintAfter,
    [string]$Printer,
    [int]$Copies = 1,
    [switch]$Duplex
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:ToolDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $script:ToolDir 'core.ps1')

$script:SettingsPath = Join-Path $script:ToolDir 'settings.json'
$script:Queue = New-Object System.Collections.ArrayList
$script:Gui = $false
$script:DefaultOut = Join-Path ([Environment]::GetFolderPath('Desktop')) '待打印'

$script:Cfg = [ordered]@{
    OutDir    = $script:DefaultOut
    Printer   = ''
    Copies    = 1
    Duplex    = $false
    AutoPrint = $false
    OpenAfter = $true
}

# ---------- 设置读写 ----------
function Load-Settings {
    if (-not (Test-Path -LiteralPath $script:SettingsPath)) { return }
    try {
        $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($j.OutDir) { $script:Cfg.OutDir = [string]$j.OutDir }
        if ($j.Printer) { $script:Cfg.Printer = [string]$j.Printer }
        if ($j.Copies) { $script:Cfg.Copies = [int]$j.Copies }
        $script:Cfg.Duplex = [bool]$j.Duplex
        $script:Cfg.AutoPrint = [bool]$j.AutoPrint
        if ($null -ne $j.OpenAfter) { $script:Cfg.OpenAfter = [bool]$j.OpenAfter }
    } catch { }
}

function Save-Settings {
    try {
        $script:Cfg | ConvertTo-Json -Compress | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { }
}

# ---------- 队列 ----------
function Get-MdFiles {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path -PathType Container) {
        return @(Get-ChildItem -LiteralPath $Path -Recurse -File -ErrorAction SilentlyContinue |
                 Where-Object { $_.Extension -eq '.md' -or $_.Extension -eq '.markdown' })
    }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $f = Get-Item -LiteralPath $Path
        if ($f.Extension -eq '.md' -or $f.Extension -eq '.markdown') { return @($f) }
    }
    return @()
}

function Add-PathsToQueue {
    param($Items)
    $added = 0
    foreach ($it in @($Items)) {
        $p = [string]$it
        if ([string]::IsNullOrWhiteSpace($p)) { continue }
        foreach ($f in (Get-MdFiles -Path $p)) {
            $exists = $false
            foreach ($q in $script:Queue) { if ($q.Path -eq $f.FullName) { $exists = $true; break } }
            if ($exists) { continue }
            [void]$script:Queue.Add([pscustomobject]@{
                Path    = $f.FullName
                Name    = $f.Name
                Dir     = $f.DirectoryName
                Status  = '等待'
                Pdf     = ''
                Error   = ''
                Printed = $false
            })
            $added++
        }
    }
    if ($script:Gui) {
        Update-List
        if ($added -gt 0) {
            Set-Status ("加入 {0} 个文件，共 {1} 个待转换" -f $added, $script:Queue.Count)
        } else {
            Set-Status '没有新增可转换的 .md 文件'
        }
    }
    return $added
}

function Update-List {
    if (-not $script:Gui) { return }
    $lvQueue.BeginUpdate()
    try {
        $lvQueue.Items.Clear()
        foreach ($q in $script:Queue) {
            $item = New-Object System.Windows.Forms.ListViewItem($q.Name)
            [void]$item.SubItems.Add($q.Status)
            [void]$item.SubItems.Add((Split-Path $q.Dir -Leaf))
            $item.Tag = $q
            if ($q.Status -eq '完成' -or $q.Status -eq '已打印') { $item.ForeColor = [System.Drawing.Color]::FromArgb(0, 120, 0) }
            elseif ($q.Status -eq '失败' -or $q.Status -eq '打印失败') { $item.ForeColor = [System.Drawing.Color]::FromArgb(190, 0, 0) }
            elseif ($q.Status -eq '转换中…' -or $q.Status -eq '打印中…') { $item.ForeColor = [System.Drawing.Color]::FromArgb(0, 70, 180) }
            [void]$lvQueue.Items.Add($item)
        }
    } finally { $lvQueue.EndUpdate() }
    $lblCount.Text = ('共 {0} 个文件' -f $script:Queue.Count)
}

function Set-Status {
    param([string]$Text)
    if ($script:Gui) {
        $lblStatus.Text = $Text
        $lblStatus.Refresh()
    }
}

# ---------- 转换 ----------
function Invoke-Batch {
    param([string]$TargetDir)

    if ($script:Queue.Count -eq 0) {
        Set-Status '列表是空的'
        return @{ Ok = 0; Fail = 0; Total = 0; Seconds = 0 }
    }

    $browser = Get-BrowserExe
    if (-not $browser) {
        Set-Status '找不到 Edge 或 Chrome'
        throw '找不到 Edge 或 Chrome，无法生成 PDF。'
    }

    if (-not (Test-Path -LiteralPath $TargetDir)) {
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    }

    # 多个来源文件夹时，文件名前加父文件夹名，避免「例题.pdf」互相覆盖
    $parents = @($script:Queue | ForEach-Object { Split-Path $_.Path -Parent } | Sort-Object -Unique)
    $usePrefix = ($parents.Count -gt 1)

    if ($script:Gui) {
        $pb.Maximum = [Math]::Max(1, $script:Queue.Count)
        $pb.Value = 0
    }

    $ok = 0
    $fail = 0
    $firstError = ''
    $swAll = [Diagnostics.Stopwatch]::StartNew()

    for ($i = 0; $i -lt $script:Queue.Count; $i++) {
        $q = $script:Queue[$i]
        $q.Status = '转换中…'
        $q.Error = ''
        Update-List
        Set-Status ("正在转换 ({0}/{1})：{2}" -f ($i + 1), $script:Queue.Count, $q.Name)
        if ($script:Gui) { [System.Windows.Forms.Application]::DoEvents() }

        try {
            $base = [IO.Path]::GetFileNameWithoutExtension($q.Name)
            if ($usePrefix) {
                $base = (Get-SafeFileName (Split-Path $q.Dir -Leaf)) + '-' + $base
            }
            $base = Get-SafeFileName $base
            $outPath = Get-UniquePath -Dir $TargetDir -Base $base
            Convert-MdToPdf -MdPath $q.Path -OutPath $outPath -Browser $browser | Out-Null
            $q.Status = '完成'
            $q.Pdf = $outPath
            $q.Printed = $false
            $ok++
        } catch {
            $q.Status = '失败'
            $q.Error = $_.Exception.Message
            if (-not $firstError) { $firstError = $q.Name + '：' + $q.Error }
            $fail++
        }

        if ($script:Gui) {
            $pb.Value = $i + 1
            Update-List
            [System.Windows.Forms.Application]::DoEvents()
        }
    }

    $swAll.Stop()
    return @{ Ok = $ok; Fail = $fail; Total = $script:Queue.Count; Seconds = [int]$swAll.Elapsed.TotalSeconds; FirstError = $firstError }
}

# ---------- 打印 ----------
function Get-PrintableItems {
    return @($script:Queue | Where-Object { $_.Pdf -and (Test-Path -LiteralPath $_.Pdf) })
}

function Invoke-PrintBatch {
    param(
        [string]$PrinterName,
        [int]$Copies = 1,
        [switch]$Duplex,
        [object[]]$Items
    )

    if (-not $PrinterName) { $PrinterName = Get-DefaultPrinterName }
    if (-not $Items) { $Items = @(Get-PrintableItems) }
    $Items = @($Items | Where-Object { $_ })
    if ($Items.Count -eq 0) {
        return @{ Ok = 0; Fail = 0; Total = 0; Seconds = 0; FirstError = ''; Printer = $PrinterName }
    }
    if (-not $PrinterName) {
        return @{ Ok = 0; Fail = $Items.Count; Total = $Items.Count; Seconds = 0
                 FirstError = '系统里没有找到打印机'; Printer = '' }
    }
    if ($Copies -lt 1) { $Copies = 1 }
    if (-not (Get-PrinterByName -Name $PrinterName)) {
        return @{ Ok = 0; Fail = $Items.Count; Total = $Items.Count; Seconds = 0
                 FirstError = ('系统里没有这台打印机：' + $PrinterName); Printer = $PrinterName }
    }

    if ($script:Gui) {
        $pb.Maximum = [Math]::Max(1, $Items.Count)
        $pb.Value = 0
    }

    $ok = 0
    $fail = 0
    $firstError = ''
    $sw = [Diagnostics.Stopwatch]::StartNew()

    for ($i = 0; $i -lt $Items.Count; $i++) {
        $q = $Items[$i]
        $q.Status = '打印中…'
        $q.Error = ''
        Update-List
        Set-Status ("正在打印 ({0}/{1})：{2}" -f ($i + 1), $Items.Count, $q.Name)
        if ($script:Gui) { [System.Windows.Forms.Application]::DoEvents() }

        $r = Invoke-PdfPrint -PdfPath $q.Pdf -PrinterName $PrinterName -Copies $Copies -Duplex:$Duplex
        if ($r.Ok) {
            $q.Status = '已打印'
            $q.Printed = $true
            $ok++
        } else {
            $q.Status = '打印失败'
            $q.Error = $r.Message
            if (-not $firstError) { $firstError = $q.Name + '：' + $r.Message }
            $fail++
        }

        if ($script:Gui) {
            $pb.Value = $i + 1
            Update-List
            [System.Windows.Forms.Application]::DoEvents()
        }
    }

    $sw.Stop()
    return @{ Ok = $ok; Fail = $fail; Total = $Items.Count; Seconds = [int]$sw.Elapsed.TotalSeconds
              FirstError = $firstError; Printer = $PrinterName }
}

# ---------- 命令行模式（测试用）----------
Load-Settings

if ($NoGui) {
    if ($Paths) { Add-PathsToQueue $Paths | Out-Null }
    if (-not $OutDir) { $OutDir = $script:Cfg.OutDir }
    $script:Cfg.OutDir = $OutDir
    Save-Settings

    $exit = 0
    $r = Invoke-Batch -TargetDir $OutDir
    "输出目录: $OutDir"
    "成功 $($r.Ok) / 失败 $($r.Fail) / 共 $($r.Total)，用时 $($r.Seconds) 秒"
    foreach ($q in $script:Queue) {
        "{0,-8} {1,-40} {2}" -f $q.Status, $q.Name, $q.Pdf
        if ($q.Error) { "        错误: " + $q.Error }
    }
    if ($r.Fail -gt 0) { $exit = 1 }

    if ($PrintAfter) {
        $pn = $Printer
        if (-not $pn) { $pn = Get-DefaultPrinterName }
        $pr = Invoke-PrintBatch -PrinterName $pn -Copies $Copies -Duplex:$Duplex
        "打印到 [$pn]：成功 $($pr.Ok) / 失败 $($pr.Fail)，用时 $($pr.Seconds) 秒"
        foreach ($q in $script:Queue) {
            if ($q.Status -eq '打印失败') { "  打印失败: " + $q.Name + " -> " + $q.Error }
        }
        if ($pr.Fail -gt 0) { $exit = 1 }
    }
    exit $exit
}

# ---------- 界面 ----------
[System.Windows.Forms.Application]::EnableVisualStyles()
$script:Gui = $true

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Markdown → PDF（批量转换 · 一键打印）'
$form.ClientSize = New-Object System.Drawing.Size(820, 600)
$form.StartPosition = 'CenterScreen'
$form.MinimumSize = New-Object System.Drawing.Size(836, 640)
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$form.AllowDrop = $true
$form.KeyPreview = $true

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Text = '把 .md 文件或整个文件夹拖进下面的列表，点「开始转换」；转好后点「一键打印」直接出纸'
$lblHint.Location = New-Object System.Drawing.Point(12, 10)
$lblHint.Size = New-Object System.Drawing.Size(796, 20)
$lblHint.Anchor = 'Top,Left,Right'

$lvQueue = New-Object System.Windows.Forms.ListView
$lvQueue.Location = New-Object System.Drawing.Point(12, 34)
$lvQueue.Size = New-Object System.Drawing.Size(796, 330)
$lvQueue.Anchor = 'Top,Left,Right,Bottom'
$lvQueue.View = 'Details'
$lvQueue.FullRowSelect = $true
$lvQueue.HideSelection = $false
$lvQueue.MultiSelect = $true
$lvQueue.AllowDrop = $true
[void]$lvQueue.Columns.Add('文件', 250)
[void]$lvQueue.Columns.Add('状态', 90)
[void]$lvQueue.Columns.Add('来源文件夹', 430)

$lblCount = New-Object System.Windows.Forms.Label
$lblCount.Text = '共 0 个文件'
$lblCount.Location = New-Object System.Drawing.Point(12, 368)
$lblCount.Size = New-Object System.Drawing.Size(200, 18)
$lblCount.Anchor = 'Bottom,Left'

$lblOut = New-Object System.Windows.Forms.Label
$lblOut.Text = '输出到：'
$lblOut.Location = New-Object System.Drawing.Point(12, 396)
$lblOut.Size = New-Object System.Drawing.Size(60, 22)
$lblOut.Anchor = 'Bottom,Left'

$txtOut = New-Object System.Windows.Forms.TextBox
$txtOut.Location = New-Object System.Drawing.Point(74, 394)
$txtOut.Size = New-Object System.Drawing.Size(604, 24)
$txtOut.Anchor = 'Bottom,Left,Right'
$txtOut.ReadOnly = $true
$txtOut.BackColor = [System.Drawing.Color]::White

$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = '更改…'
$btnBrowse.Location = New-Object System.Drawing.Point(686, 392)
$btnBrowse.Size = New-Object System.Drawing.Size(122, 28)
$btnBrowse.Anchor = 'Bottom,Right'

$chkOpen = New-Object System.Windows.Forms.CheckBox
$chkOpen.Text = '完成后打开输出文件夹'
$chkOpen.Location = New-Object System.Drawing.Point(74, 424)
$chkOpen.Size = New-Object System.Drawing.Size(220, 22)
$chkOpen.Anchor = 'Bottom,Left'

$lblPrinter = New-Object System.Windows.Forms.Label
$lblPrinter.Text = '打印机：'
$lblPrinter.Location = New-Object System.Drawing.Point(12, 454)
$lblPrinter.Size = New-Object System.Drawing.Size(60, 22)
$lblPrinter.Anchor = 'Bottom,Left'

$cmbPrinter = New-Object System.Windows.Forms.ComboBox
$cmbPrinter.Location = New-Object System.Drawing.Point(74, 450)
$cmbPrinter.Size = New-Object System.Drawing.Size(300, 24)
$cmbPrinter.Anchor = 'Bottom,Left'
$cmbPrinter.DropDownStyle = 'DropDownList'

$lblCopies = New-Object System.Windows.Forms.Label
$lblCopies.Text = '份数'
$lblCopies.Location = New-Object System.Drawing.Point(386, 454)
$lblCopies.Size = New-Object System.Drawing.Size(34, 22)
$lblCopies.Anchor = 'Bottom,Left'

$numCopies = New-Object System.Windows.Forms.NumericUpDown
$numCopies.Location = New-Object System.Drawing.Point(422, 450)
$numCopies.Size = New-Object System.Drawing.Size(56, 24)
$numCopies.Anchor = 'Bottom,Left'
$numCopies.Minimum = 1
$numCopies.Maximum = 99
$numCopies.Value = 1

$chkDuplex = New-Object System.Windows.Forms.CheckBox
$chkDuplex.Text = '双面打印'
$chkDuplex.Location = New-Object System.Drawing.Point(492, 452)
$chkDuplex.Size = New-Object System.Drawing.Size(104, 22)
$chkDuplex.Anchor = 'Bottom,Left'

$chkAuto = New-Object System.Windows.Forms.CheckBox
$chkAuto.Text = '转完自动打印'
$chkAuto.Location = New-Object System.Drawing.Point(610, 452)
$chkAuto.Size = New-Object System.Drawing.Size(196, 22)
$chkAuto.Anchor = 'Bottom,Left'

$pb = New-Object System.Windows.Forms.ProgressBar
$pb.Location = New-Object System.Drawing.Point(12, 488)
$pb.Size = New-Object System.Drawing.Size(796, 16)
$pb.Anchor = 'Bottom,Left,Right'

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = '等待拖入文件…'
$lblStatus.Location = New-Object System.Drawing.Point(12, 510)
$lblStatus.Size = New-Object System.Drawing.Size(796, 20)
$lblStatus.Anchor = 'Bottom,Left,Right'

$btnStart = New-Object System.Windows.Forms.Button
$btnStart.Text = '开始转换'
$btnStart.Location = New-Object System.Drawing.Point(12, 536)
$btnStart.Size = New-Object System.Drawing.Size(170, 40)
$btnStart.Anchor = 'Bottom,Left'
$btnStart.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)

$btnRemove = New-Object System.Windows.Forms.Button
$btnRemove.Text = '移除选中'
$btnRemove.Location = New-Object System.Drawing.Point(192, 536)
$btnRemove.Size = New-Object System.Drawing.Size(100, 40)
$btnRemove.Anchor = 'Bottom,Left'

$btnClear = New-Object System.Windows.Forms.Button
$btnClear.Text = '清空列表'
$btnClear.Location = New-Object System.Drawing.Point(302, 536)
$btnClear.Size = New-Object System.Drawing.Size(100, 40)
$btnClear.Anchor = 'Bottom,Left'

$btnOpen = New-Object System.Windows.Forms.Button
$btnOpen.Text = '打开输出目录'
$btnOpen.Location = New-Object System.Drawing.Point(412, 536)
$btnOpen.Size = New-Object System.Drawing.Size(120, 40)
$btnOpen.Anchor = 'Bottom,Left'

$btnPrint = New-Object System.Windows.Forms.Button
$btnPrint.Text = '一键打印'
$btnPrint.Location = New-Object System.Drawing.Point(542, 536)
$btnPrint.Size = New-Object System.Drawing.Size(266, 40)
$btnPrint.Anchor = 'Bottom,Left'
$btnPrint.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10, [System.Drawing.FontStyle]::Bold)

$form.Controls.AddRange(@($lblHint, $lvQueue, $lblCount, $lblOut, $txtOut, $btnBrowse,
                        $chkOpen, $lblPrinter, $cmbPrinter, $lblCopies, $numCopies,
                        $chkDuplex, $chkAuto, $pb, $lblStatus,
                        $btnStart, $btnRemove, $btnClear, $btnOpen, $btnPrint))

# ---------- 打印机 ----------
function Load-Printers {
    $cmbPrinter.Items.Clear()
    $list = @(Get-Printers -Refresh)
    foreach ($p in $list) { [void]$cmbPrinter.Items.Add($p.Name) }
    if ($cmbPrinter.Items.Count -eq 0) {
        [void]$cmbPrinter.Items.Add('（没找到打印机）')
        $cmbPrinter.SelectedIndex = 0
        return
    }
    if ($script:Cfg.Printer -and $cmbPrinter.Items.Contains($script:Cfg.Printer)) {
        $cmbPrinter.SelectedItem = $script:Cfg.Printer
        return
    }
    $def = $null
    foreach ($p in $list) { if ($p.Default) { $def = $p; break } }
    if ($def) { $cmbPrinter.SelectedItem = $def.Name } else { $cmbPrinter.SelectedIndex = 0 }
}

function Show-PrinterState {
    $p = Get-PrinterByName -Name $cmbPrinter.Text
    if ($p -and $p.Offline) {
        Set-Status ('注意：' + $p.Name + ' 现在显示「脱机」，打印任务会排队，等它上线才会出纸')
    }
}

# ---------- 事件 ----------
$dragEnter = [System.Windows.Forms.DragEventHandler]{
    param($sender, $e)
    if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
        $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy
    } else {
        $e.Effect = [System.Windows.Forms.DragDropEffects]::None
    }
}

$dragDrop = [System.Windows.Forms.DragEventHandler]{
    param($sender, $e)
    $data = $e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
    if ($data) { Add-PathsToQueue $data | Out-Null }
}

$form.Add_DragEnter($dragEnter)
$form.Add_DragDrop($dragDrop)
$lvQueue.Add_DragEnter($dragEnter)
$lvQueue.Add_DragDrop($dragDrop)

$btnBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = '选择 PDF 输出到哪个文件夹'
    $dlg.SelectedPath = $txtOut.Text
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtOut.Text = $dlg.SelectedPath
        $script:Cfg.OutDir = $dlg.SelectedPath
        Save-Settings
    }
})

$btnOpen.Add_Click({
    $d = $txtOut.Text
    if (Test-Path -LiteralPath $d) { Start-Process explorer.exe $d }
    else { [void][System.Windows.Forms.MessageBox]::Show('这个文件夹还不存在，转换一次就会自动创建。', '提示') }
})

$btnClear.Add_Click({
    if ($script:Queue.Count -eq 0) { return }
    $script:Queue.Clear()
    Update-List
    $pb.Value = 0
    Set-Status '列表已清空'
})

$btnRemove.Add_Click({
    if ($lvQueue.SelectedItems.Count -eq 0) { return }
    $targets = @()
    foreach ($si in $lvQueue.SelectedItems) { $targets += $si.Tag }
    foreach ($t in $targets) { [void]$script:Queue.Remove($t) }
    Update-List
    Set-Status ('已移除 {0} 个' -f $targets.Count)
})

$cmbPrinter.Add_SelectedIndexChanged({
    $script:Cfg.Printer = $cmbPrinter.Text
    Save-Settings
    Show-PrinterState
})

$numCopies.Add_ValueChanged({
    $script:Cfg.Copies = [int]$numCopies.Value
    Save-Settings
})

$chkDuplex.Add_CheckedChanged({
    $script:Cfg.Duplex = [bool]$chkDuplex.Checked
    Save-Settings
})

$chkAuto.Add_CheckedChanged({
    $script:Cfg.AutoPrint = [bool]$chkAuto.Checked
    Save-Settings
})

$chkOpen.Add_CheckedChanged({
    $script:Cfg.OpenAfter = [bool]$chkOpen.Checked
    Save-Settings
})

$btnStart.Add_Click({
    if ($script:Queue.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show('列表是空的，先把 .md 文件或文件夹拖进来。', '提示')
        return
    }
    $out = $txtOut.Text.Trim()
    if (-not $out) {
        [void][System.Windows.Forms.MessageBox]::Show('请先指定输出文件夹。', '提示')
        return
    }
    $script:Cfg.OutDir = $out
    Save-Settings
    $btnStart.Enabled = $false
    $btnClear.Enabled = $false
    $btnRemove.Enabled = $false
    $btnPrint.Enabled = $false
    try {
        $r = Invoke-Batch -TargetDir $out
        $msg = "成功 {0} 份，失败 {1} 份，用时 {2} 秒。`n`n输出目录：{3}" -f $r.Ok, $r.Fail, $r.Seconds, $out
        if ($r.Fail -gt 0 -and $r.FirstError) { $msg += "`n`n第一个错误：`n" + $r.FirstError }
        Set-Status ('完成：成功 {0} 份，失败 {1} 份' -f $r.Ok, $r.Fail)

        $pr = $null
        if ($chkAuto.Checked -and $r.Ok -gt 0) {
            $items = @($script:Queue | Where-Object { $_.Status -eq '完成' })
            $pr = Invoke-PrintBatch -PrinterName $cmbPrinter.Text -Copies ([int]$numCopies.Value) `
                -Duplex:$chkDuplex.Checked -Items $items
            $msg += "`n`n已发送打印：{0} 份 → {1}（份数 {2}）" -f $pr.Ok, $pr.Printer, $numCopies.Value
            if ($pr.Fail -gt 0) { $msg += "`n打印失败 {0} 份" -f $pr.Fail }
        }

        $bad = ($r.Fail -gt 0) -or ($pr -and $pr.Fail -gt 0)
        if ($bad) {
            if ($pr -and $pr.FirstError) { $msg += "`n`n打印报错：`n" + $pr.FirstError }
            [void][System.Windows.Forms.MessageBox]::Show($msg, '转换结束（有失败）', 'OK', 'Warning')
            Set-Status ('完成：成功 {0} 份，失败 {1} 份' -f $r.Ok, $r.Fail)
        } elseif ($r.Ok -gt 0 -and $chkOpen.Checked -and -not $chkAuto.Checked) {
            Start-Process explorer.exe $out
        } else {
            [void][System.Windows.Forms.MessageBox]::Show($msg, '转换完成', 'OK', 'Information')
        }
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show('转换出错：' + $_.Exception.Message, '错误', 'OK', 'Error')
        Set-Status '转换出错'
    } finally {
        $btnStart.Enabled = $true
        $btnClear.Enabled = $true
        $btnRemove.Enabled = $true
        $btnPrint.Enabled = $true
    }
})

$btnPrint.Add_Click({
    $items = @(Get-PrintableItems)
    $outDir = $txtOut.Text.Trim()
    $fromFolder = $false
    if ($items.Count -eq 0) {
        # 列表里没有刚转好的，就把输出文件夹里现成的 PDF 拿来打
        $pdfs = @()
        if ($outDir -and (Test-Path -LiteralPath $outDir)) {
            $pdfs = @(Get-ChildItem -LiteralPath $outDir -Filter *.pdf -File -ErrorAction SilentlyContinue | Sort-Object Name)
        }
        if ($pdfs.Count -eq 0) {
            [void][System.Windows.Forms.MessageBox]::Show('列表里还没有转好的 PDF，先点「开始转换」。', '提示')
            return
        }
        $fromFolder = $true
        $items = @($pdfs | ForEach-Object {
            [pscustomobject]@{ Path = ''; Name = $_.Name; Dir = $_.DirectoryName; Status = ''
                               Pdf = $_.FullName; Error = ''; Printed = $false }
        })
    }
    $pn = $cmbPrinter.Text
    if (-not $pn -or $pn -eq '（没找到打印机）') {
        [void][System.Windows.Forms.MessageBox]::Show('没有可用的打印机。检查一下打印机是不是开着、驱动是不是装好了。', '提示')
        return
    }
    $n = [int]$numCopies.Value
    $side = $(if ($chkDuplex.Checked) { '双面' } else { '单面' })
    $src = ''
    if ($fromFolder) { $src = "（来源：输出文件夹里的全部 PDF）`n`n" }
    $ask = "把 {0} 个 PDF 一共 {1} 份（{2}）打印到：`n{3}`n`n{4}确定就开始打印。" -f $items.Count, ($items.Count * $n), $side, $pn, $src
    if ([System.Windows.Forms.MessageBox]::Show($ask, '一键打印', 'OKCancel', 'Question') -ne [System.Windows.Forms.DialogResult]::OK) { return }

    $btnStart.Enabled = $false
    $btnClear.Enabled = $false
    $btnRemove.Enabled = $false
    $btnPrint.Enabled = $false
    try {
        $pr = Invoke-PrintBatch -PrinterName $pn -Copies $n -Duplex:$chkDuplex.Checked -Items $items
        $msg = "已发送打印：{0} 份，失败 {1} 份，用时 {2} 秒。`n`n打印机：{3}" -f $pr.Ok, $pr.Fail, $pr.Seconds, $pr.Printer
        if ($pr.FirstError) { $msg += "`n`n第一个错误：`n" + $pr.FirstError }
        Set-Status ('打印：成功 {0} 份，失败 {1} 份' -f $pr.Ok, $pr.Fail)
        if ($pr.Fail -gt 0) {
            [void][System.Windows.Forms.MessageBox]::Show($msg, '打印结束（有失败）', 'OK', 'Warning')
        } else {
            [void][System.Windows.Forms.MessageBox]::Show($msg, '已发送打印', 'OK', 'Information')
        }
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show('打印出错：' + $_.Exception.Message, '错误', 'OK', 'Error')
        Set-Status '打印出错'
    } finally {
        $btnStart.Enabled = $true
        $btnClear.Enabled = $true
        $btnRemove.Enabled = $true
        $btnPrint.Enabled = $true
    }
})

$form.Add_KeyDown({
    param($sender, $e)
    if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::P) {
        $e.SuppressKeyPress = $true
        $btnPrint.PerformClick()
    }
})

$form.Add_Shown({
    $txtOut.Text = $script:Cfg.OutDir
    $numCopies.Value = [Math]::Min(99, [Math]::Max(1, [int]$script:Cfg.Copies))
    $chkDuplex.Checked = [bool]$script:Cfg.Duplex
    $chkAuto.Checked = [bool]$script:Cfg.AutoPrint
    $chkOpen.Checked = [bool]$script:Cfg.OpenAfter
    Load-Printers
    Show-PrinterState
    if ($lblStatus.Text -eq '等待拖入文件…') { Set-Status ('准备就绪，打印机：' + $cmbPrinter.Text) }

    if ($Paths) { Add-PathsToQueue $Paths | Out-Null }
    if ($Shot) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 500
        [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save($Shot, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $form.Close()
    }
})

[void]$form.ShowDialog()
if ($Shot) { 'shot saved: ' + $Shot }
