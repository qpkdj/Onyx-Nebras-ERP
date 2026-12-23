import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sqflite/sqflite.dart';
import '../database/db_helper.dart';

class SupabaseSyncService {
  static bool _initialized = false;

  static Future<void> _ensureTable() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
  }

  static Future<void> saveConfig(String url, String anonKey) async {
    await _ensureTable();
    final db = await DbHelper.instance.database;
    await db.insert('app_meta', {'key': 'supabase_url', 'value': url.trim()}, conflictAlgorithm: ConflictAlgorithm.replace);
    await db.insert('app_meta', {'key': 'supabase_key', 'value': anonKey.trim()}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future loadConfig() async {
    await _ensureTable();
    final db = await DbHelper.instance.database;
    final urlRes = await db.query('app_meta', where: 'key = ?', whereArgs: ['supabase_url']);
    final keyRes = await db.query('app_meta', where: 'key = ?', whereArgs: ['supabase_key']);
    return {
      'url': urlRes.isNotEmpty ? '${urlRes.first['value']}' : '',
      'key': keyRes.isNotEmpty ? '${keyRes.first['value']}' : '',
    };
  }

  static Future<String> syncAll() async {
    final cfg = await loadConfig();
    final url = '${cfg['url']}';
    final key = '${cfg['key']}';
    if (url.isEmpty || key.isEmpty) {
      return 'يرجى إدخال رابط Supabase والمفتاح أولاً';
    }

    try {
      if (!_initialized) {
        await Supabase.initialize(url: url, anonKey: key);
        _initialized = true;
      }
      final client = Supabase.instance.client;
      final invoices = await DbHelper.instance.getInvoices('sale');
      if (invoices.isNotEmpty) {
        await client.from('invoices').upsert(invoices.map((e) => Map<String, Object?>.from(e)).toList());
      }
      return 'تمت المزامنة بنجاح (${invoices.length} فاتورة)';
    } catch (e) {
      return 'تعذرت المزامنة: $e';
    }
  }
}
