import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// نموذج جلسة الموظف لاستخدامه داخل شاشات المبيعات والتقارير للتحقق من القيود
class StaffSession {
  final String id;
  final String username;
  final String role; // 'manager' أو 'cashier'
  final bool canDeleteInvoice;
  final bool canEditPrice;
  final bool canViewReports;

  const StaffSession({
    required this.id,
    required this.username,
    required this.role,
    required this.canDeleteInvoice,
    required this.canEditPrice,
    required this.canViewReports,
  });

  bool get isManager => role == 'manager';

  factory StaffSession.fromMap(Map<String, dynamic> map) {
    final isManager = map['role'] == 'manager';
    return StaffSession(
      id: map['id'] as String,
      username: map['username'] as String? ?? '',
      role: map['role'] as String? ?? 'cashier',
      canDeleteInvoice: isManager || map['can_delete_invoice'] == true,
      canEditPrice: isManager || map['can_edit_price'] == true,
      canViewReports: isManager || map['can_view_reports'] == true,
    );
  }
}

class StaffPermissionsScreen extends StatefulWidget {
  final String tenantActivationId;

  const StaffPermissionsScreen({
    super.key,
    required this.tenantActivationId,
  });

  @override
  State<StaffPermissionsScreen> createState() => _StaffPermissionsScreenState();
}

class _StaffPermissionsScreenState extends State<StaffPermissionsScreen> {
  final _supabase = Supabase.instance.client;

  /// تشفير كلمة المرور قبل تخزينها في السيرفر
  String _hashPassword(String username, String plainPassword) {
    final payload =
        '${widget.tenantActivationId}|${username.trim().toLowerCase()}|$plainPassword';
    return sha256.convert(utf8.encode(payload)).toString();
  }

  Future<void> _updateFlag(String staffId, String field, bool value) async {
    try {
      await _supabase
          .from('tenant_staff')
          .update({field: value})
          .eq('id', staffId);
    } catch (e) {
      if (!mounted) return;
      _showMsg('تعذر تحديث الصلاحية: $e', true);
    }
  }

  Future<void> _showAddStaffDialog() async {
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();

    String role = 'cashier';
    bool canDelete = false;
    bool canEditPrice = false;
    bool canViewReports = false;
    bool isSaving = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: const Color(0xFF18222C),
            title: const Text(
              'إضافة مستخدم / كاشير جديد',
              style: TextStyle(color: Colors.white, fontSize: 17),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: userCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'اسم المستخدم (مثال: cashier1)',
                      labelStyle: TextStyle(color: Colors.white70),
                      prefixIcon: Icon(Icons.person, color: Colors.amber),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'كلمة المرور',
                      labelStyle: TextStyle(color: Colors.white70),
                      prefixIcon: Icon(Icons.lock, color: Colors.amber),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: confirmCtrl,
                    obscureText: true,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'تأكيد كلمة المرور',
                      labelStyle: TextStyle(color: Colors.white70),
                      prefixIcon:
                          Icon(Icons.lock_outline, color: Colors.white70),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'cashier', label: Text('كاشير')),
                      ButtonSegment(value: 'manager', label: Text('مدير')),
                    ],
                    selected: {role},
                    onSelectionChanged: (s) {
                      setDialogState(() {
                        role = s.first;
                        if (role == 'manager') {
                          canDelete = true;
                          canEditPrice = true;
                          canViewReports = true;
                        } else {
                          canDelete = false;
                          canEditPrice = false;
                          canViewReports = false;
                        }
                      });
                    },
                  ),
                  if (role == 'cashier') ...[
                    const SizedBox(height: 10),
                    const Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        'صلاحيات وقيود الكاشير:',
                        style: TextStyle(color: Colors.amber, fontSize: 13),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: Colors.amber,
                      title: const Text('السماح بحذف الفواتير',
                          style: TextStyle(color: Colors.white, fontSize: 13)),
                      value: canDelete,
                      onChanged: (v) => setDialogState(() => canDelete = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: Colors.amber,
                      title: const Text('السماح بتعديل الأسعار والخصم',
                          style: TextStyle(color: Colors.white, fontSize: 13)),
                      value: canEditPrice,
                      onChanged: (v) => setDialogState(() => canEditPrice = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: Colors.amber,
                      title: const Text('السماح بعرض التقارير المالية',
                          style: TextStyle(color: Colors.white, fontSize: 13)),
                      value: canViewReports,
                      onChanged: (v) =>
                          setDialogState(() => canViewReports = v),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
                child: const Text('إلغاء',
                    style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amber.shade700,
                  foregroundColor: Colors.black,
                ),
                onPressed: isSaving
                    ? null
                    : () async {
                        final username = userCtrl.text.trim();
                        final pass = passCtrl.text;
                        if (username.isEmpty || pass.length < 4) {
                          _showMsg(
                            'أدخل اسم مستخدم وكلمة مرور من 4 أحرف على الأقل',
                            true,
                          );
                          return;
                        }
                        if (pass != confirmCtrl.text) {
                          _showMsg('كلمة المرور غير متطابقة', true);
                          return;
                        }

                        setDialogState(() => isSaving = true);
                        try {
                          await _supabase.from('tenant_staff').insert({
                            'tenant_activation_id': widget.tenantActivationId,
                            'username': username,
                            'password_hash': _hashPassword(username, pass),
                            'role': role,
                            'can_delete_invoice': canDelete,
                            'can_edit_price': canEditPrice,
                            'can_view_reports': canViewReports,
                          });
                          if (!dialogCtx.mounted) return;
                          Navigator.pop(dialogCtx);
                          _showMsg('تم حفظ المستخدم والصلاحيات بنجاح', false);
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          _showMsg('تعذر الحفظ: $e', true);
                        }
                      },
                child: isSaving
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
        ),
      ),
    );
  }

  Future<void> _showResetPasswordDialog(
      String staffId, String username) async {
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (dialogCtx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: Text(
            'تغيير كلمة مرور: $username',
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: passCtrl,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'كلمة المرور الجديدة',
                  labelStyle: TextStyle(color: Colors.white70),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: confirmCtrl,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'تأكيد كلمة المرور',
                  labelStyle: TextStyle(color: Colors.white70),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('إلغاء',
                  style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.black,
              ),
              onPressed: () async {
                if (passCtrl.text.length < 4 ||
                    passCtrl.text != confirmCtrl.text) {
                  _showMsg('تأكد من تطابق كلمة المرور (4 أحرف فأكثر)', true);
                  return;
                }
                try {
                  await _supabase.from('tenant_staff').update({
                    'password_hash': _hashPassword(username, passCtrl.text),
                  }).eq('id', staffId);
                  if (!dialogCtx.mounted) return;
                  Navigator.pop(dialogCtx);
                  _showMsg('تم تحديث كلمة المرور بنجاح', false);
                } catch (e) {
                  _showMsg('خطأ أثناء التحديث: $e', true);
                }
              },
              child: const Text('تحديث'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteStaff(String staffId, String username) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF18222C),
          title: const Text('حذف المستخدم',
              style: TextStyle(color: Colors.white)),
          content: Text(
            'هل تريد حذف حساب "$username" نهائياً؟',
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء',
                  style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;
    try {
      await _supabase.from('tenant_staff').delete().eq('id', staffId);
      _showMsg('تم حذف المستخدم', false);
    } catch (e) {
      _showMsg('تعذر الحذف: $e', true);
    }
  }

  void _showMsg(String msg, bool isError) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, textDirection: TextDirection.rtl),
        backgroundColor: isError ? Colors.red.shade700 : Colors.teal.shade700,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF101820),
        appBar: AppBar(
          title: const Text('صلاحيات المدير وتقييد الكاشير'),
          backgroundColor: const Color(0xFF18222C),
          centerTitle: true,
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: Colors.amber.shade700,
          foregroundColor: Colors.black,
          onPressed: _showAddStaffDialog,
          icon: const Icon(Icons.person_add),
          label: const Text('إضافة كاشير / مدير'),
        ),
        body: StreamBuilder<List>>(
          stream: _supabase
              .from('tenant_staff')
              .stream(primaryKey: ['id'])
              .eq('tenant_activation_id', widget.tenantActivationId)
              .order('created_at', ascending: false),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(
                child: CircularProgressIndicator(color: Colors.amber),
              );
            }
            if (snapshot.hasError) {
              return Center(
                child: Text(
                  'خطأ في جلب المستخدمين: ${snapshot.error}',
                  style: const TextStyle(color: Colors.redAccent),
                ),
              );
            }

            final list = snapshot.data ?? [];
            if (list.isEmpty) {
              return const Center(
                child: Text(
                  'لم يتم إنشاء حسابات كاشير بعد، اضغط على زر الإضافة بالأسفل',
                  style: TextStyle(color: Colors.white54),
                ),
              );
            }

            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 84),
              itemCount: list.length,
              itemBuilder: (context, index) {
                final item = list[index];
                final id = item['id'] as String;
                final username = item['username'] as String? ?? '';
                final isManager = item['role'] == 'manager';

                return Card(
                  color: const Color(0xFF18222C),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: isManager
                          ? Colors.amber.withValues(alpha: 0.5)
                          : Colors.cyanAccent.withValues(alpha: 0.25),
                    ),
                  ),
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: isManager
                                  ? Colors.amber.shade800
                                  : Colors.teal.shade800,
                              child: Icon(
                                isManager
                                    ? Icons.manage_accounts
                                    : Icons.point_of_sale,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    username,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                  Text(
                                    isManager
                                        ? 'مدير (صلاحيات كاملة)'
                                        : 'كاشير (خاضع للقيود أدناه)',
                                    style: TextStyle(
                                      color: isManager
                                          ? Colors.amberAccent
                                          : Colors.cyanAccent,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'تغيير كلمة المرور',
                              icon: const Icon(Icons.lock_reset,
                                  color: Colors.amber),
                              onPressed: () =>
                                  _showResetPasswordDialog(id, username),
                            ),
                            IconButton(
                              tooltip: 'حذف الحساب',
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.redAccent),
                              onPressed: () => _deleteStaff(id, username),
                            ),
                          ],
                        ),
                        if (!isManager) ...[
                          const Divider(color: Colors.white12, height: 18),
                          SwitchListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.amber,
                            title: const Text('السماح بحذف الفواتير',
                                style: TextStyle(color: Colors.white70)),
                            value: item['can_delete_invoice'] == true,
                            onChanged: (v) =>
                                _updateFlag(id, 'can_delete_invoice', v),
                          ),
                          SwitchListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.amber,
                            title: const Text('السماح بتعديل الأسعار والخصم',
                                style: TextStyle(color: Colors.white70)),
                            value: item['can_edit_price'] == true,
                            onChanged: (v) =>
                                _updateFlag(id, 'can_edit_price', v),
                          ),
                          SwitchListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: Colors.amber,
                            title: const Text('السماح بعرض التقارير المالية',
                                style: TextStyle(color: Colors.white70)),
                            value: item['can_view_reports'] == true,
                            onChanged: (v) =>
                                _updateFlag(id, 'can_view_reports', v),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
