# Coding standards

Judgement rules for review: what no lint or test in the gate can check. Mechanical rules belong in the gate
(`tools/guardrails/`, `packages/pi_frame_lints/`), not here.

## Flutter app

- **A widget that changes `MediaQuery` is tested through the app root.** A widget that overrides `MediaQuery`
  (size, padding, insets) needs a test through `PiFrameApp`, not only on its own: a `MediaQuery` built higher up
  from the outer data puts back what it removed. Example: the status bar strip passed its own test, while the
  harness `MediaQuery` in `main.dart` put the safe area back (`apps/pi_frame/test/status_bar_app_root_test.dart`).
- **Storage works on the web, or says why not.** A storage class that keeps its data in a file under `~/.piframe`
  has no file on the web client. It needs a web backend, as `LayoutStore` and `FileThemeStorage` have (localStorage
  through a stub/html conditional import), or a comment saying why the web client keeps nothing. Without one, every
  save on the web is silently dropped: the theme was lost on every launch of the home-screen app.
