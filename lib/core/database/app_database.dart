import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

class AppDatabase {
  AppDatabase._(this.connection, this.databasePath);

  static const int currentSchemaVersion = 3;

  final Database connection;
  final String databasePath;

  static Future<AppDatabase> open() async {
    final supportDirectory = await _resolveSupportDirectory();
    final legacyDirectory = Directory(
      p.join(supportDirectory.path, 'otzar_light'),
    );
    final databaseDirectory = Directory(
      p.join(supportDirectory.path, 'pdfreadr'),
    );
    if (!databaseDirectory.existsSync() && legacyDirectory.existsSync()) {
      databaseDirectory.createSync(recursive: true);
      for (final entity in legacyDirectory.listSync()) {
        final name = p.basename(entity.path);
        final targetPath = p.join(databaseDirectory.path, name);
        if (entity is File) {
          entity.copySync(targetPath);
        }
      }
    }
    if (!databaseDirectory.existsSync()) {
      databaseDirectory.createSync(recursive: true);
    }

    final databasePath = p.join(databaseDirectory.path, 'pdfreadr.db');
    final connection = sqlite3.open(databasePath);
    final database = AppDatabase._(connection, databasePath);
    database.initialize();
    return database;
  }

  static Future<Directory> _resolveSupportDirectory() async {
    final environment = Platform.environment;
    final candidates = <String?>[
      environment['LOCALAPPDATA'],
      environment['APPDATA'],
    ];
    for (final candidate in candidates) {
      if (candidate == null || candidate.trim().isEmpty) {
        continue;
      }
      final directory = Directory(candidate);
      if (await directory.exists()) {
        return directory;
      }
    }
    throw StateError(
      'Unable to resolve an application data directory from LOCALAPPDATA or APPDATA.',
    );
  }

  factory AppDatabase.inMemory() {
    final connection = sqlite3.openInMemory();
    final database = AppDatabase._(connection, ':memory:');
    database.initialize();
    return database;
  }

  void initialize() {
    connection.execute('PRAGMA foreign_keys = ON;');
    connection.execute('PRAGMA journal_mode = WAL;');
    connection.execute('PRAGMA synchronous = NORMAL;');
    connection.execute('PRAGMA temp_store = MEMORY;');

    final version =
        connection.select('PRAGMA user_version;').first.columnAt(0) as int;
    _runMigrations(version);
  }

  void _runMigrations(int fromVersion) {
    if (fromVersion == currentSchemaVersion) {
      return;
    }

    connection.execute('BEGIN;');
    try {
      var version = fromVersion;

      if (version < 1) {
        _createVersion1Schema();
        version = 1;
      }
      if (version < 2) {
        _createVersion2Schema();
        version = 2;
      }
      if (version < 3) {
        _createVersion3Schema();
        version = 3;
      }

      connection.execute('PRAGMA user_version = $version;');
      connection.execute('COMMIT;');
    } catch (_) {
      connection.execute('ROLLBACK;');
      rethrow;
    }
  }

  void _createVersion1Schema() {
    connection.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS document_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        library_folder_id INTEGER,
        file_path TEXT NOT NULL UNIQUE,
        file_name TEXT NOT NULL,
        file_type TEXT NOT NULL,
        file_size INTEGER NOT NULL DEFAULT 0,
        modified_at TEXT NOT NULL,
        title_override TEXT,
        detected_title TEXT,
        last_opened_at TEXT,
        open_count INTEGER NOT NULL DEFAULT 0,
        page_count INTEGER,
        search_availability_status TEXT NOT NULL DEFAULT 'unavailable',
        path_hash TEXT,
        file_fingerprint TEXT,
        content_fingerprint TEXT,
        first_indexed_at TEXT,
        last_seen_at TEXT,
        missing_since TEXT,
        is_missing INTEGER NOT NULL DEFAULT 0,
        is_hidden INTEGER NOT NULL DEFAULT 0,
        is_archived INTEGER NOT NULL DEFAULT 0,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS bookmarks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_id INTEGER NOT NULL,
        label TEXT NOT NULL,
        page_number INTEGER,
        char_offset INTEGER,
        snippet TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (item_id) REFERENCES document_items(id) ON DELETE CASCADE
      );

      CREATE TABLE IF NOT EXISTS reading_progress (
        item_id INTEGER PRIMARY KEY,
        progress_type TEXT NOT NULL,
        page_number INTEGER,
        char_offset INTEGER,
        scroll_offset REAL,
        zoom_level REAL,
        view_mode TEXT,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (item_id) REFERENCES document_items(id) ON DELETE CASCADE
      );

      CREATE TABLE IF NOT EXISTS recent_documents (
        item_id INTEGER PRIMARY KEY,
        opened_at TEXT NOT NULL,
        FOREIGN KEY (item_id) REFERENCES document_items(id) ON DELETE CASCADE
      );

      CREATE INDEX IF NOT EXISTS idx_document_items_folder
        ON document_items(library_folder_id);
      CREATE INDEX IF NOT EXISTS idx_document_items_file_type
        ON document_items(file_type);
      CREATE INDEX IF NOT EXISTS idx_document_items_last_opened
        ON document_items(last_opened_at DESC);
      CREATE INDEX IF NOT EXISTS idx_document_items_modified
        ON document_items(modified_at DESC);
      CREATE INDEX IF NOT EXISTS idx_document_items_flags
        ON document_items(is_hidden, is_archived, is_favorite, is_missing);
      CREATE INDEX IF NOT EXISTS idx_document_items_path_hash
        ON document_items(path_hash);
      CREATE INDEX IF NOT EXISTS idx_document_items_file_fingerprint
        ON document_items(file_fingerprint);
      CREATE INDEX IF NOT EXISTS idx_document_items_content_fingerprint
        ON document_items(content_fingerprint);
      CREATE INDEX IF NOT EXISTS idx_recent_documents_opened_at
        ON recent_documents(opened_at DESC);
    ''');
  }

  void _createVersion2Schema() {}

  void _createVersion3Schema() {
    connection.execute('ALTER TABLE bookmarks ADD COLUMN thumbnail_path TEXT;');
    connection.execute('''
      CREATE INDEX IF NOT EXISTS idx_bookmarks_item_updated_at
      ON bookmarks(item_id, updated_at DESC);
    ''');
  }

  T transaction<T>(T Function() action) {
    connection.execute('BEGIN;');
    try {
      final result = action();
      connection.execute('COMMIT;');
      return result;
    } catch (_) {
      connection.execute('ROLLBACK;');
      rethrow;
    }
  }

  void close() {
    connection.dispose();
  }
}
