import 'package:drift/drift.dart';

import '../../../data/db/database.dart';

/// Flags of a [GoogleLink].
abstract final class GoogleLinkFlags {
  /// The Google series uses rules outside WCalendar's RRULE subset: shown as
  /// one event, its `recurrence` is never sent back.
  static const unsupportedRecurrence = 1;
}

/// Which Google calendar or event a local row is.
final class GoogleLink {
  const GoogleLink({
    required this.entityType,
    required this.localId,
    required this.googleId,
    required this.calendarId,
    this.etag,
    this.flags = 0,
  });

  final String entityType;
  final String localId;
  final String googleId;

  /// Google calendar id (for a calendar: its own id).
  final String calendarId;

  /// ETag of the Google version the local row matches.
  final String? etag;
  final int flags;

  bool get unsupportedRecurrence =>
      flags & GoogleLinkFlags.unsupportedRecurrence != 0;

  GoogleLink copyWith({String? calendarId, String? etag, int? flags}) =>
      GoogleLink(
        entityType: entityType,
        localId: localId,
        googleId: googleId,
        calendarId: calendarId ?? this.calendarId,
        etag: etag ?? this.etag,
        flags: flags ?? this.flags,
      );
}

/// The `google_links` table. It lives outside the Drift schema (created with
/// `CREATE TABLE IF NOT EXISTS`), so server-mode databases never have it and
/// the generated code stays as is; `clearLocalData` drops it. Writes here do
/// not notify Drift streams, so they never trigger a sync.
final class GoogleLinks {
  GoogleLinks(this._db);

  final AppDatabase _db;

  Future<void> ensure() async {
    await _db.customStatement(
      'CREATE TABLE IF NOT EXISTS google_links ('
      'entity_type TEXT NOT NULL, local_id TEXT NOT NULL, '
      'google_id TEXT NOT NULL, calendar_id TEXT NOT NULL, etag TEXT, '
      'flags INTEGER NOT NULL DEFAULT 0, '
      'PRIMARY KEY (entity_type, local_id))',
    );
    await _db.customStatement(
      'CREATE INDEX IF NOT EXISTS google_links_google '
      'ON google_links (entity_type, calendar_id, google_id)',
    );
  }

  Future<GoogleLink?> byLocal(String type, String localId) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM google_links WHERE entity_type = ? AND local_id = ?',
          variables: [Variable(type), Variable(localId)],
        )
        .get();
    return rows.isEmpty ? null : _read(rows.single);
  }

  Future<GoogleLink?> byGoogle(
    String type,
    String calendarId,
    String googleId,
  ) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM google_links WHERE entity_type = ? '
          'AND calendar_id = ? AND google_id = ?',
          variables: [Variable(type), Variable(calendarId), Variable(googleId)],
        )
        .get();
    return rows.isEmpty ? null : _read(rows.first);
  }

  /// Every link of [type] (in [calendarId] when given).
  Future<List<GoogleLink>> all(String type, {String? calendarId}) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM google_links WHERE entity_type = ?'
          '${calendarId == null ? '' : ' AND calendar_id = ?'}',
          variables: [
            Variable(type),
            if (calendarId != null) Variable(calendarId),
          ],
        )
        .get();
    return rows.map(_read).toList();
  }

  Future<void> put(GoogleLink link) => _db.customStatement(
    'INSERT OR REPLACE INTO google_links '
    '(entity_type, local_id, google_id, calendar_id, etag, flags) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      link.entityType,
      link.localId,
      link.googleId,
      link.calendarId,
      link.etag,
      link.flags,
    ],
  );

  /// Forgets the ETag: the next pull applies the Google version again.
  Future<void> clearEtag(String type, String localId) => _db.customStatement(
    'UPDATE google_links SET etag = NULL '
    'WHERE entity_type = ? AND local_id = ?',
    [type, localId],
  );

  Future<void> remove(String type, String localId) => _db.customStatement(
    'DELETE FROM google_links WHERE entity_type = ? AND local_id = ?',
    [type, localId],
  );

  static GoogleLink _read(QueryRow row) => GoogleLink(
    entityType: row.read<String>('entity_type'),
    localId: row.read<String>('local_id'),
    googleId: row.read<String>('google_id'),
    calendarId: row.read<String>('calendar_id'),
    etag: row.readNullable<String>('etag'),
    flags: row.read<int>('flags'),
  );
}
