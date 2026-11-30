import 'package:basalt/basalt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('release notes are cleaned for people, not developers', () {
    const raw = '## What\'s new\n\n- **Backup** to a file\n- Fixes [#12](https://github.com/x/y/pull/12)\n\n**Full Changelog**: https://github.com/x/y/compare/v1.0.0...v1.1.0';
    final clean = cleanReleaseNotes(raw);
    expect(clean, contains("What's new"));
    expect(clean, contains('• Backup to a file'));
    expect(clean, isNot(contains('github')));
    expect(clean, isNot(contains('Full Changelog')));
    expect(clean, isNot(contains('**')));
    expect(cleanReleaseNotes('**Full Changelog**: https://github.com/x/y/compare/v1...v2'), isEmpty);
    expect(cleanReleaseNotes(''), isEmpty);
  });

  test('a download in progress survives an app restart', () {
    const update = UpdateInfo(version: '2.3.0', notes: 'n', pageUrl: 'p', apkUrl: 'https://x/a.apk', apkName: 'a.apk', sizeBytes: 1234, sha256: 'ab');
    final back = PendingDownload.fromJson(const PendingDownload(id: 42, update: update).toJson())!;
    expect(back.id, 42);
    expect(back.update.version, '2.3.0');
    expect(back.update.sizeBytes, 1234);
    expect(back.update.sha256, 'ab');
    expect(PendingDownload.fromJson({'id': 'x'}), isNull);
    expect(PendingDownload.fromJson(null), isNull);
  });

  test('download manager states map to what the app shows', () {
    expect(phaseForDownload('pending'), UpdatePhase.downloading);
    expect(phaseForDownload('running'), UpdatePhase.downloading);
    expect(phaseForDownload('paused'), UpdatePhase.downloading, reason: 'waiting for network is not an error');
    expect(phaseForDownload('successful'), UpdatePhase.ready);
    expect(phaseForDownload('failed'), UpdatePhase.error);
    expect(phaseForDownload('missing'), UpdatePhase.available);
  });

  testWidgets('the Updates section shows the version, a Check button and nothing about GitHub', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: basaltTheme(Brightness.light, BasaltAccent.teal),
      home: const Scaffold(body: SingleChildScrollView(child: UpdatesSection())),
    ));
    expect(find.text('Check for updates'), findsOneWidget);
    expect(find.textContaining('Version'), findsOneWidget);
    expect(find.text('Check'), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    expect(find.byType(OutlinedButton), findsOneWidget);
    expect(find.textContaining('GitHub'), findsNothing);
    expect(find.textContaining('each time'), findsNothing);
    expect(find.text('Release notes'), findsNothing);
  });
}
