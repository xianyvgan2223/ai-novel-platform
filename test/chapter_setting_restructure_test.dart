import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/novel_writing/shared/domain/chapter_setting.dart';

void main() {
  test('大事件检查点默认关闭，旧库缺列也按关闭处理', () {
    expect(const ChapterSetting().restructurePauseAfterMajors, isFalse);
    expect(
      ChapterSetting.fromMap(
        const <String, dynamic>{},
      ).restructurePauseAfterMajors,
      isFalse,
    );
  });

  test('大事件检查点可保存 / 读取 / copyWith', () {
    final setting = const ChapterSetting().copyWith(
      restructurePauseAfterMajors: true,
    );
    expect(setting.toMap()['restructure_pause_after_majors'], 1);
    expect(
      ChapterSetting.fromMap(setting.toMap()).restructurePauseAfterMajors,
      isTrue,
    );
  });
}
