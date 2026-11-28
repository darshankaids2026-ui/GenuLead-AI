/// Build-time configuration, passed with --dart-define. Nothing secret is
/// stored in the source: the publishable key is safe to ship in an app, but
/// it still comes from the build command so it never lands in git.
///
///   flutter run \
///     --dart-define=SUPABASE_URL=https://YOUR-PROJECT.supabase.co \
///     --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
///
/// Never pass the secret / service_role key: the app only needs read access
/// to sensor_readings, the readings_buckets RPC and the ai-recommend function.
class AppConfig {
  AppConfig._();

  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabasePublishableKey =
      String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

  /// True when both values were given at build time.
  static bool get hasSupabase =>
      supabaseUrl.startsWith('https://') && supabasePublishableKey.isNotEmpty;

  /// A secret key would give the app full database access. Refuse it.
  static bool get looksLikeSecretKey =>
      supabasePublishableKey.startsWith('sb_secret_') ||
      supabasePublishableKey.contains('service_role');

  static const defaultDeviceId = 'esp32-leg-01';

  /// A device counts as online when its newest row is younger than this.
  static const onlineWindow = Duration(seconds: 30);

  /// Live rows are replayed at this rate (the ESP32 sends ~2 s batches).
  static const replayInterval = Duration(milliseconds: 200);

  /// Live chart length.
  static const liveWindow = Duration(seconds: 60);
}
