# Builds the helper that runs custom visuals on Windows, with the .NET Framework compiler that
# every Windows has. The WebView2 SDK is pinned by version and hash; it is taken from the local
# NuGet cache when it is there and downloaded from nuget.org otherwise.
param(
    [string]$OutDir = (Join-Path $PSScriptRoot 'bin'),
    # Where the SDK package is unpacked from: never inside OutDir, which is shipped whole.
    [string]$WorkDir = (Join-Path $PSScriptRoot 'obj'),
    # Adds the switches the isolation probes need. Never shipped.
    [switch]$Probe
)
$ErrorActionPreference = 'Stop'
$sdkVersion = '1.0.1418.22'
$sdkSha256 = '51d2ef56196e2a9d768a6843385bcb9c6baf9ed34b2603ddb074fb4995543a99'
$package = "microsoft.web.webview2.$sdkVersion.nupkg"

New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path
$archive = Join-Path $WorkDir "webview2-$sdkVersion.zip"
if (-not (Test-Path -LiteralPath $archive)) {
    New-Item -ItemType Directory -Force $WorkDir | Out-Null
    $cached = Join-Path $env:USERPROFILE ".nuget/packages/microsoft.web.webview2/$sdkVersion/$package"
    if (Test-Path -LiteralPath $cached) {
        Copy-Item -LiteralPath $cached -Destination $archive
    }
    else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -UseBasicParsing -OutFile $archive `
            -Uri "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$sdkVersion/$package"
    }
}
$sha = [Security.Cryptography.SHA256]::Create()
$actual = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($archive))).Replace('-', '')
$sha.Dispose()
if ($actual -ne $sdkSha256) {
    Remove-Item -LiteralPath $archive
    throw "The WebView2 SDK $sdkVersion does not have the pinned hash (got $actual)."
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($archive)
try {
    foreach ($entry in 'lib/net45/Microsoft.Web.WebView2.Core.dll', 'build/native/x64/WebView2Loader.dll', 'LICENSE.txt') {
        $name = if ($entry -eq 'LICENSE.txt') { 'WEBVIEW2-LICENSE.txt' } else { Split-Path $entry -Leaf }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry($entry), (Join-Path $OutDir $name), $true)
    }
}
finally {
    $zip.Dispose()
}

$csc = Join-Path $env:SystemRoot 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
$sources = 'Program', 'Surface', 'ParentWindow', 'UnseenForm', 'ParentInput', 'Profile', 'ProcessGroup', 'ClipboardGuard', 'SelfTest' |
    ForEach-Object { Join-Path $PSScriptRoot "$_.cs" }
$resources = 'document.js', 'canvas.js', 'canvas.html' |
    ForEach-Object { "/resource:$(Join-Path $PSScriptRoot "web/$_"),$_" }
# MSBuild sets this for C++. The helper links nothing native, and a folder in it that does not exist is a warning.
$env:LIB = $null
$define = if ($Probe) { '/define:PROBE' } else { '/define:SHIPPED' }
& $csc /nologo /warnaserror /optimize+ /platform:x64 /target:winexe $define "/out:$OutDir\PiFrameSurfaceHost.exe" `
    /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll `
    "/r:$OutDir\Microsoft.Web.WebView2.Core.dll" @resources @sources
if ($LASTEXITCODE -ne 0) { throw 'The surface host did not compile.' }
