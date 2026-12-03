/// An interval on a day column, in minutes from the start of the day.
final class TimelineSpan<T> {
  const TimelineSpan({
    required this.value,
    required this.id,
    required this.start,
    required this.end,
  });

  final T value;
  final String id;
  final int start;
  final int end;
}

/// A span with its horizontal slot: [column] of [columns] in its overlap
/// group.
final class PlacedSpan<T> {
  const PlacedSpan(this.span, this.column, this.columns);

  final TimelineSpan<T> span;
  final int column;
  final int columns;
}

/// Places overlapping spans side by side (docs/UX_SPEC.md §4): spans that
/// overlap directly or through a chain form a group; every span takes the
/// first free column of its group and all spans of a group share the group's
/// column count. Ordering by start, longer first, then id keeps columns
/// stable between rebuilds. Callers pass the *visual* end (start + minimum
/// block height) so short events that would overlap on screen get columns.
List<PlacedSpan<T>> layoutOverlaps<T>(Iterable<TimelineSpan<T>> spans) {
  final sorted = spans.toList()
    ..sort((a, b) {
      final s = a.start.compareTo(b.start);
      if (s != 0) return s;
      final e = b.end.compareTo(a.end);
      if (e != 0) return e;
      return a.id.compareTo(b.id);
    });

  final result = <PlacedSpan<T>>[];
  final group = <(TimelineSpan<T>, int)>[];
  final columnEnds = <int>[];
  var groupEnd = -1;

  void flush() {
    for (final (span, column) in group) {
      result.add(PlacedSpan(span, column, columnEnds.length));
    }
    group.clear();
    columnEnds.clear();
  }

  for (final span in sorted) {
    if (group.isNotEmpty && span.start >= groupEnd) flush();
    var column = columnEnds.indexWhere((end) => end <= span.start);
    if (column < 0) {
      column = columnEnds.length;
      columnEnds.add(span.end);
    } else {
      columnEnds[column] = span.end;
    }
    group.add((span, column));
    groupEnd = group.length == 1
        ? span.end
        : (span.end > groupEnd ? span.end : groupEnd);
  }
  flush();
  return result;
}

/// Rounds the minute of day of [wall] to the nearest multiple of [step].
DateTime snapWall(DateTime wall, int step) {
  final dayStart = DateTime.utc(wall.year, wall.month, wall.day);
  final minutes = wall.difference(dayStart).inMinutes;
  final snapped = ((minutes / step).round() * step);
  return dayStart.add(Duration(minutes: snapped));
}
