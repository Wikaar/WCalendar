import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/time/clock.dart';
import '../core/time/zone.dart';
import '../features/calendars/data/calendar_repository.dart';
import '../features/events/data/event_repository.dart';
import '../features/events/domain/occurrence.dart';
import '../features/tasks/data/task_repository.dart';
import 'db/database.dart';

/// The local database. Overridden in `main()` (file/IndexedDB) and in tests
/// (in memory).
final databaseProvider = Provider<AppDatabase>(
  (ref) => throw StateError('databaseProvider must be overridden'),
);

final eventRepositoryProvider = Provider<EventRepository>(
  (ref) => EventRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
    display: ref.watch(displayZoneProvider),
  ),
);

final calendarRepositoryProvider = Provider<CalendarRepository>(
  (ref) => CalendarRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
  ),
);

final taskRepositoryProvider = Provider<TaskRepository>(
  (ref) => TaskRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
    display: ref.watch(displayZoneProvider),
  ),
);

final calendarsProvider = StreamProvider<List<CalendarRow>>(
  (ref) => ref.watch(calendarRepositoryProvider).watchCalendars(),
);

final categoriesProvider = StreamProvider<List<CategoryRow>>(
  (ref) => ref.watch(calendarRepositoryProvider).watchCategories(),
);

final tasksProvider = StreamProvider<List<TaskRow>>(
  (ref) => ref.watch(taskRepositoryProvider).watchTasks(),
);

/// Occurrences in the naive date range `[from, to)` of the display zone.
final occurrencesProvider =
    StreamProvider.family<List<EventOccurrence>, (DateTime, DateTime)>(
      (ref, range) =>
          ref.watch(eventRepositoryProvider).watchRange(range.$1, range.$2),
    );
