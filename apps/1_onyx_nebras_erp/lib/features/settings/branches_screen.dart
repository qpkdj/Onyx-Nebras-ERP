import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/local_db/local_database.dart';
import '../../core/sync_engine/sync_engine.dart';
import '../permissions/staff_permissions_screen.dart';

class BranchesScreen extends StatefulWidget {
  final Map<String, dynamic> activationRecord;
  final StaffSession staffSession;
  final SyncEngine syncEngine;

  const BranchesScreen({
    super.key,
    required this.activationRecord,
    required this.staffSession,
    required this.syncEngine,
  });

  @override
  State<BranchesScreen> createState() => _BranchesScreenState();
}

class _BranchesScreenState extends State<BranchesScreen> {
  final _localDb = LocalDatabase.instance;
  final _lc = LocaleController.instance;

  List> _branches = [];
  bool _isLoading = true;
  String? _loadError;

  String get _tenantId => widget.activationRecord['id']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _loadBranches();
  }

  Future<void> _loadBranches() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final rows = await _localDb.getBranches(_tenantId);
      if (!mounted) return;
      setState(() {
        _branches = rows;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = e.toString();
      });
    }
  }

  Future<void> _openEditor({Map<String, dynamic>? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BranchDialog(
        tenantId: _tenantId,
        isFirstBranch: _branches.isEmpty && existing == null,
        existing: existing,
        onSave: (data) async {
          final result = await _localDb.upsertBranchOffline(
            id: existing?['id'] as String?,
            tenantId: _tenantId,
            nameAr: data['name_ar'] as String,
            nameEn: data['name_en'] as String?,
            code: data['code'] as String?,
            phone: data['phone'] as String?,
            address: data['address'] as String?,
            isMain: data['is_main'] as bool,
            isActive: data['is_active'] as bool,
          );

          final savedId = result['id'] as String;
          final savedIsActive = result['is_active'] == true;
          final currentActive = _lc.activeBranchId.value;

          if (currentActive == null || currentActive.isEmpty) {
            if (savedIsActive) {
              await _lc.setActiveBranch(savedId);
            }
          } else if (currentActive == savedId && !savedIsActive) {
            // إذا تم إيقاف الفرع النشط حالياً، نحول تلقائياً إلى الفرع الرئيسي أو أول فرع نشط
            final activeList = await _localDb.getBranches(
              _tenantId,
              onlyActive: true,
            );
            await _lc.setActiveBranch(
              activeList.isNotEmpty ? activeList.first['id'] as String : null,
            );
          }

          await widget.syncEngine.refreshPendingCount();
          widget.syncEngine.syncNow();
        },
      ),
    );

    if (saved == true) {
      await _loadBranches();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              _lc.tr('branch_saved'),
              textDirection: _lc.direction,
            ),
            backgroundColor: Colors.teal.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: _lc.locale,
      builder: (context, _, __) {
        return Directionality(
          textDirection: _lc.direction,
          child: Scaffold(
            backgroundColor: const Color(0xFF101820),
            appBar: AppBar(
              backgroundColor: const Color(0xFF18222C),
              title: Text(
                _lc.tr('branches'),
                style: const TextStyle(fontSize: 16),
              ),
              actions: [
                TextButton.icon(
                  onPressed: _lc.toggleLanguage,
                  icon: const Icon(
                    Icons.language,
                    color: Colors.cyanAccent,
                    size: 18,
                  ),
                  label: Text(
                    _lc.isArabic ? 'EN' : 'عربي',
                    style: const TextStyle(color: Colors.cyanAccent),
                  ),
                ),
                IconButton(
                  onPressed: _loadBranches,
                  icon: const Icon(Icons.refresh, color: Colors.amber),
                ),
              ],
            ),
            floatingActionButton: widget.staffSession.isManager
                ? FloatingActionButton.extended(
                    backgroundColor: Colors.amber.shade700,
                    foregroundColor: Colors.black,
                    onPressed: () => _openEditor(),
                    icon: const Icon(Icons.add_business_rounded),
                    label: Text(_lc.tr('add_branch')),
                  )
                : null,
            body: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  )
                : _loadError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            _loadError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.redAccent),
                          ),
                        ),
                      )
                    : _branches.isEmpty
                        ? Center(
                            child: Text(
                              _lc.tr('no_branches'),
                              style: const TextStyle(color: Colors.white54),
                            ),
                          )
                        : ValueListenableBuilder<String?>(
                            valueListenable: _lc.activeBranchId,
                            builder: (context, activeId, _) {
                              return ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 12, 12, 84),
                                itemCount: _branches.length,
                                itemBuilder: (_, idx) {
                                  final b = _branches[idx];
                                  final id = b['id'] as String;
                                  final isMain = b['is_main'] == true;
                                  final isActive = b['is_active'] == true;
                                  final isCurrent = activeId == id;

                                  final code = b['code'] as String?;
                                  final phone = b['phone'] as String?;
                                  final address = b['address'] as String?;
                                  final details = <String>[
                                    if (code != null && code.isNotEmpty)
                                      '${_lc.tr('branch_code')}: $code',
                                    if (phone != null && phone.isNotEmpty)
                                      phone,
                                    if (address != null && address.isNotEmpty)
                                      address,
                                  ];

                                  return Card(
                                    color: const Color(0xFF18222C),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      side: BorderSide(
                                        color: isCurrent
                                            ? Colors.tealAccent
                                            : (isMain
                                                ? Colors.amber
                                                    .withValues(alpha: 0.5)
                                                : Colors.white12),
                                      ),
                                    ),
                                    margin: const EdgeInsets.only(bottom: 10),
                                    child: ListTile(
                                      leading: CircleAvatar(
                                        backgroundColor: isMain
                                            ? Colors.amber
                                                .withValues(alpha: 0.2)
                                            : Colors.cyan
                                                .withValues(alpha: 0.15),
                                        child: Icon(
                                          isMain
                                              ? Icons.domain_rounded
                                              : Icons
                                                  .store_mall_directory_rounded,
                                          color: isMain
                                              ? Colors.amber
                                              : Colors.cyanAccent,
                                        ),
                                      ),
                                      title: Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            _lc.pick(
                                              b['name_ar'] as String?,
                                              b['name_en'] as String?,
                                            ),
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          if (isMain)
                                            _badge(
                                              _lc.tr('main_branch'),
                                              Colors.amber,
                                            ),
                                          _badge(
                                            isActive
                                                ? _lc.tr('active')
                                                : _lc.tr('inactive'),
                                            isActive
                                                ? Colors.tealAccent
                                                : Colors.redAccent,
                                          ),
                                          if (isCurrent)
                                            _badge(
                                              _lc.tr('current_branch'),
                                              Colors.cyanAccent,
                                            ),
                                        ],
                                      ),
                                      subtitle: details.isEmpty
                                          ? null
                                          : Padding(
                                              padding:
                                                  const EdgeInsets.only(top: 4),
                                              child: Text(
                                                details.join(' | '),
                                                style: const TextStyle(
                                                  color: Colors.white60,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                      trailing: Wrap(
                                        spacing: 4,
                                        children: [
                                          if (isActive && !isCurrent)
                                            TextButton(
                                              onPressed: () =>
                                                  _lc.setActiveBranch(id),
                                              child: Text(
                                                _lc.tr('set_active_branch'),
                                                style: const TextStyle(
                                                  color: Colors.tealAccent,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                          if (widget.staffSession.isManager)
                                            IconButton(
                                              tooltip: _lc.tr('edit'),
                                              icon: const Icon(
                                                Icons.edit,
                                                color: Colors.cyanAccent,
                                              ),
                                              onPressed: () =>
                                                  _openEditor(existing: b),
                                            ),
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
      },
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 10.5)),
    );
  }
}

class _BranchDialog extends StatefulWidget {
  final String tenantId;
  final bool isFirstBranch;
  final Map<String, dynamic>? existing;
  final Future<void> Function(Map<String, dynamic> data) onSave;

  const _BranchDialog({
    required this.tenantId,
    required this.isFirstBranch,
    required this.onSave,
    this.existing,
  });

  @override
  State<_BranchDialog> createState() => _BranchDialogState();
}

class _BranchDialogState extends State<_BranchDialog> {
  final _lc = LocaleController.instance;
  late final TextEditingController _nameArCtrl;
  late final TextEditingController _nameEnCtrl;
  late final TextEditingController _codeCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _addressCtrl;

  late bool _isMain;
  late bool _isActive;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameArCtrl = TextEditingController(text: e?['name_ar'] as String? ?? '');
    _nameEnCtrl = TextEditingController(text: e?['name_en'] as String? ?? '');
    _codeCtrl = TextEditingController(text: e?['code'] as String? ?? '');
    _phoneCtrl = TextEditingController(text: e?['phone'] as String? ?? '');
    _addressCtrl = TextEditingController(text: e?['address'] as String? ?? '');
    _isMain = e != null ? (e['is_main'] == true) : widget.isFirstBranch;
    _isActive = e != null ? (e['is_active'] == true) : true;
  }

  @override
  void dispose() {
    _nameArCtrl.dispose();
    _nameEnCtrl.dispose();
    _codeCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_nameArCtrl.text.trim().isEmpty) {
      setState(() => _error = _lc.tr('required_name_ar'));
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.onSave({
        'name_ar': _nameArCtrl.text.trim(),
        'name_en': _nameEnCtrl.text.trim(),
        'code': _codeCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'is_main': _isMain,
        'is_active': _isMain ? true : _isActive,
      });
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
    return Directionality(
      textDirection: _lc.direction,
      child: AlertDialog(
        backgroundColor: const Color(0xFF18222C),
        title: Text(
          widget.existing == null
              ? _lc.tr('add_branch')
              : _lc.tr('edit_branch'),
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
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: _lc.tr('branch_name_ar'),
                    labelStyle: const TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nameEnCtrl,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: _lc.tr('branch_name_en'),
                    labelStyle: const TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _codeCtrl,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.cyanAccent),
                        decoration: InputDecoration(
                          labelText: _lc.tr('branch_code'),
                          labelStyle: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _phoneCtrl,
                        keyboardType: TextInputType.phone,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: _lc.tr('phone'),
                          labelStyle: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _addressCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: _lc.tr('address'),
                    labelStyle: const TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  value: _isMain,
                  activeColor: Colors.amber,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _lc.tr('main_branch'),
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                  ),
                  onChanged: (v) => setState(() {
                    _isMain = v;
                    if (v) _isActive = true;
                  }),
                ),
                SwitchListTile(
                  value: _isActive,
                  activeColor: Colors.tealAccent,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _lc.tr('active'),
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                  ),
                  onChanged: _isMain
                      ? null
                      : (v) => setState(() => _isActive = v),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: Text(
              _lc.tr('cancel'),
              style: const TextStyle(color: Colors.white54),
            ),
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
                : Text(_lc.tr('save')),
          ),
        ],
      ),
    );
  }
}
