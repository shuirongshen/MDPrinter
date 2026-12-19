$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) {
    throw "未找到 Microsoft.NET Framework64 csc.exe: $csc"
}
$src = Join-Path $PSScriptRoot "launcher\Launcher.cs"
$out = Join-Path $PSScriptRoot "MD转PDF.exe"
& $csc /nologo /target:winexe /optimize+ /out:$out /r:System.Windows.Forms.dll $src
Write-Host "已生成: $out"
