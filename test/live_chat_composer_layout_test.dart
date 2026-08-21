import 'package:cybersafe/widgets/live_chat_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const bullyingWarning =
      'This message may contain bullying. Please edit it before sending.';
  const longWarning =
      'This message may contain bullying. Please edit it before sending. '
      'Please remove the harmful language and try again so others stay safe.';

  Future<void> setView(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double keyboard = 0,
    double navBar = 0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    tester.view.padding = FakeViewPadding(bottom: navBar);
    tester.view.viewPadding = FakeViewPadding(bottom: navBar);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
  }

  Widget wrapCard({
    double keyboard = 0,
    String? warning,
    String? welcome,
  }) {
    return MaterialApp(
      home: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(8, 0, 8, 10 + keyboard),
              child: LiveChatCard(
                liveKit: null,
                enabled: false,
                senderUid: 'u1',
                senderName: 'Test',
                hostId: 'host',
                systemWelcomeText: welcome,
                keyboardInset: keyboard,
                debugComposerWarning: warning,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> expectNoOverflow(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  }

  testWidgets('A. normal message — no warning', (tester) async {
    await setView(tester);
    await tester.pumpWidget(wrapCard());
    await expectNoOverflow(tester);

    expect(find.text(bullyingWarning), findsNothing);
    expect(find.text('Type comment here...'), findsOneWidget);
    expect(find.byIcon(Icons.send_rounded), findsOneWidget);
  });

  testWidgets('B. bullying message — warning visible', (tester) async {
    await setView(tester);
    await tester.pumpWidget(wrapCard(warning: bullyingWarning));
    await expectNoOverflow(tester);

    expect(find.text(bullyingWarning), findsOneWidget);
    expect(find.text('Type comment here...'), findsOneWidget);
    expect(find.byIcon(Icons.send_rounded), findsOneWidget);
  });

  testWidgets('C. keyboard open + warning visible', (tester) async {
    await setView(
      tester,
      size: const Size(390, 667),
      keyboard: 280,
      navBar: 24,
    );
    await tester.pumpWidget(
      wrapCard(keyboard: 280, warning: bullyingWarning),
    );
    await expectNoOverflow(tester);

    expect(find.text(bullyingWarning), findsOneWidget);
    expect(find.text('Type comment here...'), findsOneWidget);
  });

  testWidgets('D. long warning text wraps without overflow', (tester) async {
    await setView(tester, size: const Size(360, 640));
    await tester.pumpWidget(wrapCard(warning: longWarning));
    await expectNoOverflow(tester);

    final warning = tester.widget<Text>(find.text(longWarning));
    expect(warning.softWrap, isTrue);
    expect(find.text('Type comment here...'), findsOneWidget);
  });

  testWidgets('E. several live-chat lines remain scrollable', (tester) async {
    await setView(tester);
    await tester.pumpWidget(
      wrapCard(
        welcome:
            'Welcome to the live. Please keep comments respectful.\n'
            'Line two of welcome.\n'
            'Line three of welcome.',
        warning: bullyingWarning,
      ),
    );
    await expectNoOverflow(tester);

    expect(find.byType(ListView), findsOneWidget);
    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.physics, isNot(isA<NeverScrollableScrollPhysics>()));
    expect(find.text(bullyingWarning), findsOneWidget);
  });
}
