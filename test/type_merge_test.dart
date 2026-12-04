import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/core/models.dart';

void main() {
  group('步行跑步合并为行走', () {
    test('选项不再包含 run，walk 显示为行走', () {
      expect(typeNames.containsKey('run'), isFalse);
      expect(typeNames['walk'], '行走');
      expect(typeNames.length, 3);
    });

    test('历史 run 记录归一化为 walk', () {
      expect(normalizeType('run'), 'walk');
      expect(normalizeType('walk'), 'walk');
      expect(normalizeType('bike'), 'bike');
    });

    test('历史 run 记录显示名与颜色等同行走', () {
      expect(typeNameOf('run'), '行走');
      expect(typeColorOf('run'), typeColorOf('walk'));
    });

    test('未知类型原样返回', () {
      expect(typeNameOf('unknown'), 'unknown');
      expect(typeColorOf('unknown'), 0xFF185FA5);
    });
  });

  group('轨迹显示色按背景明暗选择', () {
    test('浅色背景沿用常规配色', () {
      expect(typeDisplayColorOf('walk'), typeColorOf('walk'));
      expect(typeDisplayColorOf('bike'), typeColorOf('bike'));
      expect(typeDisplayColorOf('drive'), typeColorOf('drive'));
    });

    test('深色无底图背景使用高亮配色', () {
      expect(typeDisplayColorOf('walk', darkBackground: true), 0xFFA5D66A);
      expect(typeDisplayColorOf('bike', darkBackground: true), 0xFF7FC4FF);
      expect(typeDisplayColorOf('drive', darkBackground: true), 0xFFFFC266);
    });

    test('历史 run 与未知类型都走高亮兜底', () {
      expect(typeDisplayColorOf('run', darkBackground: true),
          typeDisplayColorOf('walk', darkBackground: true));
      expect(typeDisplayColorOf('unknown', darkBackground: true), 0xFF7FC4FF);
    });
  });
}
