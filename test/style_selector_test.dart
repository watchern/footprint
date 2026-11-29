import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/app_theme.dart';
import 'package:local_footprints/widgets/style_selector.dart';

void main() {
  testWidgets('展示三档风格并回传选择', (tester) async {
    AppStyle? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StyleSelector(
          current: AppStyle.nature,
          onChanged: (value) => picked = value,
        ),
      ),
    ));

    expect(find.text('外观风格'), findsOneWidget);
    expect(find.text('自然'), findsOneWidget);
    expect(find.text('深空'), findsOneWidget);
    expect(find.text('极简'), findsOneWidget);
    expect(find.text(AppStyle.nature.description), findsOneWidget);

    await tester.tap(find.text('深空'));
    await tester.pump();
    expect(picked, AppStyle.tech);
  });

  testWidgets('说明文字跟随当前风格变化', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: StyleSelector(
          current: AppStyle.minimal,
          onChanged: _noop,
        ),
      ),
    ));
    expect(find.text(AppStyle.minimal.description), findsOneWidget);
  });
}

void _noop(AppStyle _) {}
