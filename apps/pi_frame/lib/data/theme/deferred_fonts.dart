import 'package:flutter/services.dart';

/// The italic Inter face. It is an asset rather than a `pubspec.yaml` font: on the web the engine waits for every
/// manifest font before the first frame, and nothing in the first screen is italic (#230).
const kInterItalicAsset = 'assets/fonts/InterVariable-Italic.ttf';

/// The regular Inter face, the `pubspec.yaml` font.
const kInterRegularAsset = 'assets/fonts/InterVariable.ttf';

/// Registers the deferred font faces under their families. Until a face loads, its text draws with the regular face;
/// the engine relays out text once it has loaded.
///
/// A family that FontLoader registers overrides the `pubspec.yaml` family of the same name, and the engine picks a
/// face only among the faces it was given. With the italic file alone, every Inter text, upright included, drew
/// italic; so the regular face is registered with it, and each style finds its own face.
Future<void> loadDeferredFonts({AssetBundle? bundle}) async {
  final source = bundle ?? rootBundle;
  await (FontLoader('Inter')
        ..addFont(source.load(kInterRegularAsset))
        ..addFont(source.load(kInterItalicAsset)))
      .load();
}
