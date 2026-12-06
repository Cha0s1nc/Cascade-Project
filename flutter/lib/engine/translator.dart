// Lyric translation into English: Cascade's own models through bergamot
// (flutter/native/bergamot, over dart:ffi on a background isolate), or
// Apple's Translation framework on a Mac (macos/Runner/Translation.swift).
// LyricTranslator is the desktop's ensureLyricsTranslation and translateLines
// (renderer.js): which engine, the download, the cache, and the order lines
// are asked in. lib/core/lyric_translation.dart decides what each line sends.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:cascade/core/log.dart';
import 'package:cascade/core/lyric_translation.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/translation_cache.dart';
import 'package:cascade/core/translation_models.dart';

/// Where the build puts the library beside the app. CASCADE_TRANSLATE_LIB
/// points elsewhere (tests, a local build).
String bergamotLibraryPath() {
  if (Platform.environment['CASCADE_TRANSLATE_LIB'] case final p? when p.isNotEmpty) return p;
  final dir = File(Platform.resolvedExecutable).parent.path;
  if (Platform.isWindows) return '$dir\\cascade_translate.dll';
  if (Platform.isMacOS) return '$dir/../Frameworks/libcascade_translate.dylib';
  return '$dir/lib/libcascade_translate.so';
}

typedef _LoadC = Pointer<Void> Function(Pointer<Utf8>);
typedef _Load = Pointer<Void> Function(Pointer<Utf8>);
typedef _TranslateC = Pointer<Pointer<Utf8>> Function(Pointer<Void>, Pointer<Pointer<Utf8>>, Int32);
typedef _Translate = Pointer<Pointer<Utf8>> Function(Pointer<Void>, Pointer<Pointer<Utf8>>, int);
typedef _FreeC = Void Function(Pointer<Pointer<Utf8>>, Int32);
typedef _Free = void Function(Pointer<Pointer<Utf8>>, int);
typedef _UnloadC = Void Function(Pointer<Void>);
typedef _Unload = void Function(Pointer<Void>);

/// The engine's text interface, so tests can stand in for bergamot and Apple.
abstract interface class LineEngine {
  /// English for [text], from language [key]. Throws when it cannot.
  Future<String> translate(String key, String text);
}

/// bergamot on its own isolate, one model loaded at a time (the one being
/// used; switching languages unloads the last). Retired after five idle
/// minutes, as the desktop retires its workers, so a model's memory is not
/// held for a song that is long over.
class Bergamot implements LineEngine {
  Bergamot(this.models, {String? library}) : library = library ?? bergamotLibraryPath();
  final TranslationModels models;
  final String library;

  /// Whether the library opens on this machine. Checked once; a library that
  /// is missing or will not load hides Translate for Cascade's models.
  late final bool available = () {
    try {
      DynamicLibrary.open(library);
      return true;
    } catch (e) {
      log('translation library unavailable ($library): $e');
      return false;
    }
  }();

  Future<SendPort>? _worker;
  Isolate? _isolate;
  Timer? _idle;
  int _busy = 0;

  Future<SendPort> _start() async {
    final rx = ReceivePort();
    _isolate = await Isolate.spawn(_bergamotWorker, (rx.sendPort, library));
    return await rx.first as SendPort;
  }

  @override
  Future<String> translate(String key, String text) async {
    final info = models.manifest.models[key];
    if (info == null) throw StateError('no Cascade model for $key');
    _idle?.cancel();
    _busy++;
    try {
      final port = await (_worker ??= _start());
      final reply = ReceivePort();
      port.send((key, bergamotConfig(info, models.folder(key).path), text, reply.sendPort));
      final (ok, out) = await reply.first as (bool, String);
      reply.close();
      if (!ok) throw StateError(out);
      return out;
    } finally {
      if (--_busy == 0) _idle = Timer(const Duration(minutes: 5), () => stop().ignore());
    }
  }

  /// Unloads the model and ends the isolate (a model being removed, or idle);
  /// done once the worker has exited, so the model's files are free.
  Future<void> stop() async {
    _idle?.cancel();
    if (_busy > 0) return; // never pull the worker out from under a line
    final w = _worker, iso = _isolate;
    _worker = null;
    _isolate = null;
    if (w == null || iso == null) return;
    final exited = ReceivePort();
    iso.addOnExitListener(exited.sendPort);
    (await w).send(null);
    await exited.first;
    exited.close();
  }
}

/// The isolate: loads a model when asked for a new language, translates one
/// line per message, unloads on null. Replies (true, english) or (false, why).
void _bergamotWorker((SendPort, String) args) {
  final (main, path) = args;
  final lib = DynamicLibrary.open(path);
  final load = lib.lookupFunction<_LoadC, _Load>('ct_load');
  final translate = lib.lookupFunction<_TranslateC, _Translate>('ct_translate');
  final free = lib.lookupFunction<_FreeC, _Free>('ct_free_result');
  final unload = lib.lookupFunction<_UnloadC, _Unload>('ct_unload');
  String? loaded;
  var handle = nullptr.cast<Void>();
  void drop() {
    if (handle != nullptr) unload(handle);
    handle = nullptr;
    loaded = null;
  }

  final rx = ReceivePort();
  main.send(rx.sendPort);
  rx.listen((msg) {
    if (msg == null) {
      drop();
      Isolate.exit();
    }
    final (key, config, text, reply) = msg as (String, String, String, SendPort);
    try {
      if (loaded != key) {
        drop();
        final c = config.toNativeUtf8();
        handle = load(c);
        malloc.free(c);
        if (handle == nullptr) throw StateError('the $key model would not load');
        loaded = key;
      }
      final line = text.toNativeUtf8();
      final lines = malloc<Pointer<Utf8>>()..value = line;
      final out = translate(handle, lines, 1);
      malloc
        ..free(line)
        ..free(lines);
      if (out == nullptr) throw StateError('translation failed');
      final english = out[0].toDartString();
      free(out, 1);
      reply.send((true, english));
    } catch (e) {
      drop(); // the next line starts from a fresh load
      reply.send((false, '$e'));
    }
  });
}

/// Apple's Translation framework through the Mac runner. Off the Mac, or
/// below macOS 26, [supported] is false and nothing else is asked.
class AppleTranslation implements LineEngine {
  static const _ch = MethodChannel('cascade/translation');

  late final Future<bool> supported = Platform.isMacOS
      ? _ch.invokeMethod<bool>('supported').then((v) => v ?? false, onError: (_) => false)
      : Future.value(false);

  Future<Map<String, AppleLanguageStatus>> availability(List<String> keys) async {
    final m = await _ch.invokeMapMethod<String, String>('availability', {'languages': keys}) ?? {};
    return {for (final MapEntry(:key, :value) in m.entries) key: AppleLanguageStatus.values.byName(value)};
  }

  @override
  Future<String> translate(String key, String text) async => (await _ch.invokeMethod<String>('translate', {'source': key, 'text': text}))!;

  Future<void> openSettings() => _ch.invokeMethod('openSettings');
}

/// The translation of one lyric sheet, filled in line by line as it lands.
class SheetTranslation {
  SheetTranslation(this.sheet, this.lang, this.plans) : english = List.filled(plans.length, '');

  /// The sheet's lines, by identity: a reload or edit makes a new list.
  final Object sheet;
  final String lang;
  final List<LinePlan> plans;
  final List<String> english;
  bool done = false;
}

/// What the Translate bar and the lyric lines read; one for the app.
class LyricTranslator extends ChangeNotifier {
  LyricTranslator({required this.settings, required this.models, required this.cache, required this.mozilla, this.apple, bool Function()? libraryLoads})
    : _libraryLoads = libraryLoads ?? (() => true);
  final Settings settings;
  final TranslationModels models;
  final TranslationCache cache;
  final LineEngine mozilla;
  final AppleTranslation? apple;

  /// False when the bergamot library would not load: no Cascade models then.
  /// Asked the first time a sheet in one of their languages shows, not at launch.
  final bool Function() _libraryLoads;
  bool get mozillaAvailable => _libraryLoads();

  /// The button's label while busy or failed ('Downloading…', '45%', 'Failed').
  String status = '';

  /// A language waiting on its install in macOS (the button says Install X…).
  String? pendingInstall;

  SheetTranslation? current;
  Future<void>? _running;
  Object? _runningFor;
  Timer? _flash;

  bool _appleOn = false;
  Map<String, AppleLanguageStatus> _appleStatus = const {};

  /// Asks Apple which languages it has (cheap): at launch, before each
  /// translation, and when Settings changes an engine.
  Future<void> refreshApple() async {
    _appleOn = settings.appleTranslationEnabled && apple != null && await apple!.supported;
    if (_appleOn) {
      try {
        _appleStatus = await apple!.availability(appleTranslationKeys);
      } catch (e) {
        log('Apple Translation availability failed: $e');
        _appleStatus = const {};
      }
    }
    notifyListeners();
  }

  Map<String, AppleLanguageStatus> get appleStatus => _appleOn ? _appleStatus : const {};

  TranslationEngine engineFor(String key) => pickTranslationEngine(
    appleEnabled: _appleOn,
    appleStatus: _appleOn ? _appleStatus[key] : null,
    hasModel: isModelKey(key) && mozillaAvailable,
    mozillaChosen: settings.appleMozillaChosen.contains(key),
  );

  /// The language a Translate button is offered for, or null for none.
  String? languageFor(List<String> lines) {
    if (!settings.lyricsTranslationEnabled) return null;
    final lang = translationLanguageFor(lines);
    return lang != null && engineFor(lang) != TranslationEngine.none ? lang : null;
  }

  void _setStatus(String label, [Duration? clearAfter]) {
    status = label;
    _flash?.cancel();
    if (clearAfter != null) {
      _flash = Timer(clearAfter, () {
        status = '';
        notifyListeners();
      });
    }
    notifyListeners();
  }

  /// Settings' Lyric translation switch: off hides Translate and strips what
  /// is on screen; on translates the sheet showing if Translate was on.
  void setEnabled(bool on) {
    settings.setLyricsTranslationEnabled(on);
    notifyListeners();
    if (on) ensure().ignore();
  }

  /// Settings' Use Apple Translation switch.
  Future<void> setAppleEnabled(bool on) {
    settings.setAppleTranslationEnabled(on);
    return engineChanged();
  }

  /// Settings' Ask again: languages given Cascade's model go back to asking
  /// to install them in macOS.
  Future<void> resetMozillaChosen() {
    settings.setAppleMozillaChosen(const {});
    return engineChanged();
  }

  /// Settings' Remove: the model is unloaded first, so its files can go.
  Future<void> removeModel(String key) async {
    if (mozilla case final Bergamot b) await b.stop();
    models.remove(key);
    if (current?.lang == key) current = null;
    notifyListeners();
  }

  /// The sheet on screen, as the lyric view last showed it.
  Object? _sheet;
  List<String> _lines = const [];
  int Function() _playhead = () => 0;

  /// The lyric view's sheet appeared (a new song, a reload, an edit): it is
  /// what the button, Settings and a running translation act on.
  Future<void> show(Object sheet, List<String> lines, int Function() playhead) {
    if (!identical(sheet, _sheet)) {
      _sheet = sheet;
      _lines = lines;
      _playhead = playhead;
    }
    // Called while the view builds; what ensure() changes is told after it.
    return Future.microtask(ensure);
  }

  /// The language of the sheet on screen, when it can be translated.
  String? get offered => _sheet == null ? null : languageFor(_lines);

  /// The Translate button. Done when this press's translation is (or the
  /// sheet turned out to need an install: [pendingInstall], for the prompt).
  Future<void> toggle() {
    final on = !settings.lyricsTranslateOn;
    if (!on) pendingInstall = null;
    settings.setLyricsTranslateOn(on);
    _setStatus('');
    return ensure();
  }

  /// "Use Cascade's model" in the install prompt.
  Future<void> chooseMozilla(String key) {
    settings.setAppleMozillaChosen({...settings.appleMozillaChosen, key});
    pendingInstall = null;
    _setStatus('');
    return ensure();
  }

  /// Cancel or Open System Settings in the install prompt: the song stays
  /// untranslated, and pressing Translate again after installing is enough.
  void dismissInstall() {
    pendingInstall = null;
    settings.setLyricsTranslateOn(false);
    _setStatus('');
  }

  /// Settings changed an engine (Apple on or off, the Cascade-model choices
  /// reset): what is on screen came from the other one, so translate again.
  Future<void> engineChanged() async {
    current = null;
    pendingInstall = null;
    _setStatus('');
    await refreshApple();
    await ensure();
  }

  /// Translates the sheet on screen if translations are on and it needs it.
  /// Safe to call any time: a finished sheet returns, and a second call joins
  /// the one running.
  Future<void> ensure() {
    final sheet = _sheet, lines = _lines;
    if (sheet == null || !settings.lyricsTranslationEnabled || !settings.lyricsTranslateOn || lines.isEmpty) return Future.value();
    if (identical(current?.sheet, sheet) && current!.done) return Future.value();
    if (identical(_runningFor, sheet)) return _running!;
    final key = languageFor(lines);
    if (pendingInstall != null && pendingInstall != key) {
      pendingInstall = null;
      _setStatus('');
    }
    if (key == null) return Future.value();
    _runningFor = sheet;
    return _running = _run(sheet, lines, key, () => _playhead()).whenComplete(() {
      if (identical(_runningFor, sheet)) {
        _runningFor = null;
        _running = null;
      }
      notifyListeners();
    });
  }

  Future<void> _run(Object sheet, List<String> lines, String key, int Function() playhead) async {
    // The song moved on, or translations were switched off.
    bool stale() => !identical(_sheet, sheet) || !settings.lyricsTranslateOn;
    try {
      if (_appleOn) await refreshApple();
      final engine = engineFor(key);
      if (stale() || engine == TranslationEngine.none) return _setStatus('');
      if (engine == TranslationEngine.needsInstall) {
        pendingInstall = key;
        return _setStatus('Install ${translationLanguageName(key)}…');
      }
      pendingInstall = null;
      if (engine == TranslationEngine.mozilla && models.state(key) != ModelState.verified) {
        _setStatus('Downloading…');
        void progress() => _setStatus('Downloading ${(models.progress(key) * 100).round()}%');
        models.addListener(progress);
        // Carries on if the song changes, so the next song in this language has it.
        await models.download(key).whenComplete(() => models.removeListener(progress));
        if (stale()) return _setStatus('');
      }
      _setStatus(engine == TranslationEngine.apple ? 'Translating…' : 'Loading…');
      final t = current = SheetTranslation(sheet, key, planSheet(lines, key));
      await _translate(t, engine == TranslationEngine.apple ? apple! : mozilla, engine.name, playhead, stale);
      if (stale()) return _setStatus('');
      t.done = true;
      _setStatus('');
    } catch (e) {
      log('translation failed: $e');
      _setStatus('Failed', const Duration(milliseconds: 2500));
    }
  }

  /// translateLines: repeated lines once (a sheet is mostly chorus), cached
  /// lines at once, then from the line being sung onwards, asking the
  /// playhead again after every line so a seek re-aims it; lines before it
  /// last. One line per call: batching would bleed one line's context into
  /// the next.
  Future<void> _translate(SheetTranslation t, LineEngine engine, String name, int Function() playhead, bool Function() stale) async {
    final units = [for (final p in t.plans) p.mode == PlanMode.skip ? '' : p.text.trim()];
    final pending = <String, List<int>>{};
    for (var i = 0; i < units.length; i++) {
      if (units[i].isNotEmpty) (pending[units[i]] ??= []).add(i);
    }
    final total = pending.length;
    var done = 0;
    String cacheKey(String text) => '$name|${t.lang}|$text';
    void land(String text, String english) {
      for (final i in pending.remove(text)!) {
        t.english[i] = english;
      }
      _setStatus('${(++done / total * 100).round()}%');
    }

    for (final text in [...pending.keys]) {
      if (await cache.get(cacheKey(text)) case final hit?) land(text, hit);
    }
    while (pending.isNotEmpty && !stale()) {
      final cur = playhead().clamp(0, units.length - 1);
      final text = [for (var n = 0; n < units.length; n++) units[(cur + n) % units.length]].firstWhere(pending.containsKey);
      final english = await engine.translate(t.lang, text);
      cache.put(cacheKey(text), english).ignore();
      land(text, english);
    }
  }

  /// What goes under line [i] of [sheet], or null: the English of the line,
  /// of its foreign phrase, or of the words a Latin-script line changed.
  // ponytail: one row under the line, not placed under each phrase as the
  // desktop's glosses are; measure word positions if people ask for it.
  String? under(Object sheet, int i, String source) {
    final t = current;
    if (!settings.lyricsTranslationEnabled || !settings.lyricsTranslateOn || t == null || !identical(t.sheet, sheet) || i >= t.plans.length) return null;
    final plan = t.plans[i], english = t.english[i].trim();
    if (plan.mode == PlanMode.skip || english.isEmpty) return null;
    if (plan.mode == PlanMode.run) return english.toLowerCase() == plan.text.trim().toLowerCase() ? null : english;
    if (isNonLatinLanguage(t.lang)) return english.toLowerCase() == source.trim().toLowerCase() ? null : english;
    final view = latinView(source.trim(), english);
    return switch (view.mode) {
      LatinMode.none => null,
      LatinMode.rows => english,
      LatinMode.glosses => view.glosses.map((g) => g.text).join(' · '),
    };
  }
}

/// The app's translator, set up in main.dart once the support folder is
/// known; null in the demo and in tests that do not make one.
LyricTranslator? lyricTranslator;
