import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// A text span with a background, such as inline code or a file path, that
/// [SpanBackdrop] paints behind the paragraph instead of with the glyphs.
///
/// A paragraph paints the selection highlight first and its text after it, so
/// a `TextStyle.backgroundColor` covered the highlight and a selected path or
/// code span looked unselected (#280). Painted beneath the paragraph, the
/// background stays under the highlight.
class BackdropTextSpan extends TextSpan {
  const BackdropTextSpan({required String super.text, required this.backdrop, super.style, super.recognizer});

  /// The background colour of the span's text.
  final Color backdrop;
}

/// Paints the background of every [BackdropTextSpan] in [child], a [Text.rich],
/// beneath the paragraph and so beneath its selection highlight.
class SpanBackdrop extends SingleChildRenderObjectWidget {
  const SpanBackdrop({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSpanBackdrop();
}

class _RenderSpanBackdrop extends RenderProxyBox {
  @override
  void paint(PaintingContext context, Offset offset) {
    final paragraph = _paragraph();
    if (paragraph != null) _paintBackdrops(context.canvas, paragraph, offset);
    super.paint(context, offset);
  }

  /// The paragraph below the single-child render objects [Text] wraps it in.
  /// They do not move it, so it shares this box's origin.
  RenderParagraph? _paragraph() {
    RenderObject? node = child;
    while (node is RenderObjectWithChildMixin<RenderBox> && node is! RenderParagraph) {
      node = node.child;
    }
    return node is RenderParagraph ? node : null;
  }

  static void _paintBackdrops(Canvas canvas, RenderParagraph paragraph, Offset offset) {
    var position = 0;
    paragraph.text.visitChildren((span) {
      if (span is TextSpan) {
        final length = span.text?.length ?? 0;
        if (span is BackdropTextSpan && length > 0) {
          final paint = Paint()..color = span.backdrop;
          final range = TextSelection(baseOffset: position, extentOffset: position + length);
          for (final box in paragraph.getBoxesForSelection(range)) {
            canvas.drawRect(box.toRect().shift(offset), paint);
          }
        }
        position += length;
      } else if (span is PlaceholderSpan) {
        // A widget span takes one character of the paragraph's text.
        position += 1;
      }
      return true;
    });
  }
}
