import 'package:flutter/material.dart';
import 'package:flutter_hbb/scs/scs_widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget w) => MaterialApp(home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: w)));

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
    ScsPerson? invited;
    await t.pumpWidget(_app(ScsInvitePanel(
      incoming: const [],
      sent: const [],
      search: (q) async {
        asked.add(q);
        return const [ScsPerson('u2', 'JIN2', 'Helper Person', 'Milandhoo Court')];
      },
      invite: (p) async => invited = p,
      accept: (_) async {},
      cancel: (_) async {},
    )));
    await t.enterText(find.byType(TextField), 'h');
    await t.pump(const Duration(milliseconds: 400));
    await t.enterText(find.byType(TextField), 'he');
    await t.pump(const Duration(milliseconds: 100));
    await t.enterText(find.byType(TextField), 'hel');
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(asked, ['hel']);
    expect(find.text('JIN2 · Milandhoo Court'), findsOneWidget);
    await t.tap(find.text('Invite'));
    await t.pump();
    expect(invited?.id, 'u2');
    expect(find.text('Helper Person'), findsNothing); // list closed again
  });

  testWidgets('an older, slower search never replaces the newer one; errors are shown', (t) async {
    await t.pumpWidget(_app(ScsInvitePanel(
      incoming: const [ScsInvite('a', 'Owner With A Very Long Name That Does Not Fit On One Line At All', 'JIN1', 'PC-1', 500)],
      sent: const [ScsInvite('b', 'Other', 'JIN3', 'PC-2', 30)],
      search: (q) async {
        if (q == 'slow') await Future.delayed(const Duration(seconds: 2));
        if (q == 'bad') throw 'Search is not available now';
        return [ScsPerson(q, q, 'found $q', '')];
      },
      invite: (_) async {},
      accept: (_) async {},
      cancel: (_) async {},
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
}
