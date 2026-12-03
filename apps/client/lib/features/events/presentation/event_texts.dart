import '../../../l10n/generated/app_localizations.dart';
import '../../calendar/presentation/calendar_format.dart';
import '../domain/event_draft.dart';
import '../domain/recurrence.dart';

/// Reminder choices offered in the editor, in minutes before the start.
const reminderOptions = [0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080];

/// "В момент начала", "За 15 мин", "За 2 ч", "За 1 дн.", "За 1 нед.".
String reminderLabel(AppLocalizations l10n, int minutes) {
  if (minutes == 0) return l10n.reminderAtStart;
  if (minutes % 10080 == 0) return l10n.reminderWeeks(minutes ~/ 10080);
  if (minutes % 1440 == 0) return l10n.reminderDays(minutes ~/ 1440);
  if (minutes % 60 == 0) return l10n.reminderHours(minutes ~/ 60);
  return l10n.reminderMinutes(minutes);
}

extension DraftErrorText on DraftError {
  String message(AppLocalizations l10n) => switch (this) {
    DraftError.titleRequired => l10n.errorTitleRequired,
    DraftError.endBeforeStart => l10n.errorEndBeforeStart,
    DraftError.invalidUrl => l10n.errorInvalidUrl,
    DraftError.untilBeforeStart => l10n.errorUntilBeforeStart,
  };
}

extension EventStatusText on EventStatus {
  String label(AppLocalizations l10n) => switch (this) {
    EventStatus.confirmed => l10n.statusConfirmed,
    EventStatus.tentative => l10n.statusTentative,
    EventStatus.cancelled => l10n.statusCancelled,
  };
}

extension FrequencyText on Frequency {
  /// "Каждый день" etc. (interval 1).
  String everyLabel(AppLocalizations l10n) => switch (this) {
    Frequency.daily => l10n.repeatEveryDay,
    Frequency.weekly => l10n.repeatEveryWeek,
    Frequency.monthly => l10n.repeatEveryMonth,
    Frequency.yearly => l10n.repeatEveryYear,
  };
}

/// "Каждые 2 недели: пн, ср; до 31 декабря 2026".
String recurrenceSummary(
  AppLocalizations l10n,
  CalendarFormat format,
  RecurrenceRule rule,
) {
  final every = rule.interval == 1
      ? rule.frequency.everyLabel(l10n)
      : switch (rule.frequency) {
          Frequency.daily => l10n.repeatDaily(rule.interval),
          Frequency.weekly => l10n.repeatWeekly(rule.interval),
          Frequency.monthly => l10n.repeatMonthly(rule.interval),
          Frequency.yearly => l10n.repeatYearly(rule.interval),
        };
  final parts = <String>[every];
  if (rule.frequency == Frequency.weekly && rule.weekdays.isNotEmpty) {
    final names = format.weekdayShort();
    parts.add(
      (rule.weekdays.toList()..sort()).map((d) => names[d - 1]).join(', '),
    );
  }
  var text = parts.join(': ');
  if (rule.count != null) {
    text = '$text; ${l10n.repeatTimes(rule.count!)}';
  } else if (rule.until != null) {
    text = '$text; ${l10n.repeatUntil(format.longDate(rule.until!))}';
  }
  return text;
}
