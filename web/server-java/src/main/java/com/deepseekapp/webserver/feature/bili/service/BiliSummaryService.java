package com.deepseekapp.webserver.feature.bili.service;

import com.deepseekapp.webserver.ai.AiSettings;
import com.deepseekapp.webserver.ai.NovelAiService;
import com.deepseekapp.webserver.feature.writing.service.WritingService;
import com.deepseekapp.webserver.web.ApiException;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * B站文稿 AI 总结：基于当前文字稿回答用户提示词，支持多轮追问；
 * 结果由前端单独保存为 kind=summary 的记录，不覆盖原文稿。
 */
@Service
public class BiliSummaryService {

    private static final int TRANSCRIPT_LIMIT = 60000;

    @FunctionalInterface
    public interface Sink {
        void delta(String text) throws IOException;
    }

    private final BiliTranscriptStore store;
    private final NovelAiService ai;
    private final WritingService writing;

    public BiliSummaryService(BiliTranscriptStore store, NovelAiService ai, WritingService writing) {
        this.store = store;
        this.ai = ai;
        this.writing = writing;
    }

    /** 写 SSE 之前先校验密钥和文稿，错误走普通 JSON。 */
    public void requireReady(String transcriptId) {
        writing.requireConfig();
        store.get(transcriptId);
    }

    public void stream(String transcriptId, Map<String, Object> body, Sink sink) throws IOException {
        writing.requireConfig();
        Map<String, Object> record = store.get(transcriptId);
        String transcript = str(record.get("text"));
        if (transcript.isBlank()) {
            throw new ApiException(400, "这条文稿没有正文，无法总结");
        }
        List<Map<String, String>> history = messages(body.get("messages"));
        if (history.isEmpty()) {
            throw new ApiException(400, "请输入想总结或追问的内容");
        }

        String truncated = transcript.length() > TRANSCRIPT_LIMIT
                ? transcript.substring(0, TRANSCRIPT_LIMIT)
                : transcript;
        String title = str(record.get("title"));
        String sourceTitle = str(record.get("sourceTitle"));
        if (title.isBlank()) {
            title = sourceTitle;
        }

        StringBuilder system = new StringBuilder();
        system.append("""
                你是中文视频文稿分析助手。用户会给你一段视频文字稿，并围绕它提问或要求总结。
                请严格遵守：
                1. 只依据提供的文字稿回答，不要编造文稿里没有的信息；找不到就明确说「文稿没有提到」。
                2. 用户要求总结时，提炼核心观点、结构、结论；用户要求书单 / 方法 / 金句 / 时间线等时，按用户指定维度整理。
                3. 支持多轮追问：结合之前的问答继续回答，不要重复已经说过的内容；用户说「继续」「展开」时接着上一轮。
                4. 默认使用简洁中文，可以用小标题、编号列表和短段落；不要输出寒暄、客套话或「好的」。
                5. 引用原文时保持简短；不要大段复述文稿。
                """);
        system.append("\n【视频标题】").append(title.isBlank() ? "未命名视频" : title).append('\n');
        if (!sourceTitle.isBlank() && !sourceTitle.equals(title)) {
            system.append("【原始视频标题】").append(sourceTitle).append('\n');
        }
        if (transcript.length() > TRANSCRIPT_LIMIT) {
            system.append("【说明】文字稿较长，以下只提供前 ").append(TRANSCRIPT_LIMIT)
                    .append(" 字，后文未包含。\n");
        }
        system.append("\n【文字稿开始】\n").append(truncated)
                .append("\n【文字稿结束】\n");

        AiSettings settings = AiSettings.from(body);
        for (String delta : ai.streamMessages(system.toString(), history, settings).toIterable()) {
            sink.delta(delta);
        }
    }

    /** 保存一条 AI 总结，作为独立记录；不修改原文稿。 */
    public Map<String, Object> saveSummary(Map<String, Object> body) throws IOException {
        String sourceId = str(body.get("sourceId"));
        if (sourceId.isEmpty()) {
            throw new ApiException(400, "缺少来源文稿 id");
        }
        Map<String, Object> source = store.get(sourceId);
        String content = str(body.get("content"));
        if (content.isEmpty()) {
            throw new ApiException(400, "总结内容为空，无法保存");
        }

        String sourceTitle = str(source.get("title"));
        String title = str(body.get("title"));
        if (title.isBlank()) {
            title = (sourceTitle.isBlank() ? "未命名视频" : sourceTitle) + " · AI 总结";
        }
        if (title.length() > 100) {
            title = title.substring(0, 100);
        }

        Map<String, Object> meta = new LinkedHashMap<>();
        meta.put("title", title);
        meta.put("owner", str(source.get("owner")));
        meta.put("bvid", str(source.get("bvid")));
        meta.put("aid", longOf(source.get("aid")));
        meta.put("cid", longOf(source.get("cid")));
        meta.put("page", longOf(source.get("page")));
        meta.put("part", str(source.get("part")));
        meta.put("duration", longOf(source.get("duration")));
        meta.put("source", "summary");
        meta.put("kind", "summary");
        meta.put("sourceId", sourceId);
        meta.put("sourceTitle", sourceTitle);
        meta.put("folderId", body.get("folderId"));
        meta.put("promptHistory", body.get("promptHistory"));
        return store.save(meta, content);
    }

    private static List<Map<String, String>> messages(Object raw) {
        List<Map<String, String>> list = new ArrayList<>();
        if (!(raw instanceof List<?> items)) {
            return list;
        }
        for (Object item : items) {
            if (!(item instanceof Map<?, ?> map)) {
                continue;
            }
            String role = map.get("role") == null ? "user" : String.valueOf(map.get("role"));
            String content = map.get("content") == null ? "" : String.valueOf(map.get("content")).trim();
            if (content.isEmpty()) {
                continue;
            }
            if (!"assistant".equals(role)) {
                role = "user";
            }
            Map<String, String> message = new LinkedHashMap<>();
            message.put("role", role);
            message.put("content", content);
            list.add(message);
        }
        return list;
    }

    private static String str(Object value) {
        return value == null ? "" : String.valueOf(value).trim();
    }

    private static long longOf(Object value) {
        if (value instanceof Number number) {
            return number.longValue();
        }
        try {
            return Long.parseLong(String.valueOf(value).trim());
        } catch (Exception e) {
            return 0;
        }
    }
}