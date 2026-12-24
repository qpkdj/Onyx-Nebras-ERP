import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

class TreasuryScreen extends StatefulWidget {
  const TreasuryScreen({super.key});

  @override
  State<TreasuryScreen> createState() => _TreasuryScreenState();
}

class _TreasuryScreenState extends State<TreasuryScreen> {
  // 0: السندات, 1: الصناديق والبنوك, 2: الشيكات, 3: إقفال اليومية والتدفق النقدي
  int _activeTab = 0;

  List> _accounts = [];
  List> _vouchers = [];
  List> _checks = [];
  List> _closures = [];

  bool _loading = true;
  int _typeFilter = 0; // 0: الكل, 1: قبض, 2: صرف, 3: تحويل
  int _checkFilter = 0; // 0: الكل, 1: قيد التحصيل, 2: محصّل, 3: مرتد
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  final _actualCashCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initAndLoad();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _actualCashCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensureTables() async {
    final db = await DbHelper.instance.database;

    await db.execute('''
      CREATE TABLE IF NOT EXISTS treasury_accounts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE NOT NULL,
        type TEXT NOT NULL,
        currency TEXT NOT NULL DEFAULT 'USD',
        balance REAL NOT NULL DEFAULT 0,
        account_no TEXT
      )
    ''');

    try {
      await db.execute("ALTER TABLE treasury_accounts ADD COLUMN currency TEXT NOT NULL DEFAULT 'USD'");
    } catch (_) {}

    await db.execute('''
      CREATE TABLE IF NOT EXISTS treasury_vouchers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        voucher_no TEXT UNIQUE NOT NULL,
        voucher_type TEXT NOT NULL,
        account_name TEXT NOT NULL,
        party_name TEXT NOT NULL,
        currency TEXT NOT NULL DEFAULT 'USD',
        amount REAL NOT NULL,
        payment_method TEXT NOT NULL DEFAULT 'نقدي',
        note TEXT,
        date TEXT NOT NULL
      )
    ''');

    try {
      await db.execute("ALTER TABLE treasury_vouchers ADD COLUMN currency TEXT NOT NULL DEFAULT 'USD'");
    } catch (_) {}
    try {
      await db.execute("ALTER TABLE treasury_vouchers ADD COLUMN payment_method TEXT NOT NULL DEFAULT 'نقدي'");
    } catch (_) {}

    await db.execute('''
      CREATE TABLE IF NOT EXISTS treasury_checks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        check_no TEXT UNIQUE NOT NULL,
        direction TEXT NOT NULL,
        bank_name TEXT NOT NULL,
        party_name TEXT NOT NULL,
        amount REAL NOT NULL,
        currency TEXT NOT NULL DEFAULT 'USD',
        due_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'قيد التحصيل',
        note TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS shift_closures (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        expected_cash REAL NOT NULL,
        actual_cash REAL NOT NULL,
        diff REAL NOT NULL,
        note TEXT
      )
    ''');

    final accs = await db.query('treasury_accounts');
    if (accs.isEmpty) {
      await db.insert('treasury_accounts', {
        'name': 'الصندوق الرئيسي (كاش)',
        'type': 'نقدي',
        'currency': 'USD',
        'balance': 0.0,
        'account_no': 'CASH-01',
      });
      await db.insert('treasury_accounts', {
        'name': 'البنك / الحساب الجاري',
        'type': 'بنك',
        'currency': 'USD',
        'balance': 0.0,
        'account_no': 'BNK-01',
      });
    }
  }

  Future<void> _initAndLoad() async {
    await _ensureTables();
    final db = await DbHelper.instance.database;
    final accs = await db.query('treasury_accounts', orderBy: 'id ASC');
    final vous = await db.query('treasury_vouchers', orderBy: 'id DESC', limit: 150);
    final chks = await db.query('treasury_checks', orderBy: 'id DESC', limit: 100);
    final cls = await db.query('shift_closures', orderBy: 'id DESC', limit: 40);

    if (!mounted) return;
    setState(() {
      _accounts = accs;
      _vouchers = vous;
      _checks = chks;
      _closures = cls;
      _loading = false;
    });
  }

  String _currSymbol(String curr) {
    switch (curr) {
      case 'YER':
        return 'ر.ي';
      case 'SAR':
        return 'ر.س';
      default:
        return '\$';
    }
  }

  // ─────────────────────────────────────────────
  // طباعة سند رسمي A5 أفقي PDF
  // ─────────────────────────────────────────────
  Future<void> _printVoucherPdf(Map<String, dynamic> v, {bool thermal = false}) async {
    final doc = pw.Document();
    final vNo = '${v['voucher_no']}';
    final vType = '${v['voucher_type']}';
    final curr = '${v['currency'] ?? 'USD'}';
    final amount = (v['amount'] as num?)?.toDouble() ?? 0.0;

    if (thermal) {
      doc.addPage(
        pw.Page(
          pageFormat: const PdfPageFormat(80 * PdfPageFormat.mm, 140 * PdfPageFormat.mm),
          margin: const pw.EdgeInsets.all(8),
          build: (pw.Context context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Text('ONYX NEBRAS ERP', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.Text('Voucher: $vNo', style: const pw.TextStyle(fontSize: 9)),
              pw.Divider(),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Type: $vType', style: const pw.TextStyle(fontSize: 9)),
                  pw.Text('Date: ${v['date']}', style: const pw.TextStyle(fontSize: 8)),
                ],
              ),
              pw.SizedBox(height: 6),
              pw.Align(alignment: pw.Alignment.centerLeft, child: pw.Text('Account: ${v['account_name']}', style: const pw.TextStyle(fontSize: 9))),
              pw.Align(alignment: pw.Alignment.centerLeft, child: pw.Text('Party: ${v['party_name']}', style: const pw.TextStyle(fontSize: 9))),
              pw.Align(alignment: pw.Alignment.centerLeft, child: pw.Text('Method: ${v['payment_method'] ?? 'Cash'}', style: const pw.TextStyle(fontSize: 9))),
              pw.Divider(),
              pw.Text('$curr ${amount.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              pw.Divider(),
              pw.Text('Note: ${v['note'] ?? '-'}', style: const pw.TextStyle(fontSize: 8)),
              pw.SizedBox(height: 16),
              pw.Text('Sign: ___________________', style: const pw.TextStyle(fontSize: 8)),
            ],
          ),
        ),
      );
    } else {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a5.landscape,
          margin: const pw.EdgeInsets.all(20),
          build: (pw.Context context) => pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(width: 1.5),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('ONYX NEBRAS ULTRA ERP', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
                    pw.Text('Voucher: $vNo', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                  ],
                ),
                pw.Divider(),
                pw.SizedBox(height: 6),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Type: $vType  (${v['payment_method'] ?? 'Cash'})', style: const pw.TextStyle(fontSize: 11.5)),
                    pw.Text('Date: ${v['date']}', style: const pw.TextStyle(fontSize: 11.5)),
                  ],
                ),
                pw.SizedBox(height: 8),
                pw.Text('Account: ${v['account_name']}', style: const pw.TextStyle(fontSize: 12)),
                pw.SizedBox(height: 6),
                pw.Text('Party: ${v['party_name']}', style: const pw.TextStyle(fontSize: 12)),
                pw.SizedBox(height: 8),
                pw.Text('Amount: $curr ${amount.toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 8),
                pw.Text('Note: ${v['note'] ?? '-'}', style: const pw.TextStyle(fontSize: 11)),
                pw.Spacer(),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Accountant Sign: ____________', style: const pw.TextStyle(fontSize: 10)),
                    pw.Text('Receiver Sign: ____________', style: const pw.TextStyle(fontSize: 10)),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => doc.save(),
      name: '${thermal ? 'thermal_' : ''}voucher_$vNo.pdf',
    );
  }

  // ─────────────────────────────────────────────
  // حذف سند مع عكس أثره المالي تلقائياً
  // ─────────────────────────────────────────────
  Future<void> _deleteVoucher(Map<String, dynamic> v) async {
    final vNo = '${v['voucher_no']}';
    final vType = '${v['voucher_type']}';
    if (vType == 'تحويل') {
      _showMsg('لا يمكن حذف قيد التحويل الداخلي مباشرة، يمكنك عمل تحويل عكسي', AppTheme.accentGold);
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AppTheme.isDark ? AppTheme.darkSurface : Colors.white,
          title: const Text('تأكيد إلغاء السند'),
          content: Text('هل تريد حذف السند $vNo وعكس أثره المالي تلقائياً على حساب (${v['account_name']})؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف وعكس الأثر'),
            ),
          ],
        ),
      ),
    );

    if (confirm != true) return;
    final amt = (v['amount'] as num?)?.toDouble() ?? 0.0;
    final reverseDelta = vType == 'قبض' ? -amt : amt;
    final db = await DbHelper.instance.database;

    await db.transaction((txn) async {
      await txn.delete('treasury_vouchers', where: 'voucher_no = ?', whereArgs: [vNo]);
      await txn.rawUpdate(
        'UPDATE treasury_accounts SET balance = balance + ? WHERE name = ?',
        [reverseDelta, '${v['account_name']}'],
      );
    });

    await _initAndLoad();
    _showMsg('تم حذف السند $vNo وعكس أثره المالي', AppTheme.successGreen);
  }

  // ─────────────────────────────────────────────
  // إصدار سند قبض / صرف جديد
  // ─────────────────────────────────────────────
  void _showVoucherDialog(String voucherType) {
    if (_accounts.isEmpty) return;
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    String selectedAcc = '${_accounts.first['name']}';
    String paymentMethod = 'نقدي';
    final partyCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final isReceipt = voucherType == 'قبض';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Icon(
                  isReceipt ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                  color: isReceipt ? AppTheme.successGreen : AppTheme.dangerRed,
                ),
                const SizedBox(width: 8),
                Text(
                  isReceipt ? 'إصدار سند قبض جديد' : 'إصدار سند صرف جديد',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: selectedAcc,
                    isExpanded: true,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(labelText: 'الصندوق / الحساب البنكي'),
                    items: _accounts.map((a) {
                      final curr = '${a['currency'] ?? 'USD'}';
                      final bal = (a['balance'] as num?)?.toDouble() ?? 0.0;
                      return DropdownMenuItem<String>(
                        value: '${a['name']}',
                        child: Text('${a['name']} ($curr ${bal.toStringAsFixed(2)})', overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (v) => setDialogState(() => selectedAcc = v ?? selectedAcc),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: paymentMethod,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(labelText: 'طريقة الدفع'),
                    items: const [
                      DropdownMenuItem(value: 'نقدي', child: Text('نقدي (كاش)')),
                      DropdownMenuItem(value: 'تحويل بنكي', child: Text('تحويل بنكي')),
                      DropdownMenuItem(value: 'شيك', child: Text('شيك')),
                      DropdownMenuItem(value: 'فيزا / ماستركارد', child: Text('فيزا / ماستركارد')),
                      DropdownMenuItem(value: 'محفظة إلكترونية', child: Text('محفظة إلكترونية')),
                    ],
                    onChanged: (v) => setDialogState(() => paymentMethod = v ?? 'نقدي'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: partyCtrl,
                    decoration: InputDecoration(
                      labelText: isReceipt ? 'استلمنا من (العميل / الجهة) *' : 'صرفنا إلى (المورد / المستفيد) *',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'المبلغ *'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'البيان / السبب'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isReceipt ? AppTheme.successGreen : AppTheme.dangerRed,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final party = partyCtrl.text.trim();
                  final amount = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                  if (party.isEmpty || amount <= 0) {
                    _showMsg('أدخل الجهة ومبلغاً صحيحاً', AppTheme.accentGold);
                    return;
                  }

                  final accRow = _accounts.firstWhere((e) => '${e['name']}' == selectedAcc);
                  final curr = '${accRow['currency'] ?? 'USD'}';
                  final now = DateTime.now();
                  final vNo = '${isReceipt ? 'RC' : 'PV'}-${now.millisecondsSinceEpoch.toString().substring(6)}';
                  final dateStr = '${now.day}/${now.month}/${now.year}';
                  final db = await DbHelper.instance.database;

                  await db.transaction((txn) async {
                    await txn.insert('treasury_vouchers', {
                      'voucher_no': vNo,
                      'voucher_type': voucherType,
                      'account_name': selectedAcc,
                      'party_name': party,
                      'currency': curr,
                      'amount': amount,
                      'payment_method': paymentMethod,
                      'note': noteCtrl.text.trim(),
                      'date': dateStr,
                    });
                    final delta = isReceipt ? amount : -amount;
                    await txn.rawUpdate(
                      'UPDATE treasury_accounts SET balance = balance + ? WHERE name = ?',
                      [delta, selectedAcc],
                    );
                  });

                  if (ctx.mounted) Navigator.pop(ctx);
                  await _initAndLoad();
                  _showMsg('تم ترحيل سند $voucherType رقم $vNo بنجاح', AppTheme.successGreen);
                },
                icon: const Icon(Icons.check_circle_rounded, size: 17),
                label: const Text('ترحيل السند'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // تسجيل شيك وارد / صادر
  // ─────────────────────────────────────────────
  void _showAddCheckDialog() {
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final noCtrl = TextEditingController();
    final bankCtrl = TextEditingController();
    final partyCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final dueCtrl = TextEditingController(
      text: '${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year}',
    );
    String direction = 'وارد';
    String curr = 'USD';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Text('تسجيل شيك جديد', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: direction,
                          dropdownColor: surfaceColor,
                          decoration: const InputDecoration(labelText: 'الاتجاه'),
                          items: const [
                            DropdownMenuItem(value: 'وارد', child: Text('شيك وارد (قبض)')),
                            DropdownMenuItem(value: 'صادر', child: Text('شيك صادر (صرف)')),
                          ],
                          onChanged: (v) => setDialogState(() => direction = v ?? 'وارد'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: curr,
                          dropdownColor: surfaceColor,
                          decoration: const InputDecoration(labelText: 'العملة'),
                          items: const [
                            DropdownMenuItem(value: 'USD', child: Text('USD')),
                            DropdownMenuItem(value: 'YER', child: Text('YER')),
                            DropdownMenuItem(value: 'SAR', child: Text('SAR')),
                          ],
                          onChanged: (v) => setDialogState(() => curr = v ?? 'USD'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: noCtrl, decoration: const InputDecoration(labelText: 'رقم الشيك *')),
                  const SizedBox(height: 10),
                  TextField(controller: bankCtrl, decoration: const InputDecoration(labelText: 'اسم البنك المسحوب عليه *')),
                  const SizedBox(height: 10),
                  TextField(controller: partyCtrl, decoration: const InputDecoration(labelText: 'العميل / المستفيد *')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: amountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'المبلغ *'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(controller: dueCtrl, decoration: const InputDecoration(labelText: 'تاريخ الاستحقاق')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () async {
                  final no = noCtrl.text.trim();
                  final bank = bankCtrl.text.trim();
                  final party = partyCtrl.text.trim();
                  final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                  if (no.isEmpty || bank.isEmpty || party.isEmpty || amt <= 0) {
                    _showMsg('أكمل جميع حقول الشيك المطلوبة', AppTheme.accentGold);
                    return;
                  }
                  try {
                    final db = await DbHelper.instance.database;
                    await db.insert('treasury_checks', {
                      'check_no': no,
                      'direction': direction,
                      'bank_name': bank,
                      'party_name': party,
                      'amount': amt,
                      'currency': curr,
                      'due_date': dueCtrl.text.trim(),
                      'status': 'قيد التحصيل',
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    await _initAndLoad();
                    _showMsg('تم تسجيل الشيك بنجاح', AppTheme.successGreen);
                  } catch (_) {
                    _showMsg('رقم الشيك مسجل مسبقاً', AppTheme.dangerRed);
                  }
                },
                child: const Text('حفظ الشيك'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _updateCheckStatus(String checkNo, String newStatus) async {
    final db = await DbHelper.instance.database;
    await db.update('treasury_checks', {'status': newStatus}, where: 'check_no = ?', whereArgs: [checkNo]);
    await _initAndLoad();
    _showMsg('تم تحديث حالة الشيك $checkNo إلى ($newStatus)', AppTheme.successGreen);
  }

  // ─────────────────────────────────────────────
  // تحويل بين خزينتين
  // ─────────────────────────────────────────────
  void _showTransferDialog() {
    if (_accounts.length < 2) {
      _showMsg('أضف حساباً ثانياً على الأقل للتحويل', AppTheme.accentGold);
      return;
    }
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    String fromAcc = '${_accounts[0]['name']}';
    String toAcc = '${_accounts[1]['name']}';
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                const Icon(Icons.swap_horiz_rounded, color: AppTheme.accentGold),
                const SizedBox(width: 8),
                Text('تحويل مالي بين خزينتين', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor)),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: fromAcc,
                    isExpanded: true,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(labelText: 'من حساب'),
                    items: _accounts.map((a) => DropdownMenuItem<String>(value: '${a['name']}', child: Text('${a['name']}'))).toList(),
                    onChanged: (v) => setDialogState(() => fromAcc = v ?? fromAcc),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: toAcc,
                    isExpanded: true,
                    dropdownColor: surfaceColor,
                    decoration: const InputDecoration(labelText: 'إلى حساب'),
                    items: _accounts.map((a) => DropdownMenuItem<String>(value: '${a['name']}', child: Text('${a['name']}'))).toList(),
                    onChanged: (v) => setDialogState(() => toAcc = v ?? toAcc),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'المبلغ المحوّل'),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'ملاحظات (اختياري)')),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () async {
                  final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                  if (amt <= 0 || fromAcc == toAcc) {
                    _showMsg('اختر حسابين مختلفين ومبلغاً صحيحاً', AppTheme.dangerRed);
                    return;
                  }
                  final accRow = _accounts.firstWhere((e) => '${e['name']}' == fromAcc);
                  final curr = '${accRow['currency'] ?? 'USD'}';
                  final now = DateTime.now();
                  final vNo = 'TR-${now.millisecondsSinceEpoch.toString().substring(6)}';
                  final dateStr = '${now.day}/${now.month}/${now.year}';
                  final db = await DbHelper.instance.database;

                  await db.transaction((txn) async {
                    await txn.insert('treasury_vouchers', {
                      'voucher_no': vNo,
                      'voucher_type': 'تحويل',
                      'account_name': '$fromAcc ← $toAcc',
                      'party_name': 'تحويل داخلي',
                      'currency': curr,
                      'amount': amt,
                      'payment_method': 'تحويل داخلي',
                      'note': noteCtrl.text.trim(),
                      'date': dateStr,
                    });
                    await txn.rawUpdate('UPDATE treasury_accounts SET balance = balance - ? WHERE name = ?', [amt, fromAcc]);
                    await txn.rawUpdate('UPDATE treasury_accounts SET balance = balance + ? WHERE name = ?', [amt, toAcc]);
                  });

                  if (ctx.mounted) Navigator.pop(ctx);
                  await _initAndLoad();
                  _showMsg('تم التحويل المالي بنجاح', AppTheme.successGreen);
                },
                icon: const Icon(Icons.check_rounded, size: 17),
                label: const Text('تنفيذ التحويل'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // إضافة صندوق أو حساب بنكي بعملة مخصصة
  // ─────────────────────────────────────────────
  void _showAddAccountDialog() {
    final isDark = AppTheme.isDark;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;

    final nameCtrl = TextEditingController();
    final noCtrl = TextEditingController();
    final balCtrl = TextEditingController(text: '0');
    String accType = 'نقدي';
    String curr = 'USD';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: surfaceColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Text('إضافة صندوق / حساب بنكي', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: titleColor)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الصندوق أو البنك *')),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: accType,
                          dropdownColor: surfaceColor,
                          decoration: const InputDecoration(labelText: 'النوع'),
                          items: const [
                            DropdownMenuItem(value: 'نقدي', child: Text('نقدي')),
                            DropdownMenuItem(value: 'بنك', child: Text('بنك')),
                            DropdownMenuItem(value: 'محفظة', child: Text('محفظة')),
                            DropdownMenuItem(value: 'بطاقة', child: Text('بطاقة')),
                          ],
                          onChanged: (v) => setDialogState(() => accType = v ?? 'نقدي'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: curr,
                          dropdownColor: surfaceColor,
                          decoration: const InputDecoration(labelText: 'العملة'),
                          items: const [
                            DropdownMenuItem(value: 'USD', child: Text('دولار USD')),
                            DropdownMenuItem(value: 'YER', child: Text('ريال يمني YER')),
                            DropdownMenuItem(value: 'SAR', child: Text('ريال سعودي SAR')),
                          ],
                          onChanged: (v) => setDialogState(() => curr = v ?? 'USD'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: noCtrl, decoration: const InputDecoration(labelText: 'رقم الحساب / الرمز')),
                  const SizedBox(height: 10),
                  TextField(
                    controller: balCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'الرصيد الافتتاحي'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: () async {
                  final name = nameCtrl.text.trim();
                  if (name.isEmpty) return;
                  try {
                    final db = await DbHelper.instance.database;
                    await db.insert('treasury_accounts', {
                      'name': name,
                      'type': accType,
                      'currency': curr,
                      'account_no': noCtrl.text.trim(),
                      'balance': double.tryParse(balCtrl.text.trim()) ?? 0.0,
                    });
                    if (ctx.mounted) Navigator.pop(ctx);
                    await _initAndLoad();
                    _showMsg('تمت إضافة الحساب بنجاح', AppTheme.successGreen);
                  } catch (_) {
                    _showMsg('اسم الصندوق/البنك موجود مسبقاً', AppTheme.dangerRed);
                  }
                },
                child: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // كشف حركة مستقل لصندوق / بنك
  // ─────────────────────────────────────────────
  void _showAccountStatementDialog(Map<String, dynamic> acc) {
    final name = '${acc['name']}';
    final curr = '${acc['currency'] ?? 'USD'}';
    final bal = (acc['balance'] as num?)?.toDouble() ?? 0.0;
    final related = _vouchers.where((v) => '${v['account_name']}'.contains(name)).toList();
    final isDark = AppTheme.isDark;

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text('حركة: $name', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: isDark ? AppTheme.darkTextPrimary : AppTheme.textDark)),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('الرصيد الحالي: ${_currSymbol(curr)} ${bal.toStringAsFixed(2)}  •  ${related.length} حركة', style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.primaryTeal)),
                  const Divider(height: 16),
                  if (related.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(child: Text('لا توجد حركات مسجلة على هذا الحساب')),
                    )
                  else
                    ...related.map((v) {
                      final t = '${v['voucher_type']}';
                      final amt = (v['amount'] as num?)?.toDouble() ?? 0.0;
                      final c = t == 'قبض' ? AppTheme.successGreen : (t == 'صرف' ? AppTheme.dangerRed : AppTheme.accentGold);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${v['party_name']} ($t)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                                  Text('${v['voucher_no']} • ${v['date']}', style: const TextStyle(fontSize: 10.5, color: Colors.grey)),
                                ],
                              ),
                            ),
                            Text('${t == 'صرف' ? '-' : '+'}${amt.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, color: c)),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  Future<void> _saveShiftClosure(double expectedCash) async {
    final actual = double.tryParse(_actualCashCtrl.text.trim());
    if (actual == null) {
      _showMsg('أدخل مبلغ الكاش الفعلي في الدرج', AppTheme.accentGold);
      return;
    }
    final diff = actual - expectedCash;
    final now = DateTime.now();
    final db = await DbHelper.instance.database;
    await db.insert('shift_closures', {
      'date': '${now.day}/${now.month}/${now.year} ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
      'expected_cash': expectedCash,
      'actual_cash': actual,
      'diff': diff,
      'note': diff == 0 ? 'مطابق تماماً' : (diff > 0 ? 'فائض' : 'عجز'),
    });
    _actualCashCtrl.clear();
    await _initAndLoad();
    _showMsg('تم حفظ تقرير إقفال اليومية بنجاح', AppTheme.successGreen);
  }

  void _showMsg(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: color, content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isWide = MediaQuery.of(context).size.width >= 950;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final surfaceColor = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    double totalBalance = 0.0;
    double cashBalance = 0.0;
    double bankBalance = 0.0;
    for (final a in _accounts) {
      final b = (a['balance'] as num?)?.toDouble() ?? 0.0;
      totalBalance += b;
      if (a['type'] == 'نقدي') {
        cashBalance += b;
      } else {
        bankBalance += b;
      }
    }

    double totalReceipts = 0.0;
    double totalPayments = 0.0;
    for (final v in _vouchers) {
      final amt = (v['amount'] as num?)?.toDouble() ?? 0.0;
      if (v['voucher_type'] == 'قبض') totalReceipts += amt;
      if (v['voucher_type'] == 'صرف') totalPayments += amt;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('الخزينة والبنوك والشيكات', style: TextStyle(fontSize: isWide ? 20 : 17.5, fontWeight: FontWeight.w800, color: titleColor)),
                Text('تعدد العملات • سندات A5 وحراري 80mm • شيكات • تحويل • إقفال اليومية', style: TextStyle(fontSize: 11.5, color: mutedColor)),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.successGreen, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                  onPressed: () => _showVoucherDialog('قبض'),
                  icon: const Icon(Icons.arrow_downward_rounded, size: 17),
                  label: const Text('سند قبض', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.dangerRed, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                  onPressed: () => _showVoucherDialog('صرف'),
                  icon: const Icon(Icons.arrow_upward_rounded, size: 17),
                  label: const Text('سند صرف', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                    side: BorderSide(color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  onPressed: _showTransferDialog,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                  label: const Text('تحويل', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: isWide ? 2.15 : 1.5,
          children: [
            _statCard('إجمالي السيولة', '\$${totalBalance.toStringAsFixed(2)}', Icons.account_balance_wallet_rounded, AppTheme.primaryTeal, isDark, isWide),
            _statCard('النقدية بالصناديق', '\$${cashBalance.toStringAsFixed(2)}', Icons.payments_rounded, AppTheme.brightTeal, isDark, isWide),
            _statCard('البنوك والمحافظ', '\$${bankBalance.toStringAsFixed(2)}', Icons.account_balance_rounded, AppTheme.accentGold, isDark, isWide),
            _statCard('صافي التدفق', '\$${(totalReceipts - totalPayments).toStringAsFixed(2)}', Icons.sync_alt_rounded, (totalReceipts - totalPayments) >= 0 ? AppTheme.successGreen : AppTheme.dangerRed, isDark, isWide),
          ],
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _tabPill('السندات (${_vouchers.length})', Icons.receipt_long_rounded, 0, isDark),
                _tabPill('الصناديق والبنوك (${_accounts.length})', Icons.account_balance_rounded, 1, isDark),
                _tabPill('الشيكات (${_checks.length})', Icons.request_quote_rounded, 2, isDark),
                _tabPill('التدفق وإقفال اليومية', Icons.lock_clock_rounded, 3, isDark),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (_activeTab == 0)
          _buildVouchersTab(isDark, isWide)
        else if (_activeTab == 1)
          _buildAccountsTab(isDark, isWide)
        else if (_activeTab == 2)
          _buildChecksTab(isDark, isWide)
        else
          _buildShiftAndFlowTab(isDark, isWide, cashBalance, totalReceipts, totalPayments),
      ],
    );
  }

  Widget _buildVouchersTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    final filtered = _vouchers.where((v) {
      final t = '${v['voucher_type']}';
      if (_typeFilter == 1 && t != 'قبض') return false;
      if (_typeFilter == 2 && t != 'صرف') return false;
      if (_typeFilter == 3 && t != 'تحويل') return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return '${v['party_name']}'.toLowerCase().contains(q) ||
          '${v['voucher_no']}'.toLowerCase().contains(q) ||
          '${v['account_name']}'.toLowerCase().contains(q);
    }).toList();

    return Container(
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'ابحث برقم السند، الجهة، أو الحساب...',
              prefixIcon: Icon(Icons.search_rounded, color: accentIcon),
            ),
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChip('الكل (${_vouchers.length})', 0, AppTheme.primaryTeal, isDark, isCheck: false),
              _filterChip('قبض', 1, AppTheme.successGreen, isDark, isCheck: false),
              _filterChip('صرف', 2, AppTheme.dangerRed, isDark, isCheck: false),
              _filterChip('تحويل', 3, AppTheme.accentGold, isDark, isCheck: false),
            ],
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد سندات مطابقة', style: TextStyle(color: mutedColor))),
            )
          else
            ...filtered.map((v) {
              final t = '${v['voucher_type']}';
              final curr = '${v['currency'] ?? 'USD'}';
              final amt = (v['amount'] as num?)?.toDouble() ?? 0.0;
              final c = t == 'قبض' ? AppTheme.successGreen : (t == 'صرف' ? AppTheme.dangerRed : AppTheme.accentGold);
              final icon = t == 'قبض' ? Icons.arrow_downward_rounded : (t == 'صرف' ? Icons.arrow_upward_rounded : Icons.swap_horiz_rounded);

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: c.withOpacity(isDark ? 0.22 : 0.14),
                      child: Icon(icon, color: c, size: 17),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${v['party_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                          Text('${v['voucher_no']} • ${v['account_name']} • ${v['payment_method'] ?? 'نقدي'} • ${v['date']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: mutedColor)),
                        ],
                      ),
                    ),
                    Text('${t == 'صرف' ? '-' : (t == 'قبض' ? '+' : '')}${_currSymbol(curr)} ${amt.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: c)),
                    PopupMenuButton<String>(
                      icon: Icon(Icons.more_vert_rounded, color: accentIcon, size: 19),
                      color: isDark ? AppTheme.darkSurface : Colors.white,
                      onSelected: (val) {
                        if (val == 'a5') _printVoucherPdf(v, thermal: false);
                        if (val == 'thermal') _printVoucherPdf(v, thermal: true);
                        if (val == 'delete') _deleteVoucher(v);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'a5', child: Text('طباعة رسمي A5 PDF')),
                        PopupMenuItem(value: 'thermal', child: Text('طباعة حراري 80mm PDF')),
                        PopupMenuItem(value: 'delete', child: Text('حذف وعكس الأثر المالي', style: TextStyle(color: AppTheme.dangerRed))),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildAccountsTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;
    final accentIcon = isDark ? AppTheme.lightGold : AppTheme.primaryTeal;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('الصناديق والحسابات البنكية', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: titleColor)),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: _showAddAccountDialog,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('إضافة حساب'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ..._accounts.map((a) {
            final bal = (a['balance'] as num?)?.toDouble() ?? 0.0;
            final curr = '${a['currency'] ?? 'USD'}';
            final isCash = a['type'] == 'نقدي';
            return InkWell(
              onTap: () => _showAccountStatementDialog(a),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: (isCash ? AppTheme.brightTeal : AppTheme.accentGold).withOpacity(isDark ? 0.22 : 0.14),
                      child: Icon(isCash ? Icons.payments_rounded : Icons.account_balance_rounded, color: isCash ? AppTheme.brightTeal : AppTheme.accentGold, size: 19),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${a['name']}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: titleColor)),
                          Text('${a['type']} • $curr • ${a['account_no'] ?? '-'}  (اضغط لعرض الحركة)', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                        ],
                      ),
                    ),
                    Text('${_currSymbol(curr)} ${bal.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: accentIcon)),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildChecksTab(bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    final filtered = _checks.where((c) {
      final st = '${c['status']}';
      if (_checkFilter == 1 && st != 'قيد التحصيل') return false;
      if (_checkFilter == 2 && st != 'محصّل') return false;
      if (_checkFilter == 3 && st != 'مرتد') return false;
      return true;
    }).toList();

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 16 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Text('سجل الشيكات الواردة والصادرة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: titleColor)),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white),
                onPressed: _showAddCheckDialog,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('تسجيل شيك'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChip('الكل (${_checks.length})', 0, AppTheme.primaryTeal, isDark, isCheck: true),
              _filterChip('قيد التحصيل', 1, AppTheme.accentGold, isDark, isCheck: true),
              _filterChip('محصّل', 2, AppTheme.successGreen, isDark, isCheck: true),
              _filterChip('مرتد', 3, AppTheme.dangerRed, isDark, isCheck: true),
            ],
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text('لا توجد شيكات مسجلة', style: TextStyle(color: mutedColor))),
            )
          else
            ...filtered.map((ch) {
              final st = '${ch['status']}';
              final curr = '${ch['currency'] ?? 'USD'}';
              final amt = (ch['amount'] as num?)?.toDouble() ?? 0.0;
              final color = st == 'محصّل' ? AppTheme.successGreen : (st == 'مرتد' ? AppTheme.dangerRed : AppTheme.accentGold);
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: color.withOpacity(isDark ? 0.22 : 0.14),
                      child: Icon(Icons.request_quote_rounded, color: color, size: 17),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${ch['party_name']} (${ch['direction']})', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor)),
                          Text('شيك #${ch['check_no']} • ${ch['bank_name']} • استحقاق: ${ch['due_date']}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('${_currSymbol(curr)} ${amt.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: titleColor)),
                        Text(st, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: color)),
                      ],
                    ),
                    PopupMenuButton<String>(
                      color: isDark ? AppTheme.darkSurface : Colors.white,
                      onSelected: (val) => _updateCheckStatus('${ch['check_no']}', val),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'قيد التحصيل', child: Text('قيد التحصيل')),
                        PopupMenuItem(value: 'محصّل', child: Text('تم التحصيل')),
                        PopupMenuItem(value: 'مرتد', child: Text('شيك مرتد')),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildShiftAndFlowTab(bool isDark, bool isWide, double expectedCash, double totalReceipts, double totalPayments) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final innerBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    final maxFlow = (totalReceipts + totalPayments) > 0 ? (totalReceipts + totalPayments) : 1.0;
    final recRatio = (totalReceipts / maxFlow).clamp(0.0, 1.0);
    final payRatio = (totalPayments / maxFlow).clamp(0.0, 1.0);

    final actualVal = double.tryParse(_actualCashCtrl.text.trim());
    final diff = actualVal != null ? actualVal - expectedCash : null;

    return Column(
      children: [
        // ملخص التدفق النقدي
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 18 : 14),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('ملخص التدفق النقدي (Cash Flow)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: titleColor)),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('إجمالي المقبوضات', style: TextStyle(fontSize: 12, color: mutedColor)),
                  Text('\$${totalReceipts.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.successGreen)),
                ],
              ),
              const SizedBox(height: 5),
              LinearProgressIndicator(value: recRatio, minHeight: 8, backgroundColor: innerBg, color: AppTheme.successGreen, borderRadius: BorderRadius.circular(8)),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('إجمالي المصروفات', style: TextStyle(fontSize: 12, color: mutedColor)),
                  Text('\$${totalPayments.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.dangerRed)),
                ],
              ),
              const SizedBox(height: 5),
              LinearProgressIndicator(value: payRatio, minHeight: 8, backgroundColor: innerBg, color: AppTheme.dangerRed, borderRadius: BorderRadius.circular(8)),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // إقفال اليومية
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 18 : 14),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('إقفال اليومية ومطابقة الصندوق النقدي', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: titleColor)),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
                      child: Column(
                        children: [
                          Text('الرصيد الدفتري المتوقع', style: TextStyle(fontSize: 11, color: mutedColor)),
                          const SizedBox(height: 4),
                          Text('\$${expectedCash.toStringAsFixed(2)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppTheme.primaryTeal)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _actualCashCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'الكاش الفعلي في الدرج (\$)', prefixIcon: Icon(Icons.payments_outlined)),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              if (diff != null) ...[
                const SizedBox(height: 10),
                Text(
                  diff == 0
                      ? 'النتيجة: مطابق تماماً (0.00)'
                      : (diff > 0 ? 'النتيجة: فائض (+\$${diff.toStringAsFixed(2)})' : 'النتيجة: عجز (-\$${diff.abs().toStringAsFixed(2)})'),
                  style: TextStyle(fontWeight: FontWeight.bold, color: diff == 0 ? AppTheme.successGreen : (diff > 0 ? AppTheme.accentGold : AppTheme.dangerRed)),
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 12)),
                  onPressed: () => _saveShiftClosure(expectedCash),
                  icon: const Icon(Icons.lock_rounded, size: 18),
                  label: const Text('اعتماد وحفظ إقفال اليومية', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ),
        if (_closures.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(isWide ? 16 : 12),
            decoration: AppTheme.cardDecoration(dark: isDark),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('سجل إقفالات اليومية السابقة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: titleColor)),
                const SizedBox(height: 10),
                ..._closures.map((c) {
                  final d = (c['diff'] as num?)?.toDouble() ?? 0.0;
                  final col = d == 0 ? AppTheme.successGreen : (d > 0 ? AppTheme.accentGold : AppTheme.dangerRed);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(color: innerBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: borderColor)),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${c['date']}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: titleColor)),
                            Text('دفتري: \$${((c['expected_cash'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)} • فعلي: \$${((c['actual_cash'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)}', style: TextStyle(fontSize: 10.5, color: mutedColor)),
                          ],
                        ),
                        Text('${c['note']} (${d >= 0 ? '+' : ''}${d.toStringAsFixed(2)})', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5, color: col)),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _statCard(String title, String value, IconData icon, Color color, bool isDark, bool isWide) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: EdgeInsets.all(isWide ? 14 : 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(isWide ? 10 : 8),
            decoration: BoxDecoration(color: color.withOpacity(isDark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: isWide ? 22 : 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: isWide ? 11 : 10, color: mutedColor, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(value, style: TextStyle(fontSize: isWide ? 17 : 15, fontWeight: FontWeight.w800, color: titleColor)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabPill(String label, IconData icon, int index, bool isDark) {
    final active = _activeTab == index;
    final inactiveColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return InkWell(
      onTap: () => setState(() => _activeTab = index),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(gradient: active ? AppTheme.tealGradient : null, borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? AppTheme.lightGold : inactiveColor),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: active ? Colors.white : inactiveColor)),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String label, int index, Color color, bool isDark, {required bool isCheck}) {
    final active = isCheck ? (_checkFilter == index) : (_typeFilter == index);
    return InkWell(
      onTap: () => setState(() {
        if (isCheck) {
          _checkFilter = index;
        } else {
          _typeFilter = index;
        }
      }),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active ? color : (isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? color : (isDark ? AppTheme.darkBorder : AppTheme.borderLight)),
        ),
        child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: active ? Colors.white : (isDark ? AppTheme.darkTextMuted : AppTheme.textMuted))),
      ),
    );
  }
}
