import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../services/device_sync_service.dart';
import '../theme/app_theme.dart';

class OwnerMonitorScreen extends StatefulWidget {
  const OwnerMonitorScreen({super.key});

  @override
  State<OwnerMonitorScreen> createState() => _OwnerMonitorScreenState();
}

class _OwnerMonitorScreenState extends State<OwnerMonitorScreen> {
  OwnerFeedData? _feed;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _selectedBranchId;
  String? _selectedSeverity;

  @override
  void initState() {
    super.initState();
    _loadFeed();
  }

  Future<void> _loadFeed() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final feed = await DeviceSyncService.instance.getOwnerFeed(
        branchId: _selectedBranchId,
        severity: _selectedSeverity,
      );
      if (!mounted) return;
      setState(() {
        _feed = feed;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? AppTheme.dangerRed : AppTheme.primaryTeal,
      ),
    );
  }

  String _branchNameById(String? id) {
    if (id == null || id.isEmpty) return 'كل الفروع';
    for (final b in _feed?.branches ?? const []) {
      if ('${b['id']}' == id) {
        return '${b['code'] ?? ''} - ${b['name'] ?? ''}'.trim();
      }
    }
    return 'فرع غير محدد';
  }

  Future<void> _addBranchDialog() async {
    final created = await showDialog<bool>(
      context: context,
      builder: (_) => const _AddBranchDialog(),
    );
    if (created == true) {
      _toast('تمت إضافة الفرع بنجاح');
      await _loadFeed();
    }
  }

  Future<void> _createPairingForBranch(String? branchId, String role) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ticket = await DeviceSyncService.instance.createPairingQr(
        branchId: branchId,
        targetRole: role,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await showDialog<void>(
        context: context,
        builder: (_) => _OwnerQrDialog(
          ticket: ticket,
          branchLabel: _branchNameById(branchId),
        ),
      );
      await _loadFeed();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('$e', error: true);
    }
  }

  Future<void> _toggleDeviceAccess(
    String deviceId,
    bool activate, {
    bool delete = false,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await DeviceSyncService.instance.setDeviceAccess(
        targetDeviceId: deviceId,
        isActive: activate,
        delete: delete,
      );
      _toast(
        delete
            ? 'تم فصل الجهاز نهائياً'
            : (activate ? 'تم تفعيل الجهاز' : 'تم تجميد الجهاز فوراً'),
      );
      await _loadFeed();
    } catch (e) {
      _toast('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCommand({
    required String commandType,
    required Map<String, dynamic> payload,
    String? targetBranchId,
    String? targetDeviceId,
    String successMsg = 'تم إرسال الأمر وسينفّذ تلقائياً بالمحل',
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await DeviceSyncService.instance.sendRemoteCommand(
        commandType: commandType,
        payload: payload,
        targetBranchId: targetBranchId,
        targetDeviceId: targetDeviceId,
      );
      _toast(successMsg);
      await _loadFeed();
    } catch (e) {
      _toast('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPriceCommandDialog() async {
    final branches = _feed?.branches ?? const [];
    final sent = await showDialog<bool>(
      context: context,
      builder: (_) => _RemotePriceDialog(
        branches: branches,
        defaultBranchId: _selectedBranchId,
      ),
    );
    if (sent == true) {
      _toast('تم إرسال أمر تعديل السعر');
      await _loadFeed();
    }
  }

  Future<void> _openUserToggleDialog() async {
    final branches = _feed?.branches ?? const [];
    final sent = await showDialog<bool>(
      context: context,
      builder: (_) => _RemoteUserToggleDialog(
        branches: branches,
        defaultBranchId: _selectedBranchId,
      ),
    );
    if (sent == true) {
      _toast('تم إرسال أمر تحديث حالة المستخدم');
      await _loadFeed();
    }
  }

  Future<void> _openSettingsCommandDialog() async {
    final branches = _feed?.branches ?? const [];
    final sent = await showDialog<bool>(
      context: context,
      builder: (_) => _RemoteSettingsDialog(
        branches: branches,
        defaultBranchId: _selectedBranchId,
      ),
    );
    if (sent == true) {
      _toast('تم إرسال أمر تحديث الإعدادات');
      await _loadFeed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: DefaultTabController(
        length: 4,
        child: Scaffold(
          backgroundColor: isDark ? AppTheme.darkCanvasBg : AppTheme.canvasBg,
          appBar: AppBar(
            title: const Text('لوحة المدير العام — إدارة الفروع'),
            backgroundColor: AppTheme.darkTeal,
            foregroundColor: Colors.white,
            actions: [
              IconButton(
                tooltip: 'تحديث الآن',
                onPressed: _loadFeed,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
            bottom: const TabBar(
              isScrollable: true,
              labelColor: AppTheme.lightGold,
              unselectedLabelColor: Colors.white70,
              indicatorColor: AppTheme.lightGold,
              tabs: [
                Tab(icon: Icon(Icons.store_rounded, size: 18), text: 'الفروع'),
                Tab(
                  icon: Icon(Icons.devices_rounded, size: 18),
                  text: 'الأجهزة',
                ),
                Tab(
                  icon: Icon(Icons.history_rounded, size: 18),
                  text: 'سجل الرقابة',
                ),
                Tab(
                  icon: Icon(Icons.admin_panel_settings_rounded, size: 18),
                  text: 'الأوامر عن بُعد',
                ),
              ],
            ),
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              color: AppTheme.dangerRed,
                              size: 40,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: titleColor),
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              onPressed: _loadFeed,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('إعادة المحاولة'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : TabBarView(
                      children: [
                        _buildBranchesTab(isDark, titleColor, mutedColor),
                        _buildDevicesTab(isDark, titleColor, mutedColor),
                        _buildAuditTab(isDark, titleColor, mutedColor),
                        _buildCommandsTab(isDark, titleColor, mutedColor),
                      ],
                    ),
        ),
      ),
    );
  }

  Widget _buildBranchesTab(bool isDark, Color titleColor, Color mutedColor) {
    final feed = _feed!;
    int onlineCount = 0;
    int offlineCount = 0;
    for (final d in feed.devices) {
      final mins = d['minutes_since_sync'];
      final active = d['is_active'] == true;
      if (active && mins is num && mins <= 10) {
        onlineCount++;
      } else {
        offlineCount++;
      }
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _miniStatCard(isDark, 'الفروع', '${feed.branches.length}', AppTheme.primaryTeal),
            _miniStatCard(isDark, 'أجهزة متصلة الآن', '$onlineCount', AppTheme.successGreen),
            _miniStatCard(isDark, 'منقطعة / مجمّدة', '$offlineCount', AppTheme.accentGold),
            _miniStatCard(
              isDark,
              'تنبيهات حرجة (24س)',
              '${feed.critical24h}',
              feed.critical24h > 0 ? AppTheme.dangerRed : AppTheme.primaryTeal,
            ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedButton.icon(
              onPressed: _busy ? null : _addBranchDialog,
              icon: const Icon(Icons.add_business_rounded, size: 19),
              label: const Text('إضافة فرع / محل'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryTeal,
                foregroundColor: Colors.white,
              ),
            ),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => _createPairingForBranch(_selectedBranchId, 'owner'),
              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
              label: const Text('ربط جوال مدير ثانٍ'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ...feed.branches.map((b) {
          final bId = '${b['id'] ?? ''}';
          final stats = feed.branchStats
              .where((s) => '${s['branch_id'] ?? ''}' == bId)
              .toList();
          final bDevices = feed.devices
              .where((d) => '${d['branch_id'] ?? ''}' == bId)
              .toList();

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: AppTheme.cardDecoration(dark: isDark),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.store_rounded, color: AppTheme.primaryTeal),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${b['code'] ?? ''} — ${b['name'] ?? ''}',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                              color: titleColor,
                            ),
                          ),
                          Text(
                            '${b['location'] ?? ''}'.trim().isEmpty
                                ? 'الأجهزة المرتبطة: ${bDevices.length}'
                                : '${b['location']} • الأجهزة: ${bDevices.length}',
                            style: TextStyle(fontSize: 11.5, color: mutedColor),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _createPairingForBranch(bId, 'staff'),
                      icon: const Icon(Icons.qr_code_2_rounded, size: 17),
                      label: const Text('ربط عامل'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.accentGold,
                        foregroundColor: Colors.black87,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (stats.isEmpty)
                  Text(
                    'لا توجد فواتير مرفوعة من هذا الفرع بعد',
                    style: TextStyle(fontSize: 12, color: mutedColor),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: stats.map((st) {
                      final cur = '${st['currency'] ?? 'YER'}';
                      final sales = '${st['sales_total'] ?? 0}';
                      final ret = '${st['returns_total'] ?? 0}';
                      final cnt = '${st['sales_count'] ?? 0}';
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryTeal.withAlpha(24),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          'مبيعات: $sales $cur ($cnt فاتورة) • مرتجع: $ret $cur',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: titleColor,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildDevicesTab(bool isDark, Color titleColor, Color mutedColor) {
    final devices = _feed!.devices;
    if (devices.isEmpty) {
      return Center(
        child: Text('لا توجد أجهزة مرتبطة بعد', style: TextStyle(color: mutedColor)),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: devices.length,
      itemBuilder: (_, i) {
        final d = devices[i];
        final dId = '${d['device_id'] ?? ''}';
        final dName = '${d['device_name'] ?? dId}';
        final role = '${d['device_role'] ?? 'staff'}';
        final platform = '${d['platform'] ?? ''}';
        final active = d['is_active'] == true;
        final actor = '${d['last_actor'] ?? ''}'.trim();
        final branchLabel = _branchNameById('${d['branch_id'] ?? ''}');
        final minsRaw = d['minutes_since_sync'];
        final mins = minsRaw is num ? minsRaw.toInt() : null;

        Color badgeColor = AppTheme.accentGold;
        String badgeText = 'لم يزامن بعد';
        if (!active) {
          badgeColor = AppTheme.dangerRed;
          badgeText = 'مجمّد';
        } else if (mins != null && mins <= 10) {
          badgeColor = AppTheme.successGreen;
          badgeText = 'متصل الآن';
        } else if (mins != null && mins < 60) {
          badgeColor = AppTheme.primaryTeal;
          badgeText = 'منذ $mins د';
        } else if (mins != null) {
          badgeColor = AppTheme.dangerRed;
          badgeText = 'منقطع (${(mins / 60).round()} س)';
        }

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    platform == 'android'
                        ? Icons.phone_android_rounded
                        : Icons.desktop_windows_rounded,
                    color: role == 'owner'
                        ? AppTheme.accentGold
                        : AppTheme.primaryTeal,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$dName (${role == 'owner' ? 'مدير عام' : 'جهاز فرع'})',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                            color: titleColor,
                          ),
                        ),
                        Text(
                          actor.isEmpty
                              ? branchLabel
                              : '$branchLabel • آخر عامل: $actor',
                          style: TextStyle(fontSize: 11.5, color: mutedColor),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withAlpha(35),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(
                      badgeText,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: badgeColor,
                      ),
                    ),
                  ),
                ],
              ),
              if (role != 'owner') ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _sendCommand(
                                commandType: 'lock_pos',
                                payload: {
                                  'reason': 'تم الإقفال مؤقتاً من المدير العام',
                                },
                                targetDeviceId: dId,
                                successMsg: 'تم إرسال أمر قفل نقطة البيع',
                              ),
                      icon: const Icon(Icons.lock_rounded, size: 16),
                      label: const Text('قفل البيع'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _sendCommand(
                                commandType: 'unlock_pos',
                                payload: {},
                                targetDeviceId: dId,
                                successMsg: 'تم إرسال أمر فتح نقطة البيع',
                              ),
                      icon: const Icon(Icons.lock_open_rounded, size: 16),
                      label: const Text('فتح البيع'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _toggleDeviceAccess(dId, !active),
                      icon: Icon(
                        active ? Icons.block_rounded : Icons.check_circle_rounded,
                        size: 16,
                        color: active ? AppTheme.dangerRed : AppTheme.successGreen,
                      ),
                      label: Text(active ? 'تجميد الجهاز' : 'إعادة تفعيل'),
                    ),
                    IconButton(
                      tooltip: 'فصل الجهاز نهائياً',
                      onPressed: _busy
                          ? null
                          : () => _toggleDeviceAccess(dId, false, delete: true),
                      icon: const Icon(
                        Icons.link_off_rounded,
                        color: AppTheme.dangerRed,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildAuditTab(bool isDark, Color titleColor, Color mutedColor) {
    final feed = _feed!;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<String?>(
                value: _selectedBranchId,
                hint: const Text('كل الفروع'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('كل الفروع'),
                  ),
                  ...feed.branches.map(
                    (b) => DropdownMenuItem<String?>(
                      value: '${b['id']}',
                      child: Text('${b['code']} - ${b['name']}'),
                    ),
                  ),
                ],
                onChanged: (v) {
                  setState(() => _selectedBranchId = v);
                  _loadFeed();
                },
              ),
              DropdownButton<String?>(
                value: _selectedSeverity,
                hint: const Text('كل المستويات'),
                items: const [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text('كل المستويات'),
                  ),
                  DropdownMenuItem<String?>(
                    value: 'critical',
                    child: Text('حرج فقط'),
                  ),
                  DropdownMenuItem<String?>(
                    value: 'warning',
                    child: Text('تحذير'),
                  ),
                  DropdownMenuItem<String?>(
                    value: 'info',
                    child: Text('عادي'),
                  ),
                ],
                onChanged: (v) {
                  setState(() => _selectedSeverity = v);
                  _loadFeed();
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: feed.auditLogs.isEmpty
              ? Center(
                  child: Text(
                    'لا توجد حركات رقابة مسجلة مطابقة حالياً',
                    style: TextStyle(color: mutedColor),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: feed.auditLogs.length,
                  itemBuilder: (_, i) {
                    final l = feed.auditLogs[i];
                    final sev = '${l['severity'] ?? 'info'}';
                    Color col = AppTheme.primaryTeal;
                    IconData ic = Icons.info_outline_rounded;
                    if (sev == 'warning') {
                      col = AppTheme.accentGold;
                      ic = Icons.warning_amber_rounded;
                    } else if (sev == 'critical') {
                      col = AppTheme.dangerRed;
                      ic = Icons.security_rounded;
                    }
                    final actor = '${l['actor_username'] ?? ''}'.trim();
                    final refNo = '${l['ref_no'] ?? ''}'.trim();
                    final timeText = '${l['occurred_at'] ?? ''}'
                        .replaceFirst('T', ' ')
                        .split('.')
                        .first;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: AppTheme.cardDecoration(dark: isDark),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(ic, color: col, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${l['summary'] ?? ''}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    color: titleColor,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  [
                                    _branchNameById('${l['branch_id'] ?? ''}'),
                                    if (actor.isNotEmpty) 'العامل: $actor',
                                    if (refNo.isNotEmpty) 'مرجع: $refNo',
                                    timeText,
                                  ].join(' • '),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: mutedColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildCommandsTab(bool isDark, Color titleColor, Color mutedColor) {
    final cmds = _feed!.commands;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: AppTheme.cardDecoration(dark: isDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'إرسال أمر تحكم عن بُعد',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _sendCommand(
                              commandType: 'force_sync',
                              payload: {},
                              targetBranchId: _selectedBranchId,
                              successMsg: 'تم طلب مزامنة فورية من المحلات',
                            ),
                    icon: const Icon(Icons.cloud_sync_rounded, size: 17),
                    label: const Text('إجبار المزامنة الآن'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _busy ? null : _openPriceCommandDialog,
                    icon: const Icon(Icons.price_change_rounded, size: 17),
                    label: const Text('تعديل سعر صنف'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.accentGold,
                      foregroundColor: Colors.black87,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _openUserToggleDialog,
                    icon: const Icon(Icons.manage_accounts_rounded, size: 17),
                    label: const Text('تفعيل / تعطيل عامل'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _openSettingsCommandDialog,
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    label: const Text('تحديث حد الخصم/الضريبة'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _sendCommand(
                              commandType: 'lock_pos',
                              payload: {
                                'reason': 'تم إقفال البيع بأمر الإدارة العامة',
                              },
                              targetBranchId: _selectedBranchId,
                            ),
                    icon: const Icon(Icons.lock_rounded, size: 17, color: AppTheme.dangerRed),
                    label: const Text('قفل كل البيع'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _sendCommand(
                              commandType: 'unlock_pos',
                              payload: {},
                              targetBranchId: _selectedBranchId,
                            ),
                    icon: const Icon(Icons.lock_open_rounded, size: 17, color: AppTheme.successGreen),
                    label: const Text('فتح البيع'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'آخر الأوامر وحالة التنفيذ (${cmds.length})',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: titleColor,
          ),
        ),
        const SizedBox(height: 8),
        ...cmds.map((c) {
          final acks = c['acks'] is List ? c['acks'] as List : const [];
          final type = '${c['command_type'] ?? ''}';
          final targetLabel = _branchNameById('${c['target_branch_id'] ?? ''}');
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: AppTheme.cardDecoration(dark: isDark),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$type  •  $targetLabel',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  acks.isEmpty
                      ? 'الحالة: بانتظار اتصال المحل لتنفيذ الأمر'
                      : acks.map((a) {
                          if (a is! Map) return '';
                          final st = a['status'] == 'executed' ? 'نُفّذ' : 'فشل';
                          return '$st (${a['result_note'] ?? ''})';
                        }).join(' | '),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: acks.isEmpty ? AppTheme.accentGold : mutedColor,
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _miniStatCard(bool isDark, String title, String val, Color accent) {
    final titleColor = isDark ? AppTheme.darkTextPrimary : AppTheme.textDark;
    final mutedColor = isDark ? AppTheme.darkTextMuted : AppTheme.textMuted;
    return Container(
      width: 158,
      padding: const EdgeInsets.all(12),
      decoration: AppTheme.cardDecoration(dark: isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 11, color: mutedColor)),
          const SizedBox(height: 4),
          Text(
            val,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: accent == AppTheme.primaryTeal ? titleColor : accent,
            ),
          ),
        ],
      ),
    );
  }
}

class _AddBranchDialog extends StatefulWidget {
  const _AddBranchDialog();

  @override
  State<_AddBranchDialog> createState() => _AddBranchDialogState();
}

class _AddBranchDialogState extends State<_AddBranchDialog> {
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _locCtrl = TextEditingController();
  bool _saving = false;
  String? _err;

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _locCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _err = null;
    });
    try {
      await DeviceSyncService.instance.createBranch(
        code: _codeCtrl.text,
        name: _nameCtrl.text,
        location: _locCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _err = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('إضافة فرع / محل جديد'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _codeCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'رمز الفرع (مثل BR02)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'اسم الفرع (مثل فرع حدة)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _locCtrl,
              decoration: const InputDecoration(
                labelText: 'العنوان (اختياري)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_err != null) ...[
              const SizedBox(height: 8),
              Text(_err!, style: const TextStyle(color: AppTheme.dangerRed, fontSize: 12)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: _saving ? null : _save,
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }
}

class _RemotePriceDialog extends StatefulWidget {
  final List> branches;
  final String? defaultBranchId;
  const _RemotePriceDialog({required this.branches, this.defaultBranchId});

  @override
  State<_RemotePriceDialog> createState() => _RemotePriceDialogState();
}

class _RemotePriceDialogState extends State<_RemotePriceDialog> {
  final _barcodeCtrl = TextEditingController();
  final _saleCtrl = TextEditingController();
  final _costCtrl = TextEditingController();
  String? _branchId;
  bool _sending = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _branchId = widget.defaultBranchId;
  }

  @override
  void dispose() {
    _barcodeCtrl.dispose();
    _saleCtrl.dispose();
    _costCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _sending = true;
      _err = null;
    });
    try {
      final payload = <String, dynamic>{
        'barcode': _barcodeCtrl.text.trim(),
        if (_saleCtrl.text.trim().isNotEmpty)
          'sale_price': double.tryParse(_saleCtrl.text.trim()),
        if (_costCtrl.text.trim().isNotEmpty)
          'cost_price': double.tryParse(_costCtrl.text.trim()),
      };
      await DeviceSyncService.instance.sendRemoteCommand(
        commandType: 'update_price',
        payload: payload,
        targetBranchId: _branchId,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _err = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تعديل سعر صنف عن بُعد'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String?>(
              value: _branchId,
              decoration: const InputDecoration(
                labelText: 'الفرع المستهدف',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('جميع الفروع'),
                ),
                ...widget.branches.map(
                  (b) => DropdownMenuItem<String?>(
                    value: '${b['id']}',
                    child: Text('${b['code']} - ${b['name']}'),
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _branchId = v),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _barcodeCtrl,
              decoration: const InputDecoration(
                labelText: 'باركود الصنف',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _saleCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'سعر البيع الجديد',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _costCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'سعر الشراء الجديد (اختياري)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_err != null) ...[
              const SizedBox(height: 8),
              Text(_err!, style: const TextStyle(color: AppTheme.dangerRed, fontSize: 12)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: _sending ? null : _submit,
            child: const Text('إرسال'),
          ),
        ],
      ),
    );
  }
}

class _RemoteUserToggleDialog extends StatefulWidget {
  final List> branches;
  final String? defaultBranchId;
  const _RemoteUserToggleDialog({
    required this.branches,
    this.defaultBranchId,
  });

  @override
  State<_RemoteUserToggleDialog> createState() =>
      _RemoteUserToggleDialogState();
}

class _RemoteUserToggleDialogState extends State<_RemoteUserToggleDialog> {
  final _userCtrl = TextEditingController();
  String? _branchId;
  bool _enable = false;
  bool _sending = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _branchId = widget.defaultBranchId;
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _sending = true;
      _err = null;
    });
    try {
      await DeviceSyncService.instance.sendRemoteCommand(
        commandType: 'toggle_user',
        payload: {
          'username': _userCtrl.text.trim(),
          'is_active': _enable,
        },
        targetBranchId: _branchId,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _err = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تفعيل / تعطيل حساب عامل'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String?>(
              value: _branchId,
              decoration: const InputDecoration(
                labelText: 'الفرع المستهدف',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('جميع الفروع'),
                ),
                ...widget.branches.map(
                  (b) => DropdownMenuItem<String?>(
                    value: '${b['id']}',
                    child: Text('${b['code']} - ${b['name']}'),
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _branchId = v),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _userCtrl,
              decoration: const InputDecoration(
                labelText: 'اسم مستخدم العامل (username)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              title: Text(_enable ? 'تفعيل الحساب' : 'تعطيل الحساب'),
              value: _enable,
              onChanged: (v) => setState(() => _enable = v),
            ),
            if (_err != null)
              Text(_err!, style: const TextStyle(color: AppTheme.dangerRed, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: _sending ? null : _submit,
            child: const Text('إرسال'),
          ),
        ],
      ),
    );
  }
}

class _RemoteSettingsDialog extends StatefulWidget {
  final List> branches;
  final String? defaultBranchId;
  const _RemoteSettingsDialog({
    required this.branches,
    this.defaultBranchId,
  });

  @override
  State<_RemoteSettingsDialog> createState() => _RemoteSettingsDialogState();
}

class _RemoteSettingsDialogState extends State<_RemoteSettingsDialog> {
  final _discountCtrl = TextEditingController();
  final _taxCtrl = TextEditingController();
  String? _branchId;
  bool _sending = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _branchId = widget.defaultBranchId;
  }

  @override
  void dispose() {
    _discountCtrl.dispose();
    _taxCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _sending = true;
      _err = null;
    });
    try {
      final payload = <String, dynamic>{
        if (_discountCtrl.text.trim().isNotEmpty)
          'max_discount_pct': _discountCtrl.text.trim(),
        if (_taxCtrl.text.trim().isNotEmpty)
          'tax_rate': _taxCtrl.text.trim(),
      };
      await DeviceSyncService.instance.sendRemoteCommand(
        commandType: 'update_settings',
        payload: payload,
        targetBranchId: _branchId,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _err = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: const Text('تحديث حد الخصم / الضريبة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String?>(
              value: _branchId,
              decoration: const InputDecoration(
                labelText: 'الفرع المستهدف',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('جميع الفروع'),
                ),
                ...widget.branches.map(
                  (b) => DropdownMenuItem<String?>(
                    value: '${b['id']}',
                    child: Text('${b['code']} - ${b['name']}'),
                  ),
                ),
              ],
              onChanged: (v) => setState(() => _branchId = v),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _discountCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'أقصى خصم مسموح % (اختياري)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _taxCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'نسبة الضريبة % (اختياري)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_err != null) ...[
              const SizedBox(height: 8),
              Text(_err!, style: const TextStyle(color: AppTheme.dangerRed, fontSize: 12)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: _sending ? null : _submit,
            child: const Text('إرسال'),
          ),
        ],
      ),
    );
  }
}

class _OwnerQrDialog extends StatefulWidget {
  final PairingTicket ticket;
  final String branchLabel;
  const _OwnerQrDialog({required this.ticket, required this.branchLabel});

  @override
  State<_OwnerQrDialog> createState() => _OwnerQrDialogState();
}

class _OwnerQrDialogState extends State<_OwnerQrDialog> {
  Timer? _timer;
  Duration _remaining = Duration.zero;

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    final left = widget.ticket.expiresAt.difference(DateTime.now());
    if (!mounted) return;
    setState(() => _remaining = left.isNegative ? Duration.zero : left);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final expired = _remaining == Duration.zero;
    final mins = _remaining.inMinutes.toString().padLeft(2, '0');
    final secs = (_remaining.inSeconds % 60).toString().padLeft(2, '0');
    final roleLabel = widget.ticket.targetRole == 'owner'
        ? 'جهاز مدير عام'
        : 'جهاز فرع / عامل';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text('باركود ربط ($roleLabel)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'الفرع: ${widget.branchLabel}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.black12),
              ),
              child: QrImageView(
                data: widget.ticket.toQrPayload(),
                size: 200,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'الرمز اليدوي: ${widget.ticket.pin}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    letterSpacing: 1.4,
                  ),
                ),
                IconButton(
                  tooltip: 'نسخ الرمز لإرساله عبر واتساب',
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: widget.ticket.pin));
                  },
                ),
              ],
            ),
            Text(
              expired
                  ? 'انتهت الصلاحية — أنشئ باركوداً جديداً'
                  : 'صالح لمدة $mins:$secs',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: expired ? AppTheme.dangerRed : AppTheme.successGreen,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }
}
