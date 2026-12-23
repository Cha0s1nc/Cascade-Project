// Sign in, as Penpot's "Flutter / Desktop / Sign in": an art side and a form.
// Type or pick a server; once it answers, a Quick Connect code comes by
// itself to approve from another signed-in app (Cascade's Settings > Account,
// or Jellyfin's own), or a username and password when Quick Connect is off.
// Also Settings' Add account.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/accounts.dart';
import 'package:cascade/core/connection_headers.dart';
import 'package:cascade/core/custom_headers.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/server_discovery.dart';
import 'package:cascade/ui/local_mode.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:cascade/ui/scopes.dart';

class SignIn extends StatefulWidget {
  const SignIn({super.key, this.adding = false, this.showDemo = !kReleaseMode, this.discovery});

  /// Settings' Add account: over the signed-in app, closed once the new
  /// account is in (or with its close button).
  final bool adding;

  /// "Look around the demo instead": debug and profile runs only, since a
  /// release is for real libraries. Tests set it to reach either case.
  final bool showDemo;

  /// Where found servers come from; tests pass their own.
  final ServerDiscovery? discovery;

  @override
  State<SignIn> createState() => _SignInState();
}

class _SignInState extends State<SignIn> {
  final _url = TextEditingController();
  // A reverse proxy's headers (Cloudflare Access and the like): the proxy
  // refuses the sign-in itself without them.
  late final _headers = TextEditingController(text: formatHeaderLines(connectionHeaders));
  late bool _showHeaders = connectionHeaders.isNotEmpty;
  String? _code, _error;

  /// The server at the typed address, once its public info answered.
  ({String url, String name, String version})? _found;
  bool _checking = false, _missed = false;
  Timer? _typing;

  /// Quick Connect, or a username and password (a server with Quick Connect
  /// off, or no other device signed in).
  bool _password = false;
  final _user = TextEditingController(), _pass = TextEditingController();
  bool _busy = false;
  Timer? _poll;

  // Servers found on the network, the VPN and the saved accounts.
  // ponytail: under `flutter test` nothing is broadcast or run unless a test
  // passes its own discovery.
  late final _discovery = widget.discovery ?? (Platform.environment.containsKey('FLUTTER_TEST') ? null : ServerDiscovery());
  StreamSubscription<List<FoundServer>>? _search;
  List<FoundServer> _servers = const [];
  bool _searching = false;

  // The last server, so signing in again is one click.
  @override
  void initState() {
    super.initState();
    _find();
    SharedPreferences.getInstance().then((p) {
      final last = p.getString('server');
      if (mounted && last != null && _url.text.isEmpty) {
        _url.text = last;
        _check();
      }
      // Not when adding someone: that name is the account already signed in.
      final name = p.getString('userName');
      if (mounted && !widget.adding && name != null && _user.text.isEmpty) _user.text = name;
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _poll?.cancel();
    _typing?.cancel();
    _search?.cancel();
    _url.dispose();
    _headers.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _find() {
    final d = _discovery;
    if (d == null) return;
    _search?.cancel();
    setState(() {
      _searching = true;
      _servers = const [];
    });
    _search = d.search().listen((s) => setState(() => _servers = s), onDone: () => mounted ? setState(() => _searching = false) : null);
  }

  /// The address and any proxy headers, saved before the first request.
  Future<bool> _prepare({bool quiet = false}) async {
    if (_url.text.trim().isEmpty) {
      if (!quiet) setState(() => _error = 'Type your server\'s address first.');
      return false;
    }
    final parsed = parseHeaderLines(_headers.text);
    if (parsed.errors.isNotEmpty) {
      if (!quiet) setState(() => _error = parsed.errors.join(' '));
      return false;
    }
    await saveConnectionHeaders(parsed.headers);
    return true;
  }

  /// A new address: whatever was found or started for the old one goes, and
  /// it is checked once typing pauses.
  void _typed(String _) {
    _cancel();
    _typing?.cancel();
    setState(() {
      _found = null;
      _missed = false;
      _error = null;
    });
    _typing = Timer(const Duration(milliseconds: 700), () => _check(quiet: true));
  }

  /// Asks the address for Jellyfin's public info; once it answers, Quick
  /// Connect starts by itself. [quiet]: from typing, so a miss is a hint, not
  /// an error.
  Future<void> _check({bool quiet = false}) async {
    _typing?.cancel();
    if (!await _prepare(quiet: quiet)) return;
    final url = Jellyfin.normalize(_url.text);
    setState(() {
      _checking = true;
      _missed = false;
    });
    try {
      final info = await Jellyfin.forServer(url, newId()).get('/System/Info/Public');
      if (!mounted || Jellyfin.normalize(_url.text) != url) return;
      final name = info is Map ? info['ServerName'] as String? : null;
      setState(() => _found = (url: url, name: name ?? url, version: info is Map ? '${info['Version'] ?? ''}' : ''));
      if (!_password && _code == null) _start();
    } catch (e) {
      if (!mounted || Jellyfin.normalize(_url.text) != url) return;
      setState(() {
        _found = null;
        _missed = true;
        if (!quiet) _error = 'Could not reach a Jellyfin server there ($e).';
      });
    } finally {
      if (mounted && Jellyfin.normalize(_url.text) == url) setState(() => _checking = false);
    }
  }

  void _pick(FoundServer s) {
    _cancel();
    _url.text = s.address;
    setState(() {
      _found = null;
      _error = null;
    });
    _check();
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

  /// A Quick Connect code for the found server. A server with it off goes
  /// straight to the password form.
  Future<void> _start() async {
    if (!await _prepare()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final url = Jellyfin.normalize(_url.text);
    try {
      final jf = Jellyfin.forServer(url, newId());
      final qc = await jf.quickConnectStart();
      if (!mounted || Jellyfin.normalize(_url.text) != url) return;
      final started = DateTime.now();
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 3), (t) async {
        if (DateTime.now().difference(started).inMinutes >= 5) {
          _cancel('The code expired.');
          return _start();
        }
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
        _code = qc.code;
      });
    } catch (_) {
      if (mounted && Jellyfin.normalize(_url.text) == url) setState(() => _password = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
        if (why != null) _error = why;
      });
    }
  }

  void _usePassword(bool on) {
    _cancel();
    setState(() {
      _password = on;
      _error = null;
    });
    if (!on && _found != null) _start();
  }

  InputDecoration _field(String label) => InputDecoration(
    labelText: label,
    filled: true,
    fillColor: K.surface,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
  );

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text, style: ts(12, c: K.text2)),
  );

  Widget _eyebrow(String text) => Text(
    text.toUpperCase(),
    style: ts(11, w: FontWeight.w600, c: K.text3, ls: 0.88),
  );

  Widget _addressField() => TextField(
    controller: _url,
    autofocus: true,
    enabled: !_busy || _code != null,
    style: ts(13, w: FontWeight.w500),
    keyboardType: TextInputType.url,
    autocorrect: false,
    onChanged: _typed,
    onSubmitted: (_) => _password ? _signIn() : _check(),
    decoration: InputDecoration(
      hintText: 'jellyfin.example.com',
      hintStyle: ts(13, w: FontWeight.w500, c: K.text3),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      filled: true,
      fillColor: K.surface,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: K.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: K.accent),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: K.line),
      ),
    ),
  );

  /// Under the field: found, still checking, or nothing there yet.
  Widget? _status() {
    if (_found case final f?) {
      return Row(
        children: [
          Icon(Icons.check_rounded, size: 14, color: K.accent),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Found it: ${f.name}${f.version.isEmpty ? '' : ', Jellyfin ${f.version}'}',
              style: ts(12, c: K.accent),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }
    if (_checking) return Text('Checking…', style: ts(12, c: K.text3));
    if (_missed && _error == null) return Text('No Jellyfin server answers there yet.', style: ts(12, c: K.text3));
    return null;
  }

  Widget _quickConnect() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
    decoration: BoxDecoration(color: K.panel, borderRadius: BorderRadius.circular(14)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _eyebrow('Quick Connect'),
        const SizedBox(height: 8),
        SelectableText(_code!.length == 6 ? '${_code!.substring(0, 3)} ${_code!.substring(3)}' : _code!, style: ds(44)),
        const SizedBox(height: 8),
        Text(
          'Approve this code in Jellyfin on any device you\'re signed in on (Cascade\'s Settings > Advanced > Account, or Jellyfin\'s user menu > Quick Connect). No password typed here.',
          style: ts(12, c: K.text2, h: 1.35),
        ),
      ],
    ),
  );

  Widget _textButton(String text, VoidCallback? onTap, {Color? c}) => Hover(
    onTap: onTap,
    label: text,
    builder: (_, on) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(text, style: ts(12, c: on ? K.text : (c ?? K.text2))),
    ),
  );

  Widget _pillButton(String text, VoidCallback? onTap) => Hover(
    onTap: onTap,
    radius: 999,
    label: text,
    builder: (_, on) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(color: on ? K.foam : K.accent, borderRadius: BorderRadius.circular(999)),
      child: Text(
        text,
        style: ts(14, w: FontWeight.w600, c: K.ink),
      ),
    ),
  );

  /// The found-servers list (T082), under the address field until a server answers.
  Widget _serverList() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: _eyebrow('Servers found')),
          _textButton('Refresh', _searching ? null : _find, c: _searching ? K.text3.withValues(alpha: 0.5) : K.accent),
        ],
      ),
      const SizedBox(height: 8),
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: K.panel, borderRadius: BorderRadius.circular(14)),
        child: _servers.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                child: Row(
                  children: [
                    if (_searching) ...[
                      SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: K.accent)),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Text(_searching ? 'Looking for servers…' : 'Nothing found. Type your server\'s address instead.', style: ts(12, c: K.text2)),
                    ),
                  ],
                ),
              )
            : Column(
                children: [
                  for (final (i, s) in _servers.indexed) ...[
                    if (i > 0) Container(height: 1, color: K.line),
                    Hover(
                      onTap: () => _pick(s),
                      radius: 0,
                      label: '${s.name}, ${s.address}, found ${s.via == FoundVia.saved ? 'in your saved accounts' : 'on the ${s.via.label}'}',
                      builder: (_, on) => Container(
                        color: on ? K.surface : null,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    s.name,
                                    style: ts(14, w: FontWeight.w600),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    s.address,
                                    style: ts(12, c: K.text2),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(color: K.accentTint, borderRadius: BorderRadius.circular(999)),
                              child: Text(
                                s.via.label.toUpperCase(),
                                style: ts(10, w: FontWeight.w600, c: K.accent, ls: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
      ),
    ],
  );

  Widget _form(bool wide) {
    final status = _status();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!wide) ...[Center(child: Image.asset('assets/icon.png', width: 64, height: 64)), const SizedBox(height: 16)],
        if (widget.adding) Align(alignment: Alignment.centerLeft, child: IconBtn(Icons.close_rounded, 'Close', () => Navigator.of(context).maybePop())),
        Text(widget.adding ? 'Add an account' : 'Login to Jellyfin', style: ds(wide ? 44 : 32, h: 1.05)),
        const SizedBox(height: 16),
        Text(
          'Point it at your Jellyfin server. Everything you own, flowing from one place.',
          style: ds(17, w: FontWeight.w400, c: K.text2, italic: true, h: 1.3),
        ),
        const SizedBox(height: 28),
        _label('Server address'),
        _addressField(),
        if (status != null) ...[const SizedBox(height: 6), status],
        Align(
          alignment: Alignment.centerLeft,
          child: _textButton(
            _showHeaders ? 'Hide reverse proxy headers' : 'Reverse proxy headers',
            _busy ? null : () => setState(() => _showHeaders = !_showHeaders),
            c: K.text3,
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
        const SizedBox(height: 8),
        if (_found == null && !_password && _discovery != null) _serverList(),
        if (_password) ...[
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
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _pillButton(_busy ? 'Signing in…' : 'Sign in', _busy ? null : _signIn),
              _textButton('Use Quick Connect instead', _busy ? null : () => _usePassword(false)),
            ],
          ),
        ] else if (_code != null) ...[
          _quickConnect(),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [_pillButton('Waiting for approval', null), _textButton('Sign in with a password instead', () => _usePassword(true))],
          ),
        ] else if (_found != null && _busy)
          Text('Getting a Quick Connect code…', style: ts(12, c: K.text3)),
        if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: ts(13, c: K.error))],
        if (!widget.adding) ...[
          const SizedBox(height: 20),
          if (widget.showDemo)
            Align(
              alignment: Alignment.centerLeft,
              child: _textButton('Look around the demo instead', () => LibraryScope.read(context).useDemo(), c: K.text3),
            ),
          if (localModeAvailable)
            Align(
              alignment: Alignment.centerLeft,
              child: _textButton('Or use a folder on this computer', _busy ? null : () => useFoldersInstead(LibraryScope.read(context)), c: K.text3),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: K.root,
    body: LayoutBuilder(
      builder: (context, box) {
        // One column, no art, below 900 wide and on phones.
        final wide = box.maxWidth >= 900 && box.maxHeight >= 560;
        // The board's 620 art and 80 padding at 1440; narrower, the art gives way first.
        final pad = box.maxWidth >= 1300 ? 80.0 : 40.0;
        final art = (box.maxWidth - 520 - 2 * pad).clamp(0.0, 620.0);
        final form = SingleChildScrollView(
          padding: wide ? EdgeInsets.fromLTRB(pad, box.maxHeight >= 800 ? 120 : 48, pad, 40) : const EdgeInsets.all(24),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: _form(wide)),
        );
        if (!wide) return Center(child: form);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: art,
              child: const _Art(key: ValueKey('sign-in-art')),
            ),
            Expanded(
              child: Align(alignment: Alignment.topLeft, child: form),
            ),
          ],
        );
      },
    ),
  );
}

/// The art side: a blue wash fading down, and five covers stepping down and
/// fading, as the Penpot board.
class _Art extends StatelessWidget {
  const _Art({super.key});

  static const _tiles = [
    (x: 110.0, y: 120.0, size: 220.0, opacity: 1.0, a: Color(0xFF7CC4FF), b: Color(0xFF3D3A8C)),
    (x: 300.0, y: 270.0, size: 170.0, opacity: 0.75, a: Color(0xFF06D6A0), b: Color(0xFF118AB2)),
    (x: 140.0, y: 430.0, size: 140.0, opacity: 0.5, a: Color(0xFFFF8FAB), b: Color(0xFF6A4C93)),
    (x: 330.0, y: 560.0, size: 110.0, opacity: 0.32, a: Color(0xFFFFD166), b: Color(0xFFEF476F)),
    (x: 180.0, y: 680.0, size: 84.0, opacity: 0.2, a: Color(0xFFBFD8C2), b: Color(0xFF4B6B5A)),
  ];

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.alphaBlend(const Color(0x8C2B6CB0), K.root), K.root]),
      ),
      // Drawn at the board's 620 wide and scaled to the width it gets.
      child: ClipRect(
        child: FittedBox(
          fit: BoxFit.fitWidth,
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 620,
            height: 852,
            child: Stack(
              children: [
                for (final t in _tiles)
                  Positioned(
                    left: t.x,
                    top: t.y,
                    child: Opacity(
                      opacity: t.opacity,
                      child: Container(
                        width: t.size,
                        height: t.size,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [t.a, t.b]),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
