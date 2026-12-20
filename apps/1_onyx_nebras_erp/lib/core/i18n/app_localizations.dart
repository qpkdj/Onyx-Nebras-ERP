import 'package:flutter/material.dart';
import '../local_db/local_database.dart';

class LocaleController {
  LocaleController._();
  static final LocaleController instance = LocaleController._();

  static const String _metaKey = 'app_locale';
  static const String _activeBranchMetaKey = 'active_branch_id';

  final ValueNotifier<Locale> locale = ValueNotifier<Locale>(const Locale('ar'));
  final ValueNotifier<String?> activeBranchId = ValueNotifier<String?>(null);

  bool get isArabic => locale.value.languageCode == 'ar';
  TextDirection get direction => isArabic ? TextDirection.rtl : TextDirection.ltr;

  Future<void> init() async {
    final savedCode = await LocalDatabase.instance.getMeta(_metaKey);
    if (savedCode != null && (savedCode == 'en' || savedCode == 'ar')) {
      locale.value = Locale(savedCode);
    }

    final savedBranch =
        await LocalDatabase.instance.getMeta(_activeBranchMetaKey);
    activeBranchId.value =
        (savedBranch != null && savedBranch.isNotEmpty) ? savedBranch : null;
  }

  Future<void> setLanguage(String languageCode) async {
    final normalized = languageCode == 'en' ? 'en' : 'ar';
    if (locale.value.languageCode == normalized) return;
    locale.value = Locale(normalized);
    await LocalDatabase.instance.setMeta(_metaKey, normalized);
  }

  Future<void> toggleLanguage() async {
    await setLanguage(isArabic ? 'en' : 'ar');
  }

  Future<void> setActiveBranch(String? branchId) async {
    final normalized =
        (branchId != null && branchId.isNotEmpty) ? branchId : null;
    activeBranchId.value = normalized;
    await LocalDatabase.instance
        .setMeta(_activeBranchMetaKey, normalized ?? '');
  }

  /// جلب نص مترجم من القاموس
  String tr(String key) {
    final lang = locale.value.languageCode;
    final entry = _dict[key];
    if (entry == null) return key;
    return entry[lang] ?? entry['ar'] ?? key;
  }

  /// اختيار الاسم العربي أو الإنجليزي لسجل قاعدة البيانات حسب اللغة الحالية
  String pick(String? ar, String? en) {
    if (!isArabic && en != null && en.trim().isNotEmpty) {
      return en.trim();
    }
    return (ar ?? en ?? '').trim();
  }

  static const Map<String, Map<String, String>> _dict = {
    'app_name': {'ar': 'أونكس نبراس ERP', 'en': 'Onyx Nebras ERP'},
    'branches': {'ar': 'إدارة الفروع', 'en': 'Branches Management'},
    'add_branch': {'ar': 'إضافة فرع', 'en': 'Add Branch'},
    'edit_branch': {'ar': 'تعديل بيانات الفرع', 'en': 'Edit Branch'},
    'branch_name_ar': {'ar': 'اسم الفرع (عربي) *', 'en': 'Branch Name (AR) *'},
    'branch_name_en': {'ar': 'اسم الفرع (إنجليزي)', 'en': 'Branch Name (EN)'},
    'branch_code': {'ar': 'رمز الفرع', 'en': 'Branch Code'},
    'phone': {'ar': 'رقم الهاتف', 'en': 'Phone'},
    'address': {'ar': 'العنوان', 'en': 'Address'},
    'main_branch': {'ar': 'الفرع الرئيسي', 'en': 'Main Branch'},
    'active': {'ar': 'نشط', 'en': 'Active'},
    'inactive': {'ar': 'موقوف', 'en': 'Inactive'},
    'set_active_branch': {'ar': 'اعتماد كفرع حالي', 'en': 'Set as Active'},
    'current_branch': {'ar': 'الفرع النشط حالياً', 'en': 'Current Branch'},
    'no_branches': {
      'ar': 'لا توجد فروع مسجلة بعد — اضغط "إضافة فرع"',
      'en': 'No branches yet — tap "Add Branch"',
    },
    'language': {'ar': 'اللغة', 'en': 'Language'},
    'save': {'ar': 'حفظ', 'en': 'Save'},
    'cancel': {'ar': 'إلغاء', 'en': 'Cancel'},
    'edit': {'ar': 'تعديل', 'en': 'Edit'},
    'required_name_ar': {
      'ar': 'يرجى إدخال الاسم العربي للفرع',
      'en': 'Please enter the Arabic branch name',
    },
    'branch_saved': {
      'ar': 'تم حفظ الفرع ومزامنته',
      'en': 'Branch saved and queued for sync',
    },
    'switch_language': {'ar': 'تغيير إلى الإنجليزية', 'en': 'Switch to Arabic'},
  };
}
