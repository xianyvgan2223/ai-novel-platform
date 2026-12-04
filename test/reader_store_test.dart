import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:deepseekapp/features/reader/data/reader_store.dart';
import 'package:deepseekapp/features/reader/domain/reader_book.dart';

void main() {
  late Directory tempDir;
  late ReaderStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('reader_store_test_');
    store = ReaderStore(rootDirectory: () async => tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('保存 / 列表 / 读取正文', () async {
    final saved = await store.save(title: '第一章', content: '你好\r\n世界');
    expect(saved.title, '第一章');
    expect(saved.chars, 5);
    expect(saved.source, ReaderBookSource.local);

    final list = await store.list();
    expect(list, hasLength(1));
    expect(list.first.id, saved.id);
    expect(await store.readContent(saved.id), '你好\n世界');
  });

  test('下载来源会记录远程 id，可反查', () async {
    final saved = await store.save(
      title: 'B站文稿',
      content: '正文',
      source: ReaderBookSource.remote,
      remoteId: 'abc123',
      remoteKind: 'summary',
    );
    expect(saved.sourceLabel, '来自电脑 · AI 总结');
    expect(await store.findByRemoteId('abc123'), isNotNull);
    expect(await store.remoteIds(), {'abc123'});
  });

  test('合并按传入顺序拼接，来源标记为合并', () async {
    final a = await store.save(title: '甲', content: '内容甲');
    final b = await store.save(title: '乙', content: '内容乙');

    final merged = await store.merge(books: [b, a], title: '合集');
    expect(merged.source, ReaderBookSource.merged);
    expect(merged.title, '合集');

    final content = await store.readContent(merged.id);
    expect(
      content,
      '【乙】\n内容乙\n\n----------------------------------------\n\n【甲】\n内容甲',
    );
    expect(await store.list(), hasLength(3));
  });

  test('删除同时移除索引与正文文件', () async {
    final saved = await store.save(title: '待删', content: '正文');
    await store.delete(saved.id);

    expect(await store.list(), isEmpty);
    expect(
      () => store.readContent(saved.id),
      throwsA(isA<ReaderStoreException>()),
    );
    expect(await tempDir.exists(), isTrue);
    expect(
      await File('${tempDir.path}/books/${saved.id}.txt').exists(),
      isFalse,
    );
  });

  test('批量删除只删选中的书', () async {
    final a = await store.save(title: '甲', content: '内容甲');
    final b = await store.save(title: '乙', content: '内容乙');
    final c = await store.save(title: '丙', content: '内容丙');

    await store.deleteMany([a.id, c.id]);

    final list = await store.list();
    expect(list.map((book) => book.id), [b.id]);
    expect(await File('${tempDir.path}/books/${a.id}.txt').exists(), isFalse);
    expect(await File('${tempDir.path}/books/${c.id}.txt').exists(), isFalse);
  });

  test('空内容不允许保存', () async {
    expect(
      () => store.save(title: '空', content: '   '),
      throwsA(isA<ReaderStoreException>()),
    );
  });
}
