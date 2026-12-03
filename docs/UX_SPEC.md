# WCalendar — UX and Screen Specification

## 1. Visual direction

Dark Pro: deep navy/graphite surfaces, restrained blue and violet accents, clear typography, and vivid category colors. The interface should feel calm and information-dense rather than gaming/neon-heavy. Use glow only for focus/active states, never behind every card.

## 2. Navigation

### Desktop / Web
- Left sidebar: brand, Create button, Today, Calendar, Tasks, Reminders, Shared calendars, calendar list.
- Main area: date toolbar + view selector + timeline/grid.
- Optional right rail: mini month calendar and agenda for selected day.
- Top-right: search, notifications, profile/settings.

### Android
- Top app bar: current month/date, search, profile/menu.
- Compact date strip or mini calendar.
- Main content: scrollable hourly timeline.
- Floating action button for new event.
- Bottom navigation: Day, Week, Month, Tasks, More.
- Avoid shrinking the timeline to fit desktop-like sidebars.

## 3. Screens

### S01 — Day
- 24-hour vertical time ruler.
- Default visible range 06:00–23:00, with scroll access to all 24 hours.
- 60-minute labels and 15/30-minute grid lines according to preference (default 30); drag/resize snap is a separate setting (default 15).
- Event blocks positioned proportionally to start/end time.
- Current time line with time label.
- Overlapping events split into columns.
- Selecting blank slot starts event creation with date/time prefilled.

### S02 — Week
- Seven day columns, synchronized vertical scroll.
- Current day highlighted subtly.
- Event blocks show title and time when space permits.
- On narrow screens, show 3-day or single-day paging rather than unreadable seven-column squeeze.

### S03 — Month
- Month grid with event indicators.
- On desktop, show up to 3 event labels per cell then “+N”.
- On mobile, show compact colored dots and selected-day agenda below.

### S04 — Year
- 12 mini-months.
- Highlight today and days with events.
- Select month/day to navigate.

### S05 — Event editor
Fields:
1. Title.
2. Start date/time.
3. End date/time.
4. All-day.
5. Calendar.
6. Category/color.
7. Repeat.
8. Reminder(s).
9. Location.
10. Description.
11. Optional URL.
Buttons: Save, Delete (edit mode), Duplicate (edit mode).
Validation: title required; end after start; timezone valid; recurrence exception rules respected.

### S06 — Event details
- Colored category stripe.
- Title, date, time, duration.
- Calendar and category.
- Location with optional open-in-map action.
- Description and URL.
- Reminder and recurrence summary.
- Edit, duplicate, delete actions.
- Show who created/last edited if shared.

### S07 — Tasks
- Tabs: All, Today, Upcoming, Completed.
- Quick-add row.
- Priority indicator and due date.
- Complete checkbox.
- Convert to event action.

### S08 — Reminders
- Upcoming reminders list.
- Notification permission status per device.
- Snooze/dismiss behavior where supported.

### S09 — Calendar manager
- List of calendars with visibility checkbox, color, owner/shared indicator.
- Create, edit, archive.
- Shared calendar membership and invitations.

### S10 — Sharing
- Invite by email.
- Role selector: Viewer / Editor.
- Pending invitations.
- Member list and remove/revoke controls.
- Owner-only destructive actions.

### S11 — Import / Export
- Import ICS file.
- Export calendar or date range.
- Google account connect/import flow.
- Import preview with source, date range, duplicate count, invalid count.
- Clear progress and completion report.

### S12 — Settings
- Account and security.
- Theme: Light / Dark / System.
- Language.
- Week starts Monday/Sunday.
- Time format 24h/12h.
- Grid interval (visible lines) and snap step.
- Default visible hours.
- Notifications.
- Sync status and server connection.
- Data export and account deletion.

## 4. Event block behavior

- Height is proportional to duration, with a minimum touch target height.
- Show title first, then time if enough room.
- Category color is a 6–8 px leading stripe plus a subtle tinted background; avoid saturated full-block fills for long events.
- Text uses accessible contrast.
- For overlapping events, calculate overlap groups and assign stable columns.
- Dragging snaps to configured interval; show ghost preview and new time before drop.
- Resize snaps to configured interval.
- On mobile, use long-press to drag to avoid accidental movement.

## 5. Responsive breakpoints

- Compact: < 600 px — mobile navigation, day timeline, single/three-day week paging.
- Medium: 600–1023 px — tablet layout, collapsible sidebar.
- Wide: >= 1024 px — desktop sidebar + main calendar + optional right rail.

## 6. Interaction standards

- All important actions available by keyboard on desktop.
- Escape closes dialogs/popovers.
- Enter saves forms where safe.
- Undo snackbar for event delete and category changes where possible.
- Confirm destructive calendar deletion.
- Preserve scroll position when returning from event details.
- Use optimistic updates only when rollback is supported.
