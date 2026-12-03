import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/time/zone.dart';
import '../../../data/db/database.dart';
import '../../../data/db/journal.dart';

enum TaskPriority {
  low('LOW'),
  normal('NORMAL'),
  high('HIGH');

  const TaskPriority(this.code);
  final String code;

  static TaskPriority of(String code) =>
      values.firstWhere((p) => p.code == code, orElse: () => normal);
}

/// Editable task fields. [due] is a naive wall value in the display zone;
/// [dueHasTime] false means only its date matters.
final class TaskDraft {
  TaskDraft({
    required this.title,
    this.notes,
    this.due,
    this.dueHasTime = false,
    this.priority = TaskPriority.normal,
    this.calendarId,
  });

  String title;
  String? notes;
  DateTime? due;
  bool dueHasTime;
  TaskPriority priority;
  String? calendarId;
}

/// Lightweight tasks (docs/PRODUCT_SPEC.md §5.6).
class TaskRepository {
  TaskRepository(this._db, {required this.clock, required this.display});

  final AppDatabase _db;
  final DateTime Function() clock;
  final ZoneConverter display;
  static const _uuid = Uuid();

  Stream<List<TaskRow>> watchTasks() =>
      (_db.select(_db.tasks)
            ..where((t) => t.deletedAt.isNull())
            ..orderBy([
              (t) =>
                  OrderingTerm(expression: t.dueAtUtc, nulls: NullsOrder.last),
              (t) => OrderingTerm(expression: t.createdAt),
            ]))
          .watch();

  /// Due wall value of [task] in the display zone (date-only tasks: the date).
  DateTime? dueWall(TaskRow task) {
    final due = task.dueAtUtc;
    if (due == null) return null;
    if (task.dueHasTime) return display.toWall(due.toUtc());
    // Date-only tasks are stored as noon of the date in their zone, so the
    // date survives zone changes of up to ±11 h.
    final wall = ZoneConverter.named(task.timezoneId).toWall(due.toUtc());
    return DateTime.utc(wall.year, wall.month, wall.day);
  }

  TaskDraft draftFor(TaskRow task) => TaskDraft(
    title: task.title,
    notes: task.notes,
    due: dueWall(task),
    dueHasTime: task.dueHasTime,
    priority: TaskPriority.of(task.priority),
    calendarId: task.calendarId,
  );

  Future<UndoAction> _mutate(Future<void> Function(Journal j) body) async {
    final journal = Journal(_db, clock().toUtc());
    await _db.transaction(() => body(journal));
    return journal.undo;
  }

  DateTime? _dueInstant(TaskDraft d) {
    final due = d.due;
    if (due == null) return null;
    return display.toInstant(
      d.dueHasTime ? due : DateTime.utc(due.year, due.month, due.day, 12),
    );
  }

  Future<UndoAction> create(TaskDraft d) => _mutate(
    (j) => j.putTask(
      TaskRow(
        id: _uuid.v4(),
        calendarId: d.calendarId,
        title: d.title.trim(),
        notes: _text(d.notes),
        dueAtUtc: _dueInstant(d),
        dueHasTime: d.due != null && d.dueHasTime,
        timezoneId: display.id,
        priority: d.priority.code,
        createdAt: j.now,
        updatedAt: j.now,
        version: 0,
        isDirty: true,
      ),
    ),
  );

  Future<UndoAction> update(TaskRow task, TaskDraft d) => _mutate(
    (j) => j.putTask(
      task.copyWith(
        title: d.title.trim(),
        notes: Value(_text(d.notes)),
        dueAtUtc: Value(_dueInstant(d)),
        dueHasTime: d.due != null && d.dueHasTime,
        timezoneId: display.id,
        priority: d.priority.code,
        calendarId: Value(d.calendarId),
        updatedAt: j.now,
        isDirty: true,
      ),
    ),
  );

  Future<UndoAction> setCompleted(TaskRow task, bool completed) => _mutate(
    (j) => j.putTask(
      task.copyWith(
        completedAt: Value(completed ? j.now : null),
        updatedAt: j.now,
        isDirty: true,
      ),
    ),
  );

  Future<UndoAction> delete(TaskRow task) => _mutate(
    (j) => j.putTask(
      task.copyWith(deletedAt: Value(j.now), updatedAt: j.now, isDirty: true),
    ),
  );

  static String? _text(String? v) =>
      v == null || v.trim().isEmpty ? null : v.trim();
}
