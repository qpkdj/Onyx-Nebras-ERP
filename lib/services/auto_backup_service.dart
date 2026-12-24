import 'dart:io';
import '../database/db_helper.dart';

class AutoBackupService {
  AutoBackupService._();
  static final AutoBackupService instance = AutoBackupService._();

  bool _isRunning = false;

  Future<String> _getSetting(dynamic db, String key, String fallback) async {
    try {
      final rows = await db.query('erp_settings', where: 'key = ?', whereArgs: [key]);
      if (rows.isEmpty) return fallback;
      return '${rows.first['value']}';
    } catch (_) {
      return fallback;
    }
  }

  Future<void> _setSetting(dynamic db, String key, String value) async {
    try {
      await db.rawInsert(
        'INSERT OR REPLACE INTO erp_settings (key, value) VALUES (?, ?)',
        [key, value],
      );
    } catch (_) {}
  }

  /// استدعِ هذه الدالة عند بدء التشغيل (onClose: false) أو عند الإغلاق (onClose: true)
  Future<void> runIfDue({required bool onClose}) async {
    if (_isRunning) return;
    _isRunning = true;

    try {
      final db = await DbHelper.instance.database;

      final enabled = (await _getSetting(db, 'auto_backup_enabled', '1')) == '1';
      if (!enabled) return;

      final freq = await _getSetting(db, 'auto_backup_freq', 'يومياً');
      final maxKeep = int.tryParse(await _getSetting(db, 'max_backups_keep', '10')) ?? 10;
      final lastIso = await _getSetting(db, 'last_auto_backup_iso', '');

      final now = DateTime.now();
      bool shouldBackup = false;

      if (freq == 'عند الإغلاق') {
        shouldBackup = onClose;
      } else if (freq == 'يومياً') {
        if (lastIso.isEmpty) {
          shouldBackup = true;
        } else {
          final last = DateTime.tryParse(lastIso);
          if (last == null || now.difference(last).inHours >= 24 || now.day != last.day) {
            shouldBackup = true;
          }
        }
      } else if (freq == 'أسبوعياً') {
        if (lastIso.isEmpty) {
          shouldBackup = true;
        } else {
          final last = DateTime.tryParse(lastIso);
          if (last == null || now.difference(last).inDays >= 7) {
            shouldBackup = true;
          }
        }
      }

      if (!shouldBackup) return;

      final src = File(db.path);
      if (!await src.exists()) return;

      final backupDir = Directory('${src.parent.path}${Platform.pathSeparator}backups');
      if (!await backupDir.exists()) {
        await backupDir.create(recursive: true);
      }

      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
      final fileName = 'onyx_auto_$stamp.db';
      final dstPath = '${backupDir.path}${Platform.pathSeparator}$fileName';

      await src.copy(dstPath);
      final sizeKb = (await File(dstPath).length()) / 1024.0;
      final dateStr = '${now.day}/${now.month}/${now.year} ${now.hour}:${now.minute.toString().padLeft(2, '0')}';

      await db.execute('''
        CREATE TABLE IF NOT EXISTS backup_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          file_name TEXT NOT NULL,
          file_path TEXT NOT NULL,
          size_kb REAL NOT NULL,
          kind TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');

      await db.insert('backup_history', {
        'file_name': fileName,
        'file_path': dstPath,
        'size_kb': sizeKb,
        'kind': onClose ? 'تلقائي (عند الإغلاق)' : 'تلقائي ($freq)',
        'created_at': dateStr,
      });

      await _setSetting(db, 'last_auto_backup_iso', now.toIso8601String());
      await _pruneOldBackups(db, maxKeep);
    } catch (_) {
      // صامت في الخلفية حتى لا يعطل فتح أو إغلاق التطبيق
    } finally {
      _isRunning = false;
    }
  }

  Future<void> _pruneOldBackups(dynamic db, int maxKeep) async {
    try {
      final all = await db.query('backup_history', orderBy: 'id DESC');
      if (all.length <= maxKeep) return;
      for (int i = maxKeep; i < all.length; i++) {
        final row = all[i];
        final f = File('${row['file_path']}');
        if (await f.exists()) {
          await f.delete();
        }
        await db.delete('backup_history', where: 'id = ?', whereArgs: [row['id']]);
      }
    } catch (_) {}
  }
}
