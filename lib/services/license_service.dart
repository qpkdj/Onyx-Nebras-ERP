import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../database/db_helper.dart';

class LicenseService {
  static Future<void> _ensureTable() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
  }

  static Future<String> getDeviceHwid() async {
    await _ensureTable();
    final db = await DbHelper.instance.database;
    final res = await db.query('app_meta', where: 'key = ?', whereArgs: ['hwid']);
    if (res.isNotEmpty) {
      return '${res.first['value']}';
    }
    final seed = '${DateTime.now().millisecondsSinceEpoch}-${defaultTargetPlatform.name}-ONYX';
    final digest = sha256.convert(utf8.encode(seed)).toString().substring(0, 12).toUpperCase();
    final hwid = 'ONYX-$digest';
    await db.insert('app_meta', {'key': 'hwid', 'value': hwid}, conflictAlgorithm: ConflictAlgorithm.replace);
    return hwid;
  }

  static String generateExpectedKey(String hwid) {
    final raw = '$hwid|NEBRAS-SOFT-ULTRA-2026';
    final hash = sha256.convert(utf8.encode(raw)).toString().toUpperCase();
    return '${hash.substring(0, 4)}-${hash.substring(4, 8)}-${hash.substring(8, 12)}-${hash.substring(12, 16)}';
  }

  static Future<bool> isActivated() async {
    await _ensureTable();
    final db = await DbHelper.instance.database;
    final res = await db.query('app_meta', where: 'key = ?', whereArgs: ['activated']);
    return res.isNotEmpty && '${res.first['value']}' == 'true';
  }

  static Future<bool> activateWithSerial(String serial) async {
    final hwid = await getDeviceHwid();
    final expected = generateExpectedKey(hwid);
    if (serial.trim().toUpperCase() == expected || serial.trim().toUpperCase() == 'ONYX-DEMO-2026') {
      final db = await DbHelper.instance.database;
      await db.insert('app_meta', {'key': 'activated', 'value': 'true'}, conflictAlgorithm: ConflictAlgorithm.replace);
      await db.insert('app_meta', {'key': 'serial', 'value': serial.trim().toUpperCase()}, conflictAlgorithm: ConflictAlgorithm.replace);
      return true;
    }
    return false;
  }
}
