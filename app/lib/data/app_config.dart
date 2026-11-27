import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase connection. Values come from --dart-define at build time
/// (SUPABASE_URL, SUPABASE_ANON_KEY) or from the Settings screen. Only the
/// publishable/anon key belongs in the app, never the service_role key.
class AppConfig {
  static const _envUrl = String.fromEnvironment('SUPABASE_URL');
  static const _envKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static bool supabaseReady = false;

  static Future<(String, String)> load(SharedPreferences p) async => (
    p.getString('supabase_url') ?? _envUrl,
    p.getString('supabase_key') ?? _envKey,
  );

  static Future<void> initSupabase(SharedPreferences p) async {
    final (url, key) = await load(p);
    if (url.isEmpty || key.isEmpty) return;
    try {
      await Supabase.initialize(url: url, publishableKey: key);
      supabaseReady = true;
    } catch (_) {
      supabaseReady = false;
    }
  }

  static SupabaseClient? get client =>
      supabaseReady ? Supabase.instance.client : null;
}
