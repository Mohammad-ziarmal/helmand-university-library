// Setup & security screen. Shown first when Supabase is not connected,
// and reachable from the dashboard afterwards.
// It never shows the secret key — only whether the app is connected and
// to which project host.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/mfa_service.dart';
import '../services/supabase_service.dart';

class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AdminState>();
    final configured = SupabaseService.isConfigured;
    return Scaffold(
      appBar: AppBar(title: const Text('Setup او امنیت')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: configured
                ? Theme.of(context).colorScheme.primaryContainer
                : Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    configured
                        ? 'Supabase وصل دی'
                        : 'Supabase لا نه دی وصل شوی',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (configured)
                    Text(
                      'پروژه: ${SupabaseService.projectHost}',
                    ),
                  if (!configured)
                    const Text(
                      'دا اپ د Setup له بشپړولو وروسته کار کوي. لاندې ګامونه په ترتیب تعقیب کړئ.',
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'د نښلولو ګامونه',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          const _Step(
            number: 1,
            text: 'په خپل نوم په supabase.com کې وړیا حساب او پروژه جوړه کړئ.',
          ),
          const _Step(
            number: 2,
            text: 'په Supabase کې SQL Editor پرانیستئ او د پروژې supabase/schema.sql فایل وچلوئ.',
          ),
          const _Step(
            number: 3,
            text: 'په Storage کې د "books" په نوم یو Public Bucket جوړ کړئ (د PDF لپاره).',
          ),
          const _Step(
            number: 4,
            text: 'په Authentication کې د مدیر لپاره یو کارن (ایمیل + پټ نوم) جوړ کړئ.',
          ),
          const _Step(
            number: 5,
            text: 'په GitHub کې د Repository په Settings > Secrets کې SUPABASE_URL او SUPABASE_ANON_KEY اضافه کړئ.',
          ),
          const _Step(
            number: 6,
            text: 'په GitHub Actions کې د Build APKs کار وچلوئ او نوی APK ډاونلوډ کړئ.',
          ),
          const SizedBox(height: 16),
          Text(
            'امنیت',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          const _MfaSection(),
          const SizedBox(height: 8),
          const _Step(
            number: 1,
            text: 'دوه پړاوه تایید (2FA): په Supabase Dashboard کې Authentication > MFA کې TOTP فعال کړئ، او هر مدیر دې خپل TOTP ثبت کړي.',
          ),
          const _Step(
            number: 2,
            text: 'رولونه (RBAC): د roles جدول کې super_admin (محمد زیارمل)، content_admin او viewer رولونه دي؛ هر مدیر یوازې د خپل صلاحیت کار کوي.',
          ),
          const _Step(
            number: 3,
            text: 'Row Level Security (RLS) په ټولو جدولونو فعال دی: محصل یوازې لوستلی شي، یوازې ننوتی مدیر لیکلی او حذف کولی شي.',
          ),
          const _Step(
            number: 4,
            text: 'بیک اپ: هر بدلون په audit_logs کې ثبتېږي. د Database کاپي په منظم ډول په خوندي ځای کې وساتئ.',
          ),
          const _Step(
            number: 5,
            text: 'Secret Keys هېڅکله په کوډ، سکرین شاټ یا عامه Repository کې مه خپروئ — یوازې په GitHub Secrets کې یې وساتئ.',
          ),
          const SizedBox(height: 24),
          if (state.signedIn)
            OutlinedButton.icon(
              onPressed: () => state.signOut(),
              icon: const Icon(Icons.logout),
              label: const Text('وتل'),
            ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            child: Text('$number'),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

/// Two-factor authentication (TOTP) — enroll, verify, disable.
///
/// * Opt-in only: until the admin enrolls, password-only sign-in
///   works exactly as before.
/// * Only a VERIFIED factor turns on the code screen at sign-in.
///   A half-finished (unverified) enrollment can be cancelled here
///   and never blocks sign-in.
/// * TOTP must first be enabled in the Supabase project
///   (Dashboard -> Authentication -> MFA -> TOTP). If it is not,
///   enrolling shows a Pashto message instead of crashing.
class _MfaSection extends StatefulWidget {
  const _MfaSection();

  @override
  State<_MfaSection> createState() => _MfaSectionState();
}

class _MfaSectionState extends State<_MfaSection> {
  final _code = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _info;
  Factor? _verified;
  Factor? _pending;
  AuthMFAEnrollResponse? _enroll;
  String? _challengeId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final factors = await MfaService.allTotpFactors();
      if (!mounted) return;
      Factor? verified;
      Factor? pending;
      for (final f in factors) {
        if (f.status == FactorStatus.verified) {
          verified ??= f;
        } else {
          pending ??= f;
        }
      }
      setState(() {
        _verified = verified;
        _pending = pending;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'وضعیت ونه شو لوستلای — انټرنیټ وګورئ. ($e)';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startEnroll() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final res = await MfaService.enroll();
      if (!mounted) return;
      setState(() {
        _enroll = res;
        _challengeId = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = isMfaNotEnabledError(e)
            ? 'په Supabase کې TOTP لا نه دی فعال شوی. لومړی په Supabase Dashboard کې Authentication ← MFA ته لاړ شئ او TOTP فعال کړئ، بیا دلته راشئ.'
            : 'ثبت نه شو — انټرنیټ وګورئ او بیا هڅه وکړئ. ($e)';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmEnroll() async {
    final code = _code.text.trim();
    if (code.length != 6 || _enroll == null) {
      setState(() => _error = '۶ عدده کوډ ولیکئ.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _challengeId ??= await MfaService.challenge(_enroll!.id);
      await MfaService.verify(
        factorId: _enroll!.id,
        challengeId: _challengeId!,
        code: code,
      );
      if (!mounted) return;
      _code.clear();
      setState(() {
        _enroll = null;
        _info =
            'دوه ګونی امنیت فعال شو! له اوس څخه په هر ننوتلو کې به کوډ هم غواړي.';
      });
      await _load();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error =
            'کوډ سم نه دی — په Authenticator اپ کې اوسنی کوډ وګورئ او بیا یې ولیکئ.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelFactor(Factor factor) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await MfaService.unenroll(factor.id);
      if (!mounted) return;
      setState(() => _enroll = null);
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'لغوه نه شو. ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Cancel the enrollment that is on screen right now: unenroll
  /// by the factor id from the enroll response (or the pending
  /// factor Supabase already knows about).
  Future<void> _cancelEnroll() async {
    final factorId = _pending?.id ?? _enroll?.id;
    if (factorId == null) {
      setState(() => _enroll = null);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await MfaService.unenroll(factorId);
      if (!mounted) return;
      setState(() => _enroll = null);
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'لغوه نه شو. ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askPassword() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('پټ نوم ولیکئ'),
        content: TextField(
          controller: controller,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'پټ نوم (Password)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('لغوه'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(controller.text),
            child: const Text('بند کړه'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<String?> _askCode() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('۶ عدده کوډ ولیکئ'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          maxLength: 6,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, letterSpacing: 6),
          decoration: const InputDecoration(
            labelText: '۶ عدده کوډ',
            border: OutlineInputBorder(),
            counterText: '',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('لغوه'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(controller.text),
            child: const Text('تایید'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _disable() async {
    if (_verified == null) return;
    // Step 1: prove it is really the admin — password again.
    final password = await _askPassword();
    if (password == null || password.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final email =
          SupabaseService.client.auth.currentUser?.email;
      if (email == null) throw Exception('no signed-in user');
      await SupabaseService.signIn(email, password);
      // Step 2: unenrolling a VERIFIED factor needs an AAL2 session,
      // so verify a current TOTP code first (password alone is not
      // enough — Supabase refuses the unenroll otherwise).
      final code = await _askCode();
      if (code == null || code.trim().isEmpty) {
        setState(() => _error = 'بندول لغوه شو — کوډ ونه لیکل شو.');
        return;
      }
      await MfaService.challengeAndVerify(
        factorId: _verified!.id,
        code: code.trim(),
      );
      await MfaService.unenroll(_verified!.id);
      if (!mounted) return;
      await context.read<AdminState>().refreshMfaStatus();
      setState(() {
        _info = 'دوه ګونی امنیت بند شو. له اوس څخه یوازې پټ نوم بس دی.';
      });
      await _load();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error =
            'بند نه شو — پټ نوم یا کوډ سم نه دی، یا انټرنیټ وګورئ او بیا هڅه وکړئ.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = context.watch<AdminState>().signedIn;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.phonelink_lock),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'دوه ګونی امنیت (2FA)',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (!_loading)
                  Chip(
                    label: Text(
                      _verified != null ? 'فعال دی' : 'بند دی',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (!SupabaseService.isConfigured)
              const Text('Supabase لا نه دی وصل شوی.')
            else if (!signedIn)
              const Text(
                'لومړی په اډمین اپ کې ننوځئ، بیا دلته 2FA فعال کړئ.',
              )
            else if (_loading)
              const Center(child: CircularProgressIndicator())
            else ...[
              if (_error != null)
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(_error!),
                  ),
                ),
              if (_info != null)
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(_info!),
                  ),
                ),
              if (_verified != null) ...[
                const Text(
                  '2FA فعال دی: په هر ننوتلو کې به د Authenticator اپ کوډ هم غواړي.',
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _disable,
                  icon: const Icon(Icons.lock_open),
                  label: const Text('بندول (2FA)'),
                ),
              ] else if (_enroll != null) ...[
                const Text(
                  '۱) په ټیلیفون کې یو وړیا Authenticator اپ نصب کړئ (لکه Google Authenticator یا Microsoft Authenticator).',
                ),
                const SizedBox(height: 8),
                const Text(
                  '۲) په هغه اپ کې "+" وټکوئ او دا QR کوډ سکین کړئ، یا لاندې پټ کوډ په لاس ولیکئ:',
                ),
                const SizedBox(height: 12),
                Center(
                  child: _enroll!.totp?.uri != null
                      ? QrImageView(
                          data: _enroll!.totp!.uri!,
                          version: QrVersions.auto,
                          size: 220,
                        )
                      : const Text('QR کوډ نشته — لاندې پټ کوډ وکاروئ.'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        _enroll!.totp?.secret ?? '—',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy),
                      tooltip: 'کاپي',
                      onPressed: () {
                        final secret = _enroll!.totp?.secret;
                        if (secret == null) return;
                        Clipboard.setData(
                          ClipboardData(text: secret),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('پټ کوډ کاپي شو.'),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const Text(
                  'دا پټ کوډ هېچا ته مه ښایاست — څوک چې دا لري، ستا 2FA کوډونه جوړولی شي.',
                  style: TextStyle(fontStyle: FontStyle.italic),
                ),
                const SizedBox(height: 12),
                const Text(
                  '۳) په Authenticator اپ کې اوسنی ۶ عدده کوډ دلته ولیکئ:',
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 24, letterSpacing: 6),
                  decoration: const InputDecoration(
                    labelText: '۶ عدده کوډ',
                    border: OutlineInputBorder(),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: _busy ? null : _confirmEnroll,
                        child: _busy
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('تایید او فعالول'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _busy ? null : _cancelEnroll,
                      child: const Text('لغوه'),
                    ),
                  ],
                ),
              ] else ...[
                const Text(
                  '2FA بند دی. که یې فعال کړئ، په هر ننوتلو کې به د پټ نوم تر څنګ د Authenticator اپ ۶ عدده کوډ هم غواړي.',
                ),
                if (_pending != null) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'یو نیمګړی ثبت پاتې دی (کوډ تایید نه شو). هغه لغوه کړئ، بیا له سره پیل کړئ:',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed:
                        _busy ? null : () => _cancelFactor(_pending!),
                    child: const Text('نیمګړی ثبت لغوه کړه'),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _startEnroll,
                  icon: const Icon(Icons.security),
                  label: _busy
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('فعالول (2FA)'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
