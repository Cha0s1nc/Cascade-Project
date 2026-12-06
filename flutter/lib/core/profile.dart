// CASCADE_PROFILE=<name>: a separate, empty profile beside the real one, as
// the desktop's `npm run dev:second` (--user-data-dir). Its settings carry
// their own key prefix, and its files (tokens, downloads, caches, models)
// live in profiles/<name> inside the app's folder. A switch from the classic
// app is left for the real profile. CASCADE_PROFILE_RESET=1 empties the
// profile at launch (its prefixed settings and its folder), for running the
// first-run setup again; the real profile is never touched.
// Keyring entries need no prefix: account ids are random.
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/log.dart';

/// The profile named by CASCADE_PROFILE, or null for the real one. Letters,
/// digits, - and _ only, since it names a folder.
final String? profile = parseProfile(Platform.environment['CASCADE_PROFILE']);

String? parseProfile(String? v) => v != null && RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(v) ? v : null;

/// Before anything reads settings.
Future<void> applyProfile() async {
  final raw = Platform.environment['CASCADE_PROFILE'];
  if (raw != null && raw.isNotEmpty && profile == null) log('CASCADE_PROFILE "$raw" ignored: letters, digits, - and _ only');
  if (profile == null) return;
  SharedPreferences.setPrefix('flutter.profile.$profile.');
  log('profile: $profile');
  if (Platform.environment['CASCADE_PROFILE_RESET'] != '1') return;
  // With the prefix set, clear() removes this profile's settings only.
  await (await SharedPreferences.getInstance()).clear();
  final dir = await appDataDir();
  await dir.delete(recursive: true);
  log('profile: $profile reset');
}

/// Where this profile keeps its files: the app's own folder, or a profile's
/// folder inside it.
Future<Directory> appDataDir() async {
  final base = await getApplicationSupportDirectory();
  if (profile == null) return base;
  return Directory('${base.path}${Platform.pathSeparator}profiles${Platform.pathSeparator}$profile')..createSync(recursive: true);
}
