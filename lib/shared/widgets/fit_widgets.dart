import 'package:flutter/material.dart';

/// Small helpers that keep text readable on narrow phones and at large text sizes.
/// Checked on every screen by test/small_phone_fit_test.dart.

/// One line of text that gets smaller when there is no room, instead of ending in "...".
/// For short labels that must stay on one line (app bar titles, field labels, chart labels).
class ShrinkToFit extends StatelessWidget {
  const ShrinkToFit({super.key, required this.child, this.alignment = AlignmentDirectional.centerStart});

  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: child);
}

/// Equal-width widgets next to each other, or under each other when one would get less than
/// [minWidth] (which grows with the person's text size).
class SideBySide extends StatelessWidget {
  const SideBySide({
    super.key,
    required this.children,
    required this.minWidth,
    this.gap = 10,
    this.stackGap,
    this.sameHeight = false,
  });

  final List<Widget> children;
  final double minWidth;
  final double gap;
  final double? stackGap;

  /// Makes the widgets in the row as tall as the tallest one (for cards).
  final bool sameHeight;

  @override
  Widget build(BuildContext context) {
    final needed = MediaQuery.textScalerOf(context).scale(minWidth);
    return LayoutBuilder(
      builder: (context, box) {
        final each = (box.maxWidth - gap * (children.length - 1)) / children.length;
        if (each < needed) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, child) in children.indexed) ...[if (i > 0) SizedBox(height: stackGap ?? gap), child],
            ],
          );
        }
        final row = Row(
          crossAxisAlignment: sameHeight ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
          children: [
            for (final (i, child) in children.indexed) ...[if (i > 0) SizedBox(width: gap), Expanded(child: child)],
          ],
        );
        return sameHeight ? IntrinsicHeight(child: row) : row;
      },
    );
  }
}

/// Text with a button at the end, or the button under the text when the text would get less
/// than [minWidth] (which grows with the person's text size).
class TextWithAction extends StatelessWidget {
  const TextWithAction({
    super.key,
    required this.text,
    required this.action,
    this.leading,
    this.actionWidth = 110,
    this.minWidth = 150,
    this.gap = 10,
  });

  final Widget? leading;
  final Widget text;
  final Widget action;

  /// About how wide [action] is at the normal text size.
  final double actionWidth;
  final double minWidth;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final needed = MediaQuery.textScalerOf(context).scale(minWidth + actionWidth);
    return LayoutBuilder(
      builder: (context, box) {
        final stacked = box.maxWidth < needed;
        final row = Row(
          children: [
            if (leading != null) ...[leading!, SizedBox(width: gap)],
            Expanded(child: text),
            if (!stacked) ...[SizedBox(width: gap), action],
          ],
        );
        if (!stacked) return row;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [row, const SizedBox(height: 8), action],
        );
      },
    );
  }
}
