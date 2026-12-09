// Jellyfin servers to offer on the sign-in screen, from three places:
// servers this app has signed in to, Jellyfin's own LAN discovery (a UDP
// broadcast to port 7359), and on a computer the online peers of Tailscale
// and NetBird, asked on Jellyfin's ports. Nothing is sent anywhere else: the
// only request to a peer is Jellyfin's public info, and the VPN tools run
// with fixed arguments and no shell.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/accounts.dart';
import 'package:cascade/core/jellyfin.dart';

/// How a server was found, shown as its pill.
enum FoundVia {
  saved('Saved'),
  lan('LAN'),
  vpn('VPN');

  const FoundVia(this.label);
  final String label;
}

/// A server to offer. [id] is Jellyfin's server id, empty when a saved one
/// did not answer.
typedef FoundServer = ({String id, String name, String address, FoundVia via});

/// Jellyfin's public info at a base address, or null when nothing answers.
typedef Probe = Future<Map<String, Object?>?> Function(String base);

/// Runs a program with fixed arguments (no shell); throws when it is not there.
typedef RunProcess = Future<ProcessResult> Function(String exe, List<String> args);

/// The LAN broadcast's raw replies and who sent each, gathered for [wait].
typedef LanAsk = Future<List<({String raw, String from})>> Function(Duration wait);

class ServerDiscovery {
  ServerDiscovery({LanAsk? lan, RunProcess? run, Probe? probe, Future<List<String>> Function()? saved, bool? computer})
    : _lan = lan ?? askLan,
      _run = run ?? ((exe, args) => Process.run(exe, args)),
      _probe = probe ?? probeJellyfin,
      _saved = saved ?? savedServers,
      _computer = computer ?? (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

  final LanAsk _lan;
  final RunProcess _run;
  final Probe _probe;
  final Future<List<String>> Function() _saved;
  final bool _computer;

  /// The servers found so far, again each time a source finishes; done once
  /// every source has. Saved first, then LAN, then VPN, one row a server.
  Stream<List<FoundServer>> search() {
    final out = StreamController<List<FoundServer>>();
    final found = <FoundVia, List<FoundServer>>{};
    var left = _computer ? 3 : 2;
    void add(FoundVia via, List<FoundServer> list) {
      found[via] = list;
      if (!out.isClosed) out.add(merge([for (final v in FoundVia.values) ...?found[v]]));
      if (--left == 0) out.close();
    }

    Future<void> run(FoundVia via, Future<List<FoundServer>> Function() f) async {
      List<FoundServer> list;
      try {
        list = await f();
      } catch (_) {
        list = const [];
      }
      add(via, list);
    }

    run(FoundVia.saved, _fromSaved);
    run(FoundVia.lan, _fromLan);
    if (_computer) run(FoundVia.vpn, _fromVpn);
    return out.stream;
  }

  Future<List<FoundServer>> _fromSaved() async {
    final servers = await _saved();
    return Future.wait([
      for (final s in servers)
        _probe(s).then((info) {
          final host = Uri.tryParse(s)?.host;
          return (
            id: info?['Id'] as String? ?? '',
            name: info?['ServerName'] as String? ?? (host == null || host.isEmpty ? s : host),
            address: s,
            via: FoundVia.saved,
          );
        }),
    ]);
  }

  Future<List<FoundServer>> _fromLan() async => [
    for (final r in await _lan(const Duration(seconds: 2)))
      ?parseLanReply(r.raw, from: r.from),
  ];

  Future<List<FoundServer>> _fromVpn() async {
    final ips = <String>{};
    for (final (tool, parse) in [(_tailscale, tailscalePeers), (_netbird, netbirdPeers)]) {
      for (final exe in tool) {
        try {
          final r = await _run(exe, const ['status', '--json']).timeout(const Duration(seconds: 3));
          if (r.exitCode == 0) ips.addAll(parse('${r.stdout}'));
          break;
        } catch (_) {} // not installed there: try the next place
      }
    }
    final bases = [
      for (final ip in ips) ...['http://$ip:8096', 'https://$ip:8920'],
    ];
    final answers = await pool(bases, 8, (base) async => (base: base, info: await _probe(base)));
    return [
      for (final a in answers)
        if (a.info?['Id'] case final String id when id.isNotEmpty)
          (id: id, name: a.info?['ServerName'] as String? ?? a.base, address: a.base, via: FoundVia.vpn),
    ];
  }

  // Where the VPN tools live. An app opened from the Mac's Finder has a bare
  // PATH, so its usual places are named outright.
  static final _tailscale = [
    if (Platform.isMacOS) ...['/Applications/Tailscale.app/Contents/MacOS/Tailscale', '/opt/homebrew/bin/tailscale', '/usr/local/bin/tailscale'],
    'tailscale',
  ];
  static final _netbird = [
    if (Platform.isMacOS) ...['/usr/local/bin/netbird', '/opt/homebrew/bin/netbird'],
    'netbird',
  ];
}

/// One row a server, the first way it was found winning (callers pass saved,
/// then LAN, then VPN). Servers without an id are told apart by address.
List<FoundServer> merge(Iterable<FoundServer> all) {
  final seen = <String>{};
  return [
    for (final s in all)
      if (seen.add(s.id.isNotEmpty ? 'id:${s.id}' : 'at:${Jellyfin.normalize(s.address)}')) s,
  ];
}

/// A LAN reply: `{"Address": "http://…:8096", "Id": "…", "Name": "…"}`,
/// sent from [from]. A server in Docker with no published address reports
/// its own container's (127.0.0.1, or a 172.x bridge), so an IP that is not
/// the sender's becomes the sender's, same scheme and port; a name it was
/// given on purpose stays.
FoundServer? parseLanReply(String raw, {String? from}) {
  try {
    final j = jsonDecode(raw);
    if (j is! Map) return null;
    var address = j['Address'], id = j['Id'];
    if (address is! String || address.isEmpty || id is! String || id.isEmpty) return null;
    final u = Uri.tryParse(address);
    if (u != null && from != null && InternetAddress.tryParse(u.host) != null && u.host != from) address = u.replace(host: from).toString();
    return (id: id, name: j['Name'] as String? ?? address, address: address, via: FoundVia.lan);
  } on FormatException {
    return null;
  }
}

/// The IPv4 addresses of the online peers in `tailscale status --json`.
List<String> tailscalePeers(String json) {
  final j = jsonDecode(json);
  final peers = j is Map ? j['Peer'] : null;
  if (peers is! Map) return const [];
  return [
    for (final p in peers.values)
      if (p is Map && p['Online'] == true)
        for (final ip in (p['TailscaleIPs'] as List? ?? const []))
          if (ip is String && InternetAddress.tryParse(ip)?.type == InternetAddressType.IPv4) ip,
  ];
}

/// The addresses of the reachable peers in `netbird status --json` (an idle
/// lazy connection comes up when asked).
List<String> netbirdPeers(String json) {
  final j = jsonDecode(json);
  final details = j is Map && j['peers'] is Map ? (j['peers'] as Map)['details'] : null;
  if (details is! List) return const [];
  return [
    for (final p in details)
      if (p is Map && (p['status'] == 'Connected' || p['status'] == 'Idle'))
        if ((p['netbirdIp'] as String?)?.split('/').first case final ip? when InternetAddress.tryParse(ip) != null) ip,
  ];
}

/// [run] over [items], at most [width] at once, results in order.
Future<List<R>> pool<T, R>(List<T> items, int width, Future<R> Function(T) run) async {
  final out = List<R?>.filled(items.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < items.length) {
      final i = next++;
      out[i] = await run(items[i]);
    }
  }

  await Future.wait([for (var i = 0; i < width && i < items.length; i++) worker()]);
  return out.cast<R>();
}

/// The servers of the saved accounts and the last one signed in to.
Future<List<String>> savedServers() async {
  final p = await SharedPreferences.getInstance();
  final list = <String>{};
  try {
    final raw = jsonDecode(p.getString('accounts') ?? '[]');
    if (raw is List) list.addAll(raw.map(Account.fromJson).whereType<Account>().map((a) => a.server));
  } on FormatException {
    // a damaged list: only the last server
  }
  if (p.getString('server') case final s?) list.add(Jellyfin.normalize(s));
  return list.toList();
}

/// `GET /System/Info/Public` with nothing else sent, given 1.5 s.
Future<Map<String, Object?>?> probeJellyfin(String base) async {
  final client = http.Client();
  try {
    final r = await client.get(Uri.parse('$base/System/Info/Public')).timeout(const Duration(milliseconds: 1500));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body);
    return j is Map<String, Object?> ? j : null;
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

/// Jellyfin's LAN discovery: "who is JellyfinServer?" to UDP 7359 on the
/// whole network and on each interface's own, gathering replies for [wait].
/// ponytail: each interface's broadcast is taken as its /24, since Dart does
/// not give the netmask; the all-ones broadcast covers the usual home network.
Future<List<({String raw, String from})>> askLan(Duration wait) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final replies = <({String raw, String from})>[];
  try {
    socket.broadcastEnabled = true;
    socket.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = socket.receive();
      if (d != null) replies.add((raw: utf8.decode(d.data, allowMalformed: true), from: d.address.address));
    });
    final targets = {InternetAddress('255.255.255.255')};
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (a.isLoopback) continue;
        final b = a.rawAddress;
        targets.add(InternetAddress('${b[0]}.${b[1]}.${b[2]}.255'));
      }
    }
    final ask = utf8.encode('who is JellyfinServer?');
    for (final t in targets) {
      try {
        socket.send(ask, t, 7359);
      } catch (_) {} // an interface that cannot broadcast
    }
    await Future<void>.delayed(wait);
  } finally {
    socket.close();
  }
  return replies;
}
