// TOTP two-factor authentication (2FA) for the Admin App.
//
// Written against supabase_flutter ^2.5.0 as resolved in CI
// (gotrue 2.27.x): the MFA types are the AuthMFA* names, the
// assurance level is the AuthenticatorAssuranceLevels enum, and
// listFactors().totp holds VERIFIED factors only.
//
// SECURITY NOTES:
// * Enrollment is opt-in only. Password-only sign-in keeps working
//   until the admin enrolls a TOTP factor in Settings.
// * Only a VERIFIED factor ever triggers the extra code screen at
//   sign-in. A half-finished (unverified) enrollment never blocks
//   sign-in, and the Setup screen offers to cancel it.
// * Unenrolling a VERIFIED factor needs an AAL2 session (GoTrue
//   rule), so disabling 2FA verifies a current TOTP code first.
// * TOTP must first be enabled in the Supabase project:
//   Dashboard -> Authentication -> MFA -> TOTP. If it is not enabled,
//   enroll() throws an AuthException; the UI turns that into a Pashto
//   message instead of a crash. Nothing here can enable it — the
//   project setting is a dashboard-only switch.

import 'package:supabase_flutter/supabase_flutter.dart';

/// True when the error means TOTP is not enabled in the Supabase
/// project (or MFA is otherwise unavailable there).
bool isMfaNotEnabledError(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('mfa') ||
      s.contains('totp') ||
      s.contains('factor') ||
      s.contains('not enabled');
}

class MfaService {
  static SupabaseClient get _client => Supabase.instance.client;

  /// The current / next assurance level of this session, read from
  /// the session token (no network call). currentLevel aal1 =
  /// password only; nextLevel aal2 means a verified factor exists
  /// and a code is still owed.
  static AuthMFAGetAuthenticatorAssuranceLevelResponse
      assuranceLevel() {
    return _client.auth.mfa.getAuthenticatorAssuranceLevel();
  }

  /// True when the signed-in session is only AAL1 but a verified
  /// TOTP factor exists — the admin must enter a code first.
  /// Returns false on any error, so a network blip never locks
  /// the admin out of the app.
  static Future<bool> needsVerification() async {
    try {
      final aal = assuranceLevel();
      if (aal.nextLevel != AuthenticatorAssuranceLevels.aal2) {
        return false;
      }
      final factors = await _client.auth.mfa.listFactors();
      // In this gotrue version listFactors().totp is verified-only.
      return factors.totp.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Verified TOTP factors of the signed-in admin (usually 0 or 1).
  static Future<List<Factor>> verifiedFactors() async {
    final factors = await _client.auth.mfa.listFactors();
    return factors.totp;
  }

  /// All TOTP factors, verified or not (an unverified one is a
  /// half-finished enrollment the admin can cancel). Uses `.all`
  /// because `.totp` holds verified factors only.
  static Future<List<Factor>> allTotpFactors() async {
    final factors = await _client.auth.mfa.listFactors();
    return factors.all
        .where((f) => f.factorType == FactorType.totp)
        .toList();
  }

  /// Start enrollment. Returns the factor id plus the TOTP secret,
  /// QR code data and the otpauth:// URI — show the QR and the
  /// secret so the admin can type it into any free authenticator
  /// app. Throws when TOTP is not enabled in the Supabase project.
  static Future<AuthMFAEnrollResponse> enroll() async {
    return await _client.auth.mfa.enroll(
      factorType: FactorType.totp,
      friendlyName: 'Admin App',
      issuer: 'Helmand Library',
    );
  }

  /// Ask Supabase for a challenge for this factor; returns the
  /// challenge id that [verify] needs.
  static Future<String> challenge(String factorId) async {
    final res = await _client.auth.mfa.challenge(factorId: factorId);
    return res.id;
  }

  /// Verify a 6-digit code against a challenge. On success the
  /// session is upgraded to AAL2.
  static Future<void> verify({
    required String factorId,
    required String challengeId,
    required String code,
  }) async {
    await _client.auth.mfa.verify(
      factorId: factorId,
      challengeId: challengeId,
      code: code,
    );
  }

  /// Challenge + verify in one call. Used when disabling 2FA:
  /// unenrolling a VERIFIED factor needs an AAL2 session, so a
  /// current code is verified first.
  static Future<void> challengeAndVerify({
    required String factorId,
    required String code,
  }) async {
    await _client.auth.mfa.challengeAndVerify(
      factorId: factorId,
      code: code,
    );
  }

  /// Remove a factor (used for "disable 2FA" and for cancelling a
  /// half-finished enrollment). Unenrolling a verified factor
  /// requires an AAL2 session — verify a code first.
  static Future<void> unenroll(String factorId) async {
    await _client.auth.mfa.unenroll(factorId);
  }
}
