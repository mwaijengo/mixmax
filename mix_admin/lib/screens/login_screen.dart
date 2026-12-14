import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';

/// Single solid colour, one field: the password.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _pw = TextEditingController();
  bool _hide = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pw.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<Session>().login(_pw.text);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() => _error = switch (e.status) {
              429 => 'Too many attempts. Wait a minute and try again.',
              401 => 'Wrong password. Use ADMIN_PASSWORD from backend/.env',
              _ => e.message,
            });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _server() async {
    final s = context.read<Session>();
    final c = TextEditingController(text: s.baseUrl);
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: C.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Server address', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'http://192.168.1.20:4000/api')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel', style: TextStyle(color: C.dim))),
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Reset')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (url != null) await s.setBaseUrl(url);
  }

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF111111);
    return Scaffold(
      backgroundColor: C.accent, // the only colour on this screen
      body: SafeArea(
        child: Stack(children: [
          Align(
            alignment: Alignment.topRight,
            child: IconButton(
              tooltip: 'Server address',
              onPressed: _server,
              icon: const Icon(Icons.settings_ethernet_rounded, color: Colors.white),
            ),
          ),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 84),
                  const SizedBox(height: 4),
                  const Text('MixMax Admin',
                      textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                  const SizedBox(height: 36),
                  TextField(
                    controller: _pw,
                    obscureText: _hide,
                    autofocus: true,
                    enabled: !_busy,
                    onSubmitted: (_) => _submit(),
                    style: const TextStyle(color: ink, fontSize: 17),
                    cursorColor: C.accent,
                    decoration: InputDecoration(
                      hintText: 'Password',
                      hintStyle: const TextStyle(color: Color(0xFF8A8A8A)),
                      filled: true,
                      fillColor: Colors.white,
                      prefixIcon: const Icon(Icons.lock_rounded, color: Color(0xFF8A8A8A)),
                      suffixIcon: IconButton(
                        onPressed: () => setState(() => _hide = !_hide),
                        icon: Icon(_hide ? Icons.visibility_rounded : Icons.visibility_off_rounded, color: const Color(0xFF8A8A8A)),
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 18),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: ink, width: 2)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 54,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: ink,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: ink.withAlpha(150),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      child: _busy
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                          : const Text('Sign in'),
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    child: _error == null
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                          ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    context.watch<Session>().baseUrl,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withAlpha(180), fontSize: 12.5),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Tap the ethernet icon if this is wrong',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withAlpha(140), fontSize: 11.5),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
