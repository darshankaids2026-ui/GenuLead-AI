import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config.dart';
import 'core/router.dart';
import 'core/theme.dart';
import 'state/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  if (AppConfig.hasSupabase && !AppConfig.looksLikeSecretKey) {
    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: AppConfig.supabasePublishableKey,
      );
    } catch (e) {
      debugPrint('Supabase init failed: $e');
    }
  }
  runApp(
    ProviderScope(
      retry: (_, _) => null, // show errors with a retry button instead of silent retries
      overrides: [prefsProvider.overrideWithValue(prefs)],
      child: const OsteoCareApp(),
    ),
  );
}

class OsteoCareApp extends ConsumerWidget {
  const OsteoCareApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'OsteoCare AI',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      themeMode: ThemeMode.light,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
