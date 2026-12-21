class AppConfig {
  AppConfig._();

  static const String _rawSupabaseUrl =
      String.fromEnvironment('SUPABASE_URL', defaultValue: '');
  static const String _rawSupabaseAnonKey =
      String.fromEnvironment('SUPABASE_ANON_KEY', defaultValue: '');

  static String get supabaseUrl => _cleanValue(_rawSupabaseUrl).replaceAll(RegExp(r'/+$'), '');
  static String get supabaseAnonKey => _cleanValue(_rawSupabaseAnonKey);

  static bool get isSupabaseConfigured {
    final String url = supabaseUrl;
    final String key = supabaseAnonKey;
    return url.startsWith('https://') && key.length > 20;
  }

  static String _cleanValue(String input) {
    var out = input.trim();
    if ((out.startsWith('"') && out.endsWith('"')) ||
        (out.startsWith("'") && out.endsWith("'"))) {
      if (out.length >= 2) {
        out = out.substring(1, out.length - 1).trim();
      }
    }
    return out;
  }
}
