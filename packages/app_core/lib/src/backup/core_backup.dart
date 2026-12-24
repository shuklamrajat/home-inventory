import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Backup and restore of a whole app database (every table, every row), and
/// optionally a folder of files kept beside it (Housetally's photos). The
/// rules it follows are in packages/app_core/docs/backup-failure-modes.md;
/// the numbers in comments below point there.
const coreBackupFormat = 'widdle.backup';
const coreBackupFormatVersion = 1;
const coreKeepAuto = 7;
const coreKeepSafety = 3;
const coreKeepManual = 5;

enum CoreBackupKind { auto, safety, manual }

class CoreBackupException implements Exception {
  CoreBackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What a backup file holds, checked and ready to restore.
class CoreBackupPreview {
  CoreBackupPreview._(this.createdAt, this.appVersion, this.counts, this.fileCount, this._tables, this._files);

  final DateTime createdAt;
  final String? appVersion;

  /// Rows per table, keyed by table name, in the app's own table order.
  final Map<String, int> counts;
  final int fileCount;
  final Map<String, ({List<String> columns, List<List<Object?>> rows})> _tables;
  final Map<String, Uint8List> _files;

  bool get isEmpty => counts.values.every((n) => n == 0) && fileCount == 0;
}

class CoreBackupFile {
  CoreBackupFile(this.file, this.kind, this.createdAt);
  final File file;
  final CoreBackupKind kind;
  final DateTime createdAt;
}

typedef CoreBackupWriter = Future<void> Function(File f, List<int> bytes);
Future<void> _writeFlushed(File f, List<int> bytes) => f.writeAsBytes(bytes, flush: true);

bool _storageFull(Object e) =>
    e is FileSystemException && (e.osError?.errorCode == 28 || '${e.osError?.message}'.toLowerCase().contains('space'));

class CoreBackup {
  CoreBackup({
    required this.db,
    required this.app,
    required this.appName,
    required this.dir,
    this.filesDir,
    this.appVersion,
    this.labels = const {},
    DateTime Function()? clock,
    this.writeFile = _writeFlushed,
  }) : clock = clock ?? DateTime.now;

  final GeneratedDatabase db;

  /// Short id written into the file and its name, e.g. "wagebird".
  final String app;
  final String appName;
  final String? appVersion;

  /// What each table holds, in the plural, for the restore preview
  /// ("jobs", "fill-ups"). Tables left out aren't counted there.
  final Map<String, String> labels;

  /// Where the automatic, safety and saved copies live (the app's own folder).
  final Future<Directory> Function() dir;

  /// A folder whose files belong in the backup too (photos), or null.
  final Future<Directory> Function()? filesDir;
  final DateTime Function() clock;
  final CoreBackupWriter writeFile;

  List<TableInfo> get _tables => db.allTables.toList();

  static Object? _enc(Object? v) => v is Uint8List ? {'b64': base64Encode(v)} : v;
  static Object? _dec(Object? v) => v is Map && v['b64'] is String ? base64Decode(v['b64'] as String) : v;

  Future<Map<String, dynamic>> _data() async {
    final tables = <String, dynamic>{};
    for (final t in _tables) {
      final name = t.actualTableName;
      final cols = [for (final c in t.$columns) c.name];
      final rows = await db.customSelect('SELECT * FROM "$name" ORDER BY rowid').get();
      tables[name] = {
        'columns': cols,
        'rows': [
          for (final r in rows) [for (final c in cols) _enc(r.data[c])],
        ],
      };
    }
    final files = <String, dynamic>{};
    if (filesDir != null) {
      final folder = await filesDir!();
      if (await folder.exists()) {
        final all = folder.listSync().whereType<File>().where((f) => !f.path.endsWith('.restore-tmp')).toList()
          ..sort((a, b) => a.path.compareTo(b.path));
        for (final f in all) {
          final bytes = await f.readAsBytes();
          files[p.basename(f.path)] = {'sha256': sha256.convert(bytes).toString(), 'data': base64Encode(bytes)};
        }
      }
    }
    return {'tables': tables, 'files': files};
  }

  Future<Uint8List> build() async {
    final data = await _data();
    final body = jsonEncode(data);
    final doc = {
      'format': coreBackupFormat,
      'formatVersion': coreBackupFormatVersion,
      'app': app,
      'appName': appName,
      'appVersion': appVersion,
      'schemaVersion': db.schemaVersion,
      'createdAt': clock().toIso8601String(),
      'sha256': sha256.convert(utf8.encode(body)).toString(),
      'data': data,
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(doc)));
  }

  String _stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  /// Writes a backup into [dir] and returns it. (#15: .tmp, then rename.)
  Future<File> writeBackup(CoreBackupKind kind) async {
    final bytes = await build();
    final folder = await dir();
    await folder.create(recursive: true);
    final base = '$app-${kind.name}-${_stamp(clock())}';
    var target = File(p.join(folder.path, '$base.json'));
    for (var n = 1; await target.exists(); n++) {
      target = File(p.join(folder.path, '$base-$n.json'));
    }
    final tmp = File('${target.path}.tmp');
    try {
      await writeFile(tmp, bytes);
      await tmp.rename(target.path);
    } catch (e) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      throw CoreBackupException(
        _storageFull(e)
            ? 'Your phone’s storage is full, so the backup couldn’t be saved. Free up some space and try again. Nothing in $appName changed.'
            : 'Couldn’t write the backup: $e',
      );
    }
    await _prune();
    return target;
  }

  Future<List<CoreBackupFile>> list() async {
    final folder = await dir();
    if (!await folder.exists()) return [];
    final re = RegExp('^${RegExp.escape(app)}-(auto|safety|manual)-(\\d{8})-(\\d{6})(?:-\\d+)?\\.json\$');
    final out = <CoreBackupFile>[];
    for (final e in folder.listSync().whereType<File>()) {
      final m = re.firstMatch(p.basename(e.path));
      if (m == null) continue;
      final d = m.group(2)!, t = m.group(3)!;
      int n(String s, int a, int b) => int.parse(s.substring(a, b));
      out.add(
        CoreBackupFile(
          e,
          CoreBackupKind.values.byName(m.group(1)!),
          DateTime(n(d, 0, 4), n(d, 4, 6), n(d, 6, 8), n(t, 0, 2), n(t, 2, 4), n(t, 4, 6)),
        ),
      );
    }
    out.sort((a, b) {
      final c = b.createdAt.compareTo(a.createdAt);
      return c != 0 ? c : b.file.path.compareTo(a.file.path);
    });
    return out;
  }

  /// #13: keep the newest few of each kind.
  Future<void> _prune() async {
    final all = await list();
    final keep = {
      CoreBackupKind.auto: coreKeepAuto,
      CoreBackupKind.safety: coreKeepSafety,
      CoreBackupKind.manual: coreKeepManual,
    };
    for (final kind in CoreBackupKind.values) {
      for (final b in all.where((b) => b.kind == kind).skip(keep[kind]!)) {
        await b.file.delete();
      }
    }
  }

  Future<bool> hasData() async {
    for (final t in _tables) {
      final r = await db.customSelect('SELECT EXISTS(SELECT 1 FROM "${t.actualTableName}") AS e').getSingle();
      if (r.data['e'] == 1) return true;
    }
    return false;
  }

  /// #14: at most one automatic backup a day, and none of an empty app.
  Future<File?> maybeAutoBackup() async {
    if (!await hasData()) return null;
    final now = clock();
    final today = DateTime(now.year, now.month, now.day);
    final autos = (await list()).where((b) => b.kind == CoreBackupKind.auto);
    if (autos.any((b) => !b.createdAt.isBefore(today))) return null;
    return writeBackup(CoreBackupKind.auto);
  }

  /// Checks a file without changing anything (#1 to #5, #10).
  CoreBackupPreview inspect(Uint8List bytes) {
    Object? doc;
    try {
      doc = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw CoreBackupException('This isn’t a $appName backup file.');
    }
    if (doc is! Map || doc['format'] != coreBackupFormat || doc['data'] is! Map) {
      throw CoreBackupException('This isn’t a $appName backup file.');
    }
    if (doc['app'] != app) {
      final from = doc['appName'] is String ? doc['appName'] as String : 'another app';
      throw CoreBackupException('This backup is from $from, not $appName.');
    }
    final fv = doc['formatVersion'], sv = doc['schemaVersion'];
    if (fv is! int || sv is! int) throw CoreBackupException('This isn’t a $appName backup file.');
    if (fv > coreBackupFormatVersion || sv > db.schemaVersion) {
      throw CoreBackupException('This backup was made by a newer version of $appName. Update the app to restore it.');
    }
    final data = doc['data'] as Map;
    if (sha256.convert(utf8.encode(jsonEncode(data))).toString() != doc['sha256']) {
      throw CoreBackupException('This backup file is damaged or was changed, so it can’t be restored safely.');
    }
    final createdAt = DateTime.tryParse('${doc['createdAt']}');
    if (createdAt == null) throw CoreBackupException('This isn’t a $appName backup file.');

    final known = {
      for (final t in _tables) t.actualTableName: {for (final c in t.$columns) c.name},
    };
    final tablesIn = data['tables'];
    if (tablesIn is! Map) throw CoreBackupException('This isn’t a $appName backup file.');
    final tables = <String, ({List<String> columns, List<List<Object?>> rows})>{};
    for (final entry in tablesIn.entries) {
      final name = '${entry.key}';
      final cols = known[name];
      if (cols == null) throw CoreBackupException('This backup has data $appName doesn’t know ("$name").');
      final t = entry.value;
      if (t is! Map || t['columns'] is! List || t['rows'] is! List) {
        throw CoreBackupException('This backup file is damaged.');
      }
      final columns = [for (final c in t['columns'] as List) '$c'];
      final unknown = columns.where((c) => !cols.contains(c)).toList();
      if (unknown.isNotEmpty) {
        throw CoreBackupException('This backup has data $appName doesn’t know ("$name.${unknown.first}").');
      }
      final rows = <List<Object?>>[];
      for (final r in t['rows'] as List) {
        if (r is! List || r.length != columns.length) throw CoreBackupException('This backup file is damaged.');
        rows.add([for (final v in r) _dec(v)]);
      }
      tables[name] = (columns: columns, rows: rows);
    }
    final files = <String, Uint8List>{};
    final filesIn = data['files'];
    if (filesIn is Map) {
      for (final e in filesIn.entries) {
        final name = '${e.key}';
        final f = e.value;
        if (name.contains('/') || name.contains('\\') || name.startsWith('.') || f is! Map || f['data'] is! String) {
          throw CoreBackupException('This backup file is damaged.');
        }
        final bytes = base64Decode(f['data'] as String);
        if (sha256.convert(bytes).toString() != f['sha256']) {
          throw CoreBackupException('A photo in this backup is damaged, so it can’t be restored safely.');
        }
        files[name] = bytes;
      }
    }
    return CoreBackupPreview._(
      createdAt,
      doc['appVersion'] as String?,
      {for (final t in _tables) t.actualTableName: tables[t.actualTableName]?.rows.length ?? 0},
      files.length,
      tables,
      files,
    );
  }

  /// Replaces everything with what [b] holds. A safety copy of the current
  /// data is written first and returned (null when there was nothing).
  Future<File?> restore(CoreBackupPreview b) async {
    final safety = await hasData() ? await writeBackup(CoreBackupKind.safety) : null; // #8
    // #10, #11: new files go in first, under temporary names.
    final folder = filesDir == null ? null : await filesDir!();
    final written = <File>[];
    try {
      if (folder != null) {
        await folder.create(recursive: true);
        for (final e in b._files.entries) {
          final tmp = File(p.join(folder.path, '${e.key}.restore-tmp'));
          await writeFile(tmp, e.value);
          written.add(tmp);
        }
      }
      // #6, #7: one transaction; rules are checked before it commits.
      await db.transaction(() async {
        await db.customStatement('PRAGMA defer_foreign_keys = ON');
        for (final t in _tables.reversed) {
          await db.customStatement('DELETE FROM "${t.actualTableName}"');
        }
        for (final t in _tables) {
          final rows = b._tables[t.actualTableName];
          if (rows == null || rows.rows.isEmpty) continue;
          final cols = rows.columns.map((c) => '"$c"').join(', ');
          final marks = List.filled(rows.columns.length, '?').join(', ');
          for (final r in rows.rows) {
            await db.customStatement('INSERT INTO "${t.actualTableName}" ($cols) VALUES ($marks)', r);
          }
        }
        final broken = await db.customSelect('PRAGMA foreign_key_check').get();
        if (broken.isNotEmpty) {
          throw CoreBackupException(
            'This backup has entries that point at something missing, so nothing was restored.',
          );
        }
      });
    } on CoreBackupException {
      for (final f in written) {
        if (await f.exists()) await f.delete();
      }
      rethrow;
    } catch (e) {
      for (final f in written) {
        if (await f.exists()) await f.delete();
      }
      if (_storageFull(e)) {
        throw CoreBackupException(
          'Your phone’s storage is full, so nothing was restored. Free up some space and try again.',
        );
      }
      throw CoreBackupException('This backup couldn’t be restored, so nothing was changed. ($e)');
    }
    // The database now matches the backup: put the files in place and drop
    // the ones the backup doesn't know.
    if (folder != null) {
      final keep = b._files.keys.toSet();
      for (final f in folder.listSync().whereType<File>()) {
        final name = p.basename(f.path);
        if (name.endsWith('.restore-tmp')) continue;
        if (!keep.contains(name)) await f.delete();
      }
      for (final tmp in written) {
        await tmp.rename(tmp.path.substring(0, tmp.path.length - '.restore-tmp'.length));
      }
    }
    // #12: every list on screen redraws.
    db.notifyUpdates({for (final t in _tables) TableUpdate.onTable(t)});
    return safety;
  }
}

/// Where the automatic, safety and saved copies live. Tests point it elsewhere.
final coreBackupDirProvider = Provider<Future<Directory> Function()>((ref) {
  return () async {
    final base = await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'backups')).create(recursive: true);
  };
});

/// The app's backup service. Each app that offers backups overrides this;
/// null hides the Backup row in Settings.
final coreBackupProvider = Provider<CoreBackup?>((ref) => null);
