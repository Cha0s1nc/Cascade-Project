// Local mode's screens (User Story 7): the way in from the sign-in screen and
// Settings, the folders in Settings > Library, and the scan's progress on
// Home. Desktop only: on a phone the folder picker hands back a content URI,
// not a folder Cascade can walk.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/library.dart';
import 'package:cascade/core/local_library.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/widgets.dart';

/// Whether this device can use folders as the library.
bool get localModeAvailable => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

Future<String?> _pick() => getDirectoryPath(confirmButtonText: 'Use this folder');

/// Local mode on the folders used last time, or the folder picker the first
/// time.
Future<void> useFoldersInstead(Library lib) async {
  final saved = (await SharedPreferences.getInstance()).getStringList('localLibraryRoots') ?? const [];
  final roots = saved.isNotEmpty ? saved : [?await _pick()];
  if (roots.isNotEmpty) await lib.startLocal?.call(roots);
}

/// The folders kept, and the library on them again.
Future<void> _setRoots(LocalLibrary l, List<String> roots) async {
  await (await SharedPreferences.getInstance()).setStringList('localLibraryRoots', roots);
  await l.start(roots);
}

String _count(int n, String one) => '$n ${n == 1 ? one : '${one}s'}';

/// What the library holds, or how far the scan has got.
String localStatus(LocalLibrary l) {
  if (l.scanning && l.progress.total > 0) return 'Reading your folders: ${l.progress.done} of ${l.progress.total} files';
  if (l.scanning) return 'Looking through your folders';
  final c = l.counts;
  return [
    _count(c.songs, 'song'),
    if (c.movies > 0) _count(c.movies, 'movie'),
    if (c.episodes > 0) _count(c.episodes, 'episode'),
  ].join(', ');
}

/// Settings > Library in Local mode: each folder (its own library), Add,
/// Remove and Rescan, and the way back to a server.
class LocalFoldersGroup extends StatelessWidget {
  const LocalFoldersGroup({super.key, required this.lib, required this.local});
  final Library lib;
  final LocalLibrary local;

  Future<void> _add(BuildContext context) async {
    final path = await _pick();
    if (path == null) return;
    final current = [for (final r in local.roots) r.path];
    if (addFolderProblem(path, current) case final problem?) {
      if (context.mounted) toast(context, problem, error: true);
      return;
    }
    await _setRoots(local, [...current, path]);
  }

  Future<void> _remove(BuildContext context, String path) async {
    final ok = await confirm(
      context,
      'Remove this folder?',
      '$path\n\nIts music and videos leave Cascade. Nothing in the folder is touched, and adding it back brings your likes and plays with it.',
      'Remove',
    );
    if (ok) await _setRoots(local, [for (final r in local.roots) if (r.path != path) r.path]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: local,
    builder: (context, _) {
      final roots = local.roots;
      return SettingsGroup('Folders on this computer', [
        SettingRow(
          'Your library',
          subtitle: '${localStatus(local)}. Cascade only reads these folders, never changes them.',
          trailing: Pill('Rescan', primary: false, onTap: local.scanning ? null : local.scan),
        ),
        for (final r in roots)
          SettingRow(
            r.name,
            subtitle: r.missing ? '${r.path}\nNot found, so what was in it stays until it is back (a drive not plugged in?)' : r.path,
            error: r.missing,
            indent: 12,
            trailing: roots.length > 1 ? Pill('Remove', primary: false, danger: true, onTap: () => _remove(context, r.path)) : null,
          ),
        SettingRow(
          'Add a folder',
          subtitle: 'Each folder is its own library, as on a Jellyfin server',
          trailing: Pill('Add', primary: false, onTap: () => _add(context)),
        ),
        SettingRow(
          'Use a Jellyfin server instead',
          subtitle: 'Your folders and what you did with them stay here for next time',
          trailing: Pill('Switch', primary: false, onTap: lib.stopLocal),
        ),
      ]);
    },
  );
}

/// Settings > Library on a server: the way into Local mode.
class UseFoldersGroup extends StatelessWidget {
  const UseFoldersGroup({super.key, required this.lib});
  final Library lib;

  @override
  Widget build(BuildContext context) => SettingsGroup('Folders on this computer', [
    SettingRow(
      'Use folders on this computer instead',
      subtitle: 'Music and videos straight from your folders, with no server. Your accounts stay signed in for when you come back.',
      trailing: Pill('Switch', primary: false, onTap: () => useFoldersInstead(lib)),
    ),
  ]);
}

/// Home in Local mode: how far the scan has got, while it runs.
class LocalScanLine extends StatelessWidget {
  const LocalScanLine({super.key, required this.local});
  final LocalLibrary local;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: local,
    builder: (context, _) => !local.scanning
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              spacing: 10,
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: local.progress.total > 0 ? local.progress.done / local.progress.total : null,
                  ),
                ),
                Flexible(child: Text(localStatus(local), style: ts(13, c: K.text2))),
              ],
            ),
          ),
  );
}
