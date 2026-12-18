// The transcript thumb follows the scroll position in pixels, independent of messages and pins. Lazy rows revise
// their estimated extents as they are measured: the thumb absorbs those revisions without jumping, reversing, or
// missing either end, and a drag maps the track onto the whole content from wherever the thumb was grabbed.
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/features/transcript/transcript_scrollbar.dart';

const _frame = Duration(milliseconds: 16);

/// A frame clock shared by scroll updates and settling, as the frame timestamps are in the app.
var _clock = Duration.zero;

Duration _next() => _clock += _frame;

TranscriptThumb _thumb({double pixels = 0, double min = -4000, double max = 0}) {
  _clock = Duration.zero;
  return TranscriptThumb()
    ..apply(pixels: pixels, min: min, max: max, viewport: 800, at: _clock)
    ..resume(_clock);
}

void _settle(TranscriptThumb thumb, {int frames = 60}) {
  for (var i = 0; i < frames; i++) {
    thumb.settle(_next());
  }
}

void main() {
  test('with stable extents the thumb is the pixel fraction, exactly', () {
    final thumb = _thumb(pixels: -4000);
    expect(thumb.fraction, 0);
    for (final pixels in [-3000.0, -1000.0, -2500.0, 0.0]) {
      thumb.apply(pixels: pixels, min: -4000, max: 0, viewport: 800);
      expect(thumb.fraction, closeTo((pixels + 4000) / 4000, 1e-9));
      expect(thumb.settling, isFalse);
    }
    expect(thumb.length(800), closeTo(800 * 800 / 4800, 1e-9));
  });

  test('rows measured taller above the view never push the thumb down while scrolling up', () {
    final thumb = _thumb(pixels: -1000);
    var min = -4000.0;
    var pixels = -1000.0;
    var previous = thumb.fraction;
    for (var i = 0; i < 40; i++) {
      pixels -= 70;
      // Every other row turns out 400 px taller than its estimate.
      if (i.isEven) min -= 400;
      // The row is measured in the same frame the content scrolls.
      thumb.apply(pixels: pixels, min: min, max: 0, viewport: 800, at: _next());
      thumb.settle(_clock);
      expect(thumb.fraction, lessThanOrEqualTo(previous + 1e-9), reason: 'step $i');
      previous = thumb.fraction;
    }
    thumb.apply(pixels: min, min: min, max: 0, viewport: 800);
    expect(thumb.fraction, 0, reason: 'the top of the content is the top of the track');
  });

  test('rows measured shorter below the view never pull the thumb up while scrolling down', () {
    final thumb = _thumb(pixels: -3800);
    var max = 0.0;
    var pixels = -3800.0;
    var previous = thumb.fraction;
    for (var i = 0; i < 40; i++) {
      pixels += 60;
      if (i.isEven) max -= 30;
      thumb.apply(pixels: pixels, min: -4000, max: max, viewport: 800, at: _next());
      thumb.settle(_clock);
      expect(thumb.fraction, greaterThanOrEqualTo(previous - 1e-9), reason: 'step $i');
      previous = thumb.fraction;
    }
    thumb.apply(pixels: max, min: -4000, max: max, viewport: 800);
    expect(thumb.fraction, 1, reason: 'the bottom of the content is the bottom of the track');
  });

  test('a page prepended at rest eases the thumb into its new place without a jump', () {
    final thumb = _thumb(pixels: -3500);
    final before = thumb.fraction;
    final length = thumb.length(800);
    thumb.apply(pixels: -3500, min: -8000, max: 0, viewport: 800, scrolled: false, at: _clock);
    expect(thumb.fraction, before, reason: 'no jump on the frame the page lands');
    expect(thumb.length(800), length);
    var fraction = thumb.fraction;
    for (var i = 0; i < 40; i++) {
      thumb.settle(_next());
      expect(thumb.fraction, greaterThanOrEqualTo(fraction));
      expect(thumb.fraction - fraction, lessThanOrEqualTo(0.2 * (4500 / 8000 - before)));
      fraction = thumb.fraction;
    }
    expect(thumb.fraction, closeTo(4500 / 8000, 1e-3));
    expect(thumb.length(800), lessThan(length));
    _settle(thumb, frames: 120);
    expect(thumb.settling, isFalse, reason: 'the length follows more slowly, and also settles');
  });

  test('reduced motion settles at once', () {
    final thumb = _thumb(pixels: -3500)..apply(pixels: -3500, min: -8000, max: 0, viewport: 800, scrolled: false);
    thumb.settle(_next(), reduced: true);
    expect(thumb.fraction, closeTo(4500 / 8000, 1e-9));
    expect(thumb.settling, isFalse);
  });

  test('a held thumb stays under the pointer while extents change, then settles', () {
    final thumb = _thumb(pixels: -2000)..hold(0.25);
    thumb.apply(pixels: -3000, min: -9000, max: 0, viewport: 800, at: _next());
    _settle(thumb);
    expect(thumb.fraction, 0.25);
    thumb.release();
    _settle(thumb);
    expect(thumb.fraction, closeTo(6000 / 9000, 1e-3));
  });

  test('the drag mapping keeps the grab point and reaches both ends', () {
    double at(double fraction) =>
        thumbDragPixels(fraction: fraction, startFraction: 0.3, startPixels: -1000, min: -4000, max: 0);
    expect(at(0.3), -1000, reason: 'grabbing does not move the content');
    expect(at(0), -4000);
    expect(at(1), 0);
    expect(at(0.15), -2500);
    var previous = at(0);
    for (var i = 1; i <= 100; i++) {
      final pixels = at(i / 100);
      expect(pixels, greaterThan(previous));
      previous = pixels;
    }
    expect(thumbDragPixels(fraction: 0, startFraction: 0, startPixels: -4000, min: -4000, max: 0), -4000);
    expect(thumbDragPixels(fraction: 1, startFraction: 1, startPixels: 0, min: -4000, max: 0), 0);
  });

  test('a layout correction of the pixels is not a scroll: the thumb stays and settles', () {
    final thumb = _thumb(pixels: -2000);
    thumb.apply(pixels: -1500, min: -4500, max: 500, viewport: 800, scrolled: false, at: _clock);
    expect(thumb.fraction, 0.5);
    _settle(thumb);
    expect(thumb.fraction, closeTo(3000 / 5000, 1e-3));
  });

  test('once scrolling stops, a revision against the last direction settles too', () {
    final thumb = _thumb(pixels: -2000);
    thumb.apply(pixels: -2100, min: -4000, max: 0, viewport: 800, at: _next());
    thumb.apply(pixels: -2100, min: -4800, max: 0, viewport: 800, scrolled: false, at: _clock);
    final held = thumb.fraction;
    thumb.settle(_next());
    expect(thumb.fraction, held, reason: 'still within the gesture');
    _settle(thumb);
    expect(thumb.fraction, closeTo(2700 / 4800, 1e-3));
  });

  test('content that fits has no thumb', () {
    final thumb = _thumb(min: 0, max: 0);
    expect(thumb.visible, isFalse);
    expect(thumb.length(800), 0);
  });
}
