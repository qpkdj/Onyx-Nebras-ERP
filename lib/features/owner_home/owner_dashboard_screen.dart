import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../live_notifications/live_notifications_tab.dart';
import '../agents_directory/agents_directory_tab.dart';
import '../activations_audit/activations_audit_tab.dart';

class OwnerDashboardScreen extends StatefulWidget {
  const OwnerDashboardScreen({super.key});

  @override
  State<OwnerDashboardScreen> createState() => _OwnerDashboardScreenState();
}

class _OwnerDashboardScreenState extends State<OwnerDashboardScreen> {
  final _supabase = Supabase.instance.client;
  int _currentIndex = 0;

  void _switchTab(int index) {
    setState(() => _currentIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      LiveNotificationsTab(
        onOpenTab: _switchTab,
      ),
      const AgentsDirectoryTab(),
      const ActivationsAuditTab(),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF101820),
        appBar: AppBar(
          backgroundColor: const Color(0xFF18222C),
          centerTitle: true,
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'packages/onyx_core/lib/logo/owner_icon.jpeg',
                  width: 34,
                  height: 34,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.admin_panel_settings, color: Colors.amber),
                ),
              ),
              const SizedBox(width: 10),
              const Text(
                'لوحة تحكم المطور - Onyx Nebras',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        body: IndexedStack(
          index: _currentIndex,
          children: tabs,
        ),
        bottomNavigationBar: StreamBuilder<List>>(
          stream: _supabase
              .from('owner_notifications')
              .stream(primaryKey: ['id'])
              .eq('is_read', false),
          builder: (context, snapshot) {
            final unreadCount = snapshot.data?.length ?? 0;
            return NavigationBar(
              backgroundColor: const Color(0xFF18222C),
              indicatorColor: Colors.amber.shade700.withValues(alpha: 0.25),
              selectedIndex: _currentIndex,
              onDestinationSelected: _switchTab,
              destinations: [
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: unreadCount > 0,
                    label: Text('$unreadCount'),
                    child: const Icon(Icons.notifications_outlined, color: Colors.white70),
                  ),
                  selectedIcon: Badge(
                    isLabelVisible: unreadCount > 0,
                    label: Text('$unreadCount'),
                    child: const Icon(Icons.notifications, color: Colors.amber),
                  ),
                  label: 'الإشعارات',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.support_agent_outlined, color: Colors.white70),
                  selectedIcon: Icon(Icons.support_agent, color: Colors.amber),
                  label: 'الوكلاء والدردشة',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.verified_user_outlined, color: Colors.white70),
                  selectedIcon: Icon(Icons.verified_user, color: Colors.amber),
                  label: 'مراجعة التفعيلات',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
