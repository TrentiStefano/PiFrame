import 'package:flutter/services.dart';

/// The italic Inter face. It is an asset rather than a `pubspec.yaml` font: on the web the engine waits for every
/// manifest font before the first frame, and nothing in the first screen is italic (#230).
const kInterItalicAsset = 'assets/fonts/InterVariable-Italic.ttf';

/// Registers the deferred font faces under their families. Until a face loads, its text draws with the regular face;
/// the engine relays out text once it has loaded.
Future<void> loadDeferredFonts({AssetBundle? bundle}) async {
  final source = bundle ?? rootBundle;
  await (FontLoader('Inter')..addFont(source.load(kInterItalicAsset))).load();
}
