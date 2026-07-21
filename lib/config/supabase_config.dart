/// Supabase project credentials.
///
/// Project URL is set below. Replace [publishableKey] with your anon/public key
/// from Supabase Dashboard → Project Settings → API.
///
/// TODO: Paste your Supabase anon key into [publishableKey] before running uploads.
/// Do NOT put the service-role key here — it must never ship in the client app.
class SupabaseConfig {
  static const String url = 'https://nbiplnkkivlpmdnsczqv.supabase.co';

  // TODO: Replace with your Supabase anon (public) key from Dashboard → API.
  static const String publishableKey =
      'sb_publishable_qEjvxJcwYRXyGSa8Fuifwg_Qz6Ly_au';

  static bool get isConfigured =>
      url.isNotEmpty &&
      publishableKey.isNotEmpty &&
      publishableKey != 'YOUR_SUPABASE_ANON_KEY';
}
