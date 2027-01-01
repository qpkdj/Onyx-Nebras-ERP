import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';

typedef _JsonMap = Map<String, dynamic>;
typedef _JsonList = List<_JsonMap>;

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

double _toDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  return double.tryParse('$value'.trim()) ?? 0.0;
}

int _toInt(dynamic value) {
  if (value == null) return 0;
  if (value is num) return value.toInt();
  return int.tryParse('$value'.trim()) ?? _toDouble(value).toInt();
}

double _parseDoubleInput(String raw) {
  var s = raw.trim();
  const arabic = '٠١٢٣٤٥٦٧٨٩';
  const persian = '۰۱۲۳۴۵۶۷۸۹';
  for (int i = 0; i < 10; i++) {
    s = s.replaceAll(arabic[i], '$i').replaceAll(persian[i], '$i');
  }
  s = s.replaceAll(',', '').replaceAll('٫', '.').replaceAll('٬', '');
  return double.tryParse(s) ?? 0.0;
}

String _cleanError(Object error) {
  final text = '$error'.trim();
  if (text.startsWith('Bad state: ')) return text.substring(11).trim();
  if (text.startsWith('Exception: ')) return text.substring(11).trim();
  return text;
}

String _formatDateTimeNow() {
  final now = DateTime.now();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  final h = now.hour.toString().padLeft(2, '0');
  final min = now.minute.toString().padLeft(2, '0');
  return '${now.year}-$m-$d $h:$min';
}

String _formatMoney(
  double value, {
  String symbol = 'ر.ي',
  int decimals = 0,
}) {
  final neg = value < 0;
  final fixed = value.abs().toStringAsFixed(decimals.clamp(0, 4));
  final parts = fixed.split('.');
  final intPart = parts[0];
  final buf = StringBuffer();
  for (int i = 0; i < intPart.length; i++) {
    final remaining = intPart.length - i;
    buf.write(intPart[i]);
    if (remaining > 1 && (remaining - 1) % 3 == 0) {
      buf.write(',');
    }
  }
  final formatted =
      parts.length > 1 ? '${buf.toString()}.${parts[1]}' : buf.toString();
  final sign = neg ? '-' : '';
  return symbol.trim().isEmpty ? '$sign$formatted' : '$sign$formatted $symbol';
}

bool _isActiveFlag(dynamic value) {
  return value == null || value == true || '$value' == '1';
}

class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  /// نافذة إضافة/تعديل مورد سريع (تُستدعى من purchases_screen.dart أو من هذه الشاشة)
  /// تُرجع بيانات المورد المحفوظة من جدول suppliers أو null عند الإلغاء.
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

  /// فتح كشف حساب المورد مباشرة من أي شاشة أخرى عند الحاجة.
  static Future<void> openStatementDialog(
    BuildContext context,
    _JsonMap supplier, {
    String currencySymbol = 'ر.ي',
    int currencyDecimals = 0,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => _SupplierStatementDialog(
        supplier: supplier,
        currencySymbol: currencySymbol,
        currencyDecimals: currencyDecimals,
      ),
    );
  }

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  bool _syncing = false;
  String _query = '';
  String _filter = 'الكل';

  String _currencyCode = DbHelper.defaultCurrencyCode;
  String _currencySymbol = DbHelper.defaultCurrencySymbol;
  int _currencyDecimals = DbHelper.defaultCurrencyDecimals;

  _JsonList _suppliers = [];

  static const List<String> _filterOptions = [
    'الكل',
    'نشط',
    'له رصيد',
    'عليه رصيد',
    'معطل',
  ];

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

  Future<void> _migrateLegacyContactsIfNeeded() async {
    final done = await DbHelper.instance.getSetting(
      'migrated_contacts_suppliers_v1',
      fallback: '0',
    );
    if (done.trim() == '1') return;

    final db = await DbHelper.instance.database;
    final tableCheck = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'contacts'",
    );
    if (tableCheck.isEmpty) {
      await DbHelper.instance.saveSettingsMap({
        'migrated_contacts_suppliers_v1': '1',
      });
      return;
    }

    final legacyRows = await db.query(
      'contacts',
      where: 'type = ? OR type = ?',
      whereArgs: ['مورد', 'supplier'],
      orderBy: 'id ASC',
    );

    for (final r in legacyRows) {
      final name = '${r['name'] ?? ''}'.trim();
      if (name.isEmpty) continue;
      try {
        await DbHelper.instance.insertSupplier({
          'name': name,
          'phone': '${r['phone'] ?? ''}'.trim(),
          'address': '${r['address'] ?? ''}'.trim(),
          'opening_balance': _toDouble(r['balance']),
          'notes': '${r['notes'] ?? ''}'.trim(),
          'active': 1,
        });
      } catch (_) {
        // تجاهل المورد إذا كان موجوداً مسبقاً في جدول suppliers
      }
    }

    await DbHelper.instance.saveSettingsMap({
      'migrated_contacts_suppliers_v1': '1',
    });
  }

  Future<void> _loadSuppliers() async {
    setState(() => _loading = true);
    try {
      await _migrateLegacyContactsIfNeeded();
      final curInfo = await DbHelper.instance.getBaseCurrencyInfo();
      final rows = await DbHelper.instance.getSuppliers();
      if (!mounted) return;
      setState(() {
        _currencyCode = '${curInfo['code'] ?? DbHelper.defaultCurrencyCode}';
        _currencySymbol =
            '${curInfo['symbol'] ?? DbHelper.defaultCurrencySymbol}';
        _currencyDecimals = _toInt(curInfo['decimals']);
        _suppliers = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showMessage('تعذر تحميل الموردين: ${_cleanError(e)}', isError: true);
    }
  }

  Future<void> _syncBalances() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await DbHelper.instance.syncAllSupplierBalances();
      await _loadSuppliers();
      if (!mounted) return;
      _showMessage('تمت مزامنة أرصدة جميع الموردين مع الفواتير والسندات.');
    } catch (e) {
      if (!mounted) return;
      _showMessage('تعذرت المزامنة: ${_cleanError(e)}', isError: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _showMessage(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.dangerRed : AppTheme.primaryTeal,
        content: Text(msg),
      ),
    );
  }

  Future<void> _copyText(String value, String successMessage) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    _showMessage(successMessage);
  }

  _JsonList get _filteredSuppliers {
    final q = _query.trim().toLowerCase();
    return _suppliers.where((s) {
      final active = _isActiveFlag(s['active']);
      final balance = _toDouble(s['balance']);

      switch (_filter) {
        case 'نشط':
          if (!active) return false;
          break;
        case 'معطل':
          if (active) return false;
          break;
        case 'له رصيد':
          // للمورد: الرصيد الموجب يعني له مبلغ مستحق علينا
          if (balance <= 0.0001) return false;
          break;
        case 'عليه رصيد':
          // للمورد: الرصيد السالب يعني دفعة مقدمة/مرتجع لنا عنده
          if (balance >= -0.0001) return false;
          break;
      }

      if (q.isEmpty) return true;
      final name = '${s['name'] ?? ''}'.toLowerCase();
      final code = '${s['code'] ?? ''}'.toLowerCase();
      final phone = '${s['phone'] ?? ''}'.toLowerCase();
      final addr = '${s['address'] ?? ''}'.toLowerCase();
      return name.contains(q) ||
          code.contains(q) ||
          phone.contains(q) ||
          addr.contains(q);
    }).toList();
  }

  Future<void> _openAddOrEdit({_JsonMap? existing}) async {
    final saved = await SuppliersScreen.openQuickAddDialog(
      context,
      existing: existing,
    );
    if (saved != null) {
      await _loadSuppliers();
      if (!mounted) return;
      _showMessage(
        existing == null
            ? 'تمت إضافة المورد "${saved['name']}" بنجاح.'
            : 'تم تحديث بيانات المورد "${saved['name']}".',
      );
    }
  }

  Future<void> _openVoucher(_JsonMap supplier) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _QuickSupplierVoucherDialog(
        supplier: supplier,
        currencyCode: _currencyCode,
        currencySymbol: _currencySymbol,
        currencyDecimals: _currencyDecimals,
      ),
    );
    if (saved == true) {
      await _loadSuppliers();
      if (!mounted) return;
      _showMessage('تم تسجيل السند وتحديث رصيد المورد والحسابات.');
    }
  }

  Future<void> _toggleActive(_JsonMap supplier) async {
    final id = _toInt(supplier['id']);
    final currentActive = _isActiveFlag(supplier['active']);
    final nextActive = !currentActive;
    try {
      await DbHelper.instance.updateSupplier(id, {'active': nextActive ? 1 : 0});
      await _loadSuppliers();
      if (!mounted) return;
      _showMessage(
        nextActive
            ? 'تم تفعيل حساب "${supplier['name']}".'
            : 'تم تعطيل حساب "${supplier['name']}".',
      );
    } catch (e) {
      if (!mounted) return;
      _showMessage('تعذر تغيير الحالة: ${_cleanError(e)}', isError: true);
    }
  }

  Future<void> _deleteSupplier(_JsonMap supplier) async {
    final id = _toInt(supplier['id']);
    final name = '${supplier['name'] ?? ''}';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف مورد'),
          content: Text('هل تريد حذف المورد "$name" نهائياً؟'),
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

    try {
      await DbHelper.instance.deleteSupplier(id);
      await _loadSuppliers();
      if (!mounted) return;
      _showMessage('تم حذف المورد "$name".');
    } catch (e) {
      if (!mounted) return;
      final isActive = _isActiveFlag(supplier['active']);
      final msg = _cleanError(e);
      final deactivate = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('لا يمكن الحذف'),
            content: Text(msg),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('حسناً'),
              ),
              if (isActive)
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentGold,
                    foregroundColor: AppTheme.darkTeal,
                  ),
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('تعطيل الحساب'),
                ),
            ],
          ),
        ),
      );
      if (deactivate == true) {
        await _toggleActive(supplier);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final list = _filteredSuppliers;

    int activeCount = 0;
    double totalPayable = 0.0;
    double totalAdvance = 0.0;
    int withBalanceCount = 0;

    for (final s in _suppliers) {
      if (_isActiveFlag(s['active'])) activeCount++;
      final bal = _toDouble(s['balance']);
      if (bal > 0.0001) {
        totalPayable += bal;
        withBalanceCount++;
      } else if (bal < -0.0001) {
        totalAdvance += bal.abs();
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 760;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(isDark, isWide, titleColor, mutedColor),
            const SizedBox(height: 14),
            _buildKpiGrid(
              isDark: isDark,
              width: constraints.maxWidth,
              activeCount: activeCount,
              totalPayable: totalPayable,
              totalAdvance: totalAdvance,
              withBalanceCount: withBalanceCount,
            ),
            const SizedBox(height: 14),
            _buildSearchAndFilters(isDark, titleColor, mutedColor),
            const SizedBox(height: 14),
            if (_loading)
              Container(
                padding: const EdgeInsets.all(40),
                decoration: AppTheme.cardDecoration(dark: isDark),
                child: const Center(child: CircularProgressIndicator()),
              )
            else if (list.isEmpty)
              _buildEmptyState(isDark, titleColor, mutedColor)
            else
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: list.length,
                separatorBuilder: (ctx, idx) => const SizedBox(height: 10),
                itemBuilder: (ctx, idx) => _buildSupplierCard(
                  list[idx],
                  isDark: isDark,
                  isWide: isWide,
                  titleColor: titleColor,
                  mutedColor: mutedColor,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
  ) {
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: _syncing || _loading ? null : _syncBalances,
          icon: _syncing
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync_rounded, size: 18),
          label: const Text('مزامنة الأرصدة'),
        ),
        IconButton(
          tooltip: 'تحديث',
          onPressed: _loading ? null : _loadSuppliers,
          icon: Icon(
            Icons.refresh_rounded,
            color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
          ),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.accentGold,
            foregroundColor: AppTheme.darkTeal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          ),
          onPressed: () => _openAddOrEdit(),
          icon: const Icon(Icons.local_shipping_outlined, size: 19),
          label: const Text(
            'إضافة مورد',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );

    return Container(
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: isWide
          ? Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    gradient: AppTheme.goldGradient,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.local_shipping_rounded,
                    color: AppTheme.darkTeal,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'إدارة حسابات الموردين',
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'مرتبطة تلقائياً بفواتير المشتريات والمرتجعات وسندات الصرف والقبض وحساب 2101',
                        style: TextStyle(fontSize: 11.5, color: mutedColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                actions,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        gradient: AppTheme.goldGradient,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.local_shipping_rounded,
                        color: AppTheme.darkTeal,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'إدارة حسابات الموردين',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: titleColor,
                            ),
                          ),
                          Text(
                            'مربوطة بالمشتريات والسندات وحساب 2101',
                            style: TextStyle(fontSize: 11, color: mutedColor),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                actions,
              ],
            ),
    );
  }

  Widget _buildKpiGrid({
    required bool isDark,
    required double width,
    required int activeCount,
    required double totalPayable,
    required double totalAdvance,
    required int withBalanceCount,
  }) {
    final columns = width >= 900 ? 4 : 2;
    const spacing = 10.0;
    final cardWidth = (width - spacing * (columns - 1)) / columns;

    final cards = [
      _kpiCard(
        isDark: isDark,
        width: cardWidth,
        title: 'إجمالي الموردين',
        value: '${_suppliers.length}',
        subtitle: 'نشط: $activeCount',
        icon: Icons.storefront_outlined,
        accent: AppTheme.primaryTeal,
      ),
      _kpiCard(
        isDark: isDark,
        width: cardWidth,
        title: 'مستحقات للموردين (لهم)',
        value: _formatMoney(
          totalPayable,
          symbol: _currencySymbol,
          decimals: _currencyDecimals,
        ),
        subtitle: 'فواتير آجلة غير مسددة',
        icon: Icons.account_balance_wallet_outlined,
        accent: AppTheme.dangerRed,
      ),
      _kpiCard(
        isDark: isDark,
        width: cardWidth,
        title: 'دفعات مقدمة (عليهم)',
        value: _formatMoney(
          totalAdvance,
          symbol: _currencySymbol,
          decimals: _currencyDecimals,
        ),
        subtitle: 'لنا لدى الموردين',
        icon: Icons.savings_outlined,
        accent: Colors.green.shade700,
      ),
      _kpiCard(
        isDark: isDark,
        width: cardWidth,
        title: 'موردون لهم مستحقات',
        value: '$withBalanceCount',
        subtitle: withBalanceCount > 0 ? 'يتطلب جدولة سداد' : 'الكل مسدد',
        icon: Icons.payments_outlined,
        accent: withBalanceCount > 0 ? Colors.orange.shade800 : AppTheme.accentGold,
      ),
    ];

    return Wrap(spacing: spacing, runSpacing: spacing, children: cards);
  }

  Widget _kpiCard({
    required bool isDark,
    required double width,
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color accent,
  }) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return SizedBox(
      width: width,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: AppTheme.cardDecoration(dark: isDark),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _tint(accent, isDark ? 0.22 : 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: accent, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: mutedColor),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: mutedColor),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchAndFilters(
    bool isDark,
    Color titleColor,
    Color mutedColor,
  ) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'ابحث باسم المورد، الكود (SUP-...)، رقم الهاتف أو العنوان...',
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
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: _filterOptions.map((option) {
              final selected = _filter == option;
              return FilterChip(
                selected: selected,
                label: Text(
                  option,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                    color: selected
                        ? Colors.white
                        : (isDark ? AppTheme.darkTextPrimary : AppTheme.textDark),
                  ),
                ),
                selectedColor: AppTheme.primaryTeal,
                checkmarkColor: AppTheme.lightGold,
                backgroundColor:
                    isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg,
                onSelected: (_) => setState(() => _filter = option),
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          Text(
            'المعروض: ${_filteredSuppliers.length} من ${_suppliers.length}',
            style: TextStyle(fontSize: 11, color: mutedColor),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    bool isDark,
    Color titleColor,
    Color mutedColor,
  ) {
    final hasSearch = _query.trim().isNotEmpty || _filter != 'الكل';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 44),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: [
          Icon(
            hasSearch
                ? Icons.filter_alt_off_outlined
                : Icons.local_shipping_outlined,
            size: 46,
            color: mutedColor,
          ),
          const SizedBox(height: 10),
          Text(
            hasSearch
                ? 'لا توجد نتائج مطابقة للبحث أو الفلتر الحالي'
                : 'لا يوجد موردون مسجلون بعد',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hasSearch
                ? 'جرّب مسح نص البحث أو اختيار فلتر "الكل".'
                : 'ابدأ بإضافة أول مورد لربطه بفواتير المشتريات الآجلة وكشف الحساب.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: mutedColor),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.accentGold,
              foregroundColor: AppTheme.darkTeal,
            ),
            onPressed: hasSearch
                ? () {
                    _searchCtrl.clear();
                    setState(() {
                      _query = '';
                      _filter = 'الكل';
                    });
                  }
                : () => _openAddOrEdit(),
            icon: Icon(
              hasSearch
                  ? Icons.clear_all_rounded
                  : Icons.local_shipping_outlined,
              size: 18,
            ),
            label: Text(hasSearch ? 'مسح الفلاتر' : 'إضافة أول مورد'),
          ),
        ],
      ),
    );
  }

  Widget _buildSupplierCard(
    _JsonMap s, {
    required bool isDark,
    required bool isWide,
    required Color titleColor,
    required Color mutedColor,
  }) {
    final name = '${s['name'] ?? ''}';
    final code = '${s['code'] ?? ''}'.trim();
    final phone = '${s['phone'] ?? ''}'.trim();
    final address = '${s['address'] ?? ''}'.trim();
    final balance = _toDouble(s['balance']);
    final active = _isActiveFlag(s['active']);

    final Color balColor;
    final String balLabel;
    if (balance > 0.0001) {
      balColor = AppTheme.dangerRed;
      balLabel = 'له (مستحق علينا)';
    } else if (balance < -0.0001) {
      balColor = Colors.green.shade700;
      balLabel = 'عليه (دفعة لنا)';
    } else {
      balColor = mutedColor;
      balLabel = 'مسوّى';
    }

    final balanceBox = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _tint(balColor, isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: _tint(balColor, 0.35)),
      ),
      child: Column(
        crossAxisAlignment:
            isWide ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(
            balLabel,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.bold,
              color: balColor,
            ),
          ),
          Text(
            _formatMoney(
              balance.abs(),
              symbol: _currencySymbol,
              decimals: _currencyDecimals,
            ),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w900,
              color: balColor,
            ),
          ),
        ],
      ),
    );

    final actionBar = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
          onPressed: () => SuppliersScreen.openStatementDialog(
            context,
            s,
            currencySymbol: _currencySymbol,
            currencyDecimals: _currencyDecimals,
          ),
          icon: const Icon(Icons.receipt_long_outlined, size: 16),
          label: const Text('كشف حساب', style: TextStyle(fontSize: 11.5)),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryTeal,
            foregroundColor: Colors.white,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
          onPressed: () => _openVoucher(s),
          icon: const Icon(Icons.payments_outlined, size: 16),
          label: const Text('سند صرف/قبض', style: TextStyle(fontSize: 11.5)),
        ),
        IconButton(
          tooltip: 'تعديل',
          visualDensity: VisualDensity.compact,
          onPressed: () => _openAddOrEdit(existing: s),
          icon: Icon(
            Icons.edit_outlined,
            size: 19,
            color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
          ),
        ),
        IconButton(
          tooltip: active ? 'تعطيل الحساب' : 'تفعيل الحساب',
          visualDensity: VisualDensity.compact,
          onPressed: () => _toggleActive(s),
          icon: Icon(
            active ? Icons.block_outlined : Icons.check_circle_outline_rounded,
            size: 19,
            color: active ? Colors.orange.shade800 : Colors.green.shade700,
          ),
        ),
        IconButton(
          tooltip: 'حذف',
          visualDensity: VisualDensity.compact,
          onPressed: () => _deleteSupplier(s),
          icon: const Icon(
            Icons.delete_outline_rounded,
            size: 19,
            color: AppTheme.dangerRed,
          ),
        ),
      ],
    );

    final infoSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              name,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: titleColor,
              ),
            ),
            if (code.isNotEmpty)
              _pill(
                text: code,
                color: AppTheme.accentGold,
                isDark: isDark,
              ),
            if (!active)
              _pill(
                text: 'معطل',
                color: mutedColor,
                isDark: isDark,
              ),
          ],
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            if (phone.isNotEmpty)
              InkWell(
                onTap: () => _copyText(phone, 'تم نسخ رقم الهاتف: $phone'),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.phone_outlined, size: 13.5, color: mutedColor),
                    const SizedBox(width: 3),
                    Text(
                      phone,
                      style: TextStyle(fontSize: 11.5, color: mutedColor),
                    ),
                  ],
                ),
              ),
            if (address.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.location_on_outlined, size: 13.5, color: mutedColor),
                  const SizedBox(width: 3),
                  Text(
                    address,
                    style: TextStyle(fontSize: 11.5, color: mutedColor),
                  ),
                ],
              ),
          ],
        ),
      ],
    );

    return Container(
      padding: EdgeInsets.all(isWide ? 14 : 12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 21,
                backgroundColor: active
                    ? _tint(AppTheme.accentGold, isDark ? 0.28 : 0.2)
                    : _tint(mutedColor, 0.2),
                child: Icon(
                  Icons.storefront_rounded,
                  color: active
                      ? (isDark ? AppTheme.lightGold : AppTheme.darkTeal)
                      : mutedColor,
                  size: 21,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(child: infoSection),
              if (isWide) ...[
                const SizedBox(width: 12),
                balanceBox,
              ],
            ],
          ),
          if (!isWide) ...[
            const SizedBox(height: 10),
            balanceBox,
          ],
          const SizedBox(height: 10),
          Divider(
            height: 1,
            color: isDark ? AppTheme.darkBorder : AppTheme.borderLight,
          ),
          const SizedBox(height: 8),
          actionBar,
        ],
      ),
    );
  }

  Widget _pill({
    required String text,
    required Color color,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: _tint(color, isDark ? 0.22 : 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _tint(color, 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color == AppTheme.accentGold && !isDark
              ? AppTheme.darkTeal
              : color,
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
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _taxNoCtrl = TextEditingController();
  final _openingCtrl = TextEditingController(text: '0');
  final _notesCtrl = TextEditingController();

  bool _active = true;
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    if (ex != null) {
      _codeCtrl.text = '${ex['code'] ?? ''}';
      _nameCtrl.text = '${ex['name'] ?? ''}';
      _phoneCtrl.text = '${ex['phone'] ?? ''}';
      _addressCtrl.text = '${ex['address'] ?? ''}';
      _emailCtrl.text = '${ex['email'] ?? ''}';
      _taxNoCtrl.text = '${ex['tax_no'] ?? ''}';
      _openingCtrl.text = '${ex['opening_balance'] ?? ex['balance'] ?? 0}';
      _notesCtrl.text = '${ex['notes'] ?? ''}';
      _active = _isActiveFlag(ex['active']);
    } else {
      _prefillNextCode();
    }
  }

  Future<void> _prefillNextCode() async {
    try {
      final nextCode = await DbHelper.instance.generateNextSupplierCode();
      if (!mounted || _codeCtrl.text.trim().isNotEmpty) return;
      _codeCtrl.text = nextCode;
    } catch (_) {
      // يولده DbHelper تلقائياً عند الحفظ
    }
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _emailCtrl.dispose();
    _taxNoCtrl.dispose();
    _openingCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);

    try {
      final opening = _parseDoubleInput(_openingCtrl.text);

      final _JsonMap payload = {
        'code': _codeCtrl.text.trim(),
        'name': _nameCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'tax_no': _taxNoCtrl.text.trim(),
        'opening_balance': opening,
        'notes': _notesCtrl.text.trim(),
        'active': _active ? 1 : 0,
      };

      _JsonMap result;
      if (_isEdit) {
        final id = _toInt(widget.existing!['id']);
        await DbHelper.instance.updateSupplier(id, payload);
        final refreshed = await DbHelper.instance.getSupplierById(id);
        result = refreshed ?? {...widget.existing!, ...payload, 'id': id};
      } else {
        final newId = await DbHelper.instance.insertSupplier(payload);
        final refreshed = await DbHelper.instance.getSupplierById(newId);
        result = refreshed ?? {...payload, 'id': newId, 'balance': opening};
      }

      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر حفظ المورد: ${_cleanError(e)}'),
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
          width: 440,
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _codeCtrl,
                          decoration: const InputDecoration(
                            labelText: 'كود المورد',
                            hintText: 'تلقائي',
                            prefixIcon: Icon(Icons.qr_code_2_rounded),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          controller: _phoneCtrl,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'رقم الهاتف / واتساب',
                            prefixIcon: Icon(Icons.phone_outlined),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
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
                    controller: _addressCtrl,
                    decoration: const InputDecoration(
                      labelText: 'العنوان / المدينة',
                      prefixIcon: Icon(Icons.location_on_outlined),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'البريد الإلكتروني',
                            prefixIcon: Icon(Icons.email_outlined),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _taxNoCtrl,
                          decoration: const InputDecoration(
                            labelText: 'الرقم الضريبي',
                            prefixIcon: Icon(Icons.badge_outlined),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _openingCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'الرصيد الافتتاحي',
                      helperText: 'موجب: له (مستحق علينا) • سالب: دفعة مقدمة لنا',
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
                  if (_isEdit) ...[
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'الحساب نشط',
                        style: TextStyle(fontSize: 13.5),
                      ),
                      value: _active,
                      onChanged: (v) => setState(() => _active = v),
                    ),
                  ],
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

class _QuickSupplierVoucherDialog extends StatefulWidget {
  final _JsonMap supplier;
  final String currencyCode;
  final String currencySymbol;
  final int currencyDecimals;

  const _QuickSupplierVoucherDialog({
    required this.supplier,
    required this.currencyCode,
    required this.currencySymbol,
    required this.currencyDecimals,
  });

  @override
  State<_QuickSupplierVoucherDialog> createState() =>
      _QuickSupplierVoucherDialogState();
}

class _QuickSupplierVoucherDialogState
    extends State<_QuickSupplierVoucherDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String _voucherType = 'سند صرف';
  String _paymentMethod = 'نقدي';
  bool _saving = false;

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final amount = _parseDoubleInput(_amountCtrl.text);
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('أدخل مبلغاً أكبر من صفر.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final isReceipt = _voucherType == 'سند قبض';
      final prefix = isReceipt ? 'RV' : 'PV';
      final voucherNo = '$prefix-${DateTime.now().millisecondsSinceEpoch}';

      await DbHelper.instance.insertVoucher({
        'voucher_no': voucherNo,
        'type': _voucherType,
        'party_name': '${widget.supplier['name'] ?? ''}'.trim(),
        'party_id': _toInt(widget.supplier['id']),
        'party_type': 'supplier',
        'payment_method': _paymentMethod,
        'note': _noteCtrl.text.trim(),
        'amount': amount,
        'currency': widget.currencyCode,
        'date': _formatDateTimeNow(),
      });

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر حفظ السند: ${_cleanError(e)}'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = '${widget.supplier['name'] ?? ''}';
    final balance = _toDouble(widget.supplier['balance']);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text('سند مالي للمورد: $name'),
        content: SizedBox(
          width: 410,
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'الرصيد الحالي: ${_formatMoney(balance, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)} ${balance > 0 ? "(له)" : (balance < 0 ? "(عليه)" : "(مسوّى)")}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('نوع السند', style: TextStyle(fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: ['سند صرف', 'سند قبض'].map((t) {
                      final selected = _voucherType == t;
                      return ChoiceChip(
                        selected: selected,
                        label: Text(
                          t == 'سند صرف' ? 'سند صرف (سداد للمورد)' : 'سند قبض (استرداد)',
                          style: TextStyle(
                            fontSize: 12,
                            color: selected ? Colors.white : null,
                          ),
                        ),
                        selectedColor: t == 'سند صرف'
                            ? AppTheme.primaryTeal
                            : AppTheme.dangerRed,
                        onSelected: (_) => setState(() => _voucherType = t),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  const Text('طريقة الدفع', style: TextStyle(fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: ['نقدي', 'تحويل بنكي'].map((pm) {
                      final selected = _paymentMethod == pm;
                      return ChoiceChip(
                        selected: selected,
                        label: Text(
                          pm,
                          style: TextStyle(
                            fontSize: 12,
                            color: selected ? Colors.white : null,
                          ),
                        ),
                        selectedColor: AppTheme.primaryTeal,
                        onSelected: (_) => setState(() => _paymentMethod = pm),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _amountCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'المبلغ (${widget.currencySymbol}) *',
                      prefixIcon: const Icon(Icons.payments_outlined),
                      isDense: true,
                    ),
                    validator: (v) {
                      final val = _parseDoubleInput(v ?? '');
                      return val <= 0 ? 'أدخل مبلغاً صحيحاً' : null;
                    },
                  ),
                  if (_voucherType == 'سند صرف' && balance > 0) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () {
                          _amountCtrl.text =
                              balance.toStringAsFixed(widget.currencyDecimals);
                        },
                        icon: const Icon(Icons.done_all_rounded, size: 16),
                        label: const Text(
                          'تعبئة كامل الرصيد المستحق',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _noteCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'البيان / ملاحظة السند',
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
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _submit,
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
            label: const Text('حفظ السند'),
          ),
        ],
      ),
    );
  }
}

class _SupplierStatementDialog extends StatefulWidget {
  final _JsonMap supplier;
  final String currencySymbol;
  final int currencyDecimals;

  const _SupplierStatementDialog({
    required this.supplier,
    required this.currencySymbol,
    required this.currencyDecimals,
  });

  @override
  State<_SupplierStatementDialog> createState() =>
      _SupplierStatementDialogState();
}

class _SupplierStatementDialogState extends State<_SupplierStatementDialog> {
  bool _loading = true;
  _JsonList _rows = [];

  @override
  void initState() {
    super.initState();
    _loadStatement();
  }

  Future<void> _loadStatement() async {
    setState(() => _loading = true);
    try {
      final rows = await DbHelper.instance.getSupplierStatement(
        supplierId: _toInt(widget.supplier['id']),
        supplierName: '${widget.supplier['name'] ?? ''}',
      );
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.dangerRed,
          content: Text('تعذر تحميل كشف الحساب: ${_cleanError(e)}'),
        ),
      );
    }
  }

  String _buildCopyableText() {
    final name = '${widget.supplier['name'] ?? ''}';
    final code = '${widget.supplier['code'] ?? ''}';
    final buf = StringBuffer()
      ..writeln('كشف حساب المورد: $name ${code.isNotEmpty ? "($code)" : ""}')
      ..writeln('التاريخ: ${_formatDateTimeNow()}')
      ..writeln('----------------------------------------');

    double totalDebit = 0;
    double totalCredit = 0;
    for (final r in _rows) {
      final d = _toDouble(r['debit']);
      final cr = _toDouble(r['credit']);
      totalDebit += d;
      totalCredit += cr;
      buf.writeln(
        '${r['date']} | ${r['doc_type']} (${r['ref_no']}) | '
        'دائن (له): ${_formatMoney(cr, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)} | '
        'مدين (مسدد): ${_formatMoney(d, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)} | '
        'الرصيد: ${_formatMoney(_toDouble(r['running_balance']), symbol: widget.currencySymbol, decimals: widget.currencyDecimals)}',
      );
    }

    final finalBal = _rows.isEmpty
        ? _toDouble(widget.supplier['balance'])
        : _toDouble(_rows.last['running_balance']);
    buf
      ..writeln('----------------------------------------')
      ..writeln(
        'إجمالي الدائن (المستحق للمورد): ${_formatMoney(totalCredit, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)}',
      )
      ..writeln(
        'إجمالي المدين (المسدد/المرتجع): ${_formatMoney(totalDebit, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)}',
      )
      ..writeln(
        'الرصيد النهائي: ${_formatMoney(finalBal, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)}',
      );
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final maxH = MediaQuery.sizeOf(context).height * 0.72;

    double totalDebit = 0;
    double totalCredit = 0;
    for (final r in _rows) {
      totalDebit += _toDouble(r['debit']);
      totalCredit += _toDouble(r['credit']);
    }
    final finalBalance = _rows.isEmpty
        ? _toDouble(widget.supplier['opening_balance'])
        : _toDouble(_rows.last['running_balance']);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.receipt_long_outlined, color: AppTheme.primaryTeal),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'كشف حساب: ${widget.supplier['name'] ?? ''}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15.5),
              ),
            ),
            IconButton(
              tooltip: 'نسخ الكشف',
              onPressed: _rows.isEmpty
                  ? null
                  : () async {
                      await Clipboard.setData(
                        ClipboardData(text: _buildCopyableText()),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('تم نسخ كشف الحساب إلى الحافظة.'),
                        ),
                      );
                    },
              icon: const Icon(Icons.copy_rounded, size: 19),
            ),
          ],
        ),
        content: SizedBox(
          width: 640,
          height: maxH < 500 ? maxH : 500,
          child: Column(
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _summaryChip(
                    label: 'دائن (له)',
                    value: _formatMoney(
                      totalCredit,
                      symbol: widget.currencySymbol,
                      decimals: widget.currencyDecimals,
                    ),
                    color: AppTheme.dangerRed,
                    isDark: isDark,
                  ),
                  _summaryChip(
                    label: 'مدين (مسدد)',
                    value: _formatMoney(
                      totalDebit,
                      symbol: widget.currencySymbol,
                      decimals: widget.currencyDecimals,
                    ),
                    color: Colors.green.shade700,
                    isDark: isDark,
                  ),
                  _summaryChip(
                    label: 'الرصيد النهائي',
                    value: _formatMoney(
                      finalBalance,
                      symbol: widget.currencySymbol,
                      decimals: widget.currencyDecimals,
                    ),
                    color: AppTheme.primaryTeal,
                    isDark: isDark,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _rows.isEmpty
                        ? Center(
                            child: Text(
                              'لا توجد حركات مالية مسجلة لهذا المورد حتى الآن.',
                              style: TextStyle(color: mutedColor),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _rows.length,
                            separatorBuilder: (ctx, idx) =>
                                const SizedBox(height: 7),
                            itemBuilder: (ctx, idx) {
                              final r = _rows[idx];
                              final debit = _toDouble(r['debit']);
                              final credit = _toDouble(r['credit']);
                              final running = _toDouble(r['running_balance']);
                              final note = '${r['note'] ?? ''}'.trim();
                              return Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? AppTheme.darkCanvasBg
                                      : AppTheme.canvasBg,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isDark
                                        ? AppTheme.darkBorder
                                        : AppTheme.borderLight,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${r['doc_type']}  •  ${r['ref_no']}',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          '${r['date'] ?? ''}',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: mutedColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 4,
                                      children: [
                                        Text(
                                          'الدفع: ${r['payment_method']}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: mutedColor,
                                          ),
                                        ),
                                        if (credit > 0)
                                          Text(
                                            'له: ${_formatMoney(credit, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.dangerRed,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        if (debit > 0)
                                          Text(
                                            'مسدد/مرتجع: ${_formatMoney(debit, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.green.shade700,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        Text(
                                          'الرصيد: ${_formatMoney(running, symbol: widget.currencySymbol, decimals: widget.currencyDecimals)}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (note.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        note,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: mutedColor,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _loadStatement,
            child: const Text('تحديث'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryTeal,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }

  Widget _summaryChip({
    required String label,
    required String value,
    required Color color,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _tint(color, isDark ? 0.2 : 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _tint(color, 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 10, color: color)),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
// END_OF_SUPPLIERS_SCREEN
