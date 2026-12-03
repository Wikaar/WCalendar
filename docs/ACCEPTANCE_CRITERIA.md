# WCalendar — Acceptance Criteria

## Calendar UX
- [ ] Day view displays a 24-hour timeline with configurable visible hours.
- [ ] Events are placed at correct vertical positions and durations.
- [ ] Events of different categories display their configured colors.
- [ ] Overlapping events remain selectable and readable.
- [ ] Current-time indicator is correct for the active timezone.
- [ ] Week, month, and year navigation work on all supported platforms.
- [ ] Mobile week view does not compress seven columns below readable width.

## Event behavior
- [ ] Create event from toolbar and empty time slot.
- [ ] Edit title, time, category, calendar, reminders, recurrence, location, description.
- [ ] Drag and resize events with snapping.
- [ ] Validate end after start.
- [ ] Delete a single recurring instance, this-and-following, or the whole series with correct scope.
- [ ] Duplicate event.
- [ ] All-day events render at top of day and do not shift with DST.

## Account and sharing
- [ ] Register/login/logout/reset password.
- [ ] Email verification flow works with configured SMTP.
- [ ] Viewer cannot mutate shared calendar.
- [ ] Editor can mutate events but cannot manage owner-level settings.
- [ ] Owner can invite, revoke, change roles, and remove members.
- [ ] Unauthorized requests are rejected by backend even if client UI is bypassed.

## Sync and offline
- [ ] Create/edit/delete offline and restart app; local changes remain.
- [ ] Reconnect; queued mutations sync exactly once.
- [ ] Changes from another device appear without manual full refresh.
- [ ] Simultaneous conflicting edits produce a resolvable conflict, not silent overwrite.
- [ ] Repeated retry of same mutation does not create duplicates.
- [ ] A change made by one member of a shared calendar reaches every other member's device.
- [ ] A newly added member receives the calendar's existing events; a removed member's device purges them.
- [ ] Category edits sync between devices and use version conflict detection.

## Import/export
- [ ] Valid ICS imports with preview and summary.
- [ ] Invalid ICS rows are reported without aborting all valid rows.
- [ ] Exported ICS can be imported by a standard calendar app.
- [ ] Google import uses OAuth and clearly states it is a one-time import in MVP.
- [ ] Duplicate import detection works.

## Android widgets
- [ ] Agenda widget shows upcoming events from selected calendars.
- [ ] Month widget opens selected date.
- [ ] Widget refreshes after local edit and sync.
- [ ] Widget respects dark/light/system theme.

## Quality
- [ ] No plaintext passwords/tokens in logs or storage.
- [ ] Production endpoints require HTTPS.
- [ ] DST boundary tests pass for Europe/Berlin and UTC.
- [ ] Keyboard and screen reader basics are supported.
- [ ] No critical errors in release build; automated tests cover domain logic and API permissions.
