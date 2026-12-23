import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:mediapro_downloader/main.dart';

void main() {
  testWidgets('MediaPro app launches successfully',
      (WidgetTester tester) async {
    await tester.pumpWidget(const MediaProApp());

    expect(find.text('Paste Link'), findsWidgets);
    expect(find.text('All'), findsOneWidget);
    expect(find.textContaining('items'), findsOneWidget);
  });

  testWidgets('Dark and light theme settings remain available',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MediaProApp());

    expect(find.byTooltip('Settings'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Download'), findsWidgets);
  });

  testWidgets('Paste Link workflow opens with an analyze action',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MediaProApp());

    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Paste Link').first,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Paste Link').first);
    await tester.pumpAndSettle();

    expect(find.text('Paste Link'), findsWidgets);
    expect(find.text('Analyze'), findsOneWidget);
    expect(find.text('Download'), findsWidgets);
  });

  test('MediaFile preserves offline metadata', () {
    final file = MediaFile(
      'Example.mp4',
      '/tmp/Example.mp4',
      true,
      duration: '02:21',
      size: '108.8 MB',
      format: 'MP4',
      quality: '4K',
      frameRate: '30fps',
      source: 'Example Channel',
    );

    expect(file.name, 'Example.mp4');
    expect(file.video, isTrue);
    expect(file.size, '108.8 MB');
    expect(file.quality, '4K');
  });

  test('LinkAnalysis exposes actual quality and format choices', () {
    final analysis = LinkAnalysis(
      title: 'Example',
      duration: '02:21',
      source: 'Example Channel',
      estimatedSize: '108.8 MB',
      availableQualities: const ['Best Available', '1080p', '4K', '8K'],
      availableFormats: const ['MP4', 'WEBM', 'MP3'],
    );

    expect(analysis.availableQualities, contains('4K'));
    expect(analysis.availableQualities, contains('8K'));
    expect(analysis.availableFormats, contains('MP4'));
    expect(analysis.availableFormats, contains('MP3'));
  });
}
