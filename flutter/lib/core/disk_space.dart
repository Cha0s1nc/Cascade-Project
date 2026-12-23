// How much room is left on the disk a folder is on, for the Downloads page.
// Dart has no call for it: df everywhere but Windows, kernel32 there.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Bytes free for this user, or null when the system will not say.
Future<int?> freeSpace(String folder) async {
  try {
    if (Platform.isWindows) return _windowsFree(folder);
    final r = await Process.run('df', ['-Pk', folder]).timeout(const Duration(seconds: 5));
    return r.exitCode == 0 ? parseDf('${r.stdout}') : null;
  } catch (_) {
    return null;
  }
}

/// `df -Pk`: a heading, then one line whose fourth column is KB available.
/// The first column (the device) may itself hold spaces, so the columns are
/// found from the percentage after them.
int? parseDf(String out) {
  final lines = out.trim().split('\n');
  if (lines.length < 2) return null;
  final kb = RegExp(r'\s(\d+)\s+\d+%\s').firstMatch(lines.last)?.group(1);
  return kb == null ? null : int.parse(kb) * 1024;
}

int? _windowsFree(String folder) {
  final ask = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
        int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)
      >('GetDiskFreeSpaceExW');
  final path = folder.toNativeUtf16(), free = calloc<Uint64>();
  try {
    return ask(path, free, nullptr, nullptr) != 0 ? free.value : null;
  } finally {
    calloc
      ..free(path)
      ..free(free);
  }
}
