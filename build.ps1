# Turns the code into one file, "Scenario Tweaker.exe".
# Uses the compiler that comes with Windows, so there is nothing to install.
$ErrorActionPreference = 'Stop'
$net = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
& "$net\csc.exe" /nologo /target:winexe /optimize+ /codepage:65001 /platform:x64 `
    "/out:$PSScriptRoot\Scenario Tweaker.exe" "/resource:$PSScriptRoot\Window.xaml,Window.xaml" `
    "/resource:$PSScriptRoot\RelicDagger.png,RelicDagger.png" /r:System.Drawing.dll `
    "/lib:$net,$net\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll `
    /r:System.Xaml.dll /r:System.Core.dll /r:System.Windows.Forms.dll /r:System.dll /r:System.Web.Extensions.dll `
    "$PSScriptRoot\Core.cs" "$PSScriptRoot\Online.cs" "$PSScriptRoot\Look.cs" "$PSScriptRoot\App.cs"
if ($LASTEXITCODE) { exit 1 }
Write-Output 'Built Scenario Tweaker.exe'
