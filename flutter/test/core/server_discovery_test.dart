// Server discovery (T081): what each source turns into, one row a server,
// and that only Jellyfin's public info is asked of anyone.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/server_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final tailscale = jsonEncode({
    'Self': {
      'TailscaleIPs': ['100.64.0.1'],
      'Online': true,
    },
    'Peer': {
      'a': {
        'HostName': 'media',
        'TailscaleIPs': ['100.64.0.2', 'fd7a:115c:a1e0::2'],
        'Online': true,
      },
      'b': {
        'HostName': 'phone',
        'TailscaleIPs': ['100.64.0.3'],
        'Online': false,
      },
    },
  });
  final netbird = jsonEncode({
    'peers': {
      'details': [
        {'netbirdIp': '10.100.6.53', 'status': 'Connected'},
        {'netbirdIp': '10.100.7.1', 'status': 'Idle'},
        {'netbirdIp': '10.100.7.2', 'status': 'Disconnected'},
      ],
    },
  });

  test('VPN peers: online IPv4 ones only', () {
    expect(tailscalePeers(tailscale), ['100.64.0.2']);
    expect(netbirdPeers(netbird), ['10.100.6.53', '10.100.7.1']);
    expect(tailscalePeers('{}'), isEmpty);
    expect(netbirdPeers('{"peers": {}}'), isEmpty);
  });

  test('a LAN reply needs an address and an id', () {
    expect(parseLanReply('{"Address": "http://192.168.1.40:8096", "Id": "abc", "Name": "Den"}'), (
      id: 'abc',
      name: 'Den',
      address: 'http://192.168.1.40:8096',
      via: FoundVia.lan,
    ));
    expect(parseLanReply('{"Address": "http://x:8096"}'), isNull);
    // Jellyfin in Docker reports its container's address: the sender's is the one that works.
    final docker = '{"Address": "http://127.0.0.1:8096", "Id": "abc", "Name": "Den"}';
    expect(parseLanReply(docker, from: '192.168.1.94')?.address, 'http://192.168.1.94:8096');
    expect(parseLanReply('{"Address": "https://media.example.com", "Id": "abc"}', from: '192.168.1.94')?.address, 'https://media.example.com');
    expect(parseLanReply('not json'), isNull);
  });

  test('one row a server: the first way it was found wins, saved ones without an id go by address', () {
    final rows = merge([
      (id: 'a', name: 'Den', address: 'https://media.example.com', via: FoundVia.saved),
      (id: '', name: 'old.example.com', address: 'http://old.example.com/', via: FoundVia.saved),
      (id: 'a', name: 'Den', address: 'http://192.168.1.40:8096', via: FoundVia.lan),
      (id: '', name: 'old', address: 'http://old.example.com', via: FoundVia.saved),
      (id: 'b', name: 'nas', address: 'http://10.100.6.53:8096', via: FoundVia.vpn),
    ]);
    expect([for (final r in rows) '${r.via.label} ${r.name}'], ['Saved Den', 'Saved old.example.com', 'VPN nas']);
  });

  test('pool keeps order and never runs more than its width at once', () async {
    var running = 0, most = 0;
    final out = await pool(List.generate(20, (i) => i), 8, (i) async {
      most = running + 1 > most ? running + 1 : most;
      running++;
      await Future<void>.delayed(Duration(milliseconds: 5 + i % 3));
      running--;
      return i * 2;
    });
    expect(out, List.generate(20, (i) => i * 2));
    expect(most, 8);
  });

  ProcessResult ok(String out) => ProcessResult(1, 0, out, '');

  test('a search: saved, LAN and VPN, each asked once, nothing but public info', () async {
    final runs = <String>[], probed = <String>[];
    final d = ServerDiscovery(
      computer: true,
      saved: () async => ['https://media.example.com', 'http://gone.example.com'],
      lan: (_) async => [
        (raw: '{"Address": "http://192.168.1.40:8096", "Id": "den", "Name": "Den"}', from: '192.168.1.40'),
        (raw: 'junk', from: '192.168.1.41'),
      ],
      run: (exe, args) async {
        runs.add('$exe ${args.join(' ')}');
        if (exe.toLowerCase().contains('tailscale')) {
          if (exe != 'tailscale') throw const ProcessException('x', []);
          return ok(tailscale);
        }
        return exe == 'netbird' ? ok(netbird) : throw const ProcessException('x', []);
      },
      probe: (base) async {
        probed.add(base);
        return switch (base) {
          'https://media.example.com' => {'Id': 'den', 'ServerName': 'Den'},
          'http://10.100.6.53:8096' => {'Id': 'rog', 'ServerName': 'rog'},
          'http://100.64.0.2:8096' => {'Id': 'den', 'ServerName': 'Den'},
          _ => null,
        };
      },
    );
    final updates = await d.search().toList();
    expect(updates, hasLength(3), reason: 'one update a source');
    expect(
      [for (final r in updates.last) '${r.via.label} ${r.name} ${r.address}'],
      ['Saved Den https://media.example.com', 'Saved gone.example.com http://gone.example.com', 'VPN rog http://10.100.6.53:8096'],
    );
    expect(runs.every((r) => r.endsWith(' status --json')), isTrue);
    expect(probed.where((b) => b.contains(':8920')).every((b) => b.startsWith('https://')), isTrue);
    expect(probed, containsAll(['http://10.100.6.53:8096', 'https://10.100.6.53:8920', 'http://10.100.7.1:8096', 'http://100.64.0.2:8096']));
  });

  test('a phone runs no VPN tool', () async {
    var ran = false;
    final d = ServerDiscovery(
      computer: false,
      saved: () async => const [],
      lan: (_) async => const [],
      run: (exe, args) async {
        ran = true;
        return ok('{}');
      },
      probe: (_) async => null,
    );
    expect((await d.search().toList()).last, isEmpty);
    expect(ran, isFalse);
  });

  test('a source that throws counts as nothing found', () async {
    final d = ServerDiscovery(
      computer: false,
      saved: () async => throw StateError('no prefs'),
      lan: (_) async => throw const SocketException('no network'),
      probe: (_) async => null,
    );
    expect((await d.search().toList()).last, isEmpty);
  });
}
