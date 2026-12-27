// Log lines never keep a sign-in token, key or password. All tokens here are
// made up.
import 'package:cascade/core/log.dart';
import 'package:flutter_test/flutter_test.dart';

const fake = 'f4k3t0k3n0000000000000000000000';

void main() {
  test('the remote socket error from 2.4 loses its ApiKey', () {
    final line = redact(
      'remote: could not connect: WebSocketException: Connection to '
      "'https://music.example.test:8920/socket?ApiKey=$fake&deviceId=abc' was not upgraded to websocket",
    );
    expect(line, isNot(contains(fake)));
    expect(line, contains('ApiKey=<redacted>&deviceId=abc'), reason: 'the rest of the address stays for debugging');
  });

  test('every way a token rides in an address', () {
    for (final s in [
      'GET http://h/Audio/1/universal?api_key=$fake',
      'http://h/x?a=1&access_token=$fake#t',
      'wss://h/socket?token=$fake',
      'http://h/x;X-Emby-Token=$fake',
      'http://h/x?Password=$fake&u=me',
    ]) {
      expect(redact(s), isNot(contains(fake)), reason: s);
    }
  });

  test('headers', () {
    for (final s in [
      'X-Emby-Token: $fake',
      '{X-Emby-Token: $fake, Accept: */*}',
      '"X-MediaBrowser-Token": "$fake"',
      'Authorization: Bearer $fake',
      'authorization=Basic $fake',
      'Authorization: MediaBrowser Client="Cascade", Device="Mac", DeviceId="d1", Version="2.5.0", Token="$fake"',
    ]) {
      final out = redact(s);
      expect(out, isNot(contains(fake)), reason: s);
    }
    expect(redact('Authorization: MediaBrowser Client="Cascade", Token="$fake"'), contains('Client="Cascade"'));
  });

  test('a sign-in response and a sign-in inside an address', () {
    expect(redact('{"User":{"Name":"jon"},"AccessToken":"$fake"}'), isNot(contains(fake)));
    expect(redact('{"Username":"jon","Pw":"$fake"}'), isNot(contains(fake)));
    final url = redact('could not reach https://jon:$fake@music.example.test/');
    expect(url, isNot(contains(fake)));
    expect(url, contains('https://<redacted>@music.example.test/'));
  });

  test('ordinary lines are left alone', () {
    for (final s in [
      'playback: 12 songs queued, crossfade 6s',
      'lyrics: Kugou matched 0.72, token count 41',
      'http://h/Items?userId=u1&limit=50',
      'Tokenizer ready',
    ]) {
      expect(redact(s), s);
    }
  });

  test('log() keeps only the redacted line', () {
    recentLog.clear();
    log('remote: could not connect: wss://h/socket?ApiKey=$fake');
    expect(recentLog.single, isNot(contains(fake)));
  });
}
