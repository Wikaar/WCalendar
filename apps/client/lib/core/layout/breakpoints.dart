/// Responsive breakpoints from docs/UX_SPEC.md §5.
enum LayoutSize {
  /// < 600 px: mobile navigation, day timeline.
  compact,

  /// 600–1023 px: tablet layout, navigation rail.
  medium,

  /// ≥ 1024 px: sidebar + main calendar.
  wide;

  static LayoutSize of(double width) => width < 600
      ? compact
      : width < 1024
      ? medium
      : wide;
}

/// The optional right rail (mini month + agenda) needs extra room beyond the
/// wide breakpoint so the main timeline keeps a usable width.
const double rightRailMinWidth = 1280;
const double rightRailWidth = 300;
