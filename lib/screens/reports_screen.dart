import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final reports = [
      {'title': 'الميزانية العمومية', 'desc': 'الأصول والخصوم وحقوق الملكية', 'icon': Icons.balance},
      {'title': 'قائمة الأرباح والخسائر', 'desc': 'صافي الدخل خلال الفترة', 'icon': Icons.trending_up},
      {'title': 'ميزان المراجعة', 'desc': 'أرصدة جميع الحسابات بالأرقام', 'icon': Icons.fact_check_outlined},
      {'title': 'كشف حساب تفصيلي', 'desc': 'حركة عميل أو مورد أو صندوق', 'icon': Icons.receipt_long},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('القوائم والتقارير المالية', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: reports.map((r) {
            return Container(
              width: 280,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppTheme.primaryTeal.withOpacity(0.12),
                    child: Icon(r['icon'] as IconData, color: AppTheme.primaryTeal),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r['title'] as String, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        Text(r['desc'] as String, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ],
    );
  }
}
