// Shaviyani Courts Support: the sign-in screen and the invite panel.
// Plain widgets with callbacks only; scs_account.dart connects them to the app.

import 'dart:async';

import 'package:flutter/material.dart';

const kScsTeal = Color(0xFF0D7377);

class ScsPerson {
  final String id, jin, name, court;

  /// Signed in to the app on some PC right now.
  final bool online;

  /// online or offline: has the app. signed_out, removed or none: cannot be reached with it.
  final String app;

  /// When their app was last there, in seconds since 1970; 0: never.
  final int seen;
  const ScsPerson(this.id, this.jin, this.name, this.court,
      {this.online = false, this.app = 'offline', this.seen = 0});
  bool get reachable => online || app == 'online' || app == 'offline';
  String get state => online ? 'Online' : scsAppState(app, seen);
  factory ScsPerson.fromJson(Map<String, dynamic> j) => ScsPerson(
      '${j['id'] ?? ''}',
      '${j['jin'] ?? ''}',
      '${j['name'] ?? ''}',
      '${j['court'] ?? ''}',
      online: j['online'] == true,
      app: '${j['app'] ?? 'offline'}',
      seen: (j['seen'] as num?)?.toInt() ?? 0);
}

/// Whether someone has the app, in words.
String scsAppState(String app, int seen, {DateTime? now}) {
  switch (app) {
    case 'online':
      return 'Online';
    case 'signed_out':
      return 'Not signed in to the app';
    case 'removed':
      return 'App uninstalled';
    case 'none':
      return 'App not installed';
  }
  if (seen <= 0) return 'Offline';
  final ago = (now ?? DateTime.now())
      .difference(DateTime.fromMillisecondsSinceEpoch(seen * 1000));
  if (ago.inMinutes < 2) return 'Offline';
  if (ago.inHours < 1) return 'Offline, seen ${ago.inMinutes} min ago';
  if (ago.inDays < 1) return 'Offline, seen ${ago.inHours} h ago';
  return 'Offline, seen ${ago.inDays} day${ago.inDays == 1 ? '' : 's'} ago';
}

/// One person and PC in the list for IT staff.
class ScsInstall {
  final String name, jin, pc, state;
  final int seen;
  const ScsInstall(this.name, this.jin, this.pc, this.state, this.seen);
  factory ScsInstall.fromJson(Map<String, dynamic> j) => ScsInstall(
      '${j['name'] ?? ''}',
      '${j['jin'] ?? ''}',
      '${j['pc'] ?? ''}',
      '${j['state'] ?? ''}',
      (j['seen'] as num?)?.toInt() ?? 0);
}

Color _stateColor(String app) => app == 'online'
    ? Colors.green
    : app == 'offline'
        ? Colors.grey
        : Colors.red;

/// For IT staff: who has the app, who removed it, and which PCs with SFS are without it.
class ScsInstallsView extends StatefulWidget {
  final List<ScsInstall> installs;
  const ScsInstallsView({Key? key, required this.installs}) : super(key: key);

  @override
  State<ScsInstallsView> createState() => _ScsInstallsViewState();
}

class _ScsInstallsViewState extends State<ScsInstallsView> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final soft = Theme.of(context).textTheme.bodySmall?.color?.withOpacity(0.7);
    final all = widget.installs;
    final have =
        all.where((i) => i.state == 'online' || i.state == 'offline').length;
    final q = _q.trim().toLowerCase();
    final rows = all
        .where((i) =>
            q.isEmpty || '${i.name} ${i.jin} ${i.pc}'.toLowerCase().contains(q))
        .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
          '$have with the app, ${all.where((i) => i.state == 'online').length} online now, ${all.length - have} without it',
          style: TextStyle(color: soft, fontSize: 13)),
      const SizedBox(height: 8),
      TextField(
          onChanged: (v) => setState(() => _q = v),
          decoration: InputDecoration(
              isDense: true,
              hintText: 'Name, JIN number or PC',
              prefixIcon: const Icon(Icons.search, size: 20),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8)))),
      const SizedBox(height: 8),
      Expanded(
        child: rows.isEmpty
            ? const Text('No one found')
            : ListView.separated(
                itemCount: rows.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, n) {
                  final i = rows[n];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(children: [
                      Icon(Icons.circle, size: 9, color: _stateColor(i.state)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(i.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('${i.jin} · ${i.pc.toUpperCase()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: soft))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(scsAppState(i.state, i.seen),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: soft))),
                    ]),
                  );
                }),
      ),
    ]);
  }
}

class ScsInvite {
  final String id, name, jin, pc;
  final int seconds;
  const ScsInvite(this.id, this.name, this.jin, this.pc, this.seconds);
  factory ScsInvite.fromJson(Map<String, dynamic> j) => ScsInvite(
      '${j['id'] ?? ''}',
      '${j['name'] ?? ''}',
      '${j['jin'] ?? ''}',
      '${j['pc'] ?? ''}',
      (j['seconds'] as num?)?.toInt() ?? 0);
  String get left => _left(seconds);
}

/// Someone asks to connect to a person's PC: seen by the person asked, and by the one asking.
class ScsRequest {
  final String id, name, jin;

  /// waiting, allowed or declined
  final String state;
  final int seconds;
  const ScsRequest(this.id, this.name, this.jin, this.state, this.seconds);
  factory ScsRequest.fromJson(Map<String, dynamic> j) => ScsRequest(
      '${j['id'] ?? ''}',
      '${j['name'] ?? ''}',
      '${j['jin'] ?? ''}',
      '${j['state'] ?? 'waiting'}',
      (j['seconds'] as num?)?.toInt() ?? 0);
  String get left => _left(seconds);
}

String _left(int seconds) => seconds >= 60
    ? '${(seconds / 60).ceil()} min left'
    : 'less than 1 min left';

ButtonStyle _teal() => ElevatedButton.styleFrom(
    backgroundColor: kScsTeal,
    foregroundColor: Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)));

/// Shown instead of the app until the person has signed in.
class ScsSignInView extends StatelessWidget {
  final Widget logo;
  final bool waiting;
  final String error;
  final VoidCallback onContinue, onCancel;
  const ScsSignInView(
      {Key? key,
      required this.logo,
      required this.waiting,
      required this.error,
      required this.onContinue,
      required this.onCancel})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final soft =
        Theme.of(context).textTheme.bodyMedium?.color?.withOpacity(0.65);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            logo,
            const SizedBox(height: 16),
            const Text('Shaviyani Courts Support',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
                waiting
                    ? 'Sign in on the page that opened in Chrome. This window continues by itself.'
                    : 'Sign in with your mCourts account to use the app.',
                textAlign: TextAlign.center,
                style: TextStyle(color: soft, height: 1.4)),
            const SizedBox(height: 22),
            if (waiting) ...[
              const SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                      strokeWidth: 3, color: kScsTeal)),
              const SizedBox(height: 16),
              Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                TextButton(
                    onPressed: onContinue,
                    child: const Text('Open the page again')),
                TextButton(onPressed: onCancel, child: const Text('Cancel')),
              ]),
            ] else
              SizedBox(
                width: double.infinity,
                height: 44,
                child: ElevatedButton(
                    autofocus: true,
                    style: _teal(),
                    onPressed: onContinue,
                    child: const Text('Continue with mCourts',
                        style: TextStyle(fontSize: 15))),
              ),
            if (error.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(error,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.red)),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Invites and connect requests to me and from me, and the live search for a person.
class ScsInvitePanel extends StatefulWidget {
  final List<ScsInvite> incoming, sent;

  /// People who want to connect to this PC, and people I asked.
  final List<ScsRequest> requests, asked;
  final Future<List<ScsPerson>> Function(String q) search;
  final Future<void> Function(ScsPerson p) invite, ask;
  final Future<void> Function(ScsInvite i) accept, cancel;
  final Future<void> Function(ScsRequest r) allow, take, cancelRequest;

  /// Opens the list of who has the app; null: not for this person.
  final Future<void> Function()? showInstalls;
  const ScsInvitePanel(
      {Key? key,
      required this.incoming,
      required this.sent,
      required this.requests,
      required this.asked,
      required this.search,
      required this.invite,
      required this.ask,
      required this.accept,
      required this.cancel,
      required this.allow,
      required this.take,
      required this.cancelRequest,
      this.showInstalls})
      : super(key: key);

  @override
  State<ScsInvitePanel> createState() => _ScsInvitePanelState();
}

class _ScsInvitePanelState extends State<ScsInvitePanel> {
  final _text = TextEditingController();
  Timer? _wait;
  int _seq = 0; // only the newest search may fill the list
  bool _searching = false, _busy = false;
  String _error = '';
  List<ScsPerson>? _found; // null: nothing searched yet

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _changed(String v) {
    _wait?.cancel();
    final seq = ++_seq;
    final q = v.trim();
    if (q.length < 2) {
      setState(() {
        _found = null;
        _searching = false;
        _error = '';
      });
      return;
    }
    setState(() => _searching = true);
    _wait = Timer(const Duration(milliseconds: 250), () async {
      List<ScsPerson> r = [];
      var err = '';
      try {
        r = await widget.search(q);
      } catch (e) {
        err = '$e';
      }
      if (!mounted || seq != _seq) return;
      setState(() {
        _searching = false;
        _error = err;
        _found = err.isEmpty ? r : null;
      });
    });
  }

  Future<void> _run(Future<void> Function() f, {bool clear = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await f();
      if (clear && mounted) {
        _seq++;
        _text.clear();
        _found = null;
      }
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _card(Widget child, {bool strong = false}) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
            color: kScsTeal.withOpacity(strong ? 0.14 : 0.06),
            border:
                Border.all(color: kScsTeal.withOpacity(strong ? 0.6 : 0.25)),
            borderRadius: BorderRadius.circular(10)),
        child: child,
      );

  Widget _twoLines(String a, String b) {
    final soft = Theme.of(context).textTheme.bodySmall?.color?.withOpacity(0.7);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(a,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(b,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: soft)),
        ]);
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final r in widget.requests)
            _card(
                strong: true,
                Row(children: [
                  Expanded(
                      child: _twoLines('${r.name} wants to connect to this PC',
                          '${r.jin} · ${r.left}')),
                  TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(() => widget.cancelRequest(r)),
                      child: const Text('Decline')),
                  const SizedBox(width: 6),
                  ElevatedButton(
                      style: _teal(),
                      onPressed:
                          _busy ? null : () => _run(() => widget.allow(r)),
                      child: const Text('Allow')),
                ])),
          for (final r in widget.asked)
            _card(Row(children: [
              Expanded(
                  child: _twoLines(
                      r.state == 'declined'
                          ? '${r.name} declined'
                          : r.state == 'allowed'
                              ? '${r.name} allowed you to connect'
                              : 'Waiting for ${r.name} to allow you',
                      r.state == 'declined' ? r.jin : '${r.jin} · ${r.left}')),
              TextButton(
                  onPressed:
                      _busy ? null : () => _run(() => widget.cancelRequest(r)),
                  child: Text(r.state == 'declined' ? 'Close' : 'Cancel')),
              if (r.state == 'allowed') ...[
                const SizedBox(width: 6),
                ElevatedButton(
                    style: _teal(),
                    onPressed: _busy ? null : () => _run(() => widget.take(r)),
                    child: const Text('Connect')),
              ],
            ])),
          for (final i in widget.incoming)
            _card(
                strong: true,
                Row(children: [
                  Expanded(
                      child: _twoLines('${i.name} asks for help',
                          '${i.jin} · ${i.pc} · ${i.left}')),
                  TextButton(
                      onPressed:
                          _busy ? null : () => _run(() => widget.cancel(i)),
                      child: const Text('Decline')),
                  const SizedBox(width: 6),
                  ElevatedButton(
                      style: _teal(),
                      onPressed:
                          _busy ? null : () => _run(() => widget.accept(i)),
                      child: const Text('Connect')),
                ])),
          for (final i in widget.sent)
            _card(Row(children: [
              Expanded(
                  child: _twoLines(
                      'Waiting for ${i.name}', '${i.jin} · ${i.left}')),
              TextButton(
                  onPressed: _busy ? null : () => _run(() => widget.cancel(i)),
                  child: const Text('Cancel invite')),
            ])),
          Row(children: [
            const Expanded(
                child: Text('Connect to a person, or invite them to this PC',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
            if (widget.showInstalls != null)
              TextButton(
                  onPressed: _busy ? null : () => _run(widget.showInstalls!),
                  child: const Text('Who has the app')),
          ]),
          const SizedBox(height: 8),
          TextField(
            controller: _text,
            onChanged: _changed,
            maxLength: 60,
            decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: 'Name, JIN number or email',
                prefixIcon: const Icon(Icons.person_search_outlined, size: 20),
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: kScsTeal)))
                    : null,
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
          ),
          if (_error.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_error,
                    style: const TextStyle(color: Colors.red, fontSize: 12))),
          if (found != null && found.isEmpty && !_searching)
            const Padding(
                padding: EdgeInsets.only(top: 8), child: Text('No one found')),
          if (found != null && found.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 6),
              constraints: const BoxConstraints(maxHeight: 160),
              decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor),
                  borderRadius: BorderRadius.circular(8)),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: found.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, n) {
                  final p = found[n];
                  // Without the app there is nobody to answer: greyed out, not hidden.
                  final off = _busy || !p.reachable;
                  return Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(children: [
                      Expanded(
                          child: Opacity(
                              opacity: p.reachable ? 1 : 0.5,
                          child: _twoLines(
                              p.name,
                              [
                                p.jin,
                                if (p.court.isNotEmpty) p.court,
                                p.state
                              ].join(' · ')))),
                      TextButton(
                          onPressed: off
                              ? null
                              : () => _run(() => widget.invite(p), clear: true),
                          child: const Text('Invite')),
                      const SizedBox(width: 6),
                      ElevatedButton(
                          style: _teal(),
                          onPressed: off
                              ? null
                              : () => _run(() => widget.ask(p), clear: true),
                          child: const Text('Connect')),
                    ]),
                  );
                },
              ),
            ),
        ]);
  }
}
