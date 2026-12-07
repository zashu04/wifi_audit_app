import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'controllers/audit_state_controller.dart';
import 'theme/app_theme.dart';
import 'screens/home_screen.dart';
import 'screens/checklist_screen.dart';
import 'screens/history_screen.dart';
import 'screens/template_manager_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Set system UI overlay style for high-contrast light mode
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.white,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  // Initialize and load persisted templates from SQLite before UI renders
  await AuditStateController.instance.loadTemplates();

  runApp(const WifiAuditApp());
}

class WifiAuditApp extends StatelessWidget {
  const WifiAuditApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mobile Network Auditor',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      initialRoute: '/home',
      routes: {
        '/home': (context) => const HomeScreen(),
        '/checklist': (context) => const ChecklistScreen(),
        '/history': (context) => const HistoryScreen(),
        '/template_manager': (context) => const TemplateManagerScreen(),
      },
    );
  }
}
