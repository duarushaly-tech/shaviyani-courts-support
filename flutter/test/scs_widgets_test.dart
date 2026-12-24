import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/scs/scs_handoff.dart';
import 'package:flutter_hbb/scs/scs_widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget w) => MaterialApp(home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: w)));

ScsInvitePanel _panel({
  List<ScsInvite> incoming = const [],
  List<ScsInvite> sent = const [],
  List<ScsRequest> requests = const [],
  List<ScsRequest> asked = const [],
  Future<List<ScsPerson>> Function(String)? search,
  void Function(String what, String id)? on,
}) {
  Future<void> Function(ScsPerson) p(String w) => (x) async => on?.call(w, x.id);
  Future<void> Function(ScsInvite) i(String w) => (x) async => on?.call(w, x.id);
  Future<void> Function(ScsRequest) r(String w) => (x) async => on?.call(w, x.id);
  return ScsInvitePanel(
      incoming: incoming, sent: sent, requests: requests, asked: asked,
      search: search ?? (_) async => [],
      invite: p('invite'), ask: p('ask'),
      accept: i('accept'), cancel: i('cancel'),
      allow: r('allow'), take: r('take'), cancelRequest: r('cancelRequest'));
}

void main() {
  testWidgets('sign-in screen: continue, then waiting with cancel', (t) async {
    var go = 0, stop = 0;
    Widget v(bool waiting, [String error = '']) => _app(ScsSignInView(
        logo: const Icon(Icons.gavel, size: 72), waiting: waiting, error: error, onContinue: () => go++, onCancel: () => stop++));
    await t.pumpWidget(v(false));
    await t.tap(find.text('Continue with mCourts'));
    await t.pumpWidget(v(true));
    expect(find.text('Continue with mCourts'), findsNothing);
    await t.tap(find.text('Cancel'));
    await t.pumpWidget(v(false, 'Sign-in was cancelled'));
    expect(find.text('Sign-in was cancelled'), findsOneWidget);
    expect([go, stop], [1, 1]);
  });

  testWidgets('live search asks once after typing stops, and invites', (t) async {
    final asked = <String>[];
    final done = <String>[];
    await t.pumpWidget(_app(_panel(
      on: (w, id) => done.add('$w $id'),
      search: (q) async {
        asked.add(q);
        return const [ScsPerson('u2', 'JIN2', 'Helper Person', 'Milandhoo Court', online: true)];
      },
    )));
    await t.enterText(find.byType(TextField), 'h');
    await t.pump(const Duration(milliseconds: 400));
    await t.enterText(find.byType(TextField), 'he');
    await t.pump(const Duration(milliseconds: 100));
    await t.enterText(find.byType(TextField), 'hel');
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(asked, ['hel']);
    expect(find.text('JIN2 · Milandhoo Court · Online'), findsOneWidget);
    await t.tap(find.text('Invite'));
    await t.pump();
    expect(done, ['invite u2']);
    expect(find.text('Helper Person'), findsNothing); // list closed again
    await t.enterText(find.byType(TextField), 'help');
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    await t.tap(find.text('Connect'));
    await t.pump();
    expect(done, ['invite u2', 'ask u2']);
  });

  testWidgets('an older, slower search never replaces the newer one; errors are shown', (t) async {
    await t.pumpWidget(_app(_panel(
      incoming: const [ScsInvite('a', 'Owner With A Very Long Name That Does Not Fit On One Line At All', 'JIN1', 'PC-1', 500)],
      sent: const [ScsInvite('b', 'Other', 'JIN3', 'PC-2', 30)],
      search: (q) async {
        if (q == 'slow') await Future.delayed(const Duration(seconds: 2));
        if (q == 'bad') throw 'Search is not available now';
        return [ScsPerson(q, q, 'found $q', '')];
      },
    )));
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('JIN3 · less than 1 min left'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'slow');
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(find.byType(TextField), 'new');
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(seconds: 3));
    expect(find.text('found new'), findsOneWidget);
    expect(find.text('found slow'), findsNothing);
    await t.enterText(find.byType(TextField), 'bad');
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(find.text('Search is not available now'), findsOneWidget);
  });

  testWidgets('connect requests: allow or decline mine; waiting, allowed and declined ones I sent', (t) async {
    final done = <String>[];
    void on(String w, String id) => done.add('$w $id');
    await t.pumpWidget(_app(_panel(on: on, requests: const [ScsRequest('r1', 'Asker', 'JIN1', 'waiting', 500)])));
    expect(find.text('Asker wants to connect to this PC'), findsOneWidget);
    await t.tap(find.text('Allow'));
    await t.pump();
    await t.tap(find.text('Decline'));
    await t.pump();
    expect(done, ['allow r1', 'cancelRequest r1']);
    done.clear();
    await t.pumpWidget(_app(_panel(on: on, asked: const [ScsRequest('r2', 'Clerk', 'JIN2', 'waiting', 500)])));
    expect(find.text('Waiting for Clerk to allow you'), findsOneWidget);
    expect(find.text('Connect'), findsNothing);
    await t.pumpWidget(_app(_panel(on: on, asked: const [ScsRequest('r2', 'Clerk', 'JIN2', 'allowed', 100)])));
    await t.tap(find.text('Connect'));
    await t.pump();
    await t.pumpWidget(_app(_panel(on: on, asked: const [ScsRequest('r2', 'Clerk', 'JIN2', 'declined', 50)])));
    expect(find.text('Clerk declined'), findsOneWidget);
    await t.tap(find.text('Close'));
    await t.pump();
    expect(done, ['take r2', 'cancelRequest r2']);
  });

  test('sign-in from SFS or MEMS: asks, reads a code once, ignores old and odd ones', () async {
    final dir = await Directory.systemTemp.createTemp('scs');
    final h = ScsHandoff(Directory('${dir.path}/offer'));
    File f(String n) => File('${dir.path}/offer/$n');
    expect(await h.poll(), null);
    expect(f('need.txt').existsSync(), true);
    final code = 'a' * 43;
    f('signin.txt').writeAsStringSync('$code\n');
    expect(await h.poll(), code);
    expect(await h.poll(), null);
    f('signin.txt').writeAsStringSync('not a code');
    expect(await h.poll(), null);
    f('signin.txt').writeAsStringSync(code);
    f('signin.txt').setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 5)));
    expect(await h.poll(), null);
    await h.stop();
    expect(f('need.txt').existsSync(), false);
    await dir.delete(recursive: true);
  });

  testWidgets('people without the app are shown greyed out and cannot be invited', (t) async {
    final done = <String>[];
    await t.pumpWidget(_app(_panel(
      on: (w, id) => done.add('$w $id'),
      search: (q) async => [
        ScsPerson.fromJson({'id': 'a', 'jin': 'JIN1', 'name': 'Has It', 'court': '', 'app': 'offline', 'seen': 0}),
        ScsPerson.fromJson({'id': 'b', 'jin': 'JIN2', 'name': 'Removed It', 'court': '', 'app': 'removed', 'seen': 5}),
        ScsPerson.fromJson({'id': 'c', 'jin': 'JIN3', 'name': 'Never Had It', 'court': '', 'app': 'none'}),
      ],
    )));
    await t.enterText(find.byType(TextField), 'it');
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(find.text('JIN1 · Offline'), findsOneWidget);
    expect(find.text('JIN2 · App uninstalled'), findsOneWidget);
    expect(find.text('JIN3 · App not installed'), findsOneWidget);
    expect(t.widgetList<TextButton>(find.widgetWithText(TextButton, 'Invite')).map((b) => b.enabled), [true, false, false]);
    expect(t.widgetList<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Connect')).map((b) => b.enabled), [true, false, false]);
    await t.tap(find.text('Invite').last, warnIfMissed: false);
    await t.pump();
    expect(done, <String>[]);
    expect(find.text('Who has the app'), findsNothing); // only for IT staff
  });

  test('last seen in words', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1000000 * 1000);
    String at(int ago) => scsAppState('offline', 1000000 - ago, now: now);
    expect([at(30), at(600), at(7200), at(86400), at(3 * 86400)],
        ['Offline', 'Offline, seen 10 min ago', 'Offline, seen 2 h ago', 'Offline, seen 1 day ago', 'Offline, seen 3 days ago']);
  });

  testWidgets('list for IT staff: counts and filter', (t) async {
    await t.pumpWidget(_app(const ScsInstallsView(installs: [
      ScsInstall('First', 'JIN1', 'pc-1', 'online', 1),
      ScsInstall('Second', 'JIN2', 'pc-2', 'removed', 1),
      ScsInstall('Third', 'JIN3', 'pc-3', 'none', 1),
    ])));
    expect(find.text('1 with the app, 1 online now, 2 without it'), findsOneWidget);
    expect(find.text('App uninstalled'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'pc-3');
    await t.pump();
    expect(find.text('Third'), findsOneWidget);
    expect(find.text('First'), findsNothing);
  });
}
