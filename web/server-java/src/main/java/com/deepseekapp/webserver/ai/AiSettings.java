package com.deepseekapp.webserver.ai;

import org.springframework.ai.openai.OpenAiChatOptions;
import org.springframework.ai.openai.api.ResponseFormat;

import java.util.Map;
import java.util.Set;

/**
 * 单次模型调用的设置（模型 / 温度 / 最大 tokens / 追加系统提示 / JSON 模式 / 思考深度），
 * 来自网页「AI 设置」，与手机端 outline_settings / chapter_settings 对齐。
 */
public record AiSettings(String model, Double temperature, Integer maxTokens, String systemPrompt,
                         boolean jsonMode, String reasoningEffort) {

    private static final Set<String> REASONING_EFFORTS = Set.of("none", "low", "high", "max");

    /** 兼容原调用方：默认普通文本模式。 */
    public AiSettings(String model, Double temperature, Integer maxTokens, String systemPrompt) {
        this(model, temperature, maxTokens, systemPrompt, false, null);
    }

    /** 兼容原调用方：默认普通文本模式。 */
    public AiSettings(String model, Double temperature, Integer maxTokens, String systemPrompt,
                      boolean jsonMode) {
        this(model, temperature, maxTokens, systemPrompt, jsonMode, null);
    }

    /** 一键生成大纲等结构化输出使用的 JSON 模式实例。 */
    public static AiSettings jsonOnly(AiSettings source) {
        if (source == null) {
            return new AiSettings("", null, null, null, true, null);
        }
        return new AiSettings(source.model(), source.temperature(), source.maxTokens(),
                source.systemPrompt(), true, source.reasoningEffort());
    }

    public static AiSettings from(Map<String, Object> body) {
        Object raw = body.get("settings");
        if (!(raw instanceof Map<?, ?> map)) {
            return null;
        }
        String model = str(map.get("model"));
        Double temperature = dbl(map.get("temperature"));
        Integer maxTokens = integer(map.get("maxTokens"));
        String systemPrompt = str(map.get("systemPrompt"));
        String reasoning = normalizeEffort(firstNonBlank(
                str(map.get("reasoningEffort")), str(map.get("reasoning_effort"))));
        Object thinkingRaw = map.get("enableThinking") == null
                ? map.get("enable_thinking") : map.get("enableThinking");
        boolean thinking = thinkingRaw == null || bool(thinkingRaw);
        if (!thinking) {
            reasoning = "none";
        }
        if (model.isEmpty() && temperature == null && maxTokens == null && systemPrompt.isEmpty()
                && reasoning == null) {
            return null;
        }
        return new AiSettings(model, temperature, maxTokens, systemPrompt, false, reasoning);
    }

    public boolean hasOptions() {
        return !model.isEmpty() || temperature != null || maxTokens != null || jsonMode
                || reasoningEffort != null;
    }

    public OpenAiChatOptions options() {
        OpenAiChatOptions.Builder builder = OpenAiChatOptions.builder();
        if (!model.isEmpty()) {
            builder.model(apiModel(model));
        }
        if (temperature != null) {
            builder.temperature(Math.min(Math.max(temperature, 0.0), 2.0));
        }
        if (maxTokens != null) {
            builder.maxTokens(Math.min(Math.max(maxTokens, 256), 32768));
        }
        if (reasoningEffort != null) {
            builder.reasoningEffort(reasoningEffort);
        }
        if (jsonMode) {
            // 官方 Chat Completions：response_format={"type":"json_object"}。
            // JSON Output 模式仍要求提示词明确要求模型输出 JSON，二者缺一不可。
            builder.responseFormat(ResponseFormat.builder()
                    .type(ResponseFormat.Type.JSON_OBJECT)
                    .build());
        }
        return builder.build();
    }

    /** 把用户在设置里写的系统提示词追加到基础提示词后面。 */
    public String applySystem(String base) {
        if (systemPrompt == null || systemPrompt.isBlank()) {
            return base;
        }
        return base + "\n\n" + systemPrompt;
    }

    public static String normalizeEffort(String raw) {
        String value = raw == null ? "" : raw.trim().toLowerCase();
        return REASONING_EFFORTS.contains(value) ? value : null;
    }

    private static String apiModel(String raw) {
        return "deepseek-pro".equals(raw) ? "deepseek-v4-pro" : raw;
    }

    private static String firstNonBlank(String first, String second) {
        return first == null || first.isBlank() ? second : first;
    }

    private static boolean bool(Object value) {
        if (value instanceof Boolean b) {
            return b;
        }
        if (value instanceof Number n) {
            return n.intValue() != 0;
        }
        String text = String.valueOf(value).trim();
        return "1".equals(text) || "true".equalsIgnoreCase(text);
    }

    private static String str(Object value) {
        return value == null ? "" : String.valueOf(value).trim();
    }

    private static Double dbl(Object value) {
        if (value instanceof Number number) {
            return number.doubleValue();
        }
        try {
            return Double.parseDouble(String.valueOf(value));
        } catch (Exception ignored) {
            return null;
        }
    }

    private static Integer integer(Object value) {
        if (value instanceof Number number) {
            return number.intValue();
        }
        try {
            return Integer.parseInt(String.valueOf(value));
        } catch (Exception ignored) {
            return null;
        }
    }
}