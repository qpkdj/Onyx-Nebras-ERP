import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../data/db_helper.dart';

typedef _JsonMap = Map<String, dynamic>;

class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  /// نافذة إضافة مورد جديد سريع (تُستدعى من purchases_stock_screen.dart أو من هذه الشاشة)
  /// تُرجع بيانات المورد المحفوظة أو null عند الإلغاء.
  static Future<_JsonMap?> openQuickAddDialog(
    BuildContext context, {
    _JsonMap? existing,
  }) {
    return showDialog<_JsonMap>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SupplierFormDialog(existing: existing),
    );
  }

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  final _searchCtrl = TextEditingController();
  bool _loading = true;
  String _query = '';
  List<_JsonMap> _suppliers = [];

  @override
  void initState() {
    super.initState();
    _loadSuppliers();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensureContactsTable() async {
    final db = await DbHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS contacts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'مورد',
        phone TEXT DEFAULT '',
        address TEXT DEFAULT '',
        balance REAL NOT NULL DEFAULT 0,
        notes TEXT DEFAULT '',
        created_at TEXT DEFAULT ''
      )
    ''');
  }

  Future<void> _loadSuppliers() async {
    setState(() => _loading = true);
    try {
      await _ensureContactsTable();
      final db = await DbHelper.instance.database;
      final rows = await db.query(
        'contacts',
        where: "type = ? OR type = ?",
        whereArgs: ['مورد', 'supplier'],
        orderBy: 'id DESC',
      );
      if (!mounted) return;
      setState(() {
        _suppliers = rows.map((e) => _JsonMap.from(e)).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر تحميل الموردين: $e'),
        ),
      );
    }
  }

  List<_JsonMap> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _suppliers;
    return _suppliers.where((s) {
      final name = '${s['name'] ?? ''}'.toLowerCase();
      final phone = '${s['phone'] ?? ''}'.toLowerCase();
      final addr = '${s['address'] ?? ''}'.toLowerCase();
      return name.contains(q) || phone.contains(q) || addr.contains(q);
    }).toList();
  }

  Future<void> _deleteSupplier(_JsonMap item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف مورد'),
          content: Text('هل تريد حذف المورد "${item['name']}"؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;
    final db = await DbHelper.instance.database;
    await db.delete('contacts', where: 'id = ?', whereArgs: [item['id']]);
    await _loadSuppliers();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final list = _filtered;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('حسابات الموردين'),
          actions: [
            IconButton(
              tooltip: 'تحديث',
              onPressed: _loadSuppliers,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppTheme.accentGold,
          foregroundColor: Colors.black,
          onPressed: () async {
            final saved = await SuppliersScreen.openQuickAddDialog(context);
            if (saved != null) await _loadSuppliers();
          },
          icon: const Icon(Icons.local_shipping_outlined),
          label: const Text('إضافة مورد'),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'ابحث باسم المورد أو رقم الهاتف...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  isDense: true,
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.clear_rounded),
                        )
                      : null,
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : list.isEmpty
                      ? const Center(child: Text('لا يوجد موردون مسجلون'))
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 80),
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final s = list[i];
                            final bal =
                                (s['balance'] as num?)?.toDouble() ?? 0.0;
                            return Card(
                              color: isDark
                                  ? AppTheme.darkSurface
                                  : Colors.white,
                              child: ListTile(
                                leading: const CircleAvatar(
                                  backgroundColor: AppTheme.accentGold,
                                  child: Icon(
                                    Icons.storefront_rounded,
                                    color: Colors.black,
                                  ),
                                ),
                                title: Text(
                                  '${s['name'] ?? ''}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                subtitle: Text(
                                  'هاتف: ${s['phone'] ?? "-"}  •  الرصيد: ${bal.toStringAsFixed(2)}',
                                ),
                                trailing: Wrap(
                                  spacing: 4,
                                  children: [
                                    IconButton(
                                      tooltip: 'تعديل',
                                      icon: const Icon(Icons.edit_outlined),
                                      onPressed: () async {
                                        final saved = await SuppliersScreen
                                            .openQuickAddDialog(
                                          context,
                                          existing: s,
                                        );
                                        if (saved != null) {
                                          await _loadSuppliers();
                                        }
                                      },
                                    ),
                                    IconButton(
                                      tooltip: 'حذف',
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: AppTheme.dangerRed,
                                      ),
                                      onPressed: () => _deleteSupplier(s),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SupplierFormDialog extends StatefulWidget {
  final _JsonMap? existing;
  const _SupplierFormDialog({this.existing});

  @override
  State<_SupplierFormDialog> createState() => _SupplierFormDialogState();
}

class _SupplierFormDialogState extends State<_SupplierFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _balanceCtrl = TextEditingController(text: '0');
  final _notesCtrl = TextEditingController();
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    if (ex != null) {
      _nameCtrl.text = '${ex['name'] ?? ''}';
      _phoneCtrl.text = '${ex['phone'] ?? ''}';
      _addressCtrl.text = '${ex['address'] ?? ''}';
      _balanceCtrl.text = '${ex['balance'] ?? 0}';
      _notesCtrl.text = '${ex['notes'] ?? ''}';
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _balanceCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      final db = await DbHelper.instance.database;
      await db.execute('''
        CREATE TABLE IF NOT EXISTS contacts (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          type TEXT NOT NULL DEFAULT 'مورد',
          phone TEXT DEFAULT '',
          address TEXT DEFAULT '',
          balance REAL NOT NULL DEFAULT 0,
          notes TEXT DEFAULT '',
          created_at TEXT DEFAULT ''
        )
      ''');

      final payload = _JsonMap.from({
        'name': _nameCtrl.text.trim(),
        'type': 'مورد',
        'phone': _phoneCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'balance': double.tryParse(_balanceCtrl.text.trim()) ?? 0.0,
        'notes': _notesCtrl.text.trim(),
      });

      _JsonMap result;
      if (_isEdit) {
        final id = widget.existing!['id'];
        await db.update('contacts', payload, where: 'id = ?', whereArgs: [id]);
        result = {...payload, 'id': id};
      } else {
        payload['created_at'] = DateTime.now().toIso8601String();
        final id = await db.insert('contacts', payload);
        result = {...payload, 'id': id};
      }

      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر حفظ المورد: $e'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text(_isEdit ? 'تعديل حساب مورد' : 'إنشاء حساب مورد جديد'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم المورد / الشركة *',
                      prefixIcon: Icon(Icons.storefront_outlined),
                      isDense: true,
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'أدخل اسم المورد' : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'رقم الهاتف / واتساب',
                      prefixIcon: Icon(Icons.phone_outlined),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _addressCtrl,
                    decoration: const InputDecoration(
                      labelText: 'العنوان / المدينة',
                      prefixIcon: Icon(Icons.location_on_outlined),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _balanceCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'الرصيد الافتتاحي',
                      prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظات',
                      prefixIcon: Icon(Icons.notes_rounded),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.save_rounded, size: 18),
            label: Text(_isEdit ? 'حفظ التعديلات' : 'حفظ المورد'),
          ),
        ],
      ),
    );
  }
}
