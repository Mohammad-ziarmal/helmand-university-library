// Second step of admin sign-in: the 6-digit TOTP code.
//
// Shown only when the admin has a verified TOTP factor and the
// session is still AAL1 (password only). The code comes from the
// authenticator app on the admin's phone. If the admin cannot find
// the code, "وتل" signs out — the account itself is never locked
// by this screen.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/mfa_service.dart';
import '../services/supabase_service.dart';

class MfaVerifyScreen extends StatefulWidget {
  const MfaVerifyScreen({super.key});

  @override
  State<MfaVerifyScreen> createState() => _MfaVerifyScreenState();
}

class _MfaVerifyScreenState extends State<MfaVerifyScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  bool _loading = true;
  String? _error;
  String? _factorId;
  String? _challengeId;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final factors = await MfaService.verifiedFactors();
      if (!mounted) return;
      if (factors.isEmpty) {
        // No verified factor (e.g. it was removed elsewhere):
        // nothing to verify — go on into the app.
        context.read<AdminState>().mfaVerified();
        return;
      }
      _factorId = factors.first.id;
      _challengeId = await MfaService.challenge(_factorId!);
    } catch (e) {
      _error = 'کوډ ونه شو اخیستلای — انټرنیټ وګورئ او بیا هڅه وکړئ. ($e)';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length != 6 || _factorId == null || _challengeId == null) {
      setState(() => _error = '۶ عدده کوډ ولیکئ.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await MfaService.verify(
        factorId: _factorId!,
        challengeId: _challengeId!,
        code: code,
      );
      if (mounted) context.read<AdminState>().mfaVerified();
    } catch (_) {
      setState(() {
        _error = 'کوډ سم نه دی — په Authenticator اپ کې اوسنی کوډ وګورئ او بیا یې ولیکئ.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AdminState>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('دوه پړاوه تایید'),
        automaticallyImplyLeading: false,
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(Icons.phonelink_lock, size: 64),
          const SizedBox(height: 16),
          const Text(
            'دوه پړاوه تایید (2FA)',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text(
            'په خپل Authenticator اپ کې ۶ عدده کوډ وګورئ او دلته یې ولیکئ.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else ...[
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 28, letterSpacing: 8),
              decoration: const InputDecoration(
                labelText: '۶ عدده کوډ',
                border: OutlineInputBorder(),
                counterText: '',
              ),
              onSubmitted: (_) => _verify(),
            ),
            const SizedBox(height: 16),
            if (_error != null)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_error!),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy ? null : _verify,
              child: _busy
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('تایید'),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _busy ? null : _prepare,
              child: const Text('نوی کوډ وغواړه'),
            ),
          ],
          const SizedBox(height: 24),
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
