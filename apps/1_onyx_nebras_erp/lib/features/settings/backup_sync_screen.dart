import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import 'printer_config_service.dart';

class BackupSyncScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;
  final Future<void> Function()? onRunSync;

  const BackupSyncScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.onRunSync,
  });

  @override
  State<BackupSyncScreen> createState() => _BackupSyncScreenState();
}

class _BackupSyncScreenState extends State<BackupSyncScreen> {
  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _restorePathCtrl = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _supabaseReady = false;
  bool _autoBackupEnabled = false;
  String _dbPath = '';
  int _dbSizeBytes = 0;
  String _backupDirPath = '';
  String? _lastBackupAt;
  String? _syncQueueTable;
  int _pendingSyncCount = 0;

  Map<String, int> _tableCounts = {};
  List<File> _backupFiles = [];

  bool get _isManager => widget.staffSession.isManager;
  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    if (_isManager) {
      _refreshAll();
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _restorePathCtrl.dispose();
    super.dispose();
  }

  Future<List<String>> _getUserTables(Database db) async {
    final rows = await db.rawQuery(
      '''
      SELECT name FROM sqlite_master
      WHERE type = 'table'
        AND name NOT LIKE 'sqlite_%'
        AND name NOT LIKE 'android_%'
      ORDER BY name ASC
      ''',
    );
    return rows.map((r) => r['name'].toString()).toList();
  }

  Future<void> _refreshAll() async {
    setState(() => _loading = true);
    try {
      final db = await _localDb.database;
      _dbPath = db.path;
      final dbFile = File(_dbPath);
      _dbSizeBytes = await dbFile.exists() ? await dbFile.length() : 0;

      final tables = await _getUserTables(db);
      final counts = <String, int>{};
      String? foundSyncTable;
      var pendingCount = 0;

      for (final tbl in tables) {
        final safeTbl = tbl.replaceAll('"', '""');
        final res = await db.rawQuery('SELECT COUNT(*) AS cnt FROM "$safeTbl"');
        final cnt = (res.first['cnt'] as num?)?.toInt() ?? 0;
        counts[tbl] = cnt;

        final lower = tbl.toLowerCase();
        if (foundSyncTable == null &&
            (lower == 'sync_queue' ||
                lower == 'pending_sync' ||
                lower.contains('sync_queue'))) {
          foundSyncTable = tbl;
          try {
            final colInfo = await db.rawQuery('PRAGMA table_info("$safeTbl")');
            final cols = colInfo.map((c) => c['name'].toString()).toSet();
            if (cols.contains('status')) {
              final pRes = await db.rawQuery(
                'SELECT COUNT(*) AS cnt FROM "$safeTbl" WHERE COALESCE(status, \'\') != \'synced\'',
              );
              pendingCount = (pRes.first['cnt'] as num?)?.toInt() ?? cnt;
            } else {
              pendingCount = cnt;
            }
          } catch (_) {
            pendingCount = cnt;
          }
        }
      }

      final backupDir =
          await PrinterConfigService.resolveExportFolder('OnyxNebrasBackups');
      _backupDirPath = backupDir.path;
      final entries = await backupDir.list().toList();
      final files = entries
          .whereType<File>()
          .where((f) {
            final ext = p.extension(f.path).toLowerCase();
            return ext == '.db' || ext == '.json';
          })
          .toList()
        ..sort(
          (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
        );

      final lastBackup =
          await PrinterConfigService.readLocalSetting('last_backup_at');
      final autoB =
          await PrinterConfigService.readLocalSetting('auto_backup_enabled');

      var supaOk = false;
      try {
        final client = Supabase.instance.client;
        supaOk = client.rest.url.isNotEmpty;
      } catch (_) {
        supaOk = false;
      }

      if (!mounted) return;
      setState(() {
        _tableCounts = counts;
        _backupFiles = files;
        _lastBackupAt = lastBackup;
        _autoBackupEnabled = autoB == 'true';
        _syncQueueTable = foundSyncTable;
        _pendingSyncCount = pendingCount;
        _supabaseReady = supaOk;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg(_t('خطأ في قراءة البيانات: $e', 'Load error: $e'), isError: true);
    }
  }

  String _timestampStamp() {
    final now = DateTime.now();
    return '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
  }

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _createSqliteBackup() async {
    setState(() => _busy = true);
    try {
      final db = await _localDb.database;
      final dir =
          await PrinterConfigService.resolveExportFolder('OnyxNebrasBackups');
      final targetPath = p.join(dir.path, 'onyx_backup_${_timestampStamp()}.db');

      try {
        await db.execute('PRAGMA wal_checkpoint(FULL)');
      } catch (_) {}

      var usedVacuum = false;
      try {
        final escaped = targetPath.replaceAll("'", "''");
        await db.execute("VACUUM INTO '$escaped'");
        usedVacuum = true;
      } catch (_) {
        usedVacuum = false;
      }

      if (!usedVacuum) {
        await File(db.path).copy(targetPath);
      }

      await PrinterConfigService.writeLocalSetting(
        'last_backup_at',
        DateTime.now().toIso8601String(),
      );
      await PrinterConfigService.revealOnWindows(targetPath);
      await _refreshAll();
      _showMsg(_t(
        'تم إنشاء نسخة SQLite كاملة:\n$targetPath',
        'SQLite backup created:\n$targetPath',
      ));
    } catch (e) {
      _showMsg(_t('فشل النسخ الاحتياطي: $e', 'Backup failed: $e'),
          isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createJsonBackup() async {
    setState(() => _busy = true);
    try {
      final db = await _localDb.database;
      final tables = await _getUserTables(db);
      final dump = <String, List>>{};

      for (final tbl in tables) {
        if (tbl == 'local_app_settings') continue;
        final safeTbl = tbl.replaceAll('"', '""');
        final rows = await db.query('"$safeTbl"');
        dump[tbl] = rows.map((r) => Map<String, dynamic>.from(r)).toList();
      }

      final payloadStr = jsonEncode(dump);
      final checksum = sha256.convert(utf8.encode(payloadStr)).toString();
      final envelope = {
        'app': 'Onyx Nebras ERP',
        'created_at': DateTime.now().toIso8601String(),
        'checksum_sha256': checksum,
        'tables': dump,
      };

      final dir =
          await PrinterConfigService.resolveExportFolder('OnyxNebrasBackups');
      final targetPath =
          p.join(dir.path, 'onyx_backup_${_timestampStamp()}.json');
      await File(targetPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(envelope),
        flush: true,
      );

      await PrinterConfigService.writeLocalSetting(
        'last_backup_at',
        DateTime.now().toIso8601String(),
      );
      await PrinterConfigService.revealOnWindows(targetPath);
      await _refreshAll();
      _showMsg(_t(
        'تم إنشاء نسخة JSON موثّقة ببصمة SHA-256:\n$targetPath',
        'JSON backup created with SHA-256:\n$targetPath',
      ));
    } catch (e) {
      _showMsg(_t('فشل تصدير JSON: $e', 'JSON backup failed: $e'),
          isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndRestore(String filePath) async {
    final cleanPath = filePath.trim().replaceAll('"', '');
    final file = File(cleanPath);
    if (!await file.exists()) {
      _showMsg(_t('الملف غير موجود في المسار المحدد', 'File does not exist'),
          isError: true);
      return;
    }

    final ext = p.extension(cleanPath).toLowerCase();
    if (ext != '.db' && ext != '.json') {
      _showMsg(
        _t('الامتداد غير مدعوم (المسموح .db أو .json)',
            'Only .db and .json backup files are supported'),
        isError: true,
      );
      return;
    }

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            _t('تأكيد استعادة النسخة الاحتياطية', 'Confirm Restore'),
            style: const TextStyle(color: Colors.orangeAccent, fontSize: 16),
          ),
          content: Text(
            _t(
              'سيتم استبدال البيانات المحلية الحالية بمحتوى الملف:\n${p.basename(cleanPath)}\n(ستظل إعدادات الطابعة المحلية محفوظة). هل تريد المتابعة؟',
              'Current local data will be replaced by:\n${p.basename(cleanPath)}\n(Local printer settings will be preserved). Continue?',
            ),
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_t('إلغاء', 'Cancel'),
                  style: const TextStyle(color: Colors.white70)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('استعادة الآن', 'Restore Now')),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      final db = await _localDb.database;
      Map<String, List>> tablesData = {};

      if (ext == '.json') {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final rawTables = decoded['tables'] as Map<String, dynamic>?;
        if (rawTables == null) {
          throw Exception(_t('بنية ملف JSON غير صالحة', 'Invalid JSON format'));
        }

        final expectedHash = decoded['checksum_sha256']?.toString();
        if (expectedHash != null && expectedHash.isNotEmpty) {
          final actualHash =
              sha256.convert(utf8.encode(jsonEncode(rawTables))).toString();
          if (actualHash != expectedHash) {
            throw Exception(_t(
              'تعذر التحقق من بصمة SHA-256 — قد يكون الملف معدّلاً أو تالفاً',
              'SHA-256 checksum mismatch — file may be corrupted',
            ));
          }
        }

        rawTables.forEach((tbl, list) {
          if (list is List) {
            tablesData[tbl] = list
                .whereType()
                .map((m) => Map<String, dynamic>.from(m))
                .toList();
          }
        });
      } else {
        // قراءة نسخة .db بوضع readOnly لتفادي قفل الملف على Windows
        final backupDb = await databaseFactory.openDatabase(
          cleanPath,
          options: OpenDatabaseOptions(readOnly: true),
        );
        try {
          final backupTables = await _getUserTables(backupDb);
          for (final tbl in backupTables) {
            if (tbl == 'local_app_settings') continue;
            final safeTbl = tbl.replaceAll('"', '""');
            final rows = await backupDb.query('"$safeTbl"');
            tablesData[tbl] =
                rows.map((r) => Map<String, dynamic>.from(r)).toList();
          }
        } finally {
          await backupDb.close();
        }
      }

      final liveTables = (await _getUserTables(db)).toSet();
      var restoredTablesCount = 0;

      await db.execute('PRAGMA foreign_keys = OFF');
      try {
        await db.transaction((txn) async {
          for (final entry in tablesData.entries) {
            final tbl = entry.key;
            if (tbl == 'local_app_settings' || !liveTables.contains(tbl)) {
              continue;
            }
            final safeTbl = tbl.replaceAll('"', '""');
            final info = await txn.rawQuery('PRAGMA table_info("$safeTbl")');
            final liveCols = info.map((c) => c['name'].toString()).toSet();

            await txn.delete('"$safeTbl"');
            for (final row in entry.value) {
              final filtered = <String, Object?>{};
              row.forEach((k, v) {
                if (liveCols.contains(k)) {
                  filtered[k] = v;
                }
              });
              if (filtered.isNotEmpty) {
                await txn.insert(
                  '"$safeTbl"',
                  filtered,
                  conflictAlgorithm: ConflictAlgorithm.replace,
                );
              }
            }
            restoredTablesCount++;
          }
        });
      } finally {
        await db.execute('PRAGMA foreign_keys = ON');
      }

      await _refreshAll();
      _showMsg(_t(
        'تمت الاستعادة بنجاح ($restoredTablesCount جدول)',
        'Restore complete ($restoredTablesCount tables)',
      ));
    } catch (e) {
      _showMsg(_t('فشلت الاستعادة: $e', 'Restore failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteBackup(File file) async {
    try {
      await file.delete();
      await _refreshAll();
      _showMsg(_t('تم حذف النسخة الاحتياطية', 'Backup deleted'));
    } catch (e) {
      _showMsg(_t('تعذر الحذف: $e', 'Delete failed: $e'), isError: true);
    }
  }

  Future<void> _runManualSync() async {
    if (widget.onRunSync == null) {
      _showMsg(
        _t(
          'يمكن ربط زر المزامنة مباشرة بدالة المزامنة داخل SyncEngine عبر المعامل onRunSync.',
          'Wire onRunSync to your SyncEngine method to run manual sync here.',
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onRunSync!();
      await _refreshAll();
      _showMsg(_t('اكتملت المزامنة بنجاح', 'Sync completed'));
    } catch (e) {
      _showMsg(_t('تعذرت المزامنة: $e', 'Sync failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, textDirection: _lc.direction),
          backgroundColor:
              isError ? Colors.red.shade700 : Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Widget _statBox(String label, String value, Color color) {
    return Container(
      constraints: const BoxConstraints(minWidth: 120),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF101820),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: const TextStyle(color: Colors.white54, fontSize: 11)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 14.5,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                _t('النسخ الاحتياطي والمزامنة السحابية',
                    'Backup & Cloud Sync'),
                style: const TextStyle(fontSize: 16),
              ),
              actions: [
                IconButton(
                  tooltip: _t('تحديث', 'Refresh'),
                  onPressed: _isManager && !_busy ? _refreshAll : null,
                  icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
                ),
              ],
            ),
            body: !_isManager
                ? Center(
                    child: Text(
                      _t('هذه الشاشة متاحة لمدير النظام فقط',
                          'Manager access required'),
                      style: const TextStyle(
                          color: Colors.orangeAccent, fontSize: 15),
                    ),
                  )
                : _loading
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.amber),
                      )
                    : ListView(
                        padding: const EdgeInsets.all(14),
                        children: [
                          // --- بطاقة حالة المزامنة ---
                          Card(
                            color: const Color(0xFF18222C),
                            margin: const EdgeInsets.only(bottom: 14),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        _supabaseReady
                                            ? Icons.cloud_done_rounded
                                            : Icons.cloud_off_rounded,
                                        color: _supabaseReady
                                            ? Colors.tealAccent
                                            : Colors.orangeAccent,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _t('حالة الربط والمزامنة السحابية',
                                              'Cloud Sync Status'),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ),
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              Colors.cyan.shade700,
                                          foregroundColor: Colors.white,
                                        ),
                                        onPressed: _busy ? null : _runManualSync,
                                        icon: const Icon(Icons.sync_rounded,
                                            size: 18),
                                        label: Text(_t('مزامنة الآن',
                                            'Sync Now')),
                                      ),
                                    ],
                                  ),
                                  const Divider(
                                      color: Colors.white12, height: 20),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      _statBox(
                                        _t('Supabase', 'Supabase'),
                                        _supabaseReady
                                            ? _t('مهيأ', 'Ready')
                                            : _t('أوفلاين', 'Offline'),
                                        _supabaseReady
                                            ? Colors.tealAccent
                                            : Colors.orangeAccent,
                                      ),
                                      _statBox(
                                        _t('حجم قاعدة البيانات', 'DB Size'),
                                        _fmtBytes(_dbSizeBytes),
                                        Colors.amberAccent,
                                      ),
                                      if (_syncQueueTable != null)
                                        _statBox(
                                          _t('بانتظار الرفع', 'Pending Sync'),
                                          '$_pendingSyncCount',
                                          _pendingSyncCount > 0
                                              ? Colors.orangeAccent
                                              : Colors.tealAccent,
                                        ),
                                      _statBox(
                                        _t('الأصناف', 'Items'),
                                        '${_tableCounts['items'] ?? 0}',
                                        Colors.cyanAccent,
                                      ),
                                      _statBox(
                                        _t('الفواتير', 'Invoices'),
                                        '${_tableCounts['invoices'] ?? 0}',
                                        Colors.cyanAccent,
                                      ),
                                      _statBox(
                                        _t('العملاء والموردين', 'Partners'),
                                        '${_tableCounts['partners'] ?? 0}',
                                        Colors.cyanAccent,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // --- بطاقة إنشاء النسخة الاحتياطية ---
                          Card(
                            color: const Color(0xFF18222C),
                            margin: const EdgeInsets.only(bottom: 14),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.backup_rounded,
                                          color: Colors.amberAccent),
                                      const SizedBox(width: 8),
                                      Text(
                                        _t('إنشاء نسخة احتياطية محلية',
                                            'Create Local Backup'),
                                        style: const TextStyle(
                                          color: Colors.amberAccent,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _lastBackupAt == null
                                        ? _t('لم تُؤخذ أي نسخة احتياطية بعد.',
                                            'No backups taken yet.')
                                        : '${_t("آخر نسخة:", "Last backup:")} ${_lastBackupAt!.substring(0, 16).replaceFirst('T', ' ')}',
                                    style: const TextStyle(
                                        color: Colors.white60, fontSize: 12),
                                  ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 10,
                                    children: [
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              Colors.amber.shade700,
                                          foregroundColor: Colors.black,
                                        ),
                                        onPressed:
                                            _busy ? null : _createSqliteBackup,
                                        icon: const Icon(Icons.storage_rounded,
                                            size: 18),
                                        label: Text(_t(
                                            'نسخة SQLite كاملة (.db)',
                                            'Full SQLite (.db)')),
                                      ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.tealAccent,
                                          side: const BorderSide(
                                              color: Colors.tealAccent),
                                        ),
                                        onPressed:
                                            _busy ? null : _createJsonBackup,
                                        icon: const Icon(Icons.data_object,
                                            size: 18),
                                        label: Text(_t(
                                            'نسخة JSON + SHA-256',
                                            'JSON + SHA-256')),
                                      ),
                                    ],
                                  ),
                                  SwitchListTile(
                                    contentPadding:
                                        const EdgeInsets.only(top: 8),
                                    activeColor: Colors.amber,
                                    title: Text(
                                      _t('تفعيل تذكير النسخ الاحتياطي التلقائي',
                                          'Enable Auto-Backup Reminder Flag'),
                                      style: const TextStyle(
                                          color: Colors.white, fontSize: 13),
                                    ),
                                    value: _autoBackupEnabled,
                                    onChanged: (v) async {
                                      await PrinterConfigService
                                          .writeLocalSetting(
                                        'auto_backup_enabled',
                                        v ? 'true' : 'false',
                                      );
                                      setState(() => _autoBackupEnabled = v);
                                    },
                                  ),
                                  const Divider(color: Colors.white12),
                                  Text(
                                    _t('مجلد الحفظ:', 'Backup folder:'),
                                    style: const TextStyle(
                                        color: Colors.white54, fontSize: 11.5),
                                  ),
                                  SelectableText(
                                    _backupDirPath,
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                        color: Colors.cyanAccent, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // --- الاستعادة من مسار مخصص ---
                          Card(
                            color: const Color(0xFF18222C),
                            margin: const EdgeInsets.only(bottom: 14),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _t('استعادة من مسار ملف مخصص (فلاشة USB / مجلد خارجي)',
                                        'Restore from Custom File Path'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: _restorePathCtrl,
                                          textDirection: TextDirection.ltr,
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12.5),
                                          decoration: InputDecoration(
                                            hintText:
                                                r'D:\backups\onyx_backup.db',
                                            hintStyle: const TextStyle(
                                                color: Colors.white38,
                                                fontSize: 12),
                                            filled: true,
                                            fillColor:
                                                const Color(0xFF101820),
                                            isDense: true,
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: BorderSide.none,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      ElevatedButton(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              Colors.orange.shade700,
                                          foregroundColor: Colors.black,
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : () => _confirmAndRestore(
                                                _restorePathCtrl.text),
                                        child: Text(_t('استعادة', 'Restore')),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // --- قائمة النسخ المحفوظة ---
                          Text(
                            '${_t("النسخ الاحتياطية المحفوظة", "Saved Backups")} (${_backupFiles.length})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (_backupFiles.isEmpty)
                            Card(
                              color: const Color(0xFF18222C),
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  _t('لا توجد نسخ محفوظة داخل المجلد حتى الآن',
                                      'No backup files in folder yet'),
                                  textAlign: TextAlign.center,
                                  style:
                                      const TextStyle(color: Colors.white54),
                                ),
                              ),
                            )
                          else
                            ..._backupFiles.map((file) {
                              final stat = file.statSync();
                              final name = p.basename(file.path);
                              final isJson =
                                  p.extension(name).toLowerCase() == '.json';
                              return Card(
                                color: const Color(0xFF18222C),
                                margin: const EdgeInsets.only(bottom: 8),
                                child: ListTile(
                                  leading: Icon(
                                    isJson
                                        ? Icons.data_object
                                        : Icons.storage_rounded,
                                    color: isJson
                                        ? Colors.tealAccent
                                        : Colors.amberAccent,
                                  ),
                                  title: Text(
                                    name,
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${_fmtBytes(stat.size)}  |  ${stat.modified.toString().substring(0, 16)}',
                                    style: const TextStyle(
                                        color: Colors.white54, fontSize: 11.5),
                                  ),
                                  trailing: Wrap(
                                    spacing: 4,
                                    children: [
                                      IconButton(
                                        tooltip: _t('نسخ المسار', 'Copy Path'),
                                        onPressed: () async {
                                          await Clipboard.setData(
                                            ClipboardData(text: file.path),
                                          );
                                          _showMsg(_t('تم نسخ المسار',
                                              'Path copied'));
                                        },
                                        icon: const Icon(Icons.copy,
                                            color: Colors.cyanAccent, size: 18),
                                      ),
                                      IconButton(
                                        tooltip: _t('استعادة', 'Restore'),
                                        onPressed: _busy
                                            ? null
                                            : () =>
                                                _confirmAndRestore(file.path),
                                        icon: const Icon(
                                          Icons.settings_backup_restore_rounded,
                                          color: Colors.orangeAccent,
                                          size: 20,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: _t('حذف', 'Delete'),
                                        onPressed: _busy
                                            ? null
                                            : () => _deleteBackup(file),
                                        icon: const Icon(Icons.delete_outline,
                                            color: Colors.redAccent, size: 20),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
          ),
        );
      },
    );
  }
}
