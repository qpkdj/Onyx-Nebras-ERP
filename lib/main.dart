import 'package:flutter/material.dart';
import 'theme/app_theme.dart';
import 'database/db_helper.dart';
import 'screens/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DbHelper.instance.database;
  runApp(const OnyxNebrasApp());
}

class OnyxNebrasApp extends StatelessWidget {
  const OnyxNebrasApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Onyx Nebras Ultra ERP',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: const LoginScreen(),
    );
  }
}
