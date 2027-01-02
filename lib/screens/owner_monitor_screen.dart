import 'package:flutter/material.dart';

import '../services/currency_service.dart';
import '../services/owner_sync_service.dart';
import '../theme/app_theme.dart';

Color _tint(Color color, double opacity) {
  final alpha = (opacity * 255).round().clamp(0, 255);
  return color.withAlpha(alpha);
}

class OwnerMonitorScreen extends StatefulWidget {
  final String supabaseUrl;
  final String supabaseAnonKey;

  const OwnerMonitorScreen({
    super.key,
    this.supabaseUrl = '',
    this.supabaseAnonKey = '',
  });

  @override
  State<OwnerMonitorScreen> createState() => _OwnerMonitorScreenState();
}

class _OwnerMonitorScreenState extends State<OwnerMonitorScreen> {
  OwnerSyncConfig _config = const OwnerSyncConfig();
  OwnerJsonMap? _snapshot;
  bool _loading = true;
  bool _syncing = false;
  bool _showingLocalFallback = false;
  int _activeTab = 0; // 0: الملخص، 1: الفواتير، 2: المخزون، 3: العملاء والموردون والخزينة
  bool _showPurchasesTab = false;
  String _errorBanner = '';

  String get _cleanUrl => widget.supabaseUrl.trim();
  String get _cleanKey => widget.supabaseAnonKey.trim();
  bool get _hasSupabase => _cleanUrl.isNotEmpty && _cleanKey.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      final cfg = await OwnerSyncService.instance.loadConfig();
      if (cfg.isViewer && cfg.isConfigured) {
        final cached = await OwnerSyncService.instance.loadCachedSnapshot();
        if (!mounted) return;
        setState(() {
          _config = cfg;
          _snapshot = cached;
          _showingLocalFallback = false;
          _loading = false;
        });
        if (_hasSupabase) {
          await _pullFromCloud(silentIfCached: cached != null);
        }
        return;
      }

      final local = await OwnerSyncService.instance.buildLocalSnapshot(
        companyNameOverride: cfg.companyName.isNotEmpty ? cfg.companyName : null,
      );
      if (!mounted) return;
      setState(() {
        _config = cfg;
        _snapshot = local;
        _showingLocalFallback = true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorBanner = 'تعذر تحميل بيانات المراقبة: $e';
      });
    }
  }

  Future<void> _loadLocalSnapshot({bool showToast = false}) async {
    setState(() {
      _syncing = true;
      _errorBanner = '';
    });
    try {
      final cfg = await OwnerSyncService.instance.loadConfig();
      final local = await OwnerSyncService.instance.buildLocalSnapshot(
        companyNameOverride: cfg.companyName.isNotEmpty ? cfg.companyName : null,
      );
      if (!mounted) return;
      setState(() {
        _config = cfg;
        _snapshot = local;
        _showingLocalFallback = true;
        _syncing = false;
      });
      if (showToast) {
        _showSnack('تم تحديث البيانات مباشرةً من قاعدة هذا الجهاز.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _errorBanner = 'تعذر قراءة البيانات المحلية: $e';
      });
    }
  }

  Future<void> _pullFromCloud({bool silentIfCached = false}) async {
    if (!_hasSupabase) {
      _showSnack('إعدادات Supabase غير ممرّرة في هذه النسخة.', isError: true);
      return;
    }

    setState(() {
      _syncing = true;
      _errorBanner = '';
    });
    final res = await OwnerSyncService.instance.pullSnapshotNow(
      supabaseUrl: _cleanUrl,
      supabaseAnonKey: _cleanKey,
    );
    final cfg = await OwnerSyncService.instance.loadConfig();
    if (!mounted) return;

    if (res.ok && res.snapshot != null) {
      setState(() {
        _config = cfg;
        _snapshot = res.snapshot;
        _showingLocalFallback = false;
        _syncing = false;
        _errorBanner = '';
      });
      if (!silentIfCached) {
        _showSnack(res.message);
      }
    } else {
      setState(() {
        _config = cfg;
        _syncing = false;
        _errorBanner = res.message;
      });
      if (!silentIfCached) {
        _showSnack(res.message, isError: true);
      }
    }
  }

  Future<void> _pushLocalToCloud() async {
    if (!_hasSupabase) {
      _showSnack('إعدادات Supabase غير ممرّرة في هذه النسخة.', isError: true);
      return;
    }

    setState(() {
      _syncing = true;
      _errorBanner = '';
    });
    final res = await OwnerSyncService.instance.pushSnapshotNow(
      supabaseUrl: _cleanUrl,
      supabaseAnonKey: _cleanKey,
    );
    final cfg = await OwnerSyncService.instance.loadConfig();
    if (!mounted) return;
    setState(() {
      _config = cfg;
      if (res.ok && res.snapshot != null) {
        _snapshot = res.snapshot;
        _showingLocalFallback = true;
      } else if (!res.ok) {
        _errorBanner = res.message;
      }
      _syncing = false;
    });
    _showSnack(res.message, isError: !res.ok);
  }

  OwnerJsonMap _asMap(dynamic raw) {
    if (raw is Map) return OwnerJsonMap.from(raw);
    return OwnerJsonMap();
  }

  OwnerJsonList _asList(dynamic raw) {
    final OwnerJsonList out = [];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) out.add(OwnerJsonMap.from(item));
      }
    }
    return out;
  }

  int _toInt(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('$value'.replaceAll(',', '').trim()) ??
        double.tryParse('$value'.replaceAll(',', '').trim())?.toInt() ??
        0;
  }

  double _toDouble(dynamic value) {
    if (value == null) return 0;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return double.tryParse('$value'.replaceAll(',', '').trim()) ?? 0;
  }

  String _fmtNumber(double value, {int maxDecimals = 2}) {
    if (!value.isFinite) return '0';
    final isNeg = value < 0;
    final absVal = value.abs();
    final isWhole = (absVal - absVal.roundToDouble()).abs() < 0.005;
    final fixed = isWhole
        ? absVal.round().toString()
        : absVal
            .toStringAsFixed(maxDecimals)
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '');
    final parts = fixed.split('.');
    final intPart = parts.first.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (m) => '${m[1]},',
    );
    final formatted = parts.length > 1 ? '$intPart.${parts[1]}' : intPart;
    return isNeg ? '-$formatted' : formatted;
  }

  String _fmtMoney(double value, String currencyCode) {
    return '${_fmtNumber(value)} ${CurrencyService.symbolFor(currencyCode)}';
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.dangerRed : AppTheme.primaryTeal,
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.borderLight;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 820;

        if (_loading) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 60),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        final snap = _snapshot;
        final meta = snap == null ? OwnerJsonMap() : _asMap(snap['meta']);
        final kpis = snap == null ? OwnerJsonMap() : _asMap(snap['kpis']);
        final currency = CurrencyService.normalizeCode(
          '${meta['currency'] ?? _config.currency}',
        );
        final companyName = '${meta['company_name'] ?? _config.companyName}'.trim();
        final deviceLabel = '${meta['device_label'] ?? ''}'.trim();
        final updatedLocal = '${meta['generated_at_local'] ?? ''}'.trim();
        final serverUpdated = '${snap?['server_updated_at'] ?? ''}'.trim();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(
              isDark: isDark,
              isWide: isWide,
              titleColor: titleColor,
              mutedColor: mutedColor,
              companyName: companyName.isEmpty ? 'أونكس نبراس للتجارة' : companyName,
              deviceLabel: deviceLabel,
              updatedLabel: updatedLocal.isNotEmpty ? updatedLocal : serverUpdated,
            ),
            if (_errorBanner.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: _tint(AppTheme.dangerRed, isDark ? 0.2 : 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _tint(AppTheme.dangerRed, 0.45)),
                ),
                child: Text(
                  _errorBanner,
                  style: const TextStyle(fontSize: 12, color: AppTheme.dangerRed),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (snap == null)
              _buildEmptyState(isDark, titleColor, mutedColor)
            else ...[
              _buildKpiGrid(isDark, isWide, kpis, currency),
              const SizedBox(height: 12),
              _buildTabBar(isDark, borderColor, mutedColor),
              const SizedBox(height: 12),
              if (_activeTab == 0)
                _buildOverviewTab(
                  isDark,
                  isWide,
                  titleColor,
                  mutedColor,
                  borderColor,
                  snap,
                  currency,
                )
              else if (_activeTab == 1)
                _buildInvoicesTab(
                  isDark,
                  isWide,
                  titleColor,
                  mutedColor,
                  borderColor,
                  snap,
                  currency,
                )
              else if (_activeTab == 2)
                _buildInventoryTab(
                  isDark,
                  isWide,
                  titleColor,
                  mutedColor,
                  borderColor,
                  snap,
                  currency,
                )
              else
                _buildPartiesTreasuryTab(
                  isDark,
                  isWide,
                  titleColor,
                  mutedColor,
                  borderColor,
                  snap,
                  currency,
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildHeader({
    required bool isDark,
    required bool isWide,
    required Color titleColor,
    required Color mutedColor,
    required String companyName,
    required String deviceLabel,
    required String updatedLabel,
  }) {
    final badgeText = _showingLocalFallback
        ? (_config.isHost ? 'مرسل (عرض محلي مباشر)' : 'عرض محلي مباشر')
        : 'مراقبة سحابية عن بُعد';
    final badgeColor =
        _showingLocalFallback ? AppTheme.primaryTeal : AppTheme.accentGold;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'مراقبة المالك • $companyName',
                    style: TextStyle(
                      fontSize: isWide ? 17.5 : 15,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: _tint(badgeColor, isDark ? 0.24 : 0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _tint(badgeColor, 0.5)),
                    ),
                    child: Text(
                      badgeText,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppTheme.lightGold : badgeColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'آخر تحديث: ${updatedLabel.isEmpty ? "غير متاح" : updatedLabel}'
                '${deviceLabel.isNotEmpty ? "  •  المصدر: $deviceLabel" : ""}',
                style: TextStyle(fontSize: 11.5, color: mutedColor),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_config.isViewer && _config.isConfigured)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _syncing ? null : () => _pullFromCloud(),
                  icon: _syncing
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.cloud_download_rounded, size: 18),
                  label: const Text('تحديث من السحابة'),
                ),
              if (_config.isHost && _config.isConfigured)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _syncing ? null : _pushLocalToCloud,
                  icon: _syncing
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.cloud_upload_rounded, size: 18),
                  label: const Text('رفع لقطة الآن'),
                ),
              OutlinedButton.icon(
                onPressed: _syncing ? null : () => _loadLocalSnapshot(showToast: true),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('قراءة محلية'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(bool isDark, Color titleColor, Color mutedColor) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 46,
            color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
          ),
          const SizedBox(height: 12),
          Text(
            'لا توجد لقطة بيانات معروضة حالياً',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'إذا كان هذا جهاز المالك، اضغط «تحديث من السحابة» أو تأكد من اقترانه من الإعدادات ← الربط الخارجي (QR / سحابي).',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: mutedColor),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (_config.isViewer && _config.isConfigured)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _syncing ? null : () => _pullFromCloud(),
                  icon: const Icon(Icons.cloud_download_rounded, size: 18),
                  label: const Text('جلب من السحابة'),
                ),
              OutlinedButton.icon(
                onPressed: _syncing ? null : () => _loadLocalSnapshot(showToast: true),
                icon: const Icon(Icons.storage_rounded, size: 18),
                label: const Text('عرض بيانات هذا الجهاز'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildKpiGrid(
    bool isDark,
    bool isWide,
    OwnerJsonMap kpis,
    String currency,
  ) {
    final cards = [
      _kpiCard(
        'مبيعات اليوم (${_toInt(kpis['today_sales_count'])} فاتورة)',
        _fmtMoney(_toDouble(kpis['today_sales']), currency),
        Icons.point_of_sale_rounded,
        AppTheme.primaryTeal,
        isDark,
      ),
      _kpiCard(
        'مشتريات اليوم (${_toInt(kpis['today_purchases_count'])} فاتورة)',
        _fmtMoney(_toDouble(kpis['today_purchases']), currency),
        Icons.shopping_cart_outlined,
        AppTheme.brightTeal,
        isDark,
      ),
      _kpiCard(
        'ربح اليوم التقديري',
        _fmtMoney(_toDouble(kpis['today_profit_est']), currency),
        Icons.trending_up_rounded,
        _toDouble(kpis['today_profit_est']) >= 0
            ? AppTheme.successGreen
            : AppTheme.dangerRed,
        isDark,
      ),
      _kpiCard(
        'السيولة بالخزينة والبنوك',
        _fmtMoney(_toDouble(kpis['cash_total']), currency),
        Icons.account_balance_wallet_outlined,
        AppTheme.accentGold,
        isDark,
      ),
      _kpiCard(
        'مبيعات الشهر (صافي)',
        _fmtMoney(_toDouble(kpis['month_sales']), currency),
        Icons.calendar_month_rounded,
        AppTheme.primaryTeal,
        isDark,
      ),
      _kpiCard(
        'أرباح الشهر التقديرية',
        _fmtMoney(_toDouble(kpis['month_profit_est']), currency),
        Icons.insights_rounded,
        _toDouble(kpis['month_profit_est']) >= 0
            ? AppTheme.successGreen
            : AppTheme.dangerRed,
        isDark,
      ),
      _kpiCard(
        'مستحقات العملاء (لنا)',
        _fmtMoney(_toDouble(kpis['receivables_total']), currency),
        Icons.groups_outlined,
        AppTheme.brightTeal,
        isDark,
      ),
      _kpiCard(
        'مستحقات الموردين (علينا)',
        _fmtMoney(_toDouble(kpis['payables_total']), currency),
        Icons.local_shipping_outlined,
        AppTheme.dangerRed,
        isDark,
      ),
    ];

    return GridView.count(
      crossAxisCount: isWide ? 4 : 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: isWide ? 2.25 : 1.7,
      children: cards,
    );
  }

  Widget _kpiCard(
    String label,
    String value,
    IconData icon,
    Color color,
    bool isDark,
  ) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: _tint(color, isDark ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: mutedColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar(bool isDark, Color borderColor, Color mutedColor) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          _tabChip(0, 'ملخص اليوم والشهر', Icons.dashboard_outlined, mutedColor),
          _tabChip(1, 'المبيعات والمشتريات', Icons.receipt_long_outlined, mutedColor),
          _tabChip(2, 'المخزون والتنبيهات', Icons.inventory_2_outlined, mutedColor),
          _tabChip(3, 'العملاء والموردون والخزينة', Icons.account_balance_outlined, mutedColor),
        ],
      ),
    );
  }

  Widget _tabChip(int idx, String label, IconData icon, Color mutedColor) {
    final active = _activeTab == idx;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _activeTab = idx),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.tealGradient : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? AppTheme.lightGold : mutedColor),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: active ? Colors.white : mutedColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverviewTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    OwnerJsonMap snap,
    String currency,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final kpis = _asMap(snap['kpis']);
    final sales = _asMap(snap['sales']);
    final purchases = _asMap(snap['purchases']);
    final treasury = _asMap(snap['treasury']);
    final inv = _asMap(snap['inventory']);
    final counts = _asMap(snap['counts']);

    final metricRows = [
      _metricBox(
        'مقبوضات اليوم',
        _fmtMoney(_toDouble(kpis['today_receipts']), currency),
        AppTheme.successGreen,
        rowBg,
        borderColor,
        titleColor,
        mutedColor,
      ),
      _metricBox(
        'مصروفات اليوم',
        _fmtMoney(_toDouble(kpis['today_payments']), currency),
        AppTheme.dangerRed,
        rowBg,
        borderColor,
        titleColor,
        mutedColor,
      ),
      _metricBox(
        'مقبوضات الشهر',
        _fmtMoney(_toDouble(treasury['month_receipts']), currency),
        AppTheme.successGreen,
        rowBg,
        borderColor,
        titleColor,
        mutedColor,
      ),
      _metricBox(
        'مصروفات الشهر',
        _fmtMoney(_toDouble(treasury['month_payments']), currency),
        AppTheme.dangerRed,
        rowBg,
        borderColor,
        titleColor,
        mutedColor,
      ),
      _metricBox(
        'قيمة المخزون (تكلفة)',
        _fmtMoney(_toDouble(inv['cost_value']), currency),
        AppTheme.primaryTeal,
        rowBg,
        borderColor,
        titleColor,
        mutedColor,
      ),
      _metricBox(
        'قيمة المخزون (سعر بيع)',
        _fmtMoney(_toDouble(inv['sale_value']), currency),
        AppTheme.accentGold,
        rowBg,
        borderColor,
        titleColor,
        mutedColor,
      ),
      _metricBox(
        'مشتريات الشهر',
        _fmtMoney(_toDouble(kpis['month_purchases']), currency),
        AppTheme.brightTeal,
        rowBg,
        borderColor,
        titleColor,
        mutedColor,
      ),
      _metricBox(
        'شيكات معلقة (${_toInt(kpis['pending_checks_count'])})',
        _fmtMoney(_toDouble(kpis['pending_checks_total']), currency),
        AppTheme.accentGold,
        rowBg,
        borderColor,
        titleColor,
        mutedColor,
      ),
    ];

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'مؤشرات التدفق النقدي والمخزون',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const Divider(height: 18),
          GridView.count(
            crossAxisCount: isWide ? 4 : 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: isWide ? 2.5 : 1.9,
            children: metricRows,
          ),
          const Divider(height: 22),
          Text(
            'إجماليات تراكمية ونشاط النظام',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _infoChip(
                'إجمالي فواتير البيع: ${_toInt(sales['total_count'])}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'مرتجعات البيع: ${_fmtMoney(_toDouble(sales['returns_total']), currency)}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'فواتير الشراء: ${_toInt(purchases['total_count'])}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'أصناف منخفضة: ${_toInt(inv['low_stock_count'])}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'المستخدمون: ${_toInt(counts['users'])}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'المستودعات: ${_toInt(counts['warehouses'])}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'التحويلات: ${_toInt(counts['stock_transfers'])}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'التسويات: ${_toInt(counts['stock_adjustments'])}',
                isDark,
                borderColor,
                titleColor,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInvoicesTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    OwnerJsonMap snap,
    String currency,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final sales = _asMap(snap['sales']);
    final purchases = _asMap(snap['purchases']);
    final activeData = _showPurchasesTab ? purchases : sales;
    final recent = _asList(activeData['recent']);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                _showPurchasesTab ? 'آخر فواتير المشتريات' : 'آخر فواتير المبيعات',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  ChoiceChip(
                    label: Text('المبيعات (${_toInt(sales['total_count'])})'),
                    selected: !_showPurchasesTab,
                    selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                    onSelected: (_) => setState(() => _showPurchasesTab = false),
                  ),
                  ChoiceChip(
                    label: Text('المشتريات (${_toInt(purchases['total_count'])})'),
                    selected: _showPurchasesTab,
                    selectedColor: _tint(AppTheme.primaryTeal, 0.24),
                    onSelected: (_) => setState(() => _showPurchasesTab = true),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _infoChip(
                'الإجمالي: ${_fmtMoney(_toDouble(activeData['total_amount']), currency)}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'المدفوع: ${_fmtMoney(_toDouble(activeData['paid_total']), currency)}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'المتبقي: ${_fmtMoney(_toDouble(activeData['remaining_total']), currency)}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'المرتجعات: ${_fmtMoney(_toDouble(activeData['returns_total']), currency)}',
                isDark,
                borderColor,
                titleColor,
              ),
            ],
          ),
          const Divider(height: 18),
          if (recent.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'لا توجد فواتير حديثة في هذه اللقطة.',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: recent.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final inv = recent[idx];
                final number = '${inv['number'] ?? '-'}';
                final party = '${inv['party'] ?? ''}'.trim();
                final date = '${inv['date'] ?? ''}'.trim();
                final total = _toDouble(inv['total']);
                final remaining = _toDouble(inv['remaining']);
                final payMethod = '${inv['payment_method'] ?? ''}'.trim();
                final type = '${inv['type'] ?? ''}'.trim();

                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: _tint(
                          _showPurchasesTab ? AppTheme.brightTeal : AppTheme.primaryTeal,
                          0.16,
                        ),
                        child: Icon(
                          _showPurchasesTab
                              ? Icons.shopping_bag_outlined
                              : Icons.receipt_outlined,
                          size: 18,
                          color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'فاتورة #$number${party.isNotEmpty ? " • $party" : ""}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              [
                                if (date.isNotEmpty) date,
                                if (payMethod.isNotEmpty) payMethod,
                                if (type.isNotEmpty) type,
                              ].join('  •  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10.5, color: mutedColor),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            _fmtMoney(total, currency),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: titleColor,
                            ),
                          ),
                          if (remaining > 0)
                            Text(
                              'متبقٍ: ${_fmtMoney(remaining, currency)}',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.dangerRed,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildInventoryTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    OwnerJsonMap snap,
    String currency,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final inv = _asMap(snap['inventory']);
    final lowItems = _asList(inv['low_stock_items']);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isWide ? 18 : 14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'حالة المخزون والتنبيهات',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _infoChip(
                'إجمالي الأصناف: ${_toInt(inv['total_items'])}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'منخفض المخزون: ${_toInt(inv['low_stock_count'])}',
                isDark,
                borderColor,
                AppTheme.accentGold,
              ),
              _infoChip(
                'نافد: ${_toInt(inv['out_of_stock_count'])}',
                isDark,
                borderColor,
                AppTheme.dangerRed,
              ),
              _infoChip(
                'التكلفة: ${_fmtMoney(_toDouble(inv['cost_value']), currency)}',
                isDark,
                borderColor,
                titleColor,
              ),
              _infoChip(
                'قيمة البيع: ${_fmtMoney(_toDouble(inv['sale_value']), currency)}',
                isDark,
                borderColor,
                titleColor,
              ),
            ],
          ),
          const Divider(height: 18),
          Text(
            'الأصناف المنخفضة أو النافدة (${lowItems.length})',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 10),
          if (lowItems.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'ممتاز — لا توجد أصناف منخفضة المخزون حالياً.',
                  style: TextStyle(color: mutedColor, fontSize: 13),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: lowItems.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final item = lowItems[idx];
                final name = '${item['name'] ?? '-'}';
                final barcode = '${item['barcode'] ?? ''}'.trim();
                final qty = _toDouble(item['qty']);
                final minStock = _toDouble(item['min_stock']);
                final salePrice = _toDouble(item['sale_price']);
                final isOut = qty <= 0;

                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isOut
                          ? _tint(AppTheme.dangerRed, 0.5)
                          : _tint(AppTheme.accentGold, 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isOut
                            ? Icons.error_outline_rounded
                            : Icons.warning_amber_rounded,
                        color: isOut ? AppTheme.dangerRed : AppTheme.accentGold,
                        size: 21,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                                color: titleColor,
                              ),
                            ),
                            Text(
                              'الحد الأدنى: ${_fmtNumber(minStock)}'
                              '${barcode.isNotEmpty ? "  •  باركود: $barcode" : ""}'
                              '${salePrice > 0 ? "  •  السعر: ${_fmtMoney(salePrice, currency)}" : ""}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10.5, color: mutedColor),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: _tint(
                            isOut ? AppTheme.dangerRed : AppTheme.accentGold,
                            0.18,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${_fmtNumber(qty)}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            color: isOut ? AppTheme.dangerRed : AppTheme.accentGold,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildPartiesTreasuryTab(
    bool isDark,
    bool isWide,
    Color titleColor,
    Color mutedColor,
    Color borderColor,
    OwnerJsonMap snap,
    String currency,
  ) {
    final rowBg = isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg;
    final customers = _asMap(snap['customers']);
    final suppliers = _asMap(snap['suppliers']);
    final treasury = _asMap(snap['treasury']);
    final topCustomers = _asList(customers['top']);
    final topSuppliers = _asList(suppliers['top']);
    final accounts = _asList(treasury['accounts']);
    final vouchers = _asList(treasury['recent_vouchers']);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _partyListCard(
                  title: 'أعلى العملاء مديونية (${_toInt(customers['count'])})',
                  items: topCustomers,
                  emptyText: 'لا توجد أرصدة مدينة على العملاء.',
                  accentColor: AppTheme.primaryTeal,
                  isDark: isDark,
                  titleColor: titleColor,
                  mutedColor: mutedColor,
                  borderColor: borderColor,
                  rowBg: rowBg,
                  currency: currency,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _partyListCard(
                  title: 'أعلى الموردين استحقاقاً (${_toInt(suppliers['count'])})',
                  items: topSuppliers,
                  emptyText: 'لا توجد مستحقات معلقة للموردين.',
                  accentColor: AppTheme.dangerRed,
                  isDark: isDark,
                  titleColor: titleColor,
                  mutedColor: mutedColor,
                  borderColor: borderColor,
                  rowBg: rowBg,
                  currency: currency,
                ),
              ),
            ],
          )
        else ...[
          _partyListCard(
            title: 'أعلى العملاء مديونية (${_toInt(customers['count'])})',
            items: topCustomers,
            emptyText: 'لا توجد أرصدة مدينة على العملاء.',
            accentColor: AppTheme.primaryTeal,
            isDark: isDark,
            titleColor: titleColor,
            mutedColor: mutedColor,
            borderColor: borderColor,
            rowBg: rowBg,
            currency: currency,
          ),
          const SizedBox(height: 12),
          _partyListCard(
            title: 'أعلى الموردين استحقاقاً (${_toInt(suppliers['count'])})',
            items: topSuppliers,
            emptyText: 'لا توجد مستحقات معلقة للموردين.',
            accentColor: AppTheme.dangerRed,
            isDark: isDark,
            titleColor: titleColor,
            mutedColor: mutedColor,
            borderColor: borderColor,
            rowBg: rowBg,
            currency: currency,
          ),
        ],
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(isWide ? 18 : 14),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'حسابات الخزينة والبنوك (${accounts.length})',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              const Divider(height: 18),
              if (accounts.isEmpty)
                Text(
                  'لا توجد حسابات خزينة مسجلة في هذه اللقطة.',
                  style: TextStyle(fontSize: 12.5, color: mutedColor),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: accounts.map((acc) {
                    final name = '${acc['name'] ?? '-'}';
                    final bal = _toDouble(acc['balance']);
                    final accCur = '${acc['currency'] ?? ''}'.trim().isNotEmpty
                        ? CurrencyService.normalizeCode('${acc['currency']}')
                        : currency;
                    return Container(
                      width: isWide ? 230 : double.infinity,
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: rowBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.account_balance_wallet_outlined,
                            color: isDark ? AppTheme.lightGold : AppTheme.primaryTeal,
                            size: 19,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: titleColor,
                                  ),
                                ),
                                Text(
                                  _fmtMoney(bal, accCur),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: bal >= 0
                                        ? AppTheme.successGreen
                                        : AppTheme.dangerRed,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              const Divider(height: 22),
              Text(
                'آخر السندات المالية (${vouchers.length})',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 8),
              if (vouchers.isEmpty)
                Text(
                  'لا توجد سندات حديثة.',
                  style: TextStyle(fontSize: 12.5, color: mutedColor),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: vouchers.length,
                  separatorBuilder: (ctx, idx) => const SizedBox(height: 6),
                  itemBuilder: (ctx, idx) {
                    final v = vouchers[idx];
                    final type = '${v['type'] ?? ''}';
                    final desc = '${v['description'] ?? ''}'.trim();
                    final date = '${v['date'] ?? ''}'.trim();
                    final amt = _toDouble(v['amount']);
                    final lowType = type.toLowerCase();
                    final isReceipt = lowType.contains('receipt') ||
                        lowType.contains('in') ||
                        type.contains('قبض') ||
                        type.contains('إيداع') ||
                        type.contains('ايداع');
                    final vColor =
                        isReceipt ? AppTheme.successGreen : AppTheme.dangerRed;

                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: rowBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isReceipt
                                ? Icons.arrow_downward_rounded
                                : Icons.arrow_upward_rounded,
                            size: 18,
                            color: vColor,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  desc.isNotEmpty ? desc : (type.isNotEmpty ? type : 'سند مالي'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: titleColor,
                                  ),
                                ),
                                Text(
                                  [
                                    if (type.isNotEmpty) type,
                                    if (date.isNotEmpty) date,
                                  ].join(' • '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10.5, color: mutedColor),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            _fmtMoney(amt, currency),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: vColor,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _partyListCard({
    required String title,
    required OwnerJsonList items,
    required String emptyText,
    required Color accentColor,
    required bool isDark,
    required Color titleColor,
    required Color mutedColor,
    required Color borderColor,
    required Color rowBg,
    required String currency,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const Divider(height: 16),
          if (items.isEmpty)
            Text(emptyText, style: TextStyle(fontSize: 12, color: mutedColor))
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: items.length,
              separatorBuilder: (ctx, idx) => const SizedBox(height: 6),
              itemBuilder: (ctx, idx) {
                final p = items[idx];
                final name = '${p['name'] ?? '-'}';
                final phone = '${p['phone'] ?? ''}'.trim();
                final bal = _toDouble(p['balance']);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: rowBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: titleColor,
                              ),
                            ),
                            if (phone.isNotEmpty)
                              Text(
                                phone,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10.5, color: mutedColor),
                              ),
                          ],
                        ),
                      ),
                      Text(
                        _fmtMoney(bal, currency),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: accentColor,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _metricBox(
    String label,
    String value,
    Color accent,
    Color bg,
    Color borderColor,
    Color titleColor,
    Color mutedColor,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: mutedColor,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w900,
                color: accent == AppTheme.primaryTeal ? titleColor : accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoChip(String text, bool isDark, Color borderColor, Color textColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: borderColor),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.bold,
          color: textColor,
        ),
      ),
    );
  }
}
// END_OF_OWNER_MONITOR_SCREEN
