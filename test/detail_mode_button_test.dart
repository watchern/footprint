import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/widgets/detail_mode_button.dart';

void main() {
  testWidgets('轨迹模式下按钮可切到足迹点模式', (tester) async {
    DetailViewMode? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          actions: [
            DetailModeButton(
              mode: DetailViewMode.track,
              onChanged: (v) => picked = v,
            ),
          ],
        ),
      ),
    ));

    expect(find.byTooltip('切换为足迹点模式'), findsOneWidget);
    await tester.tap(find.byKey(const Key('detail-mode-button')));
    expect(picked, DetailViewMode.points);
  });

  testWidgets('足迹点模式下按钮可切回轨迹模式', (tester) async {
    DetailViewMode? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          actions: [
            DetailModeButton(
              mode: DetailViewMode.points,
              onChanged: (v) => picked = v,
            ),
          ],
        ),
      ),
    ));

    expect(find.byTooltip('切换为轨迹模式'), findsOneWidget);
    await tester.tap(find.byKey(const Key('detail-mode-button')));
    expect(picked, DetailViewMode.track);
  });
}
