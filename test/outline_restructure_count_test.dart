import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';

import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_edit_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/controller/outline_restructure_controller.dart';
import 'package:deepseekapp/features/novel_writing/outline_editing/service/outline_restructure_service.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/chapter_setting.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_chapter.dart';
import 'package:deepseekapp/features/novel_writing/shared/domain/outline_record.dart';

/// 数量只是偏好：用户说「5 个大事件」但模型只给 1 个，
/// 不再自动重发校正请求、不再报错，直接把结果收下。
class _CountingService extends OutlineRestructureService {
  final List<List<Map<String, dynamic>>> requests = [];
  String prompt = '';

  @override
  Future<({String apiKey, ChapterSetting chapterSetting})> loadSettings() async =>
      (apiKey: 'test-key', chapterSetting: const ChapterSetting());

  @override
  Future<String> chatOnce({
    required String apiKey,
    required Map<String, dynamic> apiParams,
    required List<Map<String, dynamic>> messages,
  }) async => '';

  @override
  Future<void> streamChat({
    required String apiKey,
    required Map<String, dynamic> apiParams,
    required List<Map<String, dynamic>> messages,
    CancelToken? cancelToken,
    required void Function(Map<String, dynamic> chunk) onChunk,
    required void Function() onDone,
    required void Function(String error) onError,
  }) async {
    requests.add(messages);
    prompt = messages.first['content'] as String? ?? '';
    void emit(String key, String value) {
      onChunk({
        'choices': [
          {
            'delta': {key: value},
          },
        ],
      });
    }

    emit('reasoning_content', '先看范围，再决定要不要拆。');
    emit(
      'content',
      '@@PLAN\n'
      'P: 这一段合并成一个更紧凑的大事件\n'
      '@@MAJOR\n'
      'T: 合并后的大事件\n'
      'S: 只保留一条主线。\n'
      '@@END\n',
    );
    onDone();
  }
}

void main() {
  OutlineChapter ch(
    int id,
    int index,
    String type,
    String title,
    String summary,
  ) => OutlineChapter(
    id: id,
    outlineId: 5,
    eventIndex: index,
    eventType: type,
    eventTitle: title,
    eventSummary: summary,
  );

  List<OutlineChapter> chapters() => [
    ch(1, 1, 'major', '开篇进城', '顾泽抵达城下。'),
    ch(2, 2, 'major', '雨夜进城', '顾泽进城。'),
    ch(3, 3, 'minor', '门洞交易', '守卫认出徽章。'),
    ch(4, 4, 'major', '天亮之前', '顾泽必须离开。'),
  ];

  OutlineEditController buildEdit() {
    final all = chapters();
    final c = OutlineEditController(
      OutlineRecord(
        title: 'T',
        content: [
          '══ 大事件1：开篇进城 ══',
          '顾泽抵达城下。',
          '',
          '══ 大事件2：雨夜进城 ══',
          '顾泽进城。',
          '',
          '○ 小事件1：门洞交易',
          '守卫认出徽章。',
          '',
          '══ 大事件3：天亮之前 ══',
          '顾泽必须离开。',
        ].join('\n'),
      ),
    );
    c.init([all[1], all[2]]);
    c.allChapters = all;
    return c;
  }

  test('要求 5 个大事件但模型只给 1 个：不重发、不报错、直接采用', () async {
    final edit = buildEdit();
    addTearDown(edit.dispose);
    final built = OutlineRestructureController.buildScope(edit);
    expect(built.error, isEmpty);

    final service = _CountingService();
    final controller = OutlineRestructureController(
      edit: edit,
      scope: built.scope!,
      service: service,
    );
    addTearDown(controller.dispose);

    await controller.send('重构成五个大事件');

    // 只请求一次，没有「数量校正」的第二轮
    expect(service.requests.length, 1);
    expect(service.prompt, contains('数量偏好'));
    expect(service.prompt, contains('5 个大事件'));
    expect(service.prompt, contains('数量不是硬性要求'));

    final msg = controller.messages.last;
    expect(msg.error, isFalse);
    expect(msg.result, isNotNull);
    expect(msg.result!.majorCount, 1);
    expect(msg.thinking, '先看范围，再决定要不要拆。');
    expect(msg.streaming, isFalse);
    expect(controller.chatting, isFalse);
  });
}