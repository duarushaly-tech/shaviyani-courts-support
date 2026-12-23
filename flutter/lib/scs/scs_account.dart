// Shaviyani Courts Support: the app works only after signing in with mCourts ID, and a
// signed-in person can invite another mCourts user to their PC.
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
  Timer? _poll, _tell;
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
      final incoming = read('incoming'), sent = read('sent');
      if (!mounted) return;
      setState(() {
        _incoming = incoming;
        _sent = sent;
      });
      final fresh = incoming.where((i) => _seen.add(i.id)).isNotEmpty;
      if (fresh) await windowOnTop(null);
    } catch (e) {
      debugPrint('invites: $e');
    } finally {
      _loading = false;
    }
  }

  Future<List<ScsPerson>> _search(String q) async {
    final d = await _call('people?q=${Uri.encodeQueryComponent(q)}');
    return ((d['people'] as List?) ?? [])
        .map((e) => ScsPerson.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> _invite(ScsPerson p) async {
    final m = gFFI.serverModel;
    // Without a usable one-time password this PC asks its user to accept the connection.
    final oneTime = m.approveMode != 'click' &&
        m.verificationMethod != kUsePermanentPassword;
    await _call('invites', body: {
      'to': p.id,
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid(),
      'pc': Platform.localHostname,
      'password': oneTime ? await bind.mainGetTemporaryPassword() : '',
    });
    await _refresh();
  }

  Future<void> _accept(ScsInvite i) async {
    final d = await _call('invites/${i.id}/accept', body: {});
    final password = '${d['password'] ?? ''}';
    if (mounted)
      await connect(context, '${d['id']}',
          password: password.isEmpty ? null : password);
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
      search: _search,
      invite: _invite,
      accept: _accept,
      cancel: _cancel);
}
