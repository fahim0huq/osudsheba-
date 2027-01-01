// Finds text a person could not read on a small screen: cut off, squeezed into a box that is
// too short, running out of its box, or lying under something else.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads real letter shapes. Widget tests otherwise draw every letter as a square, which is
/// much wider than on a phone and hides what really fits. test/fonts has the app's own font
/// (Noto Sans, here only its Latin letters) and Noto Sans Bengali, which Android uses for Bangla.
Future<void> loadPhoneFonts() async {
  final root =
      Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final sdk = '$root/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final p in paths) {
      loader.addFont(Future.value(ByteData.sublistView(File(p).readAsBytesSync())));
    }
    await loader.load();
  }

  await load('NotoSans', ['test/fonts/NotoSans-Regular.ttf', 'test/fonts/NotoSans-Bold.ttf']);
  await load('MaterialIcons', ['$sdk/MaterialIcons-Regular.otf']);
  await load('NotoSansBengali', ['test/fonts/NotoSansBengali-Regular.ttf', 'test/fonts/NotoSansBengali-Bold.ttf']);
}

/// [theme] with the fonts from [loadPhoneFonts] everywhere, including the styles that name no
/// font (on a phone those use the system font).
ThemeData withPhoneFonts(ThemeData theme) {
  const family = 'NotoSans';
  const fallback = ['NotoSansBengali'];
  TextStyle f(TextStyle? s) => (s ?? const TextStyle()).copyWith(fontFamily: family, fontFamilyFallback: fallback);
  ButtonStyle b(ButtonStyle? s) =>
      (s ?? const ButtonStyle()).copyWith(textStyle: WidgetStatePropertyAll(f(s?.textStyle?.resolve({}))));
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: family, fontFamilyFallback: fallback),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: family, fontFamilyFallback: fallback),
    appBarTheme: theme.appBarTheme.copyWith(titleTextStyle: f(theme.appBarTheme.titleTextStyle)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: b(theme.elevatedButtonTheme.style)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: b(theme.outlinedButtonTheme.style)),
    textButtonTheme: TextButtonThemeData(style: b(theme.textButtonTheme.style)),
    snackBarTheme: theme.snackBarTheme.copyWith(contentTextStyle: f(theme.snackBarTheme.contentTextStyle)),
    inputDecorationTheme: theme.inputDecorationTheme.copyWith(
      labelStyle: f(theme.inputDecorationTheme.labelStyle),
      errorStyle: f(theme.inputDecorationTheme.errorStyle),
      hintStyle: f(theme.inputDecorationTheme.hintStyle),
    ),
  );
}

/// The text now on screen: [problems] that stay whatever the person does, and which texts lie
/// (partly) under something else or are [clear]. Text in a scrolling page passes under a
/// floating button on the way; it is only a problem if it can never be scrolled clear of it.
typedef ScreenText = ({Set<String> problems, Set<String> covered, Set<String> clear});

/// [brokenWords]: also report words too long for their line, which split in the middle.
ScreenText readScreen(WidgetTester tester, {bool brokenWords = true}) {
  final screen = Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  final problems = <String>{}, covered = <String>{}, clear = <String>{};
  final shown = <({String text, Rect rect, RenderParagraph p})>[];

  for (final element in find.byType(RichText).evaluate()) {
    final p = element.renderObject;
    if (p is! RenderParagraph || !p.hasSize || !p.attached) continue;
    if (ModalRoute.of(element)?.isCurrent == false) continue; // the page behind an open sheet
    final text = p.text.toPlainText(includePlaceholders: false).trim();
    if (text.isEmpty || _isIcon(p.text) || _isInvisible(p)) continue;
    final label = '"${text.length > 60 ? '${text.substring(0, 60)}…' : text}"';
    final rect = MatrixUtils.transformRect(p.getTransformTo(null), Offset.zero & p.size);

    // Shrinking a label to fit is fine, as long as it can still be read.
    final size = (p.text.style?.fontSize ?? 14) * p.textScaler.scale(1) * rect.width / p.size.width;
    if (size < 10) problems.add('shrunk to a ${size.toStringAsFixed(1)}px letter: $label');
    if (p.didExceedMaxLines) problems.add('cut off with "…": $label');
    if (p.getMinIntrinsicHeight(p.size.width) > p.size.height + 1 && !p.didExceedMaxLines) {
      problems.add(
        'squeezed (${p.size.height.round()} of ${p.getMinIntrinsicHeight(p.size.width).round()}px high): $label',
      );
    }
    if (brokenWords &&
        p.softWrap &&
        !p.didExceedMaxLines &&
        p.getMinIntrinsicWidth(double.infinity) > p.size.width + 1) {
      problems.add('word broken across lines: $label');
    }
    _checkBoxes(p, rect, screen, label, problems);
    // (A text field's hint and label let touches through to the field, so skip those.)
    final inField = element.findAncestorWidgetOfExactType<InputDecorator>() != null;
    if (rect.overlaps(screen) && !inField) shown.add((text: label, rect: rect, p: p));
  }

  // Anything drawn over the text (a button, a bar, another text)?
  for (final s in shown) {
    final visible = s.rect.intersect(screen).intersect(_clip(s.p) ?? screen);
    if (visible.width < 4 || visible.height < 4) continue;
    var hidden = false;
    for (final at in [
      visible.center,
      visible.centerLeft + const Offset(2, 0),
      visible.centerRight - const Offset(2, 0),
    ]) {
      final result = HitTestResult();
      tester.binding.hitTestInView(result, at, tester.view.viewId);
      final path = result.path.map((e) => e.target).toList();
      if (path.contains(s.p)) continue;
      // The first thing hit: is it an ancestor (text that simply ignores touches) or a cover?
      final top = path.whereType<RenderObject>().firstOrNull;
      if (top == null || _isAncestor(top, s.p)) continue;
      if (_isAncestor(s.p, top)) continue;
      hidden = true;
      break;
    }
    (hidden ? covered : clear).add(s.text);
  }
  return (problems: problems, covered: covered, clear: clear);
}

bool _isIcon(InlineSpan span) {
  var icon = false;
  span.visitChildren((s) {
    if (s.style?.fontFamily == 'MaterialIcons') icon = true;
    return !icon;
  });
  return icon;
}

/// Faded out completely (e.g. the other half of a cross-fade).
bool _isInvisible(RenderObject o) {
  for (RenderObject? a = o; a != null; a = a.parent) {
    if (a is RenderAnimatedOpacity && a.opacity.value == 0) return true;
    if (a is RenderOpacity && a.opacity == 0) return true;
  }
  return false;
}

bool _isAncestor(RenderObject a, RenderObject child) {
  for (RenderObject? o = child; o != null; o = o.parent) {
    if (o == a) return true;
  }
  return false;
}

/// What is left visible of [o] after every clipping ancestor, in screen coordinates.
Rect? _clip(RenderObject o) {
  Rect? clip;
  RenderObject child = o;
  for (RenderObject? a = o.parent; a != null; a = a.parent) {
    final c = a.describeApproximatePaintClip(child);
    if (c != null) {
      final r = MatrixUtils.transformRect(a.getTransformTo(null), c);
      clip = clip == null ? r : clip.intersect(r);
    }
    child = a;
  }
  return clip;
}

/// Text that runs out of the coloured or outlined box it sits in, or off the screen sideways.
void _checkBoxes(RenderParagraph p, Rect rect, Rect screen, String label, Set<String> problems) {
  var scrollsV = false, scrollsH = false;
  for (RenderObject? a = p.parent; a != null; a = a.parent) {
    if (a is RenderAbstractViewport) {
      final axis = a is RenderViewportBase ? a.axis : ((a as dynamic).axis as Axis);
      if (axis == Axis.vertical) scrollsV = true;
      if (axis == Axis.horizontal) scrollsH = true;
    }
    final isBox =
        a is RenderDecoratedBox || a is RenderPhysicalShape || a is RenderPhysicalModel || a is RenderClipRRect;
    if (!isBox || scrollsV || scrollsH) continue;
    final box = MatrixUtils.transformRect(a.getTransformTo(null), Offset.zero & (a as RenderBox).size);
    if (rect.left < box.left - 1 ||
        rect.right > box.right + 1 ||
        rect.top < box.top - 1 ||
        rect.bottom > box.bottom + 1) {
      problems.add('runs out of its box: $label');
      return;
    }
  }
  if (!scrollsH && (rect.left < -1 || rect.right > screen.right + 1)) problems.add('runs off the side: $label');
  if (!scrollsV && (rect.bottom > screen.bottom + 1)) problems.add('below the screen, cannot scroll: $label');
}

/// Saves what is on screen as a PNG (to look at by eye).
Future<void> saveScreenshot(WidgetTester tester, String path, {double pixelRatio = 1}) async {
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  final size = tester.view.physicalSize;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & size, pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}
