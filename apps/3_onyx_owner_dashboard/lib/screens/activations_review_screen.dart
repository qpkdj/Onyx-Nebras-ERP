import 'package:flutter/material.dart';
import 'package:onyx_core/sectors_config.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../owner_utils.dart';

class ActivationsReviewScreen extends StatefulWidget {
  final String? focusedActivationId;
  final VoidCallback onClearFocus;

  const ActivationsReviewScreen({
    super.key,
    this.focusedActivationId,
    required this.onClearFocus,
  });

  @override
  State<ActivationsReviewScreen> createState() =>
      _ActivationsReviewScreenState();
}

class _ActivationsReviewScreenState extends State<ActivationsReviewScreen> {
  final _supabase = Supabase.instance.client;
  final _searchCtrl = TextEditingController();

  late final Stream<List>> _activationsStream;
  String _filter = 'all'; // all | unverified | active | suspended | revoked
  String? _autoOpenedId;

  @override
  void initState() {
    super.initState();
    _activationsStream = _supabase
        .from('erp_activations')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _openDetails(Map<String, dynamic> row) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: OwnerColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ActivationDetailSheet(activation: row),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم، الهوية، الهاتف، HWID، أو السريال...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchCtrl.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              _chip('all', 'الكل'),
              const SizedBox(width: 8),
              _chip('unverified', 'بانتظار التوثيق'),
              const SizedBox(width: 8),
              _chip('active', 'نشط'),
              const SizedBox(width: 8),
              _chip('suspended', 'موقوف'),
              const SizedBox(width: 8),
              _chip('revoked', 'ملغى'),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<List>>(
            stream: _activationsStream,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Text(
                    'خطأ في قراءة التفعيلات: ${snapshot.error}',
                    style: const TextStyle(color: OwnerColors.danger),
                  ),
                );
              }

              final allRows = snapshot.data ?? const [];

              // فتح تلقائي للسجل القادم من الضغط على إشعار
              final focusId = widget.focusedActivationId;
              if (focusId != null &&
                  focusId.isNotEmpty &&
                  focusId != _autoOpenedId) {
                Map<String, dynamic>? match;
                for (final r in allRows) {
                  if (r['id']?.toString() == focusId) {
                    match = r;
                    break;
                  }
                }
                if (match != null) {
                  _autoOpenedId = focusId;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    widget.onClearFocus();
                    _openDetails(match!);
                  });
                }
              }

              final query = _searchCtrl.text.trim().toLowerCase();
              final filtered = allRows.where((r) {
                final status = resolveActivationStatus(r);
                final verified = r['is_verified_by_owner'] == true;

                if (_filter == 'unverified' && verified) return false;
                if (_filter == 'active' && status != 'active') return false;
                if (_filter == 'suspended' && status != 'suspended') {
                  return false;
                }
                if (_filter == 'revoked' && status != 'revoked') return false;

                if (query.isNotEmpty) {
                  final haystack = [
                    r['full_name_id'],
                    r['national_id'],
                    r['phone_number'],
                    r['device_hwid'],
                    r['license_serial'],
                    r['google_account'],
                    r['sector_id'],
                  ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
                  if (!haystack.contains(query)) return false;
                }
                return true;
              }).toList();

              if (filtered.isEmpty) {
                return const Center(
                  child: Text(
                    'لا توجد طلبات مطابقة',
                    style: TextStyle(color: OwnerColors.textMuted),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: filtered.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final r = filtered[index];
                  final sector = OnyxSectorsConfig.resolveById(
                    r['sector_id']?.toString(),
                  );
                  final status = resolveActivationStatus(r);
                  final verified = r['is_verified_by_owner'] == true;
                  final hasKyc =
                      (r['id_front_url']?.toString().trim().isNotEmpty ??
                              false) ||
                          (r['id_back_url']?.toString().trim().isNotEmpty ??
                              false);

                  return Material(
                    color: OwnerColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _openDetails(r),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: verified
                                ? OwnerColors.border
                                : OwnerColors.gold.withAlpha(110),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor:
                                      sector.accentColor.withAlpha(40),
                                  child: Icon(
                                    sector.icon,
                                    color: sector.accentColor,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        r['full_name_id']?.toString() ??
                                            'بدون اسم',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                      Text(
                                        '${sector.name(isArabic: true)} • ${r['platform'] ?? '-'}',
                                        style: const TextStyle(
                                          color: OwnerColors.textMuted,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                _StatusBadge(status: status),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                _MiniChip(
                                  icon: Icons.memory_rounded,
                                  label: r['device_hwid']?.toString() ?? '-',
                                ),
                                if (r['license_serial'] != null &&
                                    r['license_serial']
                                        .toString()
                                        .trim()
                                        .isNotEmpty)
                                  _MiniChip(
                                    icon: Icons.vpn_key_rounded,
                                    label: r['license_serial'].toString(),
                                    color: OwnerColors.gold,
                                  ),
                                _MiniChip(
                                  icon: verified
                                      ? Icons.verified_rounded
                                      : Icons.hourglass_bottom_rounded,
                                  label: verified ? 'موثّق' : 'غير موثّق',
                                  color: verified
                                      ? OwnerColors.teal
                                      : OwnerColors.warning,
                                ),
                                if (hasKyc)
                                  const _MiniChip(
                                    icon: Icons.badge_rounded,
                                    label: 'صور هوية مرفقة',
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _chip(String value, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _filter == value,
      onSelected: (_) => setState(() => _filter = value),
    );
  }
}

class _ActivationDetailSheet extends StatefulWidget {
  final Map<String, dynamic> activation;

  const _ActivationDetailSheet({required this.activation});

  @override
  State<_ActivationDetailSheet> createState() => _ActivationDetailSheetState();
}

class _ActivationDetailSheetState extends State<_ActivationDetailSheet> {
  final _supabase = Supabase.instance.client;
  late Map<String, dynamic> _data;
  bool _busy = false;
  Future<String?>? _frontFuture;
  Future<String?>? _backFuture;

  @override
  void initState() {
    super.initState();
    _data = Map<String, dynamic>.from(widget.activation);
    _frontFuture = _signKycPath(_data['id_front_url']?.toString());
    _backFuture = _signKycPath(_data['id_back_url']?.toString());
  }

  Future<String?> _signKycPath(String? rawPath) async {
    final clean = normalizeKycObjectPath(rawPath);
    if (clean == null) return null;
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      return clean;
    }
    return _supabase.storage.from('kyc_documents').createSignedUrl(clean, 300);
  }

  Future<void> _review({bool? verified, String? status}) async {
    final id = _data['id']?.toString() ?? '';
    if (id.isEmpty) return;

    setState(() => _busy = true);
    try {
      final res = await _supabase.functions.invoke(
        'license_generator',
        body: {
          'action': 'review',
          'activation_id': id,
          if (verified != null) 'is_verified_by_owner': verified,
          if (status != null) 'status': status,
        },
      );
      final body = res.data;
      if (body is Map && body['activation'] is Map) {
        setState(() {
          _data = Map<String, dynamic>.from(body['activation'] as Map);
        });
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم تحديث حالة التفعيل بنجاح')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر التحديث: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generateSerialNow() async {
    setState(() => _busy = true);
    try {
      final res = await _supabase.functions.invoke(
        'license_generator',
        body: {
          'action': 'generate',
          'device_hwid': _data['device_hwid'],
          'platform': _data['platform'] ?? 'android',
          'sector_id': _data['sector_id'] ?? 'mobile_electronics',
          'full_name_id': _data['full_name_id'],
          'national_id': _data['national_id'],
          'id_front_url': _data['id_front_url'],
          'id_back_url': _data['id_back_url'],
          'country_code': _data['country_code'] ?? '+967',
          'phone_number': _data['phone_number'],
          'google_account': _data['google_account'],
          if (_data['agent_id'] != null) 'agent_id': _data['agent_id'],
          if (_data['tenant_id'] != null) 'tenant_id': _data['tenant_id'],
          'send_to_chat': true,
        },
      );
      final body = res.data;
      if (body is Map && body['activation'] is Map) {
        setState(() {
          _data = Map<String, dynamic>.from(body['activation'] as Map);
        });
      }
      if (!mounted) return;
      final serial = _data['license_serial']?.toString() ?? '';
      if (serial.isNotEmpty) {
        await copyTextWithSnack(
          context,
          serial,
          'تم توليد السريال ونسخه: $serial',
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشل توليد السريال: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openFullImage(String url, String title) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              maxScale: 5,
              child: Center(
                child: Image.network(
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.broken_image_rounded,
                    color: Colors.white54,
                    size: 64,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
            Positioned(
              top: 16,
              left: 16,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(title),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kycCard(String label, Future<String?>? future) {
    return Expanded(
      child: FutureBuilder<String?>(
        future: future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Container(
              height: 120,
              decoration: BoxDecoration(
                color: OwnerColors.surfaceLight,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Center(child: CircularProgressIndicator()),
            );
          }
          if (snap.hasError || snap.data == null) {
            return Container(
              height: 120,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: OwnerColors.surfaceLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: OwnerColors.border),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.badge_outlined,
                    color: OwnerColors.textMuted,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    snap.hasError ? 'تعذّر تحميل $label' : 'لا توجد $label',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 11,
                      color: OwnerColors.textMuted,
                    ),
                  ),
                ],
              ),
            );
          }

          final url = snap.data!;
          return GestureDetector(
            onTap: () => _openFullImage(url, label),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  Image.network(
                    url,
                    height: 120,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      height: 120,
                      color: OwnerColors.surfaceLight,
                      child: const Icon(Icons.broken_image_rounded),
                    ),
                  ),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    color: Colors.black54,
                    child: Text(
                      '$label (اضغط للتكبير)',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _infoRow(String label, dynamic value, {bool copyable = false}) {
    final text = (value ?? '').toString().trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: const TextStyle(
                color: OwnerColors.textMuted,
                fontSize: 13,
              ),
            ),
          ),
          Expanded(
            child: Text(
              text.isEmpty ? '-' : text,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          if (copyable && text.isNotEmpty)
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  copyTextWithSnack(context, text, 'تم النسخ: $label'),
              icon: const Icon(Icons.copy_rounded, size: 17),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sector = OnyxSectorsConfig.resolveById(_data['sector_id']?.toString());
    final status = resolveActivationStatus(_data);
    final verified = _data['is_verified_by_owner'] == true;
    final serial = (_data['license_serial'] ?? '').toString().trim();

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.96,
      minChildSize: 0.5,
      expand: false,
      builder: (_, scrollCtrl) => ListView(
        controller: scrollCtrl,
        padding: const EdgeInsets.all(18),
        children: [
          Center(
            child: Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: OwnerColors.border,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  _data['full_name_id']?.toString() ?? 'تفاصيل المستخدم',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _StatusBadge(status: status),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'صور الهوية (روابط مؤقتة محمية)',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: OwnerColors.gold,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _kycCard('وجه الهوية', _frontFuture),
              const SizedBox(width: 10),
              _kycCard('خلف الهوية', _backFuture),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: OwnerColors.border),
          _infoRow('القطاع', sector.name(isArabic: true)),
          _infoRow('رقم الهوية', _data['national_id'], copyable: true),
          _infoRow(
            'الهاتف',
            '${_data['country_code'] ?? ''} ${_data['phone_number'] ?? ''}'.trim(),
            copyable: true,
          ),
          _infoRow('حساب Google', _data['google_account'], copyable: true),
          _infoRow('بصمة الجهاز HWID', _data['device_hwid'], copyable: true),
          _infoRow('المنصة', _data['platform']),
          _infoRow('السريال', serial, copyable: true),
          _infoRow('تاريخ الإنشاء', formatOnyxDateTime(_data['created_at'])),
          if (_data['expires_at'] != null)
            _infoRow('تاريخ الانتهاء', formatOnyxDateTime(_data['expires_at'])),
          const SizedBox(height: 18),
          if (_busy)
            const Center(child: CircularProgressIndicator())
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (serial.isEmpty)
                  FilledButton.icon(
                    onPressed: _generateSerialNow,
                    icon: const Icon(Icons.vpn_key_rounded),
                    label: const Text('توليد سريال وتفعيل'),
                  ),
                if (!verified)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: OwnerColors.teal,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: () => _review(verified: true, status: 'active'),
                    icon: const Icon(Icons.check_circle_rounded),
                    label: const Text('اعتماد وتوثيق الهوية'),
                  ),
                if (status != 'suspended')
                  OutlinedButton.icon(
                    onPressed: () => _review(status: 'suspended'),
                    icon: const Icon(
                      Icons.pause_circle_rounded,
                      color: OwnerColors.warning,
                    ),
                    label: const Text('إيقاف مؤقت'),
                  ),
                if (status == 'suspended' || status == 'revoked')
                  OutlinedButton.icon(
                    onPressed: () => _review(status: 'active'),
                    icon: const Icon(
                      Icons.play_circle_rounded,
                      color: OwnerColors.teal,
                    ),
                    label: const Text('إعادة تفعيل'),
                  ),
                if (status != 'revoked')
                  OutlinedButton.icon(
                    onPressed: () => _review(status: 'revoked'),
                    icon: const Icon(
                      Icons.block_rounded,
                      color: OwnerColors.danger,
                    ),
                    label: const Text('إلغاء الترخيص'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;

  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final c = statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withAlpha(35),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.withAlpha(120)),
      ),
      child: Text(
        statusLabelAr(status),
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.bold),
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _MiniChip({
    required this.icon,
    required this.label,
    this.color = OwnerColors.textMuted,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: OwnerColors.surfaceLight,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11, color: color)),
        ],
      ),
    );
  }
}
