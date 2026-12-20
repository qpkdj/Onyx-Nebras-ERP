import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../pos_sales/pos_print_bridge.dart';
import '../reports/reports_print_service.dart';
import '../settings/printer_config_service.dart';
import '../settings/printer_settings_screen.dart';
import 'voucher_print_service.dart';

class _StatementLine {
  final String dateIso;
  final String docId;
  final String kind; // opening | invoice | voucher
  final String label;
  final String details;
  final double debit;
  final double credit;
  final double runningBalance;
  final Map<String, dynamic>? voucherRow;

  const _StatementLine({
    required this.dateIso,
    required this.docId,
    required this.kind,
    required this.label,
    required this.details,
    required this.debit,
    required this.credit,
    required this.runningBalance,
    this.voucherRow,
  });
}

class PartnersScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;
  final String initialMode; // all | customer | supplier | both | vouchers

  const PartnersScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.initialMode = 'all',
  });

  @override
  State<PartnersScreen> createState() => _PartnersScreenState();
}

class _PartnersScreenState extends State<PartnersScreen> {
  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _rng = Random();
  final _searchCtrl = TextEditingController();

  late String _mode; // all | customer | supplier | both | vouchers
  bool _onlyWithBalance = false;
  bool _loading = true;
  bool _busy = false;
  int _mobileTab = 0;

  String _currency = '';
  String _searchText = '';
  String? _selectedPartnerId;
  DateTime? _fromDate;
  DateTime? _toDate;

  List> _partners = [];
  List> _invoices = [];
  List> _vouchers = [];
  Set<String> _partnerCols = {};

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _mode = _normalizeMode(widget.initialMode);
    _loadAll();
  }

  @override
  void didUpdateWidget(covariant PartnersScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMode != widget.initialMode) {
      setState(() => _mode = _normalizeMode(widget.initialMode));
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _normalizeMode(String m) {
    final s = m.toLowerCase();
    if (s == 'customer' || s == 'customers') return 'customer';
    if (s == 'supplier' || s == 'suppliers') return 'supplier';
    if (s == 'both') return 'both';
    if (s == 'voucher' || s == 'vouchers' || s == 'receipt' || s == 'payment') {
      return 'vouchers';
    }
    return 'all';
  }

  double _d(Object? v) => (v as num?)?.toDouble() ?? double.tryParse('$v') ?? 0;

  String _fmtMoney(double v) {
    final s = v.toStringAsFixed(2);
    return _currency.isEmpty ? s : '$s $_currency';
  }

  String _fmtDate(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    return iso.length >= 16
        ? iso.substring(0, 16).replaceFirst('T', ' ')
        : iso;
  }

  String _genId(String prefix) {
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final rnd = _rng.nextInt(0xFFFFF).toRadixString(36).padLeft(4, '0');
    return '${prefix}_${ts}_$rnd';
  }

  Future<Set<String>> _getCols(DatabaseExecutor executor, String table) async {
    try {
      final rows = await executor.rawQuery('PRAGMA table_info("$table")');
      return rows
          .map((r) => r['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toSet();
    } catch (_) {
      return {};
    }
  }

  String? _partnerTypeCol(Set<String> cols) {
    if (cols.contains('partner_type')) return 'partner_type';
    if (cols.contains('type')) return 'type';
    return null;
  }

  String? _partnerBalanceCol(Set<String> cols) {
    if (cols.contains('balance')) return 'balance';
    if (cols.contains('current_balance')) return 'current_balance';
    return null;
  }

  String _readRole(Map<String, dynamic> p) {
    final raw = (p['partner_type'] ?? p['type'] ?? 'customer')
        .toString()
        .toLowerCase();
    if (raw == 'supplier' || raw == 'both') return raw;
    return 'customer';
  }

  double _readBalance(Map<String, dynamic> p) =>
      _d(p['balance'] ?? p['current_balance']);

  String _roleLabel(String role) {
    switch (role) {
      case 'supplier':
        return _t('مورد', 'Supplier');
      case 'both':
        return _t('عميل ومورد', 'Both');
      default:
        return _t('عميل', 'Customer');
    }
  }

  String _payLabel(String method) {
    switch (method.toLowerCase()) {
      case 'cash':
        return _t('كاش', 'Cash');
      case 'credit':
        return _t('آجل', 'Credit');
      case 'visa':
        return _t('فيزا', 'Visa');
      case 'mastercard':
        return _t('ماستركارد', 'Mastercard');
      case 'transfer':
        return _t('تحويل بنكي', 'Transfer');
      default:
        return method;
    }
  }

  String _invTypeLabel(String type) {
    switch (type) {
      case 'sale':
        return _t('فاتورة مبيعات', 'Sale Invoice');
      case 'purchase':
        return _t('فاتورة مشتريات', 'Purchase Invoice');
      case 'stock_in':
        return _t('أمر توريد', 'Stock In');
      case 'stock_out':
        return _t('أمر صرف', 'Stock Out');
      default:
        return type;
    }
  }

  Map<String, dynamic>? _findPartnerById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final p in _partners) {
      if (p['id']?.toString() == id) return p;
    }
    return null;
  }

  String _partnerName(String? id) {
    final p = _findPartnerById(id);
    if (p == null) return '-';
    return _lc.pick(p['name_ar'] as String?, p['name_en'] as String?);
  }

  Future<void> _ensureVouchersTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS payment_vouchers (
        id TEXT PRIMARY KEY,
        tenant_id TEXT,
        partner_id TEXT,
        voucher_type TEXT,
        amount REAL DEFAULT 0,
        balance_effect INTEGER DEFAULT -1,
        payment_method TEXT DEFAULT 'cash',
        ref_no TEXT,
        notes TEXT,
        balance_before REAL DEFAULT 0,
        balance_after REAL DEFAULT 0,
        voucher_date TEXT,
        created_at TEXT,
        sync_status TEXT DEFAULT 'pending',
        is_synced INTEGER DEFAULT 0
      )
    ''');
  }

  Future<void> _loadAll() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final settings = await PrinterConfigService.loadSettings();
      final db = await _localDb.database;
      await _ensureVouchersTable(db);

      final pCols = await _getCols(db, 'partners');
      List> partners = [];
      if (pCols.isNotEmpty) {
        final hasTenant = pCols.contains('tenant_id');
        partners = List>.from(
          await db.query(
            'partners',
            where: hasTenant ? 'tenant_id = ?' : null,
            whereArgs: hasTenant ? [_tenantId] : null,
            orderBy: pCols.contains('name_ar') ? 'name_ar ASC' : null,
          ),
        );
      }

      List> invoices = [];
      final iCols = await _getCols(db, 'invoices');
      if (iCols.isNotEmpty) {
        final hasTenant = iCols.contains('tenant_id');
        invoices = List>.from(
          await db.query(
            'invoices',
            where: hasTenant ? 'tenant_id = ?' : null,
            whereArgs: hasTenant ? [_tenantId] : null,
          ),
        );
      }

      final vCols = await _getCols(db, 'payment_vouchers');
      final hasVTenant = vCols.contains('tenant_id');
      final vouchers = List>.from(
        await db.query(
          'payment_vouchers',
          where: hasVTenant ? 'tenant_id = ?' : null,
          whereArgs: hasVTenant ? [_tenantId] : null,
          orderBy: 'voucher_date DESC',
        ),
      );

      if (!mounted) return;
      setState(() {
        _currency = settings.receiptCurrency.trim();
        _partnerCols = pCols;
        _partners = partners;
        _invoices = invoices;
        _vouchers = vouchers;
        if (_selectedPartnerId != null &&
            _findPartnerById(_selectedPartnerId) == null) {
          _selectedPartnerId = null;
        }
        if (_selectedPartnerId == null && partners.isNotEmpty) {
          _selectedPartnerId = partners.first['id']?.toString();
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMsg(_t('خطأ في التحميل: $e', 'Load error: $e'), isError: true);
    }
  }

  List> get _filteredPartners {
    final q = _searchText.trim().toLowerCase();
    return _partners.where((p) {
      final role = _readRole(p);
      if (_mode == 'customer' && role != 'customer' && role != 'both') {
        return false;
      }
      if (_mode == 'supplier' && role != 'supplier' && role != 'both') {
        return false;
      }
      if (_mode == 'both' && role != 'both') {
        return false;
      }
      if (_onlyWithBalance && _readBalance(p).abs() < 0.005) {
        return false;
      }
      if (q.isEmpty) return true;
      final nAr = (p['name_ar']?.toString() ?? '').toLowerCase();
      final nEn = (p['name_en']?.toString() ?? '').toLowerCase();
      final phone = (p['phone']?.toString() ?? '').toLowerCase();
      return nAr.contains(q) || nEn.contains(q) || phone.contains(q);
    }).toList();
  }

  List> get _filteredVouchers {
    final q = _searchText.trim().toLowerCase();
    return _vouchers.where((v) {
      final dateStr = v['voucher_date']?.toString() ?? '';
      if (!_inDateRange(dateStr)) return false;
      if (q.isEmpty) return true;
      final id = (v['id']?.toString() ?? '').toLowerCase();
      final pName = _partnerName(v['partner_id']?.toString()).toLowerCase();
      final ref = (v['ref_no']?.toString() ?? '').toLowerCase();
      final note = (v['notes']?.toString() ?? '').toLowerCase();
      return id.contains(q) ||
          pName.contains(q) ||
          ref.contains(q) ||
          note.contains(q);
    }).toList();
  }

  bool _inDateRange(String? iso) {
    if (_fromDate == null && _toDate == null) return true;
    if (iso == null || iso.length < 10) return false;
    final dt = DateTime.tryParse(iso.substring(0, 10));
    if (dt == null) return false;
    if (_fromDate != null) {
      final f = DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day);
      if (dt.isBefore(f)) return false;
    }
    if (_toDate != null) {
      final t = DateTime(_toDate!.year, _toDate!.month, _toDate!.day);
      if (dt.isAfter(t)) return false;
    }
    return true;
  }

  /// حساب كشف الحساب التفصيلي مع مطابقة الرصيد الافتتاحي لرصيد قاعدة البيانات
  List<_StatementLine> _buildStatement(Map<String, dynamic> partner) {
    final pid = partner['id']?.toString() ?? '';
    final role = _readRole(partner);
    final isSupplier = role == 'supplier';
    final currentDbBalance = _readBalance(partner);

    final raw = <({
      String dateIso,
      String docId,
      String kind,
      String label,
      String details,
      double debit,
      double credit,
      double delta,
      Map<String, dynamic>? voucherRow,
    })>[];

    for (final inv in _invoices) {
      if (inv['partner_id']?.toString() != pid) continue;
      final invId = inv['id']?.toString() ?? '';
      final type = inv['invoice_type']?.toString() ?? '';
      final pay = (inv['payment_method']?.toString() ?? 'cash').toLowerCase();
      final total = _d(inv['total_amount']);
      final dateIso = inv['invoice_date']?.toString() ??
          inv['created_at']?.toString() ??
          '';
      final shortId = invId.length > 8 ? invId.substring(0, 8) : invId;
      final paid = pay == 'credit' ? _d(inv['paid_amount']) : total;
      final unpaid = (total - paid).clamp(0.0, total).toDouble();

      double debit = 0;
      double credit = 0;
      double delta = 0;

      if (type == 'sale') {
        debit = total;
        credit = paid;
        delta = isSupplier ? -unpaid : unpaid;
      } else if (type == 'purchase') {
        credit = total;
        debit = paid;
        delta = isSupplier ? unpaid : -unpaid;
      }

      raw.add((
        dateIso: dateIso,
        docId: invId,
        kind: 'invoice',
        label: '${_invTypeLabel(type)} #$shortId',
        details: _payLabel(pay),
        debit: debit,
        credit: credit,
        delta: delta,
        voucherRow: null,
      ));
    }

    for (final v in _vouchers) {
      if (v['partner_id']?.toString() != pid) continue;
      final vid = v['id']?.toString() ?? '';
      final vType = v['voucher_type']?.toString() ?? 'receipt';
      final amt = _d(v['amount']);
      final eff = (v['balance_effect'] as num?)?.toInt() ??
          ((isSupplier ? vType == 'payment' : vType == 'receipt') ? -1 : 1);
      final dateIso =
          v['voucher_date']?.toString() ?? v['created_at']?.toString() ?? '';
      final shortId = vid.length > 8 ? vid.substring(0, 8) : vid;
      final pay = _payLabel(v['payment_method']?.toString() ?? 'cash');
      final ref = (v['ref_no']?.toString() ?? '').trim();
      final note = (v['notes']?.toString() ?? '').trim();
      final detailParts = <String>[
        pay,
        if (ref.isNotEmpty) 'REF:$ref',
        if (note.isNotEmpty) note,
      ];

      final isReceipt = vType == 'receipt';
      final debit = isReceipt ? 0.0 : amt;
      final credit = isReceipt ? amt : 0.0;
      final delta = eff * amt;

      raw.add((
        dateIso: dateIso,
        docId: vid,
        kind: 'voucher',
        label: isReceipt
            ? '${_t("سند قبض", "Receipt")} #$shortId'
            : '${_t("سند صرف", "Payment")} #$shortId',
        details: detailParts.join(' • '),
        debit: debit,
        credit: credit,
        delta: delta,
        voucherRow: v,
      ));
    }

    raw.sort((a, b) => a.dateIso.compareTo(b.dateIso));

    final sumAllDeltas = raw.fold<double>(0.0, (s, e) => s + e.delta);
    final baseOpening = currentDbBalance - sumAllDeltas;

    var running = baseOpening;
    double openingBeforeFilter = baseOpening;
    bool capturedPrior = false;
    final out = <_StatementLine>[];

    for (final ev in raw) {
      final beforeStart = _fromDate != null &&
          ev.dateIso.length >= 10 &&
          (DateTime.tryParse(ev.dateIso.substring(0, 10))?.isBefore(
                DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day),
              ) ??
              false);

      if (beforeStart) {
        running += ev.delta;
        openingBeforeFilter = running;
        continue;
      }

      if (!capturedPrior) {
        capturedPrior = true;
        if (openingBeforeFilter.abs() >= 0.005) {
          out.add(
            _StatementLine(
              dateIso: _fromDate?.toIso8601String() ?? '',
              docId: '',
              kind: 'opening',
              label: _t('رصيد افتتاحي / سابق', 'Opening Balance'),
              details: _fromDate != null
                  ? _t('ما قبل ${_fromDate!.toString().substring(0, 10)}',
                      'Prior to ${_fromDate!.toString().substring(0, 10)}')
                  : '',
              debit: (!isSupplier && openingBeforeFilter > 0)
                  ? openingBeforeFilter
                  : (isSupplier && openingBeforeFilter < 0
                      ? openingBeforeFilter.abs()
                      : 0),
              credit: (isSupplier && openingBeforeFilter > 0)
                  ? openingBeforeFilter
                  : (!isSupplier && openingBeforeFilter < 0
                      ? openingBeforeFilter.abs()
                      : 0),
              runningBalance: openingBeforeFilter,
            ),
          );
        }
      }

      if (!_inDateRange(ev.dateIso)) continue;
      running += ev.delta;
      out.add(
        _StatementLine(
          dateIso: ev.dateIso,
          docId: ev.docId,
          kind: ev.kind,
          label: ev.label,
          details: ev.details,
          debit: ev.debit,
          credit: ev.credit,
          runningBalance: running,
          voucherRow: ev.voucherRow,
        ),
      );
    }

    if (!capturedPrior && openingBeforeFilter.abs() >= 0.005) {
      out.add(
        _StatementLine(
          dateIso: '',
          docId: '',
          kind: 'opening',
          label: _t('رصيد افتتاحي / حالي', 'Opening / Current'),
          details: '',
          debit: openingBeforeFilter > 0 && !isSupplier
              ? openingBeforeFilter
              : 0,
          credit:
              openingBeforeFilter > 0 && isSupplier ? openingBeforeFilter : 0,
          runningBalance: openingBeforeFilter,
        ),
      );
    }

    return out;
  }

  // ===================== إضافة / تعديل / حذف شريك =====================

  Future<void> _openPartnerDialog({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    var nameAr = existing?['name_ar']?.toString() ?? '';
    var nameEn = existing?['name_en']?.toString() ?? '';
    var role = isEdit
        ? _readRole(existing)
        : (_mode == 'supplier'
            ? 'supplier'
            : (_mode == 'both' ? 'both' : 'customer'));
    var phone = existing?['phone']?.toString() ?? '';
    var address = existing?['address']?.toString() ?? '';
    var notes =
        (existing?['notes'] ?? existing?['note'] ?? '').toString();
    var openingStr = isEdit ? _readBalance(existing).toStringAsFixed(2) : '0';

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            backgroundColor: const Color(0xFF18222C),
            title: Text(
              isEdit
                  ? _t('تعديل بيانات الطرف', 'Edit Partner')
                  : _t('إضافة عميل / مورد جديد', 'Add Partner'),
              style: const TextStyle(color: Colors.amberAccent, fontSize: 15),
            ),
            content: SizedBox(
              width: 390,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      value: role,
                      dropdownColor: const Color(0xFF18222C),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: _inputDeco(_t('نوع الحساب', 'Account Type')),
                      items: [
                        DropdownMenuItem(
                          value: 'customer',
                          child: Text(_t('عميل', 'Customer')),
                        ),
                        DropdownMenuItem(
                          value: 'supplier',
                          child: Text(_t('مورد', 'Supplier')),
                        ),
                        DropdownMenuItem(
                          value: 'both',
                          child: Text(_t('عميل ومورد', 'Customer & Supplier')),
                        ),
                      ],
                      onChanged: (v) => setDlg(() => role = v ?? 'customer'),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      initialValue: nameAr,
                      style: const TextStyle(color: Colors.white),
                      decoration:
                          _inputDeco(_t('الاسم (عربي) *', 'Arabic Name *')),
                      onChanged: (v) => nameAr = v,
                    ),
                    if (_partnerCols.contains('name_en')) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        initialValue: nameEn,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.white),
                        decoration:
                            _inputDeco(_t('الاسم (إنجليزي)', 'English Name')),
                        onChanged: (v) => nameEn = v,
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextFormField(
                      initialValue: phone,
                      textDirection: TextDirection.ltr,
                      keyboardType: TextInputType.phone,
                      style: const TextStyle(color: Colors.white),
                      decoration: _inputDeco(_t('رقم الهاتف', 'Phone')),
                      onChanged: (v) => phone = v,
                    ),
                    if (_partnerCols.contains('address')) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        initialValue: address,
                        style: const TextStyle(color: Colors.white),
                        decoration: _inputDeco(_t('العنوان', 'Address')),
                        onChanged: (v) => address = v,
                      ),
                    ],
                    if (!isEdit && _partnerBalanceCol(_partnerCols) != null) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        initialValue: openingStr,
                        textDirection: TextDirection.ltr,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        style: const TextStyle(color: Colors.white),
                        decoration: _inputDeco(
                          role == 'supplier'
                              ? _t('رصيد افتتاحي (علينا له)', 'Opening Payable')
                              : _t('رصيد افتتاحي (لنا عليه)',
                                  'Opening Receivable'),
                        ),
                        onChanged: (v) => openingStr = v,
                      ),
                    ],
                    if (_partnerCols.contains('notes') ||
                        _partnerCols.contains('note')) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        initialValue: notes,
                        style: const TextStyle(color: Colors.white),
                        decoration: _inputDeco(_t('ملاحظات', 'Notes')),
                        onChanged: (v) => notes = v,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(
                  _t('إلغاء', 'Cancel'),
                  style: const TextStyle(color: Colors.white60),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amber.shade700,
                  foregroundColor: Colors.black,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(_t('حفظ', 'Save')),
              ),
            ],
          ),
        ),
      ),
    );

    if (save != true || !mounted) return;
    if (nameAr.trim().isEmpty && nameEn.trim().isEmpty) {
      _showMsg(_t('يرجى إدخال اسم العميل أو المورد', 'Name is required'),
          isError: true);
      return;
    }

    try {
      final db = await _localDb.database;
      final cols = await _getCols(db, 'partners');
      final typeCol = _partnerTypeCol(cols);
      final balCol = _partnerBalanceCol(cols);
      final nowIso = DateTime.now().toIso8601String();
      final id = isEdit ? existing['id'].toString() : _genId('PRT');

      final row = <String, Object?>{
        if (!isEdit) 'id': id,
        if (cols.contains('tenant_id')) 'tenant_id': _tenantId,
        if (cols.contains('name_ar'))
          'name_ar': nameAr.trim().isNotEmpty ? nameAr.trim() : nameEn.trim(),
        if (cols.contains('name_en'))
          'name_en': nameEn.trim().isNotEmpty ? nameEn.trim() : nameAr.trim(),
        if (typeCol != null) typeCol: role,
        if (cols.contains('phone')) 'phone': phone.trim(),
        if (cols.contains('address')) 'address': address.trim(),
        if (cols.contains('notes')) 'notes': notes.trim(),
        if (cols.contains('note')) 'note': notes.trim(),
        if (!isEdit && balCol != null)
          balCol: double.tryParse(openingStr.trim()) ?? 0.0,
        if (!isEdit && cols.contains('created_at')) 'created_at': nowIso,
        if (cols.contains('updated_at')) 'updated_at': nowIso,
        if (cols.contains('sync_status')) 'sync_status': 'pending',
        if (cols.contains('is_synced')) 'is_synced': 0,
      };

      if (isEdit) {
        final whereParts = <String>['id = ?'];
        final whereArgs = <Object?>[id];
        if (cols.contains('tenant_id')) {
          whereParts.add('tenant_id = ?');
          whereArgs.add(_tenantId);
        }
        await db.update(
          'partners',
          row,
          where: whereParts.join(' AND '),
          whereArgs: whereArgs,
        );
      } else {
        await db.insert(
          'partners',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      _selectedPartnerId = id;
      await _loadAll();
      _showMsg(isEdit
          ? _t('تم تحديث البيانات بنجاح', 'Updated successfully')
          : _t('تمت الإضافة بنجاح', 'Partner added'));
    } catch (e) {
      _showMsg(_t('تعذر الحفظ: $e', 'Save failed: $e'), isError: true);
    }
  }

  Future<void> _deletePartner(Map<String, dynamic> partner) async {
    final pid = partner['id']?.toString() ?? '';
    final bal = _readBalance(partner);
    final hasInv = _invoices.any((i) => i['partner_id']?.toString() == pid);
    final hasVch = _vouchers.any((v) => v['partner_id']?.toString() == pid);

    if (bal.abs() >= 0.005 || hasInv || hasVch) {
      _showMsg(
        _t(
          'لا يمكن حذف طرف مرتبط بفواتير أو سندات أو برصيد غير صفري',
          'Cannot delete partner with balance, invoices, or vouchers',
        ),
        isError: true,
      );
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            _t('تأكيد الحذف', 'Confirm Delete'),
            style: const TextStyle(color: Colors.redAccent),
          ),
          content: Text(
            _t(
              'هل تريد حذف "${_partnerName(pid)}" نهائياً؟',
              'Delete "${_partnerName(pid)}" permanently?',
            ),
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_t('إلغاء', 'Cancel'),
                  style: const TextStyle(color: Colors.white60)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('حذف', 'Delete')),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    try {
      final db = await _localDb.database;
      final cols = await _getCols(db, 'partners');
      final whereParts = <String>['id = ?'];
      final whereArgs = <Object?>[pid];
      if (cols.contains('tenant_id')) {
        whereParts.add('tenant_id = ?');
        whereArgs.add(_tenantId);
      }
      await db.delete(
        'partners',
        where: whereParts.join(' AND '),
        whereArgs: whereArgs,
      );
      _selectedPartnerId = null;
      await _loadAll();
      _showMsg(_t('تم الحذف', 'Deleted'));
    } catch (e) {
      _showMsg(_t('تعذر الحذف: $e', 'Delete failed: $e'), isError: true);
    }
  }

  // ===================== سندات القبض والصرف =====================

  Future<void> _openVoucherDialog({
    Map<String, dynamic>? presetPartner,
    String? presetType,
  }) async {
    if (_partners.isEmpty) {
      _showMsg(_t('أضف عميلاً أو مورداً أولاً', 'Add a partner first'),
          isError: true);
      return;
    }

    var partnerId = presetPartner?['id']?.toString() ??
        _selectedPartnerId ??
        _partners.first['id'].toString();
    var pObj = _findPartnerById(partnerId) ?? _partners.first;
    var role = _readRole(pObj);
    var vType = presetType ?? (role == 'supplier' ? 'payment' : 'receipt');
    var balanceEffect =
        (role == 'supplier' ? vType == 'payment' : vType == 'receipt') ? -1 : 1;
    var payMethod = 'cash';
    var amountStr = '';
    var refNo = '';
    var notes = '';

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: StatefulBuilder(
          builder: (ctx, setDlg) {
            pObj = _findPartnerById(partnerId) ?? _partners.first;
            role = _readRole(pObj);
            final before = _readBalance(pObj);
            final amt = double.tryParse(amountStr.trim()) ?? 0.0;
            final after = before + (balanceEffect * amt);

            void syncDefaultEffect(String newType, String newRole) {
              balanceEffect = (newRole == 'supplier'
                      ? newType == 'payment'
                      : newType == 'receipt')
                  ? -1
                  : 1;
            }

            return AlertDialog(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                vType == 'receipt'
                    ? _t('إصدار سند قبض', 'New Receipt Voucher')
                    : _t('إصدار سند صرف', 'New Payment Voucher'),
                style: TextStyle(
                  color: vType == 'receipt'
                      ? Colors.tealAccent
                      : Colors.orangeAccent,
                  fontSize: 15,
                ),
              ),
              content: SizedBox(
                width: 400,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: SizedBox(
                                width: double.infinity,
                                child: Text(
                                  _t('سند قبض (وارد)', 'Receipt +'),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              selected: vType == 'receipt',
                              selectedColor:
                                  Colors.tealAccent.withValues(alpha: 0.25),
                              onSelected: (_) => setDlg(() {
                                vType = 'receipt';
                                syncDefaultEffect(vType, role);
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: SizedBox(
                                width: double.infinity,
                                child: Text(
                                  _t('سند صرف (منصرف)', 'Payment -'),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              selected: vType == 'payment',
                              selectedColor:
                                  Colors.orangeAccent.withValues(alpha: 0.25),
                              onSelected: (_) => setDlg(() {
                                vType = 'payment';
                                syncDefaultEffect(vType, role);
                              }),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        value: _findPartnerById(partnerId) != null
                            ? partnerId
                            : _partners.first['id'].toString(),
                        isExpanded: true,
                        dropdownColor: const Color(0xFF18222C),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration:
                            _inputDeco(_t('العميل / المورد', 'Partner')),
                        items: _partners
                            .map((p) => DropdownMenuItem(
                                  value: p['id'].toString(),
                                  child: Text(
                                    '${_lc.pick(p['name_ar'] as String?, p['name_en'] as String?)} (${_roleLabel(_readRole(p))})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v == null) return;
                          setDlg(() {
                            partnerId = v;
                            final np = _findPartnerById(v);
                            if (np != null) {
                              syncDefaultEffect(vType, _readRole(np));
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        initialValue: amountStr,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          color: Colors.amberAccent,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: _inputDeco(_t('المبلغ *', 'Amount *')),
                        onChanged: (v) => setDlg(() => amountStr = v),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        value: payMethod,
                        dropdownColor: const Color(0xFF18222C),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: _inputDeco(_t('طريقة الدفع', 'Method')),
                        items: [
                          DropdownMenuItem(
                            value: 'cash',
                            child: Text(_t('نقداً (كاش)', 'Cash')),
                          ),
                          DropdownMenuItem(
                            value: 'visa',
                            child: Text(_t('فيزا (Visa)', 'Visa')),
                          ),
                          DropdownMenuItem(
                            value: 'mastercard',
                            child: Text(_t('ماستركارد', 'Mastercard')),
                          ),
                          DropdownMenuItem(
                            value: 'transfer',
                            child: Text(_t('حوالة / تحويل بنكي', 'Transfer')),
                          ),
                        ],
                        onChanged: (v) =>
                            setDlg(() => payMethod = v ?? 'cash'),
                      ),
                      if (role == 'both') ...[
                        const SizedBox(height: 10),
                        DropdownButtonFormField<int>(
                          value: balanceEffect,
                          dropdownColor: const Color(0xFF18222C),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12.5),
                          decoration: _inputDeco(
                              _t('الأثر على الرصيد', 'Balance Effect')),
                          items: [
                            DropdownMenuItem(
                              value: -1,
                              child: Text(_t('إنقاص الرصيد (-)', 'Decrease (-)')),
                            ),
                            DropdownMenuItem(
                              value: 1,
                              child: Text(_t('زيادة الرصيد (+)', 'Increase (+)')),
                            ),
                          ],
                          onChanged: (v) =>
                              setDlg(() => balanceEffect = v ?? -1),
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextFormField(
                        initialValue: refNo,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.white),
                        decoration:
                            _inputDeco(_t('رقم مرجع / حوالة', 'Ref #')),
                        onChanged: (v) => refNo = v,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        initialValue: notes,
                        style: const TextStyle(color: Colors.white),
                        decoration: _inputDeco(_t('البيان / ملاحظات', 'Notes')),
                        onChanged: (v) => notes = v,
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF101820),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.amber.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(_t('الرصيد قبل السند', 'Before'),
                                    style: const TextStyle(
                                        color: Colors.white54, fontSize: 12)),
                                Text(_fmtMoney(before),
                                    style: const TextStyle(
                                        color: Colors.white, fontSize: 12.5)),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(_t('الرصيد بعد السند', 'After'),
                                    style: const TextStyle(
                                        color: Colors.amberAccent,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12.5)),
                                Text(_fmtMoney(after),
                                    style: const TextStyle(
                                        color: Colors.amberAccent,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(_t('إلغاء', 'Cancel'),
                      style: const TextStyle(color: Colors.white60)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber.shade700,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => Navigator.pop(ctx, 'save'),
                  child: Text(_t('حفظ', 'Save')),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal.shade500,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => Navigator.pop(ctx, 'save_print'),
                  icon: const Icon(Icons.print_rounded, size: 17),
                  label: Text(_t('حفظ وطباعة', 'Save & Print')),
                ),
              ],
            );
          },
        ),
      ),
    );

    if (action == null || !mounted) return;
    final amount = double.tryParse(amountStr.trim()) ?? 0.0;
    if (amount <= 0) {
      _showMsg(_t('أدخل مبلغاً صحيحاً أكبر من صفر', 'Enter a valid amount'),
          isError: true);
      return;
    }

    final partner = _findPartnerById(partnerId);
    if (partner == null) return;
    final before = _readBalance(partner);
    final after = before + (balanceEffect * amount);
    final vId = _genId(vType == 'receipt' ? 'RCP' : 'PAY');
    final nowIso = DateTime.now().toIso8601String();

    setState(() => _busy = true);
    try {
      final db = await _localDb.database;
      await _ensureVouchersTable(db);
      final pCols = await _getCols(db, 'partners');
      final balCol = _partnerBalanceCol(pCols);

      await db.transaction((txn) async {
        await txn.insert(
          'payment_vouchers',
          {
            'id': vId,
            'tenant_id': _tenantId,
            'partner_id': partnerId,
            'voucher_type': vType,
            'amount': amount,
            'balance_effect': balanceEffect,
            'payment_method': payMethod,
            'ref_no': refNo.trim(),
            'notes': notes.trim(),
            'balance_before': before,
            'balance_after': after,
            'voucher_date': nowIso,
            'created_at': nowIso,
            'sync_status': 'pending',
            'is_synced': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        if (balCol != null) {
          final whereParts = <String>['id = ?'];
          final whereArgs = <Object?>[partnerId];
          if (pCols.contains('tenant_id')) {
            whereParts.add('tenant_id = ?');
            whereArgs.add(_tenantId);
          }
          await txn.rawUpdate(
            'UPDATE partners SET $balCol = COALESCE($balCol, 0) + ? '
            'WHERE ${whereParts.join(" AND ")}',
            [balanceEffect * amount, ...whereArgs],
          );
        }
      });

      _selectedPartnerId = partnerId;
      await _loadAll();

      final printData = VoucherPrintData(
        id: vId,
        voucherType: vType,
        partnerName: _lc.pick(
            partner['name_ar'] as String?, partner['name_en'] as String?),
        partnerRole: _readRole(partner),
        partnerPhone: partner['phone']?.toString() ?? '',
        amount: amount,
        balanceBefore: before,
        balanceAfter: after,
        paymentMethod: payMethod,
        refNo: refNo.trim(),
        notes: notes.trim(),
        voucherDate: nowIso,
        currency: _currency,
        companyName: PosPrintBridge.resolveCompanyName(
          widget.activationRecord,
          isArabic: _lc.isArabic,
        ),
        isArabic: _lc.isArabic,
      );

      if (action == 'save_print') {
        await VoucherPrintService.printVoucherThermal(printData);
      }
      _showMsg(_t('تم حفظ السند وتحديث الرصيد بنجاح',
          'Voucher saved & balance updated'));
    } catch (e) {
      _showMsg(_t('تعذر حفظ السند: $e', 'Voucher failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reprintVoucher(Map<String, dynamic> v) async {
    final pid = v['partner_id']?.toString() ?? '';
    final partner = _findPartnerById(pid);
    try {
      await VoucherPrintService.printVoucherThermal(
        VoucherPrintData(
          id: v['id']?.toString() ?? '',
          voucherType: v['voucher_type']?.toString() ?? 'receipt',
          partnerName: _partnerName(pid),
          partnerRole: partner != null ? _readRole(partner) : 'customer',
          partnerPhone: partner?['phone']?.toString() ?? '',
          amount: _d(v['amount']),
          balanceBefore: _d(v['balance_before']),
          balanceAfter: _d(v['balance_after']),
          paymentMethod: v['payment_method']?.toString() ?? 'cash',
          refNo: v['ref_no']?.toString() ?? '',
          notes: v['notes']?.toString() ?? '',
          voucherDate: v['voucher_date']?.toString() ?? '',
          currency: _currency,
          companyName: PosPrintBridge.resolveCompanyName(
            widget.activationRecord,
            isArabic: _lc.isArabic,
          ),
          isArabic: _lc.isArabic,
        ),
      );
    } catch (e) {
      _showMsg(_t('تعذرت طباعة السند: $e', 'Print failed: $e'), isError: true);
    }
  }

  Future<void> _deleteVoucher(Map<String, dynamic> v) async {
    final vid = v['id']?.toString() ?? '';
    final pid = v['partner_id']?.toString() ?? '';
    final amt = _d(v['amount']);
    final eff = (v['balance_effect'] as num?)?.toInt() ?? -1;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            _t('إلغاء السند وعكس الرصيد؟', 'Void Voucher & Reverse Balance?'),
            style: const TextStyle(color: Colors.redAccent, fontSize: 15),
          ),
          content: Text(
            _t(
              'سيتم حذف السند بقيمة ${_fmtMoney(amt)} وإرجاع الرصيد لما قبل السند.',
              'Voucher (${_fmtMoney(amt)}) will be deleted and balance reversed.',
            ),
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_t('تراجع', 'Cancel'),
                  style: const TextStyle(color: Colors.white60)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('إلغاء السند', 'Void')),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    try {
      final db = await _localDb.database;
      final pCols = await _getCols(db, 'partners');
      final balCol = _partnerBalanceCol(pCols);

      await db.transaction((txn) async {
        await txn.delete(
          'payment_vouchers',
          where: 'id = ?',
          whereArgs: [vid],
        );
        if (balCol != null && pid.isNotEmpty) {
          final whereParts = <String>['id = ?'];
          final whereArgs = <Object?>[pid];
          if (pCols.contains('tenant_id')) {
            whereParts.add('tenant_id = ?');
            whereArgs.add(_tenantId);
          }
          await txn.rawUpdate(
            'UPDATE partners SET $balCol = COALESCE($balCol, 0) - ? '
            'WHERE ${whereParts.join(" AND ")}',
            [eff * amt, ...whereArgs],
          );
        }
      });

      await _loadAll();
      _showMsg(_t('تم إلغاء السند وعكس الرصيد', 'Voucher voided'));
    } catch (e) {
      _showMsg(_t('تعذر الإلغاء: $e', 'Void failed: $e'), isError: true);
    }
  }

  // ===================== تصدير كشف الحساب وسجل السندات =====================

  Future<void> _exportStatement(
    Map<String, dynamic> partner,
    String action,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final lines = _buildStatement(partner);
      final name = _lc.pick(
          partner['name_ar'] as String?, partner['name_en'] as String?);
      final role = _readRole(partner);
      final totDebit = lines.fold<double>(0.0, (s, l) => s + l.debit);
      final totCredit = lines.fold<double>(0.0, (s, l) => s + l.credit);
      final company = PosPrintBridge.resolveCompanyName(
        widget.activationRecord,
        isArabic: _lc.isArabic,
      );

      final period = (_fromDate != null || _toDate != null)
          ? '${_fromDate?.toString().substring(0, 10) ?? "…"} → ${_toDate?.toString().substring(0, 10) ?? "…"}'
          : _t('كل الفترات', 'All Dates');

      final payload = ReportExportPayload(
        title: '${_t("كشف حساب", "Statement")} — $name (${_roleLabel(role)})',
        companyName: company,
        filterSummary:
            '${_t("الفترة", "Period")}: $period  |  ${_t("الهاتف", "Phone")}: ${partner['phone'] ?? "-"}',
        columns: [
          _t('التاريخ', 'Date'),
          _t('المستند', 'Document'),
          _t('البيان', 'Details'),
          _t('مدين', 'Debit'),
          _t('دائن', 'Credit'),
          _t('الرصيد', 'Balance'),
        ],
        rows: lines
            .map((l) => [
                  _fmtDate(l.dateIso),
                  l.label,
                  l.details,
                  l.debit > 0 ? _fmtMoney(l.debit) : '-',
                  l.credit > 0 ? _fmtMoney(l.credit) : '-',
                  _fmtMoney(l.runningBalance),
                ])
            .toList(),
        metrics: [
          ReportSummaryMetric(
            label: _t('مجموع المدين', 'Total Debit'),
            value: _fmtMoney(totDebit),
          ),
          ReportSummaryMetric(
            label: _t('مجموع الدائن', 'Total Credit'),
            value: _fmtMoney(totCredit),
          ),
          ReportSummaryMetric(
            label: _t('الرصيد الحالي', 'Current Balance'),
            value: _fmtMoney(_readBalance(partner)),
          ),
        ],
        isArabic: _lc.isArabic,
      );

      if (action == 'print_a4') {
        await ReportsPrintService.printReportA4(payload);
      } else if (action == 'save_pdf') {
        final path = await ReportsPrintService.saveReportPdf(payload);
        _showMsg(_t('تم حفظ PDF:\n$path', 'Saved PDF:\n$path'));
      } else if (action == 'csv') {
        final path = await ReportsPrintService.saveReportCsv(payload);
        _showMsg(_t('تم تصدير CSV:\n$path', 'Saved CSV:\n$path'));
      }
    } catch (e) {
      _showMsg(_t('تعذر التصدير: $e', 'Export failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportVouchersLog(String action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final list = _filteredVouchers;
      final sumIn = list
          .where((v) => v['voucher_type'] == 'receipt')
          .fold<double>(0.0, (s, v) => s + _d(v['amount']));
      final sumOut = list
          .where((v) => v['voucher_type'] == 'payment')
          .fold<double>(0.0, (s, v) => s + _d(v['amount']));
      final company = PosPrintBridge.resolveCompanyName(
        widget.activationRecord,
        isArabic: _lc.isArabic,
      );

      final payload = ReportExportPayload(
        title: _t('سجل سندات القبض والصرف', 'Receipt & Payment Vouchers'),
        companyName: company,
        filterSummary: (_fromDate != null || _toDate != null)
            ? '${_fromDate?.toString().substring(0, 10) ?? "…"} → ${_toDate?.toString().substring(0, 10) ?? "…"}'
            : _t('كل الفترات', 'All Dates'),
        columns: [
          _t('التاريخ', 'Date'),
          _t('النوع', 'Type'),
          _t('الطرف', 'Partner'),
          _t('طريقة الدفع', 'Method'),
          _t('المبلغ', 'Amount'),
          _t('الرصيد بعد', 'Balance After'),
          _t('ملاحظات', 'Notes'),
        ],
        rows: list
            .map((v) => [
                  _fmtDate(v['voucher_date']?.toString()),
                  v['voucher_type'] == 'receipt'
                      ? _t('سند قبض', 'Receipt')
                      : _t('سند صرف', 'Payment'),
                  _partnerName(v['partner_id']?.toString()),
                  _payLabel(v['payment_method']?.toString() ?? 'cash'),
                  _fmtMoney(_d(v['amount'])),
                  _fmtMoney(_d(v['balance_after'])),
                  (v['notes']?.toString() ?? ''),
                ])
            .toList(),
        metrics: [
          ReportSummaryMetric(
            label: _t('إجمالي القبض', 'Total Receipts'),
            value: _fmtMoney(sumIn),
          ),
          ReportSummaryMetric(
            label: _t('إجمالي الصرف', 'Total Payments'),
            value: _fmtMoney(sumOut),
          ),
          ReportSummaryMetric(
            label: _t('عدد السندات', 'Count'),
            value: '${list.length}',
          ),
        ],
        isArabic: _lc.isArabic,
      );

      if (action == 'print_a4') {
        await ReportsPrintService.printReportA4(payload);
      } else if (action == 'save_pdf') {
        final path = await ReportsPrintService.saveReportPdf(payload);
        _showMsg(_t('تم حفظ PDF:\n$path', 'Saved PDF:\n$path'));
      } else if (action == 'csv') {
        final path = await ReportsPrintService.saveReportCsv(payload);
        _showMsg(_t('تم تصدير CSV:\n$path', 'Saved CSV:\n$path'));
      }
    } catch (e) {
      _showMsg(_t('تعذر التصدير: $e', 'Export failed: $e'), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
      initialDateRange: _fromDate != null && _toDate != null
          ? DateTimeRange(start: _fromDate!, end: _toDate!)
          : null,
    );
    if (picked == null) return;
    setState(() {
      _fromDate = picked.start;
      _toDate = picked.end;
    });
  }

  InputDecoration _inputDeco(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white60, fontSize: 11.5),
        filled: true,
        fillColor: const Color(0xFF101820),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
      );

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

  // ===================== بناء الواجهة =====================

  Widget _buildModeBar() {
    final modes = <(String, String)>[
      ('all', _t('الكل', 'All')),
      ('customer', _t('العملاء', 'Customers')),
      ('supplier', _t('الموردون', 'Suppliers')),
      ('both', _t('عميل ومورد', 'Both')),
      ('vouchers', _t('سجل السندات', 'Vouchers')),
    ];

    double custReceivable = 0;
    double suppPayable = 0;
    int custCount = 0;
    int suppCount = 0;

    for (final p in _partners) {
      final role = _readRole(p);
      final bal = _readBalance(p);
      if (role == 'supplier') {
        suppCount++;
        suppPayable += bal;
      } else if (role == 'customer') {
        custCount++;
        custReceivable += bal;
      } else {
        custCount++;
        suppCount++;
        custReceivable += bal;
      }
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      color: const Color(0xFF141D26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ...modes.map(
                  (m) => Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ChoiceChip(
                      label: Text(m.$2, style: const TextStyle(fontSize: 12)),
                      selected: _mode == m.$1,
                      selectedColor: Colors.amber.shade700,
                      onSelected: (_) => setState(() => _mode = m.$1),
                    ),
                  ),
                ),
                if (_mode != 'vouchers')
                  FilterChip(
                    label: Text(
                      _t('أصحاب الأرصدة فقط', 'With Balance Only'),
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    selected: _onlyWithBalance,
                    selectedColor: Colors.tealAccent.withValues(alpha: 0.25),
                    onSelected: (v) => setState(() => _onlyWithBalance = v),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _kpiBox(
                _t('ذمم العملاء (لنا)', 'Receivables'),
                _fmtMoney(custReceivable),
                Colors.tealAccent,
              ),
              _kpiBox(
                _t('ذمم الموردين (علينا)', 'Payables'),
                _fmtMoney(suppPayable),
                Colors.orangeAccent,
              ),
              _kpiBox(
                _t('العملاء / الموردون', 'Cust / Supp'),
                '$custCount / $suppCount',
                Colors.cyanAccent,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _searchText = v),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: _mode == 'vouchers'
                        ? _t('بحث برقم السند أو الاسم أو البيان...',
                            'Search vouchers...')
                        : _t('بحث بالاسم أو رقم الهاتف...',
                            'Search by name or phone...'),
                    hintStyle:
                        const TextStyle(color: Colors.white54, fontSize: 12),
                    prefixIcon:
                        const Icon(Icons.search, color: Colors.amber, size: 19),
                    filled: true,
                    fillColor: const Color(0xFF101820),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.cyanAccent,
                  side: const BorderSide(color: Colors.cyanAccent),
                ),
                onPressed: _pickDateRange,
                icon: const Icon(Icons.date_range_rounded, size: 16),
                label: Text(
                  _fromDate == null
                      ? _t('التاريخ', 'Dates')
                      : '${_fromDate!.toString().substring(5, 10)} → ${_toDate?.toString().substring(5, 10) ?? ""}',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
              if (_fromDate != null || _toDate != null)
                IconButton(
                  tooltip: _t('إلغاء فلتر التاريخ', 'Clear Dates'),
                  onPressed: () => setState(() {
                    _fromDate = null;
                    _toDate = null;
                  }),
                  icon: const Icon(Icons.close, color: Colors.white54, size: 18),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kpiBox(String label, String value, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF18222C),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style: const TextStyle(color: Colors.white54, fontSize: 10.5)),
            Text(value,
                style: TextStyle(
                    color: color, fontWeight: FontWeight.bold, fontSize: 13)),
          ],
        ),
      );

  Widget _buildPartnersList(bool isWide) {
    final list = _filteredPartners;
    if (list.isEmpty) {
      return Center(
        child: Text(
          _t('لا توجد حسابات مطابقة', 'No matching partners'),
          style: const TextStyle(color: Colors.white54),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(10),
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, idx) {
        final p = list[idx];
        final id = p['id']?.toString() ?? '';
        final role = _readRole(p);
        final bal = _readBalance(p);
        final selected = id == _selectedPartnerId;
        final badgeColor = role == 'supplier'
            ? Colors.orangeAccent
            : (role == 'both' ? Colors.cyanAccent : Colors.tealAccent);

        return Card(
          color: selected ? const Color(0xFF1E3240) : const Color(0xFF18222C),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? Colors.amberAccent : Colors.transparent,
              width: 1.2,
            ),
          ),
          child: ListTile(
            onTap: () {
              setState(() {
                _selectedPartnerId = id;
                if (!isWide) _mobileTab = 1;
              });
            },
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    _lc.pick(p['name_ar'] as String?, p['name_en'] as String?),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _roleLabel(role),
                    style: TextStyle(color: badgeColor, fontSize: 10.5),
                  ),
                ),
              ],
            ),
            subtitle: Text(
              (p['phone']?.toString().trim().isNotEmpty ?? false)
                  ? p['phone'].toString()
                  : _t('بدون رقم هاتف', 'No phone'),
              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  _fmtMoney(bal),
                  style: TextStyle(
                    color: bal.abs() < 0.005
                        ? Colors.white54
                        : (role == 'supplier'
                            ? Colors.orangeAccent
                            : Colors.amberAccent),
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                Text(
                  bal.abs() < 0.005
                      ? _t('مسدد', 'Settled')
                      : (role == 'supplier'
                          ? _t('علينا له', 'Payable')
                          : _t('لنا عليه', 'Receivable')),
                  style: const TextStyle(color: Colors.white38, fontSize: 10),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatementPanel() {
    final partner = _findPartnerById(_selectedPartnerId);
    if (partner == null) {
      return Center(
        child: Text(
          _t('اختر عميلاً أو مورداً لعرض كشف الحساب والسندات',
              'Select a partner to view statement'),
          style: const TextStyle(color: Colors.white54),
        ),
      );
    }

    final role = _readRole(partner);
    final bal = _readBalance(partner);
    final lines = _buildStatement(partner);

    return Container(
      color: const Color(0xFF141D26),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            color: const Color(0xFF18222C),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _lc.pick(partner['name_ar'] as String?,
                                partner['name_en'] as String?),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            '${_roleLabel(role)}'
                            '${(partner['phone']?.toString().trim().isNotEmpty ?? false) ? "  •  ${partner['phone']}" : ""}',
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _fmtMoney(bal),
                          style: TextStyle(
                            color: role == 'supplier'
                                ? Colors.orangeAccent
                                : Colors.amberAccent,
                            fontWeight: FontWeight.bold,
                            fontSize: 17,
                          ),
                        ),
                        Text(
                          bal.abs() < 0.005
                              ? _t('الرصيد صفر', 'Zero balance')
                              : (role == 'supplier'
                                  ? _t('رصيد علينا للمورد', 'We owe supplier')
                                  : _t('رصيد لنا عند العميل', 'Customer owes us')),
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 11),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade500,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _busy
                          ? null
                          : () => _openVoucherDialog(
                                presetPartner: partner,
                                presetType: 'receipt',
                              ),
                      icon: const Icon(Icons.call_received_rounded, size: 16),
                      label: Text(_t('سند قبض', 'Receipt')),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange.shade600,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _busy
                          ? null
                          : () => _openVoucherDialog(
                                presetPartner: partner,
                                presetType: 'payment',
                              ),
                      icon: const Icon(Icons.call_made_rounded, size: 16),
                      label: Text(_t('سند صرف', 'Payment')),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.amberAccent,
                        side: const BorderSide(color: Colors.amberAccent),
                      ),
                      onPressed: _busy
                          ? null
                          : () => _exportStatement(partner, 'print_a4'),
                      icon: const Icon(Icons.print_rounded, size: 16),
                      label: Text(_t('PDF A4', 'PDF A4')),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.lightGreenAccent,
                        side: const BorderSide(color: Colors.lightGreenAccent),
                      ),
                      onPressed:
                          _busy ? null : () => _exportStatement(partner, 'csv'),
                      icon: const Icon(Icons.table_view_rounded, size: 16),
                      label: Text(_t('Excel CSV', 'CSV')),
                    ),
                    IconButton(
                      tooltip: _t('حفظ PDF', 'Save PDF'),
                      onPressed: _busy
                          ? null
                          : () => _exportStatement(partner, 'save_pdf'),
                      icon: const Icon(Icons.picture_as_pdf_rounded,
                          color: Colors.cyanAccent, size: 20),
                    ),
                    IconButton(
                      tooltip: _t('تعديل البيانات', 'Edit'),
                      onPressed: () => _openPartnerDialog(existing: partner),
                      icon: const Icon(Icons.edit_rounded,
                          color: Colors.white70, size: 20),
                    ),
                    IconButton(
                      tooltip: _t('حذف الطرف', 'Delete'),
                      onPressed: () => _deletePartner(partner),
                      icon: const Icon(Icons.delete_outline_rounded,
                          color: Colors.redAccent, size: 20),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 1),
          Expanded(
            child: lines.isEmpty
                ? Center(
                    child: Text(
                      _t('لا توجد حركات مالية لهذا الحساب حتى الآن',
                          'No transactions for this partner'),
                      style: const TextStyle(color: Colors.white54),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(10),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowColor:
                            WidgetStateProperty.all(const Color(0xFF101820)),
                        columnSpacing: 16,
                        columns: [
                          DataColumn(
                            label: Text(_t('التاريخ', 'Date'),
                                style: const TextStyle(
                                    color: Colors.amberAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          ),
                          DataColumn(
                            label: Text(_t('المستند', 'Document'),
                                style: const TextStyle(
                                    color: Colors.amberAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          ),
                          DataColumn(
                            label: Text(_t('البيان', 'Details'),
                                style: const TextStyle(
                                    color: Colors.amberAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          ),
                          DataColumn(
                            label: Text(_t('مدين', 'Debit'),
                                style: const TextStyle(
                                    color: Colors.tealAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          ),
                          DataColumn(
                            label: Text(_t('دائن', 'Credit'),
                                style: const TextStyle(
                                    color: Colors.orangeAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          ),
                          DataColumn(
                            label: Text(_t('الرصيد', 'Balance'),
                                style: const TextStyle(
                                    color: Colors.amberAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          ),
                          DataColumn(
                            label: Text(_t('إجراء', 'Action'),
                                style: const TextStyle(
                                    color: Colors.cyanAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          ),
                        ],
                        rows: lines.map((l) {
                          return DataRow(
                            cells: [
                              DataCell(Text(_fmtDate(l.dateIso),
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 11.5))),
                              DataCell(Text(l.label,
                                  style: TextStyle(
                                      color: l.kind == 'voucher'
                                          ? Colors.tealAccent
                                          : Colors.white,
                                      fontWeight: l.kind == 'opening'
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                      fontSize: 12))),
                              DataCell(Text(l.details,
                                  style: const TextStyle(
                                      color: Colors.white54, fontSize: 11.5))),
                              DataCell(Text(
                                  l.debit > 0 ? _fmtMoney(l.debit) : '-',
                                  style: const TextStyle(
                                      color: Colors.tealAccent,
                                      fontSize: 11.5))),
                              DataCell(Text(
                                  l.credit > 0 ? _fmtMoney(l.credit) : '-',
                                  style: const TextStyle(
                                      color: Colors.orangeAccent,
                                      fontSize: 11.5))),
                              DataCell(Text(_fmtMoney(l.runningBalance),
                                  style: const TextStyle(
                                      color: Colors.amberAccent,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12))),
                              DataCell(
                                l.kind == 'invoice'
                                    ? IconButton(
                                        tooltip: _t('طباعة الفاتورة حرارياً',
                                            'Print Invoice'),
                                        onPressed: () async {
                                          final company = PosPrintBridge
                                              .resolveCompanyName(
                                            widget.activationRecord,
                                            isArabic: _lc.isArabic,
                                          );
                                          await PrinterConfigService
                                              .printInvoiceFromDb(
                                            invoiceId: l.docId,
                                            companyName: company,
                                            isArabic: _lc.isArabic,
                                          );
                                        },
                                        icon: const Icon(Icons.print_rounded,
                                            color: Colors.cyanAccent, size: 18),
                                      )
                                    : (l.kind == 'voucher' &&
                                            l.voucherRow != null
                                        ? Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton(
                                                tooltip: _t(
                                                    'طباعة السند حرارياً',
                                                    'Print Voucher'),
                                                onPressed: () =>
                                                    _reprintVoucher(
                                                        l.voucherRow!),
                                                icon: const Icon(
                                                    Icons.receipt_long_rounded,
                                                    color: Colors.tealAccent,
                                                    size: 18),
                                              ),
                                              IconButton(
                                                tooltip:
                                                    _t('إلغاء السند', 'Void'),
                                                onPressed: () => _deleteVoucher(
                                                    l.voucherRow!),
                                                icon: const Icon(
                                                    Icons.delete_outline,
                                                    color: Colors.redAccent,
                                                    size: 17),
                                              ),
                                            ],
                                          )
                                        : const SizedBox.shrink()),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildVouchersLogView() {
    final list = _filteredVouchers;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: const Color(0xFF18222C),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal.shade500,
                  foregroundColor: Colors.black,
                ),
                onPressed: () => _openVoucherDialog(presetType: 'receipt'),
                icon: const Icon(Icons.call_received_rounded, size: 16),
                label: Text(_t('سند قبض جديد', 'New Receipt')),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange.shade600,
                  foregroundColor: Colors.black,
                ),
                onPressed: () => _openVoucherDialog(presetType: 'payment'),
                icon: const Icon(Icons.call_made_rounded, size: 16),
                label: Text(_t('سند صرف جديد', 'New Payment')),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.amberAccent,
                  side: const BorderSide(color: Colors.amberAccent),
                ),
                onPressed: () => _exportVouchersLog('print_a4'),
                icon: const Icon(Icons.print_rounded, size: 16),
                label: Text(_t('طباعة السجل PDF', 'Print PDF')),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.lightGreenAccent,
                  side: const BorderSide(color: Colors.lightGreenAccent),
                ),
                onPressed: () => _exportVouchersLog('csv'),
                icon: const Icon(Icons.table_view_rounded, size: 16),
                label: Text(_t('تصدير CSV', 'Export CSV')),
              ),
            ],
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    _t('لا توجد سندات مسجلة في هذه الفترة',
                        'No vouchers recorded'),
                    style: const TextStyle(color: Colors.white54),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(10),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, idx) {
                    final v = list[idx];
                    final isReceipt = v['voucher_type'] == 'receipt';
                    final vid = v['id']?.toString() ?? '';
                    return Card(
                      color: const Color(0xFF18222C),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isReceipt
                              ? Colors.tealAccent.withValues(alpha: 0.18)
                              : Colors.orangeAccent.withValues(alpha: 0.18),
                          child: Icon(
                            isReceipt
                                ? Icons.call_received_rounded
                                : Icons.call_made_rounded,
                            color: isReceipt
                                ? Colors.tealAccent
                                : Colors.orangeAccent,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          '${isReceipt ? _t("سند قبض", "Receipt") : _t("سند صرف", "Payment")} — ${_partnerName(v['partner_id']?.toString())}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                        subtitle: Text(
                          '${_fmtDate(v['voucher_date']?.toString())}  •  ${_payLabel(v['payment_method']?.toString() ?? 'cash')}  •  #${vid.length > 8 ? vid.substring(0, 8) : vid}'
                          '${(v['notes']?.toString().trim().isNotEmpty ?? false) ? "\n${v['notes']}" : ""}',
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 11.5),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _fmtMoney(_d(v['amount'])),
                              style: TextStyle(
                                color: isReceipt
                                    ? Colors.tealAccent
                                    : Colors.orangeAccent,
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
                              ),
                            ),
                            IconButton(
                              tooltip:
                                  _t('طباعة السند حرارياً', 'Print Thermal'),
                              onPressed: () => _reprintVoucher(v),
                              icon: const Icon(Icons.print_rounded,
                                  color: Colors.amberAccent, size: 19),
                            ),
                            IconButton(
                              tooltip: _t('إلغاء السند', 'Void'),
                              onPressed: () => _deleteVoucher(v),
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.redAccent, size: 19),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        final isWide = MediaQuery.of(context).size.width >= 900;
        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                _t('العملاء والموردون والسندات',
                    'Customers, Suppliers & Vouchers'),
                style: const TextStyle(fontSize: 15),
              ),
              actions: [
                IconButton(
                  tooltip: _t('سند قبض / صرف سريع', 'Quick Voucher'),
                  onPressed: () => _openVoucherDialog(),
                  icon: const Icon(Icons.receipt_long_rounded,
                      color: Colors.tealAccent),
                ),
                IconButton(
                  tooltip: _t('إضافة عميل / مورد', 'Add Partner'),
                  onPressed: () => _openPartnerDialog(),
                  icon: const Icon(Icons.person_add_alt_1_rounded,
                      color: Colors.amberAccent),
                ),
                IconButton(
                  tooltip: _t('إعدادات الطابعات', 'Printer Settings'),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PrinterSettingsScreen(
                          activationRecord: widget.activationRecord,
                          staffSession: widget.staffSession,
                          syncEngine: widget.syncEngine,
                        ),
                      ),
                    );
                    await _loadAll();
                  },
                  icon: const Icon(Icons.settings_rounded,
                      color: Colors.white70),
                ),
                IconButton(
                  tooltip: _t('تحديث', 'Refresh'),
                  onPressed: _loadAll,
                  icon: const Icon(Icons.refresh, color: Colors.white70),
                ),
              ],
            ),
            body: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  )
                : Column(
                    children: [
                      _buildModeBar(),
                      Expanded(
                        child: _mode == 'vouchers'
                            ? _buildVouchersLogView()
                            : (isWide
                                ? Row(
                                    children: [
                                      SizedBox(
                                        width: 390,
                                        child: _buildPartnersList(true),
                                      ),
                                      Container(
                                          width: 1, color: Colors.white12),
                                      Expanded(child: _buildStatementPanel()),
                                    ],
                                  )
                                : Column(
                                    children: [
                                      Container(
                                        color: const Color(0xFF141D26),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: InkWell(
                                                onTap: () => setState(
                                                    () => _mobileTab = 0),
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(vertical: 10),
                                                  decoration: BoxDecoration(
                                                    border: Border(
                                                      bottom: BorderSide(
                                                        color: _mobileTab == 0
                                                            ? Colors.amberAccent
                                                            : Colors
                                                                .transparent,
                                                        width: 2.5,
                                                      ),
                                                    ),
                                                  ),
                                                  child: Text(
                                                    _t('الحسابات', 'Partners'),
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                      color: _mobileTab == 0
                                                          ? Colors.amberAccent
                                                          : Colors.white60,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: InkWell(
                                                onTap: () => setState(
                                                    () => _mobileTab = 1),
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(vertical: 10),
                                                  decoration: BoxDecoration(
                                                    border: Border(
                                                      bottom: BorderSide(
                                                        color: _mobileTab == 1
                                                            ? Colors.tealAccent
                                                            : Colors
                                                                .transparent,
                                                        width: 2.5,
                                                      ),
                                                    ),
                                                  ),
                                                  child: Text(
                                                    _t('كشف الحساب',
                                                        'Statement'),
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                      color: _mobileTab == 1
                                                          ? Colors.tealAccent
                                                          : Colors.white60,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Expanded(
                                        child: _mobileTab == 0
                                            ? _buildPartnersList(false)
                                            : _buildStatementPanel(),
                                      ),
                                    ],
                                  )),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}
