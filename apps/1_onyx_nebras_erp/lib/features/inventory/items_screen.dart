import 'dart:math';
import 'package:flutter/material.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';
import '../shell/shell_models.dart';

class ItemsScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;

  /// يحدد التبويب الابتدائي: false = الأصناف، true = المجموعات
  final bool startOnGroupsTab;

  /// وضع الاستعلام فقط للكاشير (بحث عن السعر والكمية دون تعديل أو حذف)
  final bool inquiryOnly;

  const ItemsScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
    this.startOnGroupsTab = false,
    this.inquiryOnly = false,
  });

  @override
  State<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends State<ItemsScreen>
    with SingleTickerProviderStateMixin {
  final _localDb = LocalDatabase.instance;
  final _searchController = TextEditingController();
  late final TabController _tabController;

  List> _items = [];
  List> _groups = [];
  List<String> _subDepartments = [];

  String? _selectedGroupFilter;
  String? _selectedSubDeptFilter;
  bool _onlyLowStock = false;
  bool _isLoading = true;
  String _searchQuery = '';

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';
  bool get _canEdit => widget.staffSession.isManager && !widget.inquiryOnly;
  bool get _canSeeCost => widget.staffSession.canViewReports;

  @override
  void initState() {
    super.initState();
    _subDepartments = extractSubDepartments(widget.activationRecord);
    _tabController = TabController(
      length: _canEdit ? 2 : 1,
      vsync: this,
      initialIndex: (_canEdit && widget.startOnGroupsTab) ? 1 : 0,
    );
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final db = await _localDb.database;

      final groups = await db.query(
        'item_groups',
        where: 'tenant_id = ?',
        whereArgs: [_tenantId],
        orderBy: 'name_ar ASC',
      );

      final items = await db.rawQuery(
        '''
        SELECT i.*, g.name_ar AS group_name
        FROM items i
        LEFT JOIN item_groups g ON g.id = i.group_id
        WHERE i.tenant_id = ?
        ORDER BY i.updated_at DESC
        ''',
        [_tenantId],
      );

      if (!mounted) return;
      setState(() {
        _groups = List>.from(groups);
        _items = List>.from(items);
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showMsg('خطأ في قراءة المخزون: $e', isError: true);
    }
  }

  List> get _filteredItems {
    final q = _searchQuery.trim().toLowerCase();
    return _items.where((item) {
      if (_selectedGroupFilter != null &&
          item['group_id'] != _selectedGroupFilter) {
        return false;
      }
      if (_selectedSubDeptFilter != null &&
          item['sub_department'] != _selectedSubDeptFilter) {
        return false;
      }
      if (_onlyLowStock) {
        final qty = (item['current_qty'] as num?)?.toDouble() ?? 0;
        final reorder = (item['reorder_level'] as num?)?.toDouble() ?? 5;
        if (qty > reorder) return false;
      }
      if (q.isEmpty) return true;
      final name = (item['name_ar'] as String? ?? '').toLowerCase();
      final barcode = (item['barcode'] as String? ?? '').toLowerCase();
      final sub = (item['sub_department'] as String? ?? '').toLowerCase();
      return name.contains(q) || barcode.contains(q) || sub.contains(q);
    }).toList();
  }

  String _generateBarcode() {
    final rnd = Random();
    final millis = DateTime.now().millisecondsSinceEpoch.toString();
    final tail = millis.substring(millis.length - 8);
    final rand = (1000 + rnd.nextInt(9000)).toString();
    return '2$tail$rand';
  }

  Future<void> _openItemDialog({Map<String, dynamic>? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ItemEditorDialog(
        tenantId: _tenantId,
        groups: _groups,
        subDepartments: _subDepartments,
        existing: existing,
        generateBarcode: _generateBarcode,
        onSave: (row) async {
          await _localDb.upsertLocalAndQueue(tableName: 'items', row: row);
          await widget.syncEngine.refreshPendingCount();
          widget.syncEngine.syncNow();
        },
      ),
    );
    if (saved == true) {
      await _loadData();
      _showMsg(existing == null ? 'تمت إضافة الصنف وحفظه محلياً' : 'تم تحديث الصنف');
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> item) async {
    final confirmed = await _confirmDelete(
      'حذف الصنف',
      'هل تريد حذف الصنف "${item['name_ar']}" نهائياً؟',
    );
    if (!confirmed) return;

    try {
      final db = await _localDb.database;
      final id = item['id'] as String;
      await db.transaction((txn) async {
        await txn.delete('items', where: 'id = ?', whereArgs: [id]);
        await _localDb.enqueueSync(
          executor: txn,
          tableName: 'items',
          recordId: id,
          operation: 'delete',
        );
      });
      await widget.syncEngine.refreshPendingCount();
      widget.syncEngine.syncNow();
      await _loadData();
      _showMsg('تم حذف الصنف');
    } catch (_) {
      _showMsg(
        'لا يمكن حذف هذا الصنف لوجود فواتير مرتبطة به',
        isError: true,
      );
    }
  }

  Future<void> _openGroupDialog({Map<String, dynamic>? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _GroupEditorDialog(
        tenantId: _tenantId,
        existing: existing,
        onSave: (row) async {
          await _localDb.upsertLocalAndQueue(
            tableName: 'item_groups',
            row: row,
          );
          await widget.syncEngine.refreshPendingCount();
          widget.syncEngine.syncNow();
        },
      ),
    );
    if (saved == true) {
      await _loadData();
      _showMsg(existing == null ? 'تمت إضافة المجموعة' : 'تم تعديل اسم المجموعة');
    }
  }

  Future<void> _deleteGroup(Map<String, dynamic> group) async {
    final confirmed = await _confirmDelete(
      'حذف المجموعة',
      'سيتم فك ارتباط الأصناف التابعة لمجموعة "${group['name_ar']}" وحذفها. متابعة؟',
    );
    if (!confirmed) return;

    try {
      final db = await _localDb.database;
      final groupId = group['id'] as String;
      final nowIso = DateTime.now().toUtc().toIso8601String();

      await db.transaction((txn) async {
        final affected = await txn.query(
          'items',
          where: 'group_id = ?',
          whereArgs: [groupId],
        );

        await txn.rawUpdate(
          'UPDATE items SET group_id = NULL, updated_at = ? WHERE group_id = ?',
          [nowIso, groupId],
        );

        for (final item in affected) {
          final updated = Map<String, dynamic>.from(item)
            ..['group_id'] = null
            ..['updated_at'] = nowIso;
          await _localDb.enqueueSync(
            executor: txn,
            tableName: 'items',
            recordId: item['id'] as String,
            operation: 'upsert',
            payload: updated,
          );
        }

        await txn.delete('item_groups', where: 'id = ?', whereArgs: [groupId]);
        await _localDb.enqueueSync(
          executor: txn,
          tableName: 'item_groups',
          recordId: groupId,
          operation: 'delete',
        );
      });

      if (_selectedGroupFilter == groupId) _selectedGroupFilter = null;
      await widget.syncEngine.refreshPendingCount();
      widget.syncEngine.syncNow();
      await _loadData();
      _showMsg('تم حذف المجموعة بنجاح');
    } catch (e) {
      _showMsg('تعذر حذف المجموعة: $e', isError: true);
    }
  }

  Future<bool> _confirmDelete(String title, String body) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(title, style: const TextStyle(color: Colors.white)),
          content: Text(body, style: const TextStyle(color: Colors.white70)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء',
                  style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    return res == true;
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg, textDirection: TextDirection.rtl),
          backgroundColor:
              isError ? Colors.red.shade700 : Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Widget _buildItemsTab() {
    final filtered = _filteredItems;
    final todayStr = DateTime.now().toIso8601String().substring(0, 10);

    return Column(
      children: [
        // شريط البحث والفلاتر
        Container(
          padding: const EdgeInsets.all(12),
          color: const Color(0xFF18222C),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      style: const TextStyle(color: Colors.white),
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        hintText: 'ابحث باسم الصنف أو الباركود أو القسم...',
                        hintStyle: const TextStyle(color: Colors.white54),
                        prefixIcon:
                            const Icon(Icons.search, color: Colors.amber),
                        suffixIcon: _searchQuery.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.clear,
                                    color: Colors.white54),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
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
                  IconButton(
                    tooltip: 'تحديث القائمة',
                    onPressed: _loadData,
                    icon: const Icon(Icons.refresh, color: Colors.cyanAccent),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // فلتر حد الطلب
                    FilterChip(
                      selected: _onlyLowStock,
                      selectedColor: Colors.red.shade900,
                      backgroundColor: const Color(0xFF101820),
                      label: const Text(
                        'واصل حد الطلب',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                      onSelected: (v) => setState(() => _onlyLowStock = v),
                    ),
                    const SizedBox(width: 8),
                    // فلتر المجموعة
                    DropdownButton<String?>(
                      value: _selectedGroupFilter,
                      dropdownColor: const Color(0xFF18222C),
                      underline: const SizedBox.shrink(),
                      hint: const Text('كل المجموعات',
                          style:
                              TextStyle(color: Colors.white70, fontSize: 12.5)),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('كل المجموعات',
                              style: TextStyle(color: Colors.white)),
                        ),
                        ..._groups.map(
                          (g) => DropdownMenuItem<String?>(
                            value: g['id'] as String,
                            child: Text(
                              g['name_ar'] as String? ?? '',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) =>
                          setState(() => _selectedGroupFilter = v),
                    ),
                    const SizedBox(width: 12),
                    // فلتر القسم الفرعي للقطاع
                    DropdownButton<String?>(
                      value: _selectedSubDeptFilter,
                      dropdownColor: const Color(0xFF18222C),
                      underline: const SizedBox.shrink(),
                      hint: const Text('كل الأقسام',
                          style:
                              TextStyle(color: Colors.white70, fontSize: 12.5)),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('كل الأقسام',
                              style: TextStyle(color: Colors.white)),
                        ),
                        ..._subDepartments.map(
                          (s) => DropdownMenuItem<String?>(
                            value: s,
                            child: Text(s,
                                style: const TextStyle(color: Colors.white)),
                          ),
                        ),
                      ],
                      onChanged: (v) =>
                          setState(() => _selectedSubDeptFilter = v),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // قائمة الأصناف
        Expanded(
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(color: Colors.amber),
                )
              : filtered.isEmpty
                  ? Center(
                      child: Text(
                        _items.isEmpty
                            ? 'لا توجد أصناف مسجلة بعد — اضغط زر "إضافة صنف"'
                            : 'لا توجد أصناف مطابقة للبحث أو الفلتر',
                        style: const TextStyle(color: Colors.white54),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 84),
                      itemCount: filtered.length,
                      itemBuilder: (_, index) {
                        final item = filtered[index];
                        final qty =
                            (item['current_qty'] as num?)?.toDouble() ?? 0;
                        final reorder =
                            (item['reorder_level'] as num?)?.toDouble() ?? 5;
                        final salePrice =
                            (item['sale_price'] as num?)?.toDouble() ?? 0;
                        final costPrice =
                            (item['cost_price'] as num?)?.toDouble() ?? 0;
                        final expiry = item['expiry_date'] as String?;
                        final isLow = qty <= reorder;
                        final isExpired =
                            expiry != null && expiry.compareTo(todayStr) < 0;

                        return Card(
                          color: const Color(0xFF18222C),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: isExpired
                                  ? Colors.redAccent
                                  : (isLow
                                      ? Colors.orangeAccent.withValues(alpha: 0.6)
                                      : Colors.white10),
                            ),
                          ),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: isLow
                                  ? Colors.orange.withValues(alpha: 0.2)
                                  : Colors.teal.withValues(alpha: 0.2),
                              child: Icon(
                                Icons.inventory_2_rounded,
                                color: isLow
                                    ? Colors.orangeAccent
                                    : Colors.cyanAccent,
                              ),
                            ),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item['name_ar'] as String? ?? '',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${salePrice.toStringAsFixed(2)}',
                                  style: const TextStyle(
                                    color: Colors.amberAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 4,
                                  children: [
                                    Text(
                                      'الكمية: ${qty.toStringAsFixed(qty % 1 == 0 ? 0 : 2)}',
                                      style: TextStyle(
                                        color: isLow
                                            ? Colors.orangeAccent
                                            : Colors.tealAccent,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (_canSeeCost)
                                      Text(
                                        'التكلفة: ${costPrice.toStringAsFixed(2)}',
                                        style: const TextStyle(
                                          color: Colors.white60,
                                          fontSize: 12,
                                        ),
                                      ),
                                    if ((item['barcode'] as String?)
                                            ?.isNotEmpty ==
                                        true)
                                      Text(
                                        'باركود: ${item['barcode']}',
                                        style: const TextStyle(
                                          color: Colors.white54,
                                          fontSize: 12,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    if (item['group_name'] != null)
                                      _miniTag(
                                        item['group_name'] as String,
                                        Colors.cyanAccent,
                                      ),
                                    if ((item['sub_department'] as String?)
                                            ?.isNotEmpty ==
                                        true)
                                      _miniTag(
                                        item['sub_department'] as String,
                                        Colors.amberAccent,
                                      ),
                                    if (expiry != null && expiry.isNotEmpty)
                                      _miniTag(
                                        isExpired
                                            ? 'منتهي: $expiry'
                                            : 'الانتهاء: $expiry',
                                        isExpired
                                            ? Colors.redAccent
                                            : Colors.white60,
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            trailing: _canEdit
                                ? PopupMenuButton<String>(
                                    color: const Color(0xFF1E2B37),
                                    icon: const Icon(Icons.more_vert,
                                        color: Colors.white70),
                                    onSelected: (action) {
                                      if (action == 'edit') {
                                        _openItemDialog(existing: item);
                                      } else if (action == 'delete') {
                                        _deleteItem(item);
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'edit',
                                        child: Text('تعديل',
                                            style:
                                                TextStyle(color: Colors.white)),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text('حذف',
                                            style: TextStyle(
                                                color: Colors.redAccent)),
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

  Widget _buildGroupsTab() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.amber),
      );
    }
    if (_groups.isEmpty) {
      return const Center(
        child: Text(
          'لا توجد مجموعات بعد — اضغط زر "إضافة مجموعة"',
          style: TextStyle(color: Colors.white54),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 84),
      itemCount: _groups.length,
      itemBuilder: (_, index) {
        final group = _groups[index];
        final count =
            _items.where((i) => i['group_id'] == group['id']).length;

        return Card(
          color: const Color(0xFF18222C),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: Colors.amber.withValues(alpha: 0.16),
              child: const Icon(Icons.category_rounded, color: Colors.amber),
            ),
            title: Text(
              group['name_ar'] as String? ?? '',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Text(
              'عدد الأصناف: $count',
              style: const TextStyle(color: Colors.white60, fontSize: 12),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'تعديل الاسم',
                  icon: const Icon(Icons.edit, color: Colors.cyanAccent),
                  onPressed: () => _openGroupDialog(existing: group),
                ),
                IconButton(
                  tooltip: 'حذف المجموعة',
                  icon: const Icon(Icons.delete_outline,
                      color: Colors.redAccent),
                  onPressed: () => _deleteGroup(group),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _miniTag(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: TextStyle(color: color, fontSize: 11)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF101820),
        appBar: AppBar(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            widget.inquiryOnly
                ? 'استعلام السعر والكمية'
                : 'الأصناف ومجموعات المخزون',
            style: const TextStyle(fontSize: 16),
          ),
          bottom: _canEdit
              ? TabBar(
                  controller: _tabController,
                  indicatorColor: Colors.amber,
                  labelColor: Colors.amberAccent,
                  unselectedLabelColor: Colors.white60,
                  onTap: (_) => setState(() {}),
                  tabs: const [
                    Tab(
                      icon: Icon(Icons.inventory_2_rounded, size: 18),
                      text: 'بطاقات الأصناف',
                    ),
                    Tab(
                      icon: Icon(Icons.category_rounded, size: 18),
                      text: 'مجموعات الأصناف',
                    ),
                  ],
                )
              : null,
        ),
        floatingActionButton: !_canEdit
            ? null
            : FloatingActionButton.extended(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.black,
                onPressed: () {
                  if (_tabController.index == 1) {
                    _openGroupDialog();
                  } else {
                    _openItemDialog();
                  }
                },
                icon: const Icon(Icons.add),
                label: Text(
                  _tabController.index == 1 ? 'إضافة مجموعة' : 'إضافة صنف',
                ),
              ),
        body: _canEdit
            ? TabBarView(
                controller: _tabController,
                children: [_buildItemsTab(), _buildGroupsTab()],
              )
            : _buildItemsTab(),
      ),
    );
  }
}

class _GroupEditorDialog extends StatefulWidget {
  final String tenantId;
  final Map<String, dynamic>? existing;
  final Future<void> Function(Map<String, dynamic> row) onSave;

  const _GroupEditorDialog({
    required this.tenantId,
    required this.onSave,
    this.existing,
  });

  @override
  State<_GroupEditorDialog> createState() => _GroupEditorDialogState();
}

class _GroupEditorDialogState extends State<_GroupEditorDialog> {
  late final TextEditingController _nameCtrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
      text: widget.existing?['name_ar'] as String? ?? '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'يرجى إدخال اسم المجموعة');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final row = {
      'id': widget.existing?['id'] as String? ??
          LocalDatabase.instance.generateUuidV4(),
      'tenant_id': widget.tenantId,
      'name_ar': name,
    };

    try {
      await widget.onSave(row);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        backgroundColor: const Color(0xFF18222C),
        title: Text(
          widget.existing == null ? 'إضافة مجموعة جديدة' : 'تعديل المجموعة',
          style: const TextStyle(color: Colors.white),
        ),
        content: TextField(
          controller: _nameCtrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            labelText: 'اسم المجموعة',
            labelStyle: const TextStyle(color: Colors.white70),
            errorText: _error,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: const Text('إلغاء', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.amber.shade700,
              foregroundColor: Colors.black,
            ),
            onPressed: _saving ? null : _submit,
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }
}

class _ItemEditorDialog extends StatefulWidget {
  final String tenantId;
  final List> groups;
  final List<String> subDepartments;
  final Map<String, dynamic>? existing;
  final String Function() generateBarcode;
  final Future<void> Function(Map<String, dynamic> row) onSave;

  const _ItemEditorDialog({
    required this.tenantId,
    required this.groups,
    required this.subDepartments,
    required this.generateBarcode,
    required this.onSave,
    this.existing,
  });

  @override
  State<_ItemEditorDialog> createState() => _ItemEditorDialogState();
}

class _ItemEditorDialogState extends State<_ItemEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _barcodeCtrl;
  late final TextEditingController _costCtrl;
  late final TextEditingController _saleCtrl;
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _reorderCtrl;
  late final TextEditingController _expiryCtrl;

  String? _selectedGroupId;
  String? _selectedSubDept;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?['name_ar'] as String? ?? '');
    _barcodeCtrl = TextEditingController(text: e?['barcode'] as String? ?? '');
    _costCtrl = TextEditingController(
      text: ((e?['cost_price'] as num?)?.toDouble() ?? 0).toString(),
    );
    _saleCtrl = TextEditingController(
      text: ((e?['sale_price'] as num?)?.toDouble() ?? 0).toString(),
    );
    _qtyCtrl = TextEditingController(
      text: ((e?['current_qty'] as num?)?.toDouble() ?? 0).toString(),
    );
    _reorderCtrl = TextEditingController(
      text: ((e?['reorder_level'] as num?)?.toDouble() ?? 5).toString(),
    );
    _expiryCtrl =
        TextEditingController(text: e?['expiry_date'] as String? ?? '');

    _selectedGroupId = e?['group_id'] as String?;
    final rawSub = e?['sub_department'] as String?;
    _selectedSubDept = (rawSub != null && widget.subDepartments.contains(rawSub))
        ? rawSub
        : (widget.subDepartments.isNotEmpty
            ? widget.subDepartments.first
            : null);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _barcodeCtrl.dispose();
    _costCtrl.dispose();
    _saleCtrl.dispose();
    _qtyCtrl.dispose();
    _reorderCtrl.dispose();
    _expiryCtrl.dispose();
    super.dispose();
  }

  double _parseNum(String raw) =>
      double.tryParse(raw.trim().replaceAll(',', '.')) ?? 0;

  Future<void> _pickExpiryDate() async {
    final initial = DateTime.tryParse(_expiryCtrl.text.trim()) ??
        DateTime.now().add(const Duration(days: 180));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2040),
    );
    if (picked != null) {
      final y = picked.year.toString().padLeft(4, '0');
      final m = picked.month.toString().padLeft(2, '0');
      final d = picked.day.toString().padLeft(2, '0');
      _expiryCtrl.text = '$y-$m-$d';
    }
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'يرجى إدخال اسم الصنف');
      return;
    }

    final expiryRaw = _expiryCtrl.text.trim();
    if (expiryRaw.isNotEmpty &&
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(expiryRaw)) {
      setState(() => _error = 'تاريخ الانتهاء يجب أن يكون بصيغة YYYY-MM-DD');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final row = {
      'id': widget.existing?['id'] as String? ??
          LocalDatabase.instance.generateUuidV4(),
      'tenant_id': widget.tenantId,
      'group_id': _selectedGroupId,
      'sub_department': _selectedSubDept,
      'barcode': _barcodeCtrl.text.trim().isEmpty
          ? null
          : _barcodeCtrl.text.trim(),
      'name_ar': name,
      'cost_price': _parseNum(_costCtrl.text),
      'sale_price': _parseNum(_saleCtrl.text),
      'current_qty': _parseNum(_qtyCtrl.text),
      'reorder_level': _parseNum(_reorderCtrl.text),
      'expiry_date': expiryRaw.isEmpty ? null : expiryRaw,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };

    try {
      await widget.onSave(row);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        backgroundColor: const Color(0xFF18222C),
        title: Text(
          widget.existing == null ? 'بطاقة صنف جديد' : 'تعديل بطاقة الصنف',
          style: const TextStyle(color: Colors.white),
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: _nameCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'اسم الصنف *',
                    labelStyle: TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _barcodeCtrl,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.cyanAccent),
                  decoration: InputDecoration(
                    labelText: 'الباركود (اختياري)',
                    labelStyle: const TextStyle(color: Colors.white70),
                    suffixIcon: IconButton(
                      tooltip: 'توليد باركود تلقائي',
                      icon: const Icon(Icons.qr_code_2_rounded,
                          color: Colors.amber),
                      onPressed: () {
                        _barcodeCtrl.text = widget.generateBarcode();
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String?>(
                  value: _selectedGroupId,
                  dropdownColor: const Color(0xFF18222C),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'المجموعة',
                    labelStyle: TextStyle(color: Colors.white70),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('بدون مجموعة'),
                    ),
                    ...widget.groups.map(
                      (g) => DropdownMenuItem<String?>(
                        value: g['id'] as String,
                        child: Text(g['name_ar'] as String? ?? ''),
                      ),
                    ),
                  ],
                  onChanged: (v) => setState(() => _selectedGroupId = v),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String?>(
                  value: _selectedSubDept,
                  dropdownColor: const Color(0xFF18222C),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'القسم الفرعي (حسب القطاع)',
                    labelStyle: TextStyle(color: Colors.white70),
                  ),
                  items: widget.subDepartments
                      .map(
                        (s) => DropdownMenuItem<String?>(
                          value: s,
                          child: Text(s),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _selectedSubDept = v),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _costCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'سعر التكلفة',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _saleCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        style: const TextStyle(color: Colors.amberAccent),
                        decoration: const InputDecoration(
                          labelText: 'سعر البيع',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'الرصيد الافتتاحي / الكمية',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _reorderCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'حد الطلب',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _expiryCtrl,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'تاريخ الانتهاء (YYYY-MM-DD)',
                    labelStyle: const TextStyle(color: Colors.white70),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.calendar_today,
                          color: Colors.cyanAccent, size: 18),
                      onPressed: _pickExpiryDate,
                    ),
                  ),
                ),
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
            child: const Text('إلغاء', style: TextStyle(color: Colors.white54)),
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
                : const Text('حفظ ومزامنة'),
          ),
        ],
      ),
    );
  }
}
