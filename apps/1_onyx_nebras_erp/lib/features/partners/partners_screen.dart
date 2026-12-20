import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';

class PartnersScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;

  /// 'customer' أو 'supplier'
  final String initialType;

  const PartnersScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.initialType = 'customer',
  });

  @override
  State<PartnersScreen> createState() => _PartnersScreenState();
}

class _PartnersScreenState extends State<PartnersScreen>
    with SingleTickerProviderStateMixin {
  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;
  final _searchCtrl = TextEditingController();
  late final TabController _tabController;

  List> _partners = [];
  String _searchText = '';
  bool _onlyWithBalance = false;
  bool _isLoading = true;

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  bool get _isManager => widget.staffSession.isManager;
  String get _currentType =>
      _tabController.index == 0 ? 'customer' : 'supplier';

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialType == 'supplier' ? 1 : 0,
    );
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadPartners();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadPartners() async {
    setState(() => _isLoading = true);
    try {
      final db = await _localDb.database;
      final rows = await db.query(
        'partners',
        where: 'tenant_id = ?',
        whereArgs: [_tenantId],
        orderBy: 'name_ar ASC',
      );
      if (!mounted) return;
      setState(() {
        _partners = List>.from(rows);
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showMsg(_t('خطأ في قراءة السجلات: $e', 'Error loading records: $e'),
          isError: true);
    }
  }

  List> _listByType(String type) {
    final q = _searchText.trim().toLowerCase();
    return _partners.where((p) {
      if (p['partner_type'] != type) return false;
      final balance = (p['balance'] as num?)?.toDouble() ?? 0.0;
      if (_onlyWithBalance && balance == 0) return false;
      if (q.isEmpty) return true;
      final nameAr = (p['name_ar'] as String? ?? '').toLowerCase();
      final nameEn = (p['name_en'] as String? ?? '').toLowerCase();
      final phone = (p['phone'] as String? ?? '').toLowerCase();
      return nameAr.contains(q) || nameEn.contains(q) || phone.contains(q);
    }).toList();
  }

  double _totalBalance(String type) {
    double sum = 0;
    for (final p in _partners) {
      if (p['partner_type'] == type) {
        sum += (p['balance'] as num?)?.toDouble() ?? 0.0;
      }
    }
    return double.parse(sum.toStringAsFixed(2));
  }

  Future<void> _openEditor({
    String? forcedType,
    Map<String, dynamic>? existing,
  }) async {
    final partnerType =
        existing?['partner_type'] as String? ?? forcedType ?? _currentType;

    // الكاشير مسموح له بإضافة عميل جديد فقط، بينما التعديل والموردون للمدير
    if (!_isManager && (existing != null || partnerType != 'customer')) {
      _showMsg(
        _t('هذه العملية متاحة للمدير فقط', 'Manager permission required'),
        isError: true,
      );
      return;
    }

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PartnerEditorDialog(
        tenantId: _tenantId,
        partnerType: partnerType,
        canEditBalance: _isManager,
        existing: existing,
        onSave: (row) async {
          await _localDb.upsertLocalAndQueue(tableName: 'partners', row: row);
          await widget.syncEngine.refreshPendingCount();
          widget.syncEngine.syncNow();
        },
      ),
    );

    if (saved == true) {
      await _loadPartners();
      _showMsg(
        existing == null
            ? _t('تمت الإضافة بنجاح وحُفظت للمزامنة', 'Added and queued for sync')
            : _t('تم تحديث البيانات بنجاح', 'Updated successfully'),
      );
    }
  }

  Future<void> _openSettleBalance(Map<String, dynamic> partner) async {
    if (!_isManager) return;
    final updated = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SettleBalanceDialog(
        partner: partner,
        onApply: (newBalance) async {
          final updatedRow = Map<String, dynamic>.from(partner)
            ..['balance'] = newBalance;
          await _localDb.upsertLocalAndQueue(
            tableName: 'partners',
            row: updatedRow,
          );
          await widget.syncEngine.refreshPendingCount();
          widget.syncEngine.syncNow();
        },
      ),
    );

    if (updated == true) {
      await _loadPartners();
      _showMsg(_t('تم تحديث الرصيد ومزامنته', 'Balance updated and synced'));
    }
  }

  Future<void> _deletePartner(Map<String, dynamic> partner) async {
    if (!_isManager) return;
    final id = partner['id'] as String;
    final displayName = _lc.pick(
      partner['name_ar'] as String?,
      partner['name_en'] as String?,
    );

    final db = await _localDb.database;
    final cntRows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM invoices WHERE partner_id = ?',
      [id],
    );
    final invoiceCount = (cntRows.first['cnt'] as num?)?.toInt() ?? 0;

    if (invoiceCount > 0) {
      _showMsg(
        _t(
          'لا يمكن حذف "$displayName" لوجود ($invoiceCount) فاتورة مرتبطة به',
          'Cannot delete "$displayName": linked to $invoiceCount invoice(s)',
        ),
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
            _t('تأكيد الحذف', 'Confirm Delete'),
            style: const TextStyle(color: Colors.white),
          ),
          content: Text(
            _t(
              'هل تريد حذف "$displayName" نهائياً؟',
              'Delete "$displayName" permanently?',
            ),
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_t('إلغاء', 'Cancel'),
                  style: const TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('حذف', 'Delete')),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;

    await db.transaction((txn) async {
      await txn.delete('partners', where: 'id = ?', whereArgs: [id]);
      await _localDb.enqueueSync(
        executor: txn,
        tableName: 'partners',
        recordId: id,
        operation: 'delete',
      );
    });
    await widget.syncEngine.refreshPendingCount();
    widget.syncEngine.syncNow();
    await _loadPartners();
    _showMsg(_t('تم الحذف بنجاح', 'Deleted successfully'));
  }

  Future<void> _openPartnerInvoicesSheet(Map<String, dynamic> partner) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF18222C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => _PartnerInvoicesSheet(
        tenantId: _tenantId,
        partner: partner,
      ),
    );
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

  Widget _buildTabContent(String type) {
    final list = _listByType(type);
    final isCustomer = type == 'customer';
    final totalBal = _totalBalance(type);

    return Column(
      children: [
        // ملخص سريع لإجمالي الأرصدة
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF18222C),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: (isCustomer ? Colors.tealAccent : Colors.amberAccent)
                  .withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                isCustomer
                    ? _t('إجمالي مديونية العملاء (لنا)', 'Total Receivables (Customers)')
                    : _t('إجمالي مستحقات الموردين (علينا)', 'Total Payables (Suppliers)'),
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              Text(
                totalBal.toStringAsFixed(2),
                style: TextStyle(
                  color: isCustomer ? Colors.tealAccent : Colors.amberAccent,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(color: Colors.amber),
                )
              : list.isEmpty
                  ? Center(
                      child: Text(
                        isCustomer
                            ? _t('لا يوجد عملاء مطابقون', 'No matching customers')
                            : _t('لا يوجد موردون مطابقون', 'No matching suppliers'),
                        style: const TextStyle(color: Colors.white54),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 84),
                      itemCount: list.length,
                      itemBuilder: (_, idx) {
                        final partner = list[idx];
                        final displayName = _lc.pick(
                          partner['name_ar'] as String?,
                          partner['name_en'] as String?,
                        );
                        final phone = partner['phone'] as String?;
                        final balance =
                            (partner['balance'] as num?)?.toDouble() ?? 0.0;

                        return Card(
                          color: const Color(0xFF18222C),
                          margin: const EdgeInsets.only(bottom: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: balance > 0
                                  ? (isCustomer
                                      ? Colors.tealAccent.withValues(alpha: 0.3)
                                      : Colors.orangeAccent
                                          .withValues(alpha: 0.35))
                                  : Colors.white10,
                            ),
                          ),
                          child: ListTile(
                            onTap: () => _openPartnerInvoicesSheet(partner),
                            leading: CircleAvatar(
                              backgroundColor: isCustomer
                                  ? Colors.teal.withValues(alpha: 0.2)
                                  : Colors.amber.withValues(alpha: 0.18),
                              child: Icon(
                                isCustomer
                                    ? Icons.person_rounded
                                    : Icons.local_shipping_rounded,
                                color: isCustomer
                                    ? Colors.tealAccent
                                    : Colors.amber,
                              ),
                            ),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    displayName,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  balance.toStringAsFixed(2),
                                  style: TextStyle(
                                    color: balance == 0
                                        ? Colors.white54
                                        : (isCustomer
                                            ? Colors.tealAccent
                                            : Colors.orangeAccent),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              [
                                if (phone != null && phone.isNotEmpty) phone,
                                _t('اضغط لعرض الفواتير', 'Tap to view invoices'),
                              ].join(' | '),
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 12,
                              ),
                            ),
                            trailing: _isManager
                                ? PopupMenuButton<String>(
                                    color: const Color(0xFF1E2B37),
                                    icon: const Icon(Icons.more_vert,
                                        color: Colors.white70),
                                    onSelected: (action) {
                                      if (action == 'invoices') {
                                        _openPartnerInvoicesSheet(partner);
                                      } else if (action == 'settle') {
                                        _openSettleBalance(partner);
                                      } else if (action == 'edit') {
                                        _openEditor(existing: partner);
                                      } else if (action == 'delete') {
                                        _deletePartner(partner);
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 'invoices',
                                        child: Text(
                                          _t('كشف الفواتير', 'Invoice History'),
                                          style: const TextStyle(
                                              color: Colors.white),
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'settle',
                                        child: Text(
                                          isCustomer
                                              ? _t('تسوية / قبض دفعة',
                                                  'Receive / Settle')
                                              : _t('تسوية / صرف دفعة',
                                                  'Pay / Settle'),
                                          style: const TextStyle(
                                              color: Colors.cyanAccent),
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'edit',
                                        child: Text(
                                          _t('تعديل البيانات', 'Edit'),
                                          style: const TextStyle(
                                              color: Colors.white),
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text(
                                          _t('حذف', 'Delete'),
                                          style: const TextStyle(
                                              color: Colors.redAccent),
                                        ),
                                      ),
                                    ],
                                  )
                                : null,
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
        final canAddCurrent = _isManager || _currentType == 'customer';

        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                _t('دليل العملاء والموردين', 'Customers & Suppliers'),
                style: const TextStyle(fontSize: 16),
              ),
              actions: [
                IconButton(
                  tooltip: _t('تحديث', 'Refresh'),
                  onPressed: _loadPartners,
                  icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
                ),
              ],
              bottom: TabBar(
                controller: _tabController,
                indicatorColor: Colors.amber,
                labelColor: Colors.amberAccent,
                unselectedLabelColor: Colors.white60,
                tabs: [
                  Tab(
                    icon: const Icon(Icons.people_alt_rounded, size: 18),
                    text: _t('العملاء', 'Customers'),
                  ),
                  Tab(
                    icon: const Icon(Icons.local_shipping_rounded, size: 18),
                    text: _t('الموردون', 'Suppliers'),
                  ),
                ],
              ),
            ),
            floatingActionButton: canAddCurrent
                ? FloatingActionButton.extended(
                    backgroundColor: Colors.amber.shade700,
                    foregroundColor: Colors.black,
                    onPressed: () => _openEditor(forcedType: _currentType),
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    label: Text(
                      _currentType == 'customer'
                          ? _t('إضافة عميل', 'Add Customer')
                          : _t('إضافة مورد', 'Add Supplier'),
                    ),
                  )
                : null,
            body: Column(
              children: [
                // شريط البحث والفلتر
                Container(
                  padding: const EdgeInsets.all(12),
                  color: const Color(0xFF18222C),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          style: const TextStyle(color: Colors.white),
                          onChanged: (v) => setState(() => _searchText = v),
                          decoration: InputDecoration(
                            hintText: _t(
                              'ابحث بالاسم (عربي/إنجليزي) أو رقم الهاتف...',
                              'Search by name or phone...',
                            ),
                            hintStyle: const TextStyle(
                              color: Colors.white54,
                              fontSize: 13,
                            ),
                            prefixIcon:
                                const Icon(Icons.search, color: Colors.amber),
                            suffixIcon: _searchText.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.clear,
                                        color: Colors.white54),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _searchText = '');
                                    },
                                  ),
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
                      FilterChip(
                        selected: _onlyWithBalance,
                        selectedColor: Colors.amber.shade900,
                        backgroundColor: const Color(0xFF101820),
                        label: Text(
                          _t('رصيد قائم', 'With Balance'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                        onSelected: (v) =>
                            setState(() => _onlyWithBalance = v),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildTabContent('customer'),
                      _buildTabContent('supplier'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PartnerEditorDialog extends StatefulWidget {
  final String tenantId;
  final String partnerType;
  final bool canEditBalance;
  final Map<String, dynamic>? existing;
  final Future<void> Function(Map<String, dynamic> row) onSave;

  const _PartnerEditorDialog({
    required this.tenantId,
    required this.partnerType,
    required this.canEditBalance,
    required this.onSave,
    this.existing,
  });

  @override
  State<_PartnerEditorDialog> createState() => _PartnerEditorDialogState();
}

class _PartnerEditorDialogState extends State<_PartnerEditorDialog> {
  final _lc = LocaleController.instance;
  late final TextEditingController _nameArCtrl;
  late final TextEditingController _nameEnCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _balanceCtrl;

  bool _saving = false;
  String? _error;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameArCtrl = TextEditingController(text: e?['name_ar'] as String? ?? '');
    _nameEnCtrl = TextEditingController(text: e?['name_en'] as String? ?? '');
    _phoneCtrl = TextEditingController(text: e?['phone'] as String? ?? '');
    _balanceCtrl = TextEditingController(
      text: ((e?['balance'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _nameArCtrl.dispose();
    _nameEnCtrl.dispose();
    _phoneCtrl.dispose();
    _balanceCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final nameAr = _nameArCtrl.text.trim();
    if (nameAr.isEmpty) {
      setState(() => _error = _t(
            'يرجى إدخال الاسم العربي',
            'Please enter the Arabic name',
          ));
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final bal = double.tryParse(
          _balanceCtrl.text.trim().replaceAll(',', '.'),
        ) ??
        0.0;

    final row = {
      'id': widget.existing?['id'] as String? ??
          LocalDatabase.instance.generateUuidV4(),
      'tenant_id': widget.tenantId,
      'partner_type': widget.partnerType,
      'name_ar': nameAr,
      'name_en': _nameEnCtrl.text.trim().isEmpty
          ? null
          : _nameEnCtrl.text.trim(),
      'phone': _phoneCtrl.text.trim().isEmpty ? null : _phoneCtrl.text.trim(),
      'balance': widget.canEditBalance
          ? double.parse(bal.toStringAsFixed(2))
          : ((widget.existing?['balance'] as num?)?.toDouble() ?? 0.0),
    };

    try {
      await widget.onSave(row);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCustomer = widget.partnerType == 'customer';
    return Directionality(
      textDirection: _lc.direction,
      child: AlertDialog(
        backgroundColor: const Color(0xFF18222C),
        title: Text(
          widget.existing == null
              ? (isCustomer
                  ? _t('إضافة عميل جديد', 'New Customer')
                  : _t('إضافة مورد جديد', 'New Supplier'))
              : (isCustomer
                  ? _t('تعديل بيانات العميل', 'Edit Customer')
                  : _t('تعديل بيانات المورد', 'Edit Supplier')),
          style: const TextStyle(color: Colors.white),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: _nameArCtrl,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: _t('الاسم (عربي) *', 'Name (AR) *'),
                    labelStyle: const TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nameEnCtrl,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: _t('الاسم (إنجليزي)', 'Name (EN)'),
                    labelStyle: const TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: _t('رقم الهاتف', 'Phone'),
                    labelStyle: const TextStyle(color: Colors.white70),
                  ),
                ),
                if (widget.canEditBalance) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _balanceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    style: const TextStyle(color: Colors.amberAccent),
                    decoration: InputDecoration(
                      labelText: widget.existing == null
                          ? _t('الرصيد الافتتاحي', 'Opening Balance')
                          : _t('الرصيد الحالي', 'Current Balance'),
                      labelStyle: const TextStyle(color: Colors.white70),
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!,
                      style: const TextStyle(color: Colors.redAccent)),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: Text(_t('إلغاء', 'Cancel'),
                style: const TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.amber.shade700,
              foregroundColor: Colors.black,
            ),
            onPressed: _saving ? null : _submit,
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.black,
                    ),
                  )
                : Text(_t('حفظ', 'Save')),
          ),
        ],
      ),
    );
  }
}

class _SettleBalanceDialog extends StatefulWidget {
  final Map<String, dynamic> partner;
  final Future<void> Function(double newBalance) onApply;

  const _SettleBalanceDialog({
    required this.partner,
    required this.onApply,
  });

  @override
  State<_SettleBalanceDialog> createState() => _SettleBalanceDialogState();
}

class _SettleBalanceDialogState extends State<_SettleBalanceDialog> {
  final _lc = LocaleController.instance;
  final _amountCtrl = TextEditingController();
  bool _decrease = true; // تخفيض الرصيد عند القبض من العميل أو الدفع للمورد
  bool _saving = false;
  String? _error;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final amount = double.tryParse(
          _amountCtrl.text.trim().replaceAll(',', '.'),
        ) ??
        0.0;
    if (amount <= 0) {
      setState(() => _error = _t(
            'أدخل مبلغاً أكبر من صفر',
            'Enter an amount greater than zero',
          ));
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final current = (widget.partner['balance'] as num?)?.toDouble() ?? 0.0;
    final next = double.parse(
      (_decrease ? (current - amount) : (current + amount)).toStringAsFixed(2),
    );

    try {
      await widget.onApply(next);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCustomer = widget.partner['partner_type'] == 'customer';
    final current = (widget.partner['balance'] as num?)?.toDouble() ?? 0.0;
    final displayName = _lc.pick(
      widget.partner['name_ar'] as String?,
      widget.partner['name_en'] as String?,
    );

    return Directionality(
      textDirection: _lc.direction,
      child: AlertDialog(
        backgroundColor: const Color(0xFF18222C),
        title: Text(
          _t('تسوية رصيد: $displayName', 'Settle Balance: $displayName'),
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _t(
                'الرصيد الحالي: ${current.toStringAsFixed(2)}',
                'Current Balance: ${current.toStringAsFixed(2)}',
              ),
              style: const TextStyle(color: Colors.amberAccent, fontSize: 14),
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: true,
                  label: Text(
                    isCustomer
                        ? _t('قبض (تخفيض)', 'Receive (-)')
                        : _t('دفع (تخفيض)', 'Pay (-)'),
                  ),
                ),
                ButtonSegment(
                  value: false,
                  label: Text(_t('إضافة (+)', 'Add (+)')),
                ),
              ],
              selected: {_decrease},
              onSelectionChanged: (s) => setState(() => _decrease = s.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amountCtrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: _t('المبلغ', 'Amount'),
                labelStyle: const TextStyle(color: Colors.white70),
                errorText: _error,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _t(
                'ملاحظة: يحدّث الرصيد مباشرة إلى حين إضافة جدول سندات القبض والصرف المستقل.',
                'Note: Updates partner balance directly until dedicated vouchers table is added.',
              ),
              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: Text(_t('إلغاء', 'Cancel'),
                style: const TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _apply,
            child: Text(_t('تطبيق', 'Apply')),
          ),
        ],
      ),
    );
  }
}

class _PartnerInvoicesSheet extends StatefulWidget {
  final String tenantId;
  final Map<String, dynamic> partner;

  const _PartnerInvoicesSheet({
    required this.tenantId,
    required this.partner,
  });

  @override
  State<_PartnerInvoicesSheet> createState() => _PartnerInvoicesSheetState();
}

class _PartnerInvoicesSheetState extends State<_PartnerInvoicesSheet> {
  final _lc = LocaleController.instance;
  List> _invoices = [];
  bool _loading = true;

  String _t(String ar, String en) => _lc.isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _loadInvoices();
  }

  Future<void> _loadInvoices() async {
    final db = await LocalDatabase.instance.database;
    final rows = await db.rawQuery(
      '''
      SELECT inv.*,
             b.name_ar AS branch_name_ar,
             b.name_en AS branch_name_en
      FROM invoices inv
      LEFT JOIN branches b ON b.id = inv.branch_id
      WHERE inv.tenant_id = ? AND inv.partner_id = ?
      ORDER BY inv.invoice_date DESC
      LIMIT 100
      ''',
      [widget.tenantId, widget.partner['id']],
    );
    if (!mounted) return;
    setState(() {
      _invoices = List>.from(rows);
      _loading = false;
    });
  }

  Future<void> _showInvoiceLines(String invoiceId) async {
    final db = await LocalDatabase.instance.database;
    final lines = await db.rawQuery(
      '''
      SELECT ii.*, i.name_ar AS item_name_ar, i.name_en AS item_name_en
      FROM invoice_items ii
      LEFT JOIN items i ON i.id = ii.item_id
      WHERE ii.invoice_id = ?
      ''',
      [invoiceId],
    );
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: _lc.direction,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            _t('تفاصيل أصناف الفاتورة', 'Invoice Items'),
            style: const TextStyle(color: Colors.amberAccent, fontSize: 16),
          ),
          content: SizedBox(
            width: 420,
            child: lines.isEmpty
                ? Text(_t('لا توجد أصناف', 'No items'),
                    style: const TextStyle(color: Colors.white54))
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: lines.length,
                    separatorBuilder: (_, __) =>
                        const Divider(color: Colors.white12),
                    itemBuilder: (_, idx) {
                      final l = lines[idx];
                      final qty = (l['qty'] as num?)?.toDouble() ?? 0;
                      final unit = (l['unit_price'] as num?)?.toDouble() ?? 0;
                      final total = (l['line_total'] as num?)?.toDouble() ?? 0;
                      return Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _lc.pick(
                                    l['item_name_ar'] as String?,
                                    l['item_name_en'] as String?,
                                  ),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '${unit.toStringAsFixed(2)} × ${qty.toStringAsFixed(qty % 1 == 0 ? 0 : 2)}',
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            total.toStringAsFixed(2),
                            style: const TextStyle(
                              color: Colors.amberAccent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(_t('إغلاق', 'Close'),
                  style: const TextStyle(color: Colors.cyanAccent)),
            ),
          ],
        ),
      ),
    );
  }

  String _typeLabel(String type) {
    switch (type) {
      case 'sale':
        return _t('مبيعات', 'Sale');
      case 'purchase':
        return _t('مشتريات', 'Purchase');
      case 'stock_in':
        return _t('توريد مخزني', 'Stock In');
      case 'stock_out':
        return _t('صرف مخزني', 'Stock Out');
      default:
        return type;
    }
  }

  String _payLabel(String method) {
    switch (method) {
      case 'credit':
        return _t('آجل', 'Credit');
      case 'visa':
        return _t('فيزا', 'Visa');
      case 'mastercard':
        return _t('ماستركارد', 'Mastercard');
      default:
        return _t('كاش', 'Cash');
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = _lc.pick(
      widget.partner['name_ar'] as String?,
      widget.partner['name_en'] as String?,
    );

    return Directionality(
      textDirection: _lc.direction,
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (_, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _t('فواتير: $name', 'Invoices: $name'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white60),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: Colors.amber),
                    )
                  : _invoices.isEmpty
                      ? Center(
                          child: Text(
                            _t(
                              'لا توجد فواتير مرتبطة بهذا الحساب بعد',
                              'No invoices linked to this account yet',
                            ),
                            style: const TextStyle(color: Colors.white54),
                          ),
                        )
                      : ListView.builder(
                          controller: scrollCtrl,
                          padding: const EdgeInsets.all(12),
                          itemCount: _invoices.length,
                          itemBuilder: (_, idx) {
                            final inv = _invoices[idx];
                            final dateRaw = inv['invoice_date'] as String? ?? '';
                            final dateLabel = dateRaw.length >= 16
                                ? dateRaw.substring(0, 16).replaceFirst('T', ' ')
                                : dateRaw;
                            final total =
                                (inv['total_amount'] as num?)?.toDouble() ?? 0;
                            final branchName = _lc.pick(
                              inv['branch_name_ar'] as String?,
                              inv['branch_name_en'] as String?,
                            );

                            return Card(
                              color: const Color(0xFF101820),
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                onTap: () =>
                                    _showInvoiceLines(inv['id'] as String),
                                leading: const Icon(
                                  Icons.receipt_long_rounded,
                                  color: Colors.cyanAccent,
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${_typeLabel(inv['invoice_type'] as String? ?? '')} • ${_payLabel(inv['payment_method'] as String? ?? 'cash')}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      total.toStringAsFixed(2),
                                      style: const TextStyle(
                                        color: Colors.amberAccent,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Text(
                                  [
                                    dateLabel,
                                    if (branchName.isNotEmpty) branchName,
                                  ].join(' | '),
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12,
                                  ),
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
