# Windows generated surface prototype

[Issue #306](https://github.com/TrentiStefano/PiFrame/issues/306) evaluates a WebView2 backend using a fixed request queue fixture. Run it from this checkout on x64 Windows with the Evergreen WebView2 Runtime, Windows PowerShell or PowerShell 7, .NET Framework 4.8, and Microsoft.Web.WebView2 `1.0.1418.22` in the local NuGet cache. The build uses the .NET Framework compiler and the SDK's x64 loader. It builds independently of the daemon.

From the repository root, build and run the real WebView2 checks.

```powershell
pwsh -NoProfile -File tools/surface_windows/test.ps1
```

Open the standalone Flutter preview with the app's normal Windows runner. This entry point starts without a Pi session or daemon. It initially shows a text summary. **Run local simulation** starts the fixed document and **Light theme** changes its palette. **Stop simulation** closes the renderer and restores the text summary.

```powershell
$helper = (Resolve-Path tools/surface_windows/bin/SurfaceProbe.exe).Path
Push-Location apps/pi_frame
flutter run --no-pub -d windows --target ../../tools/surface_windows/preview.dart --dart-define="SURFACE_PROBE_EXE=$helper"
Pop-Location
```

For the independent WebView2 window, run `tools/surface_windows/bin/SurfaceProbe.exe` after building. Pass `--light` to choose its light palette or `--disabled` to print the readable fallback with WebView2 disabled.

## Windows evidence

The regression script ran against WebView2 Runtime **159.0.4402.72**. The Flutter Windows Debug build also completed. The [Flutter text fallback capture](evidence/flutter-fallback.png) comes from the running preview's Flutter Inspector. The desktop composition capture did not reproduce the Flutter frame, so the embedded control's appearance and input routing remain unverified in a combined desktop capture. The executable tests drive the real WebView2 control separately.

| Check | Observed result |
| --- | --- |
| Slider and theme | The slider fixture reported capacity 7 and backlog 13. The document applied the host's light theme. |
| File and network | Fetches to a synthetic temporary file and a private loopback endpoint were blocked. No connection reached the fixture with the prototype's network settings. |
| Navigation | The native navigation gate canceled both fixture URLs. The popup attempt did not reach the listener. |
| Cross-instance access | A second WebView2 profile could not read the first instance's storage. A message naming the first instance was discarded by the second. |
| Bridge | A structured object, an unsupported action, an out-of-range value, and a fractional value were discarded. A valid value was delivered. |
| Termination and fallback | A fixture signaled that it had started, then held the JavaScript renderer busy. The WebView2 browser process exited after controller disposal. The disabled path printed the same fallback without starting WebView2. |

## Isolation decision

Keep generated code disabled on Windows. The prototype hosts only its bundled fixture. It serves the document and script from a unique synthetic origin, blocks other resource requests, and uses a browser profile created for the instance. The bridge validates the document source, instance and bounded values. It supplies explicit theme colors and offers no host objects, PiFrame credentials, or privileged commands. WebView2 runs in a separate helper process that verifies the browser belongs to its kill-on-close Windows Job Object before loading the fixture.

Navigation cancellation alone allowed a loopback connection during development. A rejecting browser proxy with implicit loopback bypass disabled prevented a connection in the repeated synthetic test. That evidence covers the tested browser paths. The prototype has no independent OS-level egress policy or CPU and memory budgets. The dedicated Job Object and busy script test cover controller disposal and process ownership, with no evidence here for termination under broader resource exhaustion. The profile is removed after orderly exit; an interrupted helper may leave its dedicated temporary profile behind. The preview has no production registration, generated payload input, or access to PiFrame history.
