# Turns the code into one file, "Scenario Tweaker.exe".
# Uses the compiler that comes with Windows, so there is nothing to install.
$ErrorActionPreference = 'Stop'
$net = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
$gRes = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString() + '.g.resources')
try {
    # WPF enumerates font streams in the assembly's .g.resources. GDI+ reads SemiBold directly.
    $writer = [Resources.ResourceWriter]::new($gRes)
    try {
        foreach ($weight in 'Regular', 'Medium', 'SemiBold') {
            $file = "GrenzeGotisch-$weight.ttf"
            $writer.AddResource("fonts/" + $file.ToLowerInvariant(), [IO.File]::OpenRead("$PSScriptRoot\Fonts\$file"), $true)
        }
    }
    finally { $writer.Dispose() }
    & "$net\csc.exe" /nologo /target:winexe /optimize+ /codepage:65001 /platform:x64 `
        "/out:$PSScriptRoot\Scenario Tweaker.exe" "/resource:$PSScriptRoot\Window.xaml,Window.xaml" `
        "/resource:$gRes,Scenario Tweaker.g.resources" "/resource:$PSScriptRoot\Fonts\OFL.txt,Fonts/OFL.txt" `
        "/resource:$PSScriptRoot\Fonts\GrenzeGotisch-SemiBold.ttf,GrenzeGotisch-SemiBold.ttf" `
        "/resource:$PSScriptRoot\RelicDagger.png,RelicDagger.png" /r:System.Drawing.dll `
        "/lib:$net,$net\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll `
        /r:System.Xaml.dll /r:System.Core.dll /r:System.Windows.Forms.dll /r:System.dll /r:System.Web.Extensions.dll `
        "$PSScriptRoot\Core.cs" "$PSScriptRoot\Online.cs" "$PSScriptRoot\Look.cs" "$PSScriptRoot\App.cs"
    if ($LASTEXITCODE) { exit 1 }
}
finally { [IO.File]::Delete($gRes) }
Write-Output 'Built Scenario Tweaker.exe'
