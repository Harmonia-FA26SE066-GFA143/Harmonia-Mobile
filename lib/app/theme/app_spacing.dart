import 'package:flutter/widgets.dart';

abstract final class AppSpacing {
  static const double pageGutter = 16;
  static const double itemGap = 12;
  static const double sectionGap = 16;
  static const double pageBottom = 24;

  static const pageInsets = EdgeInsets.fromLTRB(
    pageGutter,
    itemGap,
    pageGutter,
    pageBottom,
  );
}
