import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('إعدادات النظام', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
          child: const Column(
            children: [
              ListTile(leading: Icon(Icons.business, color: AppTheme.primaryTeal), title: Text('اسم المنشأة'), subtitle: Text('Onyx Nebras Ultra ERP')),
              Divider(),
              ListTile(leading: Icon(Icons.attach_money, color: AppTheme.primaryTeal), title: Text('العملة الافتراضية'), subtitle: Text('الدولار / الريال اليمني')),
              Divider(),
              ListTile(leading: Icon(Icons.print, color: AppTheme.primaryTeal), title: Text('إعدادات الطابعة الحرارية'), subtitle: Text('جاهز للربط في المرحلة القادمة')),
              Divider(),
              ListTile(leading: Icon(Icons.cloud_sync, color: AppTheme.primaryTeal), title: Text('المزامنة السحابية (Supabase)'), subtitle: Text('جاهز للربط في المرحلة القادمة')),
            ],
          ),
        ),
      ],
    );
  }
}
