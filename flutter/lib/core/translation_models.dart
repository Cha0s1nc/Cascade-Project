// Cascade's own translation models: Mozilla's Firefox Translations models, one
// per source language into English, downloaded on first use, as the desktop's
// main.js does. Same manifest (assets/translation-models.json is a copy of
// desktop/translation-models.json, kept equal by a test), same sources (the
// GitHub release first, then Mozilla's CDN) and same SHA-256 pins.
//
// A model goes absent -> downloading -> verified: its files land in
// <dir>/<key>.partial, each checked against its pin, and the folder is renamed
// to <dir>/<key> only once every file passed. A file that fails its check is
// deleted. Only a verified folder is ever handed to the engine (loaded).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

typedef ModelFile = ({String part, String file, int size, String sha256, String mozilla});
typedef ModelInfo = ({String key, String name, List<ModelFile> files});

/// The parsed manifest. Unknown or malformed entries are dropped.
class TranslationManifest {
  TranslationManifest._(this.github, this.models);
  final String github;
  final Map<String, ModelInfo> models;

  factory TranslationManifest.parse(String json) {
    final d = jsonDecode(json) as Map;
    final models = <String, ModelInfo>{};
    for (final MapEntry(:key, :value) in (d['models'] as Map).entries) {
      if (key is! String || value is! Map || value['files'] is! Map) continue;
      final files = <ModelFile>[
        for (final MapEntry(key: part, value: f) in (value['files'] as Map).entries)
          if (f is Map && f['file'] is String && f['size'] is int && f['sha256'] is String && f['mozilla'] is String)
            (part: part as String, file: f['file'] as String, size: f['size'] as int, sha256: f['sha256'] as String, mozilla: f['mozilla'] as String),
      ];
      // A file name becomes a path: never anything but a plain name.
      if (files.any((f) => f.file.contains('/') || f.file.contains('\\') || f.file.startsWith('.'))) continue;
      models[key] = (key: key, name: value['name'] as String? ?? key, files: files);
    }
    return TranslationManifest._(d['github'] as String, models);
  }
}

int modelBytes(ModelInfo m) => m.files.fold(0, (n, f) => n + f.size);

enum ModelState { absent, downloading, verified }

/// Downloads, checks and removes models under [dir], reporting progress.
class TranslationModels extends ChangeNotifier {
  TranslationModels(this.dir, this.manifest, {http.Client? client}) : _http = client ?? http.Client();
  final Directory dir;
  final TranslationManifest manifest;
  final http.Client _http;
  final _downloads = <String, Future<void>>{};
  final _transferred = <String, int>{};

  /// The last download failure per model, for Settings.
  final errors = <String, String>{};

  Directory folder(String key) => Directory('${dir.path}/$key');

  ModelState state(String key) => _downloads.containsKey(key)
      ? ModelState.downloading
      : folder(key).existsSync()
      ? ModelState.verified
      : ModelState.absent;

  /// 0 to 1 while downloading.
  double progress(String key) {
    final m = manifest.models[key];
    return m == null ? 0 : (_transferred[key] ?? 0) / modelBytes(m);
  }

  /// Downloads [key] unless it is already here; a second call joins the first.
  Future<void> download(String key) {
    final m = manifest.models[key];
    if (m == null) return Future.error(ArgumentError('Unknown translation model: $key'));
    if (folder(key).existsSync()) return Future.value();
    return _downloads[key] ??= () async {
      errors.remove(key);
      notifyListeners();
      final partial = Directory('${dir.path}/$key.partial');
      try {
        if (partial.existsSync()) partial.deleteSync(recursive: true); // an interrupted run's leftovers
        partial.createSync(recursive: true);
        var completed = 0;
        for (final f in m.files) {
          final dest = File('${partial.path}/${f.file}');
          Object? last;
          for (final url in ['${manifest.github}$key-en.${f.file}', f.mozilla]) {
            try {
              // The hash is what proves a complete, untampered file. Never skip it.
              if (await _fetch(Uri.parse(url), dest, (n) => _report(key, completed + n)) == f.sha256) {
                last = null;
                break;
              }
              last = 'checksum mismatch';
            } catch (e) {
              last = e;
            }
            if (dest.existsSync()) dest.deleteSync();
            _report(key, completed);
          }
          if (last != null) throw StateError('${f.file}: $last');
          completed += f.size;
        }
        partial.renameSync(folder(key).path);
      } catch (e) {
        errors[key] = e is StateError ? e.message : '$e';
        if (partial.existsSync()) partial.deleteSync(recursive: true);
        rethrow;
      } finally {
        _downloads.remove(key);
        _transferred.remove(key);
        notifyListeners();
      }
    }();
  }

  /// Streams [url] to [dest], hashing as it goes; returns the hex SHA-256.
  Future<String> _fetch(Uri url, File dest, void Function(int) progress) async {
    final res = await _http.send(http.Request('GET', url));
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: url);
    final out = dest.openWrite();
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    var n = 0;
    try {
      await for (final chunk in res.stream) {
        hash.add(chunk);
        out.add(chunk);
        progress(n += chunk.length);
      }
    } finally {
      hash.close();
      await out.close();
    }
    return digest.value.toString();
  }

  DateTime _lastReport = DateTime(0);
  void _report(String key, int n) {
    _transferred[key] = n;
    final now = DateTime.now();
    if (now.difference(_lastReport) < const Duration(milliseconds: 250)) return;
    _lastReport = now;
    notifyListeners();
  }

  /// Removes a verified model. Not while it downloads.
  void remove(String key) {
    if (_downloads.containsKey(key)) throw StateError('This model is still downloading');
    if (folder(key).existsSync()) folder(key).deleteSync(recursive: true);
    notifyListeners();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// The bergamot config for a verified model in [folder]: the desktop's WASM
/// defaults and overrides (worker/translator-worker.js), with absolute paths.
/// Paths are JSON strings, which YAML reads as quoted scalars (spaces and
/// Windows backslashes stay intact).
String bergamotConfig(ModelInfo m, String folder) {
  String path(String part) => jsonEncode('$folder${Platform.pathSeparator}${m.files.firstWhere((f) => f.part == part).file}');
  final model = m.files.firstWhere((f) => f.part == 'model').file;
  final vocabs = m.files.any((f) => f.part == 'vocab') ? [path('vocab'), path('vocab')] : [path('srcvocab'), path('trgvocab')];
  return [
    'models: [${path('model')}]',
    'vocabs: [${vocabs.join(', ')}]',
    'shortlist: [${path('lex')}, false]',
    'beam-size: 1',
    'normalize: 1.0',
    'word-penalty: 0',
    'cpu-threads: 0',
    'gemm-precision: ${model.endsWith('intgemm8.bin') ? 'int8shiftAll' : 'int8shiftAlphaAll'}',
    'skip-cost: true',
    'alignment: soft',
    'quiet: true',
    'quiet-translation: true',
    'max-length-break: 128',
    'mini-batch-words: 1024',
    'workspace: 128',
    'max-length-factor: 2.0',
  ].join('\n');
}
