$ErrorActionPreference = 'Stop'
$sdkVersion = '1.0.1418.22'
$sdk = Join-Path $env:USERPROFILE ".nuget/packages/microsoft.web.webview2/$sdkVersion"
if (-not (Test-Path -LiteralPath "$sdk/lib/net45/Microsoft.Web.WebView2.WinForms.dll")) {
    throw "Restore Microsoft.Web.WebView2 $sdkVersion into the local NuGet cache first."
}

$out = Join-Path $PSScriptRoot 'bin'
New-Item -ItemType Directory -Force $out | Out-Null
Copy-Item -LiteralPath @(
    "$sdk/lib/net45/Microsoft.Web.WebView2.Core.dll",
    "$sdk/lib/net45/Microsoft.Web.WebView2.WinForms.dll",
    "$sdk/build/native/x64/WebView2Loader.dll"
) -Destination $out

$csc = Join-Path $env:SystemRoot 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
& $csc /nologo /warnaserror /platform:x64 /target:exe "/out:$out\SurfaceProbe.exe" `
    /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll `
    "/r:$out\Microsoft.Web.WebView2.Core.dll" "/r:$out\Microsoft.Web.WebView2.WinForms.dll" `
    "/resource:$PSScriptRoot\queue.html,queue.html" "/resource:$PSScriptRoot\queue.js,queue.js" `
    "$PSScriptRoot\SurfaceProbe.cs" "$PSScriptRoot\..\..\apps\surface_host_windows\ProcessGroup.cs" "$PSScriptRoot\PreviewWindow.cs" `
    "$PSScriptRoot\EgressProbe.cs" `
    "$PSScriptRoot\BudgetProbe.cs" "$PSScriptRoot\Supervisor.cs" "$PSScriptRoot\..\..\apps\surface_host_windows\ParentInput.cs" "$PSScriptRoot\UnseenForm.cs"
if ($LASTEXITCODE -ne 0) { throw 'SurfaceProbe compilation failed.' }
