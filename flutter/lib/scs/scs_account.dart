// Shaviyani Courts Support: the app works only after signing in with mCourts ID, and a
// signed-in person can invite another mCourts user to their PC, or ask to connect to theirs.
// Server side: scs-api (/api/oidc/*, /api/mc/*).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/models/user_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import 'scs_handoff.dart';
import 'scs_widgets.dart';

const _op = 'mCourts ID';

/// Read by the background service (src/scs.rs): it refuses connections unless this is 'Y'.
const _signedInOption = 'scs-signed-in';

/// Opens the sign-in page in Chrome when it is installed, else in the default browser.
Future<void> _openInChrome(String url) async {
  if (Platform.isWindows) {
    for (final v in ['ProgramFiles', 'ProgramFiles(x86)', 'LOCALAPPDATA']) {
      final dir = Platform.environment[v];
      if (dir == null || dir.isEmpty) continue;
      final exe = '$dir\\Google\\Chrome\\Application\\chrome.exe';
      try {
        if (await File(exe).exists()) {
          await Process.start(exe, [url], mode: ProcessStartMode.detached);
          return;
        }
      } catch (e) {
        debugPrint('Chrome did not start: $e');
      }
    }
  }
  await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// Shows [child] only while someone is signed in.
class ScsGate extends StatefulWidget {
  final Widget child;
  final VoidCallback? onSignedOut;
  const ScsGate({Key? key, required this.child, this.onSignedOut})
      : super(key: key);

  @override
  State<ScsGate> createState() => _ScsGateState();
}

class _ScsGateState extends State<ScsGate> {
  Timer? _poll, _tell, _take;
  final _handoff = ScsHandoff.forThisUser();
  bool _taking = false;
  DateTime _takeAfter = DateTime(0);
  Worker? _watch;
  bool _waiting = false, _asking = false;
  String _error = '', _url = '';
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _watch = ever(gFFI.userModel.userName, (String name) {
      _tellService();
      if (name.isEmpty) widget.onSignedOut?.call();
    });
    // Again now and then, in case the service was restarting when it was told.
    _tellService();
    _tell = Timer.periodic(const Duration(seconds: 5), (_) => _tellService());
    if (_handoff != null) {
      _take = Timer.periodic(
          const Duration(seconds: 2), (_) => _takeSignIn(_handoff!));
    }
  }

  /// Signed in to SFS or MEMS on this PC: that sign-in is used, nothing to type. Not after
  /// someone signed out in this window; the next time the app opens it is.
  Future<void> _takeSignIn(ScsHandoff handoff) async {
    if (_taking || _waiting || DateTime.now().isBefore(_takeAfter)) return;
    _taking = true;
    try {
      if (gFFI.userModel.isLogin || gFFI.userModel.signedOutHere) {
        await handoff.stop();
        return;
      }
      final code = await handoff.poll();
      if (code == null) return;
      _takeAfter = DateTime.now().add(const Duration(seconds: 20)); // when it fails
      final resp = await http.post(
          Uri.parse('${await bind.mainGetApiServer()}/api/mc/handoff/redeem'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'code': code,
            'id': await bind.mainGetMyId(),
            'uuid': await bind.mainGetUuid(),
          }));
      if (resp.statusCode != 200) {
        debugPrint('handoff: HTTP ${resp.statusCode}');
        return;
      }
      final body =
          jsonDecode(decode_http_response(resp)) as Map<String, dynamic>;
      final token = '${body['access_token'] ?? ''}';
      if (token.isEmpty || gFFI.userModel.isLogin) return;
      unawaited(bind.mainAccountAuthCancel());
      _stop('');
      await bind.mainSetLocalOption(key: 'access_token', value: token);
      gFFI.userModel.getLoginResponseFromAuthBody(body);
      await handoff.stop();
      await UserModel.updateOtherModels();
    } catch (e) {
      debugPrint('handoff: $e');
    } finally {
      _taking = false;
    }
  }

  void _tellService() {
    final v = gFFI.userModel.isLogin ? 'Y' : 'N';
    if (bind.mainGetOptionSync(key: _signedInOption) != v) {
      unawaited(bind
          .mainSetOption(key: _signedInOption, value: v)
          .catchError((e) => debugPrint('signed-in option: $e')));
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tell?.cancel();
    _take?.cancel();
    _watch?.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    if (_waiting && _url.isNotEmpty) return _openInChrome(_url);
    final attempt = ++_attempt;
    _poll?.cancel();
    setState(() {
      _waiting = true;
      _error = '';
      _url = '';
    });
    try {
      await bind.mainAccountAuthCancel();
      await bind.mainAccountAuth(op: _op, rememberMe: true);
    } catch (e) {
      return _stop('$e');
    }
    if (!mounted || attempt != _attempt) return;
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _check(attempt));
  }

  void _stop(String error) {
    _poll?.cancel();
    _attempt++;
    if (mounted) {
      setState(() {
        _waiting = false;
        _error = error;
      });
    }
  }

  Future<void> _check(int attempt) async {
    if (_asking) return;
    _asking = true;
    try {
      final raw = await bind.mainAccountAuthResult();
      if (!mounted || attempt != _attempt || raw.isEmpty) return;
      final r = jsonDecode(raw);
      if (r == null) return;
      final body = r['auth_body'];
      if (body != null) {
        _stop('');
        // The Rust side has already stored the token.
        gFFI.userModel
            .getLoginResponseFromAuthBody(body as Map<String, dynamic>);
        await windowOnTop(null);
        await UserModel.updateOtherModels();
        return;
      }
      final failed = '${r['failed_msg'] ?? ''}';
      if (failed.isNotEmpty) {
        await bind.mainAccountAuthCancel();
        _stop(
            failed == 'timeout' ? 'Sign-in took too long. Try again.' : failed);
        return;
      }
      final url = '${r['url'] ?? ''}';
      if (_url.isEmpty && url.isNotEmpty) {
        _url = url;
        if (r['url_launched'] != true) await _openInChrome(url);
      }
    } catch (e) {
      _stop('$e');
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (gFFI.userModel.userName.value.isNotEmpty) return widget.child;
      return Container(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: ScsSignInView(
          logo: loadIcon(72),
          waiting: _waiting,
          error: _error,
          onContinue: _continue,
          onCancel: () {
            unawaited(bind.mainAccountAuthCancel());
            _stop('');
          },
        ),
      );
    });
  }
}

/// The invite panel, kept up to date from the server while the main window lives.
class ScsInvites extends StatefulWidget {
  const ScsInvites({Key? key}) : super(key: key);

  @override
  State<ScsInvites> createState() => _ScsInvitesState();
}

class _ScsInvitesState extends State<ScsInvites> {
  Timer? _timer;
  bool _loading = false;
  final _seen = <String>{};
  List<ScsInvite> _incoming = [], _sent = [];
  List<ScsRequest> _requests = [], _asked = [];
  bool _it = false; // IT staff

  /// Requests asked from this window: it connects by itself once they are allowed.
  final _mine = <String>{};

  /// Open invites from this window, with the one-time password the server holds for them.
  final _passwords = <String, String>{};

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _call(String path,
      {Map<String, dynamic>? body}) async {
    final uri = Uri.parse('${await bind.mainGetApiServer()}/api/mc/$path');
    final headers = getHttpHeaders();
    headers['Content-Type'] = 'application/json';
    final http.Response resp;
    try {
      resp = body == null
          ? await http.get(uri, headers: headers)
          : await http.post(uri, headers: headers, body: jsonEncode(body));
    } catch (_) {
      throw 'No connection to the server';
    }
    if (resp.statusCode == 401) {
      gFFI.userModel
          .refreshCurrentUser(); // shows the sign-in screen when the sign-in has ended
      throw 'Sign in again';
    }
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(decode_http_response(resp)) as Map<String, dynamic>;
    } catch (_) {}
    if (resp.statusCode != 200)
      throw '${data['error'] ?? 'Error ${resp.statusCode}'}';
    return data;
  }

  Future<void> _refresh() async {
    if (_loading) return;
    _loading = true;
    try {
      final d = await _call('invites');
      List<ScsInvite> read(String k) => ((d[k] as List?) ?? [])
          .map((e) => ScsInvite.fromJson(e as Map<String, dynamic>))
          .toList();
      List<ScsRequest> readRequests(String k) => ((d[k] as List?) ?? [])
          .map((e) => ScsRequest.fromJson(e as Map<String, dynamic>))
          .toList();
      final incoming = read('incoming'), sent = read('sent');
      final requests = readRequests('requests'), asked = readRequests('asked');
      if (!mounted) return;
      setState(() {
        _incoming = incoming;
        _sent = sent;
        _requests = requests;
        _asked = asked;
        _it = d['it'] == true;
      });
      // toList: every new one is noted, not only the first.
      final fresh = [...incoming.map((i) => i.id), ...requests.map((r) => r.id)]
          .where(_seen.add)
          .toList();
      if (fresh.isNotEmpty) await windowOnTop(null);
      for (final r in asked) {
        if (r.state == 'allowed' && _mine.remove(r.id)) {
          await _take(r).catchError((e) => showToast('$e'));
        }
      }
      await _renewPasswords(sent);
    } catch (e) {
      debugPrint('invites: $e');
    } finally {
      _loading = false;
    }
  }

  Future<void> _showInstalls() async {
    final d = await _call('installs');
    final list = ((d['installs'] as List?) ?? [])
        .map((e) => ScsInstall.fromJson(e as Map<String, dynamic>))
        .toList();
    if (!mounted) return;
    unawaited(showDialog(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('Who has the app'),
              content: SizedBox(
                  width: 620,
                  height: 420,
                  child: ScsInstallsView(installs: list)),
              actions: [
                TextButton(
                    onPressed: () => Navigator.of(c).pop(),
                    child: const Text('Close'))
              ],
            )));
  }

  Future<List<ScsPerson>> _search(String q) async {
    final d = await _call('people?v=2&q=${Uri.encodeQueryComponent(q)}');
    return ((d['people'] as List?) ?? [])
        .map((e) => ScsPerson.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// The one-time password of this PC changes after every connection: an invite that is still
  /// open gets the new one, else the invited person would be asked for a password.
  Future<void> _renewPasswords(List<ScsInvite> sent) async {
    _passwords.removeWhere((id, _) => !sent.any((i) => i.id == id));
    for (final id in _passwords.keys.toList()) {
      final pc = await _thisPc();
      if (pc['password'] == _passwords[id]) continue;
      await _call('invites/$id/password', body: pc);
      _passwords[id] = pc['password']!;
    }
  }

  Future<Map<String, String>> _thisPc() async {
    final m = gFFI.serverModel;
    // Without a usable one-time password this PC asks its user to accept the connection.
    final oneTime = m.approveMode != 'click' &&
        m.verificationMethod != kUsePermanentPassword;
    return {
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid(),
      'pc': Platform.localHostname,
      'password': oneTime ? await bind.mainGetTemporaryPassword() : '',
    };
  }

  Future<void> _invite(ScsPerson p) async {
    final pc = await _thisPc();
    // "?send": the app keeps answers by address, and the list is read from the same path.
    final d = await _call('invites?send=1', body: {...pc, 'to': p.id});
    _passwords['${d['id']}'] = pc['password']!;
    await _refresh();
  }

  Future<void> _ask(ScsPerson p) async {
    final d = await _call('requests', body: {'to': p.id});
    _mine.add('${d['id']}');
    await _refresh();
  }

  Future<void> _allow(ScsRequest r) async {
    await _call('requests/${r.id}/allow', body: await _thisPc());
    await _refresh();
  }

  Future<void> _take(ScsRequest r) async {
    _mine.remove(r.id);
    final d = await _call('requests/${r.id}/take', body: {});
    if (mounted) setState(() => _asked.removeWhere((a) => a.id == r.id));
    await _connectTo(d);
  }

  Future<void> _cancelRequest(ScsRequest r) async {
    await _call('requests/${r.id}/cancel', body: {});
    await _refresh();
  }

  Future<void> _connectTo(Map<String, dynamic> d) async {
    final password = '${d['password'] ?? ''}';
    if (mounted)
      await connect(context, '${d['id']}',
          password: password.isEmpty ? null : password);
  }

  Future<void> _accept(ScsInvite i) async {
    await _connectTo(await _call('invites/${i.id}/accept', body: {}));
    await _refresh();
  }

  Future<void> _cancel(ScsInvite i) async {
    await _call('invites/${i.id}/cancel', body: {});
    await _refresh();
  }

  @override
  Widget build(BuildContext context) => ScsInvitePanel(
      incoming: _incoming,
      sent: _sent,
      requests: _requests,
      asked: _asked,
      search: _search,
      invite: _invite,
      ask: _ask,
      accept: _accept,
      cancel: _cancel,
      allow: _allow,
      take: _take,
      cancelRequest: _cancelRequest,
      showInstalls: _it ? _showInstalls : null);
}
