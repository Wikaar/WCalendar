import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:wcalendar/features/events/domain/occurrence.dart';
import 'package:wcalendar/features/home_widgets/home_widgets.dart';

import '../events/test_rows.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  EventOccurrence occ(String title, DateTime start, DateTime end) =>
      EventOccurrence(
        event: timedEvent(
          title,
          start.toUtc(),
          end.toUtc(),
        ).copyWith(title: title),
        start: start,
        end: end,
        look: const EventLook(color: Color(0xFF20A66A)),
      );

  test('agenda groups by day and the month grid counts events', () {
    final data = buildWidgetData(
      today: DateTime(2026, 12, 3, 10),
      weekStart: DateTime.monday,
      allDayLabel: 'Весь день',
      occurrences: [
        occ('Врач', DateTime(2026, 12, 3, 9), DateTime(2026, 12, 3, 10)),
        occ('Ужин', DateTime(2026, 12, 3, 19), DateTime(2026, 12, 3, 21)),
        occ('Поезд', DateTime(2026, 12, 5, 22), DateTime(2026, 12, 6, 6)),
        occ('Давно', DateTime(2026, 11, 1, 9), DateTime(2026, 11, 1, 10)),
      ],
    );
    final agenda = data['agenda']! as List<Map<String, Object?>>;
    expect(
      [for (final a in agenda) a['text'] ?? '${a['time']} ${a['title']}'],
      [
        'Четверг, 3 декабря',
        '09:00 Врач',
        '19:00 Ужин',
        'Суббота, 5 декабря',
        '22:00 Поезд',
        'Воскресенье, 6 декабря',
        '…06:00 Поезд',
      ],
    );
    expect(agenda[1]['color'], '#20A66A');

    final cells = data['cells']! as List<Map<String, Object?>>;
    expect(cells, hasLength(42));
    expect(cells.first['date'], '2026-11-30'); // Monday
    final dec3 = cells.firstWhere((c) => c['date'] == '2026-12-03');
    expect(dec3['count'], 2);
    expect(dec3['inMonth'], isTrue);
    expect(cells.first['inMonth'], isFalse);
    expect(data['monthTitle'], 'Декабрь 2026');
    expect((data['weekdays']! as List).first, 'пн');
  });
}
