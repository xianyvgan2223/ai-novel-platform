package com.deepseekapp.webserver.feature.bili.service;

import com.deepseekapp.webserver.config.AppProperties;
import com.deepseekapp.webserver.web.ApiException;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** B站提取记录：保存 / 列表（不含正文）/ 详情 / 删除，以及重启后仍能读到。 */
class BiliTranscriptStoreTest {

    @TempDir
    Path tempDir;

    private BiliTranscriptStore store() {
        AppProperties props = new AppProperties();
        props.setDataDir(tempDir.toString());
        return new BiliTranscriptStore(props);
    }

    @Test
    void savesListsReadsAndDeletes() throws Exception {
        BiliTranscriptStore store = store();
        Map<String, Object> meta = new LinkedHashMap<>();
        meta.put("title", "测试视频");
        meta.put("owner", "UP");
        meta.put("bvid", "BV1xx411c7mD");
        meta.put("source", "subtitle");

        Map<String, Object> saved = store.save(meta, "第一行\n第二行\n");
        String id = String.valueOf(saved.get("id"));
        assertFalse(id.isBlank());
        assertEquals(1, store.list().size());

        // 重新按目录构造：验证写入磁盘后新实例也能读到索引与正文
        BiliTranscriptStore reopened = store();
        List<Map<String, Object>> list = reopened.list();
        assertEquals(1, list.size());
        assertEquals("测试视频", list.get(0).get("title"));
        assertFalse(list.get(0).containsKey("text"), "列表不应带正文");

        Map<String, Object> detail = reopened.get(id);
        assertEquals("第一行\n第二行\n", detail.get("text"));
        assertEquals(8, detail.get("chars"));

        assertTrue(reopened.delete(id));
        assertEquals(0, reopened.list().size());
        assertFalse(reopened.delete(id));
        assertThrows(ApiException.class, () -> reopened.get(id));
    }

    @Test
    void rejectsPathLikeIds() {
        assertThrows(ApiException.class, () -> store().get("../../secret"));
        assertThrows(ApiException.class, () -> store().delete("../x"));
    }

    @Test
    void foldersMoveAndDeleteReturnItemsToUncategorized() throws Exception {
        BiliTranscriptStore store = store();
        Map<String, Object> meta = new LinkedHashMap<>();
        meta.put("title", "待分类文稿");
        meta.put("source", "subtitle");
        String id = String.valueOf(store.save(meta, "正文").get("id"));

        // 新记录默认未分类，旧数据也按 transcript 处理
        List<Map<String, Object>> initial = store.list();
        assertEquals(null, initial.get(0).get("folderId"));
        assertEquals("transcript", initial.get(0).get("kind"));

        Map<String, Object> folder = store.createFolder("读书笔记");
        String folderId = String.valueOf(folder.get("id"));
        assertEquals(1, store.folders().size());
        assertEquals(1, store.move(List.of(id), folderId));
        assertEquals(folderId, store.list().get(0).get("folderId"));

        // 删除文件夹：文稿回到未分类，正文仍可读
        assertEquals(1, store.deleteFolder(folderId));
        assertEquals(0, store.folders().size());
        assertEquals(null, store.list().get(0).get("folderId"));
        assertEquals("正文", store.get(id).get("text"));
    }

    @Test
    void savesSummaryAsSeparateKind() throws Exception {
        BiliTranscriptStore store = store();
        Map<String, Object> source = new LinkedHashMap<>();
        source.put("title", "来源视频");
        String sourceId = String.valueOf(store.save(source, "原文").get("id"));

        Map<String, Object> summary = new LinkedHashMap<>();
        summary.put("title", "来源视频 · AI 总结");
        summary.put("kind", "summary");
        summary.put("sourceId", sourceId);
        String summaryId = String.valueOf(store.save(summary, "总结正文").get("id"));

        assertEquals(2, store.list().size());
        Map<String, Object> savedSummary = store.list().stream()
                .filter((item) -> summaryId.equals(item.get("id")))
                .findFirst().orElseThrow();
        assertEquals("summary", savedSummary.get("kind"));
        assertEquals(sourceId, savedSummary.get("sourceId"));
        assertEquals("原文", store.get(sourceId).get("text"));
        assertEquals("总结正文", store.get(summaryId).get("text"));
    }
}