// Sign-in taken over from the SFS or MEMS app on the same PC. While signed out, this app leaves
// "need.txt" in a folder of the Windows user; SFS or MEMS, where the person is signed in with
// mCourts, answers with "signin.txt": a code from the server that works once, for two minutes.
// The other side: SupportOffer.cs in the SFS and MEMS apps. Server: scs-api /api/mc/handoff*.

import 'dart:io';

class ScsHandoff {
  final Directory dir;
  DateTime? _asked;
  ScsHandoff(this.dir);

  /// Null where there is no such folder (not Windows).
  static ScsHandoff? forThisUser() {
    final base = Platform.isWindows ? Platform.environment['LOCALAPPDATA'] : null;
    return base == null || base.isEmpty
        ? null
        : ScsHandoff(Directory('$base\\ShaviyaniCourtsSupport-offer'));
  }

  File _file(String name) => File('${dir.path}${Platform.pathSeparator}$name');

  /// Says that a sign-in is wanted (repeated now and then: an old note is ignored), and
  /// returns the code when one has been left here. Each code is read once.
  Future<String?> poll() async {
    final answer = _file('signin.txt');
    if (await answer.exists()) {
      final fresh = DateTime.now().difference(await answer.lastModified()).inSeconds < 120;
      final code = (await answer.readAsString()).trim();
      await answer.delete();
      if (fresh && RegExp(r'^[A-Za-z0-9_-]{20,100}$').hasMatch(code)) return code;
    }
    final now = DateTime.now();
    if (_asked == null || now.difference(_asked!).inSeconds >= 10) {
      await dir.create(recursive: true);
      await _file('need.txt').writeAsString(now.toUtc().toIso8601String(), flush: true);
      _asked = now;
    }
    return null;
  }

  /// No sign-in wanted any more.
  Future<void> stop() async {
    _asked = null;
    for (final name in ['need.txt', 'signin.txt']) {
      final f = _file(name);
      if (await f.exists()) await f.delete();
    }
  }
}
