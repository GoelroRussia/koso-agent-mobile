import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/ui/remote_pc_page.dart';

Future<void> _pump(
  WidgetTester tester,
  Future<RemotePcStatus> Function() status,
) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => NgRemotePcPage(
                debugStatus: status,
                debugView: (address) => Text('view $address'),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opens the computer in the page; close returns to the app', (
    tester,
  ) async {
    await _pump(
      tester,
      () async => const RemotePcStatus(pluginInstalled: true, id: '123456789'),
    );
    expect(
      find.text('view https://rustdesk.com/web/#/123456789'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('ng-remote-pc-close')));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('says what is missing, and Retry asks again', (tester) async {
    final answers = <Object>[
      RemotePcStatus.noPlugin,
      const RemotePcStatus(pluginInstalled: true),
      StateError('offline'),
      const RemotePcStatus(pluginInstalled: true, id: '123456789'),
    ];
    await _pump(tester, () async {
      final next = answers.removeAt(0);
      if (next is RemotePcStatus) return next;
      throw next;
    });
    expect(find.textContaining('koso_remote_pc'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('RustDesk is not installed'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('offline'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('view https://rustdesk.com'), findsOneWidget);
  });

  test('the mouse controls run only in the web client', () {
    expect(remotePcIsClient('https://rustdesk.com/web/#/123456789'), isTrue);
    for (final url in [
      'about:blank',
      'http://rustdesk.com/web/',
      'https://rustdesk.com/pricing',
      'https://rustdesk.com.evil.test/web/',
    ]) {
      expect(remotePcIsClient(url), isFalse, reason: url);
    }
  });

  test('a color as the page needs it', () {
    expect(remotePcColor(const Color(0xff0a1b2c)), '#0a1b2c');
    expect(remotePcColor(const Color(0x80000005)), '#000005');
  });

  test('the page stays on RustDesk', () {
    expect(remotePcAllows('https://rustdesk.com/web/#/1'), isTrue);
    expect(remotePcAllows('about:blank'), isTrue);
    for (final url in [
      'http://rustdesk.com/web/',
      'https://rustdesk.com.evil.test/',
      'https://evilrustdesk.com/',
      'rustdesk://1',
    ]) {
      expect(remotePcAllows(url), isFalse, reason: url);
    }
  });
}
