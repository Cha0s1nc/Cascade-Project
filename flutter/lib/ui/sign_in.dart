// Sign in with Quick Connect: type the server, get a code, approve it from
// another signed-in app (Cascade's Settings > Account, or Jellyfin's own).
// No password field on purpose. Also the account panel used by Settings.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/accounts.dart';
import 'package:cascade/core/connection_headers.dart';
import 'package:cascade/core/custom_headers.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/ui/local_mode.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:cascade/ui/scopes.dart';

class SignIn extends StatefulWidget {
  const SignIn({super.key, this.adding = false, this.showDemo = !kReleaseMode});

  /// Settings' Add account: over the signed-in app, closed once the new
  /// account is in (or with its close button).
  final bool adding;

  /// "Look around the demo instead": debug and profile runs only, since a
  /// release is for real libraries. Tests set it to reach either case.
  final bool showDemo;

  @override
  State<SignIn> createState() => _SignInState();
}

class _SignInState extends State<SignIn> {
  final _url = TextEditingController();
  // A reverse proxy's headers (Cloudflare Access and the like): the proxy
  // refuses the sign-in itself without them.
  late final _headers = TextEditingController(text: formatHeaderLines(connectionHeaders));
  late bool _showHeaders = connectionHeaders.isNotEmpty;
  Jellyfin? _jf;
  String? _code, _serverName, _error;

  /// Quick Connect, or a username and password (a server with Quick Connect
  /// off, or no other device signed in).
  bool _password = false;
  final _user = TextEditingController(), _pass = TextEditingController();
  bool _busy = false;
  Timer? _poll;

  // The last server, so signing in again is one click.
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final last = p.getString('server');
      if (mounted && last != null && _url.text.isEmpty) _url.text = last;
      // Not when adding someone: that name is the account already signed in.
      final name = p.getString('userName');
      if (mounted && !widget.adding && name != null && _user.text.isEmpty) _user.text = name;
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _poll?.cancel();
    _url.dispose();
    _headers.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  /// The address and any proxy headers, saved before the first request.
  Future<bool> _prepare() async {
    if (_url.text.trim().isEmpty) {
      setState(() => _error = 'Type your server\'s address first.');
      return false;
    }
    final parsed = parseHeaderLines(_headers.text);
    if (parsed.errors.isNotEmpty) {
      setState(() => _error = parsed.errors.join(' '));
      return false;
    }
    await saveConnectionHeaders(parsed.headers);
    return true;
  }

  Future<void> _signIn() async {
    if (!await _prepare()) return;
    if (_user.text.trim().isEmpty) return setState(() => _error = 'Type your username.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final jf = Jellyfin.forServer(_url.text, newId());
      await jf.signInWithPassword(_user.text.trim(), _pass.text);
      _pass.clear();
      if (!mounted) return;
      await _signedIn(jf);
    } on JellyfinError catch (e) {
      if (mounted) setState(() => _error = e.status == 401 ? 'That username or password is not right.' : 'Could not sign in: $e');
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not reach a Jellyfin server there ($e).');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _start() async {
    if (!await _prepare()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final jf = Jellyfin.forServer(_url.text, newId());
      final name = await jf.serverName();
      final qc = await jf.quickConnectStart();
      final started = DateTime.now();
      _poll = Timer.periodic(const Duration(seconds: 3), (t) async {
        if (DateTime.now().difference(started).inMinutes >= 5) return _cancel('The code expired. Get a new one.');
        if (!await jf.quickConnectApproved(qc.secret) || !mounted || _poll != t) return;
        t.cancel();
        try {
          await jf.quickConnectFinish(qc.secret);
          if (!mounted) return;
          await _signedIn(jf);
        } catch (e) {
          _cancel('Approved, but signing in failed: $e');
        }
      });
      setState(() {
        _jf = jf;
        _serverName = name;
        _code = qc.code;
      });
    } catch (e) {
      setState(
        () => _error = 'Could not reach a Jellyfin server with Quick Connect there ($e). If Quick Connect is off on it, sign in with a password instead.',
      );
    }
    setState(() => _busy = false);
  }

  InputDecoration _field(String label) => InputDecoration(
    labelText: label,
    filled: true,
    fillColor: K.surface,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
  );

  /// Saved as an account and made active (main.dart's _signedInWith).
  Future<void> _signedIn(Jellyfin jf) async {
    final lib = LibraryScope.read(context);
    final nav = Navigator.of(context);
    if (lib.signedInWith case final done?) {
      await done(jf);
    } else {
      PlayerScope.read(context).jf = jf;
      await lib.use(jf);
    }
    if (widget.adding && nav.canPop()) nav.pop();
  }

  void _cancel([String? why]) {
    _poll?.cancel();
    _poll = null;
    if (mounted) {
      setState(() {
        _code = null;
        _error = why;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: K.root,
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Image.asset('assets/icon.png', width: 64, height: 64),
              const SizedBox(height: 16),
              if (widget.adding)
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconBtn(Icons.close_rounded, 'Close', () => Navigator.of(context).maybePop()),
                ),
              Text(
                widget.adding ? 'Add an account' : 'Sign in to Jellyfin',
                textAlign: TextAlign.center,
                style: ts(24, w: FontWeight.w700),
              ),
              const SizedBox(height: 24),
              if (_code == null) ...[
                TextField(
                  controller: _url,
                  autofocus: true,
                  enabled: !_busy,
                  style: ts(15),
                  keyboardType: TextInputType.url,
                  onSubmitted: (_) => _password ? _signIn() : _start(),
                  decoration: InputDecoration(
                    labelText: 'Server address',
                    hintText: 'http://192.168.1.94:8096',
                    filled: true,
                    fillColor: K.surface,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _busy ? null : () => setState(() => _showHeaders = !_showHeaders),
                    child: Text(_showHeaders ? 'Hide reverse proxy headers' : 'Reverse proxy headers', style: ts(13, c: K.text2)),
                  ),
                ),
                if (_showHeaders) ...[
                  TextField(
                    controller: _headers,
                    enabled: !_busy,
                    minLines: 2,
                    maxLines: 5,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: ts(13),
                    decoration: InputDecoration(
                      labelText: 'One Name: Value per line',
                      hintText: 'CF-Access-Client-Id: ...\nCF-Access-Client-Secret: ...',
                      helperText: 'Only if a proxy in front of Jellyfin asks for them. Sent to this server only.',
                      helperMaxLines: 2,
                      filled: true,
                      fillColor: K.surface,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (_password) ...[
                  const SizedBox(height: 8),
                  AutofillGroup(
                    child: Column(
                      children: [
                        TextField(
                          controller: _user,
                          enabled: !_busy,
                          autocorrect: false,
                          style: ts(15),
                          autofillHints: const [AutofillHints.username],
                          textInputAction: TextInputAction.next,
                          decoration: _field('Username'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _pass,
                          enabled: !_busy,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          style: ts(15),
                          autofillHints: const [AutofillHints.password],
                          onSubmitted: (_) => _signIn(),
                          decoration: _field('Password'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy ? null : (_password ? _signIn : _start),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                  child: Text(_busy ? 'Connecting…' : (_password ? 'Sign in' : 'Get a Quick Connect code')),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _password = !_password;
                          _error = null;
                        }),
                  child: Text(_password ? 'Use Quick Connect instead' : 'Sign in with a password instead', style: ts(13, c: K.text2)),
                ),
              ] else ...[
                Text(
                  'Approve this code on ${_serverName ?? _jf?.server}',
                  textAlign: TextAlign.center,
                  style: ts(14, c: K.text2),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  _code!,
                  textAlign: TextAlign.center,
                  style: ts(44, w: FontWeight.w700, ls: 8, c: K.accent),
                ),
                const SizedBox(height: 12),
                Text(
                  'In another signed-in app: Cascade\'s Settings > Account, or Jellyfin\'s user menu > Quick Connect.',
                  textAlign: TextAlign.center,
                  style: ts(13, c: K.text3),
                ),
                const SizedBox(height: 20),
                const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
                const SizedBox(height: 12),
                TextButton(onPressed: _cancel, child: const Text('Cancel')),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: ts(13, c: K.error),
                ),
              ],
              if (!widget.adding) ...[
                const SizedBox(height: 24),
                if (widget.showDemo)
                  TextButton(
                    onPressed: LibraryScope.read(context).useDemo,
                    child: Text('Look around the demo instead', style: ts(13, c: K.text3)),
                  ),
                if (localModeAvailable)
                  TextButton(
                    onPressed: _busy ? null : () => useFoldersInstead(LibraryScope.read(context)),
                    child: Text('Or use a folder on this computer', style: ts(13, c: K.text2)),
                  ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
