import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_shell.dart';
import '../text_highlights.dart';
import 'syntax_highlighter.dart';

class CodeBlock extends StatefulWidget {
  final String code;
  final String? language;

  /// The ranges of [code] that chat search highlights.
  final TextHighlights highlights;

  const CodeBlock({super.key, required this.code, this.language, this.highlights = TextHighlights.none});

  @override
  State<CodeBlock> createState() => _CodeBlockState();
}

/// How long the "copied" feedback stays on the copy button.
const _copiedFeedbackDuration = Duration(seconds: 2);

class _CodeBlockState extends State<CodeBlock> {
  bool _copied = false;
  String? _cachedCode;
  String? _cachedLang;
  FrameTokens? _cachedTokens;
  TextHighlights? _cachedHighlights;
  TextSpan? _cachedSpans;

  void _copyToClipboard() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (mounted) {
      setState(() => _copied = true);
      unawaited(
        Future<void>.delayed(_copiedFeedbackDuration, () {
          if (mounted) setState(() => _copied = false);
        }),
      );
    }
  }

  TextSpan _getSpans(String code, String lang, FrameTokens tokens) {
    if (_cachedSpans != null &&
        _cachedCode == code &&
        _cachedLang == lang &&
        identical(_cachedTokens, tokens) &&
        _cachedHighlights == widget.highlights) {
      return _cachedSpans!;
    }
    _cachedCode = code;
    _cachedLang = lang;
    _cachedTokens = tokens;
    _cachedHighlights = widget.highlights;
    _cachedSpans = markTextSpan(SyntaxHighlighter.highlight(code, lang, tokens), widget.highlights, tokens);
    return _cachedSpans!;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final hasScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() != null ||
        context.findAncestorWidgetOfExactType<ProviderScope>() != null;
    if (hasScope) {
      return Consumer(
        builder: (context, ref, _) {
          final strings = ref.watch(appStringsProvider);
          return _buildContent(context, tokens, strings);
        },
      );
    }
    return _buildContent(context, tokens, const AppStrings(AppLanguage.defaultLanguage));
  }

  Widget _buildContent(BuildContext context, FrameTokens tokens, AppStrings strings) {
    final lang = widget.language?.trim().toLowerCase() ?? 'text';

    return RepaintBoundary(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: Border.all(color: tokens.border, width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header: Language badge + Copy button
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: tokens.surfaceElevated,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(tokens.radiusSm),
                  topRight: Radius.circular(tokens.radiusSm),
                ),
                border: Border(bottom: BorderSide(color: tokens.border, width: 1)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    lang.toUpperCase(),
                    style: FrameText.of(context).caption.copyWith(
                      color: tokens.textMuted,
                      fontFamily: tokens.monoFontFamily,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  InkWell(
                    onTap: _copyToClipboard,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _copied ? FrameIcons.check.regular : FrameIcons.copy.regular,
                            size: 12,
                            color: _copied ? tokens.success : tokens.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _copied ? strings.copiedAction : strings.copyAction,
                            style: FrameText.of(context).caption.copyWith(
                              color: _copied ? tokens.textPrimary : tokens.textSecondary,
                              fontFamily: tokens.monoFontFamily,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Code text area with horizontal scrolling
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(12),
              child: SelectableText.rich(_getSpans(widget.code, lang, tokens), style: FrameText.of(context).monoBody),
            ),
          ],
        ),
      ),
    );
  }
}
