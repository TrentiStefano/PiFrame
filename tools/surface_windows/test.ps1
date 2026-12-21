$ErrorActionPreference = 'Stop'
& "$PSScriptRoot/build.ps1"
$probe = Join-Path $PSScriptRoot 'bin/SurfaceProbe.exe'
$result = & $probe --verify-control
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'value=7 backlog=13') {
    throw 'The WebView2 control did not report the expected simulation value.'
}
if ($result -notcontains 'theme=light') {
    throw 'The WebView2 control did not apply the supplied theme.'
}
$result = & $probe --verify-boundaries
$result
if ($LASTEXITCODE -ne 0) { throw 'The Windows isolation probe failed.' }
foreach ($expected in @('file=blocked', 'network=blocked', 'navigation=blocked', 'cross-instance=blocked', 'bridge=validated')) {
    if ($result -notcontains $expected) { throw "Missing boundary result $expected." }
}
$result = & $probe --verify-termination
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'renderer=terminated' -or $result -notcontains 'status=fallback') {
    throw 'The renderer did not terminate with a readable fallback.'
}
$result = & $probe --disabled
$result
if ($LASTEXITCODE -ne 0 -or $result -notcontains 'status=fallback' -or $result -match 'runtime=') {
    throw 'The disabled path did not present a fallback with execution disabled.'
}
