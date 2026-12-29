import 'dart:io';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../database/db_helper.dart';

class AutoBackupService {
  AutoBackupService._();
  static final AutoBackupService instance = AutoBackupService._();

  bool _isRunning = false;

  bool get isRunning => _isRunning;

  Future<bool> _tableExists(Database db, String tableName) async {
    try {
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1",
        [tableName],
      );
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _readFromTable(
    Database db,
    String table,
    String key,
  ) async {
    try {
      final rows = await db.query(
        table,
        columns: ['value'],
        where: 'key = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final value = rows.first['value'];
      return value == null ? null : '$value';
    } catch (_) {
      return null;
    }
  }

  Future<String> _getSetting(
    Database db,
    String key,
    String fallback, {
    required bool hasErpSettings,
    required bool hasAppSettings,
    String? altKey,
  }) async {
    if (hasErpSettings) {
      final v = await _readFromTable(db, 'erp_settings', key);
      if (v != null) return v;
    }
    if (hasAppSettings) {
      final v = await _readFromTable(db, 'app_settings', key);
      if (v != null) return v;
    }
    if (altKey != null) {
      if (hasErpSettings) {
        final v = await _readFromTable(db, 'erp_settings', altKey);
        if (v != null) return v;
      }
      if (hasAppSettings) {
        final v = await _readFromTable(db, 'app_settings', altKey);
        if (v != null) return v;
      }
    }
    return fallback;
  }

  Future<void> _setSetting(
    Database db,
    String key,
    String value, {
    required bool hasErpSettings,
    required bool hasAppSettings,
  }) async {
    if (hasErpSettings) {
      try {
        await db.insert(
          'erp_settings',
          {'key': key, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (e) {
        debugPrint('AutoBackup erp_settings write error: $e');
      }
    }
    if (hasAppSettings) {
      try {
        await db.insert(
          'app_settings',
          {'key': key, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (e) {
        debugPrint('AutoBackup app_settings write error: $e');
      }
    }
  }

  Future<void> _ensureBackupHistoryTable(Database db) async {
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
  }

  Future<String?> _createBackupFile(
    Database db, {
    required String prefix,
    required String kind,
    required DateTime now,
  }) async {
    if (!db.isOpen) return null;

    final srcPath = db.path.isNotEmpty
        ? db.path
        : await DbHelper.instance.getDatabaseFilePath();
    final src = File(srcPath);
    if (!await src.exists()) return null;

    // تفريغ أي تعديلات معلقة في ملف WAL قبل النسخ لتجنب تلف النسخة
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    } catch (_) {
      // بعض أوضاع التشغيل لا تحتاج Checkpoint صريح
    }

    final backupDirPath = await DbHelper.instance.getBackupDirectoryPath();
    final backupDir = Directory(backupDirPath);
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    var fileName = '${prefix}_$stamp.db';
    var dstPath = p.join(backupDir.path, fileName);

    if (await File(dstPath).exists()) {
      fileName =
          '${prefix}_${stamp}_${now.millisecond.toString().padLeft(3, '0')}.db';
      dstPath = p.join(backupDir.path, fileName);
    }

    await src.copy(dstPath);
    final dstFile = File(dstPath);
    if (!await dstFile.exists()) return null;

    final bytes = await dstFile.length();
    if (bytes == 0) {
      await dstFile.delete();
      return null;
    }

    final sizeKb = bytes / 1024.0;
    final dateStr =
        '${now.day}/${now.month}/${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    await _ensureBackupHistoryTable(db);
    await db.insert('backup_history', {
      'file_name': fileName,
      'file_path': dstPath,
      'size_kb': sizeKb,
      'kind': kind,
      'created_at': dateStr,
    });

    return dstPath;
  }

  /// إنشاء نسخة احتياطية موسومة (مثل نسخة أمان قبل التصفير أو نسخة يدوية)
  /// تُحفظ في backup_history ولا يحذفها التنظيف التلقائي.
  Future<String?> createTaggedBackup({
    String kind = 'نسخة أمان (قبل التصفير)',
    String prefix = 'onyx_safety',
  }) async {
    int waitedMs = 0;
    while (_isRunning && waitedMs < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      waitedMs += 100;
    }
    if (_isRunning) return null;

    _isRunning = true;
    try {
      final db = await DbHelper.instance.database;
      return await _createBackupFile(
        db,
        prefix: prefix,
        kind: kind,
        now: DateTime.now(),
      );
    } catch (e) {
      debugPrint('AutoBackupService tagged backup error: $e');
      return null;
    } finally {
      _isRunning = false;
    }
  }

  /// استدعِ هذه الدالة عند بدء التشغيل (onClose: false) أو عند الإغلاق (onClose: true)
  Future<void> runIfDue({required bool onClose}) async {
    if (_isRunning) return;
    _isRunning = true;

    try {
      final db = await DbHelper.instance.database;
      if (!db.isOpen) return;

      final hasErpSettings = await _tableExists(db, 'erp_settings');
      final hasAppSettings = await _tableExists(db, 'app_settings');

      final enabledVal = await _getSetting(
        db,
        'auto_backup_enabled',
        '1',
        hasErpSettings: hasErpSettings,
        hasAppSettings: hasAppSettings,
        altKey: 'auto_backup',
      );
      final enabled = enabledVal == '1' || enabledVal.toLowerCase() == 'true';
      if (!enabled) return;

      final freq = (await _getSetting(
        db,
        'auto_backup_freq',
        'يومياً',
        hasErpSettings: hasErpSettings,
        hasAppSettings: hasAppSettings,
      ))
          .trim();

      final parsedKeep = int.tryParse(
            await _getSetting(
              db,
              'max_backups_keep',
              '10',
              hasErpSettings: hasErpSettings,
              hasAppSettings: hasAppSettings,
            ),
          ) ??
          10;
      final maxKeep = parsedKeep < 1 ? 1 : parsedKeep;

      final lastIso = (await _getSetting(
        db,
        'last_auto_backup_iso',
        '',
        hasErpSettings: hasErpSettings,
        hasAppSettings: hasAppSettings,
      ))
          .trim();

      final now = DateTime.now();
      bool shouldBackup = false;

      if (freq == 'عند الإغلاق') {
        shouldBackup = onClose;
      } else if (freq == 'يومياً') {
        if (lastIso.isEmpty) {
          shouldBackup = true;
        } else {
          final last = DateTime.tryParse(lastIso);
          if (last == null ||
              last.isAfter(now) ||
              now.difference(last).inHours >= 24 ||
              now.day != last.day ||
              now.month != last.month ||
              now.year != last.year) {
            shouldBackup = true;
          }
        }
      } else if (freq == 'أسبوعياً') {
        if (lastIso.isEmpty) {
          shouldBackup = true;
        } else {
          final last = DateTime.tryParse(lastIso);
          if (last == null ||
              last.isAfter(now) ||
              now.difference(last).inDays >= 7) {
            shouldBackup = true;
          }
        }
      }

      if (!shouldBackup) return;

      final dstPath = await _createBackupFile(
        db,
        prefix: 'onyx_auto',
        kind: onClose ? 'تلقائي (عند الإغلاق)' : 'تلقائي ($freq)',
        now: now,
      );
      if (dstPath == null) return;

      await _setSetting(
        db,
        'last_auto_backup_iso',
        now.toIso8601String(),
        hasErpSettings: hasErpSettings,
        hasAppSettings: hasAppSettings,
      );
      await _pruneOldBackups(db, maxKeep);
    } catch (e) {
      // صامت في الخلفية حتى لا يعطل فتح أو إغلاق التطبيق
      debugPrint('AutoBackupService error: $e');
    } finally {
      _isRunning = false;
    }
  }

  /// حذف النسخ التلقائية القديمة فقط مع الحفاظ على النسخ اليدوية ونسخ أمان التصفير
  Future<void> _pruneOldBackups(Database db, int maxKeep) async {
    if (maxKeep < 1) return;
    try {
      final all = await db.query(
        'backup_history',
        columns: ['id', 'file_path'],
        where: 'kind LIKE ?',
        whereArgs: ['تلقائي%'],
        orderBy: 'id DESC',
      );
      if (all.length <= maxKeep) return;
      for (int i = maxKeep; i < all.length; i++) {
        try {
          final row = all[i];
          final pathVal = '${row['file_path'] ?? ''}';
          if (pathVal.isNotEmpty) {
            final f = File(pathVal);
            if (await f.exists()) {
              await f.delete();
            }
          }
          final id = row['id'];
          if (id != null) {
            await db.delete(
              'backup_history',
              where: 'id = ?',
              whereArgs: [id],
            );
          }
        } catch (e) {
          debugPrint('AutoBackupService single prune error: $e');
        }
      }
    } catch (e) {
      debugPrint('AutoBackupService prune error: $e');
    }
  }
}
