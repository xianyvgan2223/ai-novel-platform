package com.deepseekapp.webserver.feature.bili.service;

import com.deepseekapp.webserver.config.AppProperties;
import com.deepseekapp.webserver.util.Json;
import com.deepseekapp.webserver.web.ApiException;
import com.fasterxml.jackson.core.type.TypeReference;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * B站提取记录 / AI 总结 / 文件夹存储。
 *
 * <p>正文单独放在 {@code <data-dir>/bili/transcripts/<id>.json}，轻量索引放在
 * {@code index.json}，列表不必把每条几万字的正文都读进内存。文件夹元数据放在
 * {@code <data-dir>/bili/folders.json}，不参与记录扫描。写入用临时文件替换，
 * 避免写一半损坏。</p>
 */
@Service
public class BiliTranscriptStore {

    /** 最多保留多少条记录（原文稿 + AI 总结；超出后删最旧的正文文件） */
    private static final int MAX_RECORDS = 300;

    private final AppProperties props;
    private final Object lock = new Object();

    public BiliTranscriptStore(AppProperties props) {
        this.props = props;
    }

    /**
     * 保存一条记录（原文稿或 AI 总结）。
     *
     * @param meta 元信息；kind 缺省为 transcript，folderId 缺省为 null（未分类）
     * @param text 完整正文
     * @return 记录元信息（不含正文）
     */
    public Map<String, Object> save(Map<String, Object> meta, String text) throws IOException {
        synchronized (lock) {
            Files.createDirectories(root());
            String id = newId();
            Map<String, Object> record = new LinkedHashMap<>();
            if (meta != null) {
                record.putAll(meta);
            }
            String body = text == null ? "" : text;
            record.put("id", id);
            String kind = string(record.get("kind"));
            record.put("kind", kind.isBlank() ? "transcript" : kind);
            if (!record.containsKey("folderId")) {
                record.put("folderId", null);
            }
            record.put("chars", body.length());
            record.put("text", body);
            record.put("createdAt", System.currentTimeMillis());
            writeAtomic(file(id), Json.write(record));

            List<Map<String, Object>> index = readIndex();
            // 索引不存在时 readIndex 会扫描目录重建，刚写入的这条已经在里面了；先按 id 去重再加
            index.removeIf((item) -> id.equals(String.valueOf(item.get("id"))));
            index.add(metadata(record));
            index.sort(Comparator.comparingLong((Map<String, Object> item) -> longOf(item.get("createdAt"))).reversed());
            while (index.size() > MAX_RECORDS) {
                Map<String, Object> removed = index.remove(index.size() - 1);
                String removedId = String.valueOf(removed.getOrDefault("id", ""));
                if (!removedId.isBlank()) {
                    Files.deleteIfExists(file(removedId));
                }
            }
            writeIndex(index);
            return metadata(record);
        }
    }

    /** 记录列表（新→旧），不含正文 */
    public List<Map<String, Object>> list() {
        synchronized (lock) {
            List<Map<String, Object>> out = new ArrayList<>();
            for (Map<String, Object> item : readIndex()) {
                out.add(normalizeMeta(item));
            }
            return out;
        }
    }

    /** 单条记录的完整内容（含正文） */
    public Map<String, Object> get(String id) {
        String safe = safeId(id);
        if (!Files.isRegularFile(file(safe))) {
            throw new ApiException(404, "这条文稿不存在或已被删除");
        }
        try {
            Map<String, Object> record = Json.MAPPER.readValue(
                    Files.readString(file(safe), StandardCharsets.UTF_8),
                    new TypeReference<Map<String, Object>>() {
                    });
            return normalizeMeta(record);
        } catch (Exception e) {
            throw new ApiException(500, "读取文稿失败：" + e.getMessage());
        }
    }

    /** 删除一条记录；不存在时返回 false */
    public boolean delete(String id) {
        synchronized (lock) {
            String safe = safeId(id);
            try {
                boolean removed = Files.deleteIfExists(file(safe));
                List<Map<String, Object>> index = readIndex();
                boolean changed = index.removeIf((item) -> safe.equals(String.valueOf(item.get("id"))));
                if (changed) {
                    writeIndex(index);
                }
                return removed || changed;
            } catch (ApiException e) {
                throw e;
            } catch (Exception e) {
                throw new ApiException(500, "删除文稿失败：" + e.getMessage());
            }
        }
    }

    /** 词替换后回写正文：只更新这一条记录，同步索引里的字数。 */
    public Map<String, Object> updateText(String id, String text) {
        synchronized (lock) {
            String safe = safeId(id);
            if (!Files.isRegularFile(file(safe))) {
                throw new ApiException(404, "这条文稿不存在或已被删除");
            }
            String body = text == null ? "" : text;
            try {
                Map<String, Object> record = Json.MAPPER.readValue(
                        Files.readString(file(safe), StandardCharsets.UTF_8),
                        new TypeReference<Map<String, Object>>() {
                        });
                record.put("text", body);
                record.put("chars", body.length());
                record.put("updatedAt", System.currentTimeMillis());
                writeAtomic(file(safe), Json.write(record));
                List<Map<String, Object>> index = readIndex();
                for (Map<String, Object> item : index) {
                    if (safe.equals(string(item.get("id")))) {
                        item.put("chars", body.length());
                    }
                }
                writeIndex(index);
                // 返回含正文的完整记录：前端替换后直接用它刷新预览
                return normalizeMeta(record);
            } catch (ApiException e) {
                throw e;
            } catch (Exception e) {
                throw new ApiException(500, "保存替换结果失败：" + e.getMessage());
            }
        }
    }

    /* ── AI 对话记录 ── */

    /** 读取这条文稿之前的 AI 对话（没有时返回空列表）。 */
    public List<Map<String, Object>> chatHistory(String id) {
        Map<String, Object> record = get(id);
        List<Map<String, Object>> out = new ArrayList<>();
        if (record.get("chatHistory") instanceof List<?> list) {
            for (Object item : list) {
                if (!(item instanceof Map<?, ?> map)) {
                    continue;
                }
                Map<String, Object> turn = new LinkedHashMap<>();
                turn.put("role", "assistant".equals(string(map.get("role"))) ? "assistant" : "user");
                turn.put("content", map.get("content") == null ? "" : String.valueOf(map.get("content")));
                out.add(turn);
            }
        }
        return out;
    }

    /** 保存 AI 对话记录；只写正文文件，不进入索引，列表不会因此变重。 */
    public void saveChatHistory(String id, List<Map<String, Object>> turns) {
        synchronized (lock) {
            String safe = safeId(id);
            if (!Files.isRegularFile(file(safe))) {
                throw new ApiException(404, "这条文稿不存在或已被删除");
            }
            try {
                Map<String, Object> record = Json.MAPPER.readValue(
                        Files.readString(file(safe), StandardCharsets.UTF_8),
                        new TypeReference<Map<String, Object>>() {
                        });
                record.put("chatHistory", turns == null ? List.of() : turns);
                record.put("updatedAt", System.currentTimeMillis());
                writeAtomic(file(safe), Json.write(record));
            } catch (ApiException e) {
                throw e;
            } catch (Exception e) {
                throw new ApiException(500, "保存对话记录失败：" + e.getMessage());
            }
        }
    }

    /* ── 文件夹 ── */

    public List<Map<String, Object>> folders() {
        synchronized (lock) {
            return readFolders();
        }
    }

    public Map<String, Object> createFolder(String name) {
        synchronized (lock) {
            String clean = folderName(name);
            List<Map<String, Object>> list = readFolders();
            boolean exists = list.stream().anyMatch((item) ->
                    clean.equalsIgnoreCase(string(item.get("name"))));
            if (exists) {
                throw new ApiException(400, "同名文件夹已存在");
            }
            Map<String, Object> folder = new LinkedHashMap<>();
            folder.put("id", "f" + Long.toHexString(System.currentTimeMillis()) + "-"
                    + UUID.randomUUID().toString().substring(0, 6));
            folder.put("name", clean);
            folder.put("createdAt", System.currentTimeMillis());
            list.add(folder);
            try {
                writeFolders(list);
            } catch (IOException e) {
                throw new ApiException(500, "创建文件夹失败：" + e.getMessage());
            }
            return folder;
        }
    }

    public Map<String, Object> renameFolder(String id, String name) {
        synchronized (lock) {
            String safe = safeFolderId(id);
            String clean = folderName(name);
            List<Map<String, Object>> list = readFolders();
            Map<String, Object> target = list.stream()
                    .filter((item) -> safe.equals(String.valueOf(item.get("id"))))
                    .findFirst()
                    .orElseThrow(() -> new ApiException(404, "文件夹不存在"));
            boolean duplicate = list.stream().anyMatch((item) ->
                    !safe.equals(String.valueOf(item.get("id")))
                            && clean.equalsIgnoreCase(string(item.get("name"))));
            if (duplicate) {
                throw new ApiException(400, "同名文件夹已存在");
            }
            target.put("name", clean);
            try {
                writeFolders(list);
            } catch (IOException e) {
                throw new ApiException(500, "重命名文件夹失败：" + e.getMessage());
            }
            return target;
        }
    }

    /** 删除文件夹；里面的文稿回到未分类，不删除正文。返回移出的条数。 */
    public int deleteFolder(String id) {
        synchronized (lock) {
            String safe = safeFolderId(id);
            List<Map<String, Object>> folders = readFolders();
            boolean removed = folders.removeIf((item) -> safe.equals(String.valueOf(item.get("id"))));
            if (!removed) {
                return 0;
            }
            try {
                writeFolders(folders);
            } catch (IOException e) {
                throw new ApiException(500, "删除文件夹失败：" + e.getMessage());
            }
            List<String> ids = new ArrayList<>();
            for (Map<String, Object> item : readIndex()) {
                if (safe.equals(string(item.get("folderId")))) {
                    ids.add(string(item.get("id")));
                }
            }
            return move(ids, null);
        }
    }

    /** 批量移动文稿到文件夹；folderId 为空表示移到「未分类」。返回实际移动条数。 */
    public int move(List<String> ids, String folderId) {
        synchronized (lock) {
            String target = folderId == null || folderId.isBlank() ? null : safeFolderId(folderId);
            if (target != null) {
                boolean exists = readFolders().stream()
                        .anyMatch((item) -> target.equals(String.valueOf(item.get("id"))));
                if (!exists) {
                    throw new ApiException(404, "文件夹不存在");
                }
            }
            List<Map<String, Object>> index = readIndex();
            Map<String, Map<String, Object>> byId = new LinkedHashMap<>();
            for (Map<String, Object> item : index) {
                byId.put(string(item.get("id")), item);
            }
            int moved = 0;
            for (String raw : ids == null ? List.<String>of() : ids) {
                String id = safeId(raw);
                if (!Files.isRegularFile(file(id))) {
                    continue;
                }
                try {
                    Map<String, Object> record = Json.MAPPER.readValue(
                            Files.readString(file(id), StandardCharsets.UTF_8),
                            new TypeReference<Map<String, Object>>() {
                            });
                    record.put("folderId", target);
                    writeAtomic(file(id), Json.write(record));
                    Map<String, Object> meta = metadata(record);
                    Map<String, Object> indexed = byId.get(id);
                    if (indexed != null) {
                        indexed.put("folderId", target);
                        indexed.put("kind", meta.get("kind"));
                    }
                    moved++;
                } catch (Exception e) {
                    throw new ApiException(500, "移动文稿失败：" + e.getMessage());
                }
            }
            if (moved > 0) {
                try {
                    writeIndex(index);
                } catch (IOException e) {
                    throw new ApiException(500, "写入文稿索引失败：" + e.getMessage());
                }
            }
            return moved;
        }
    }

    /* ── 存取 ── */

    private Path root() {
        return props.dataDirPath().resolve("bili").resolve("transcripts");
    }

    private Path foldersFile() {
        return props.dataDirPath().resolve("bili").resolve("folders.json");
    }

    private Path file(String id) {
        return root().resolve(safeId(id) + ".json");
    }

    private Path indexFile() {
        return root().resolve("index.json");
    }

    private List<Map<String, Object>> readIndex() {
        Path path = indexFile();
        if (!Files.isRegularFile(path)) {
            return scanRecords();
        }
        try {
            List<Map<String, Object>> list = Json.MAPPER.readValue(
                    Files.readString(path, StandardCharsets.UTF_8),
                    new TypeReference<List<Map<String, Object>>>() {
                    });
            return list == null ? new ArrayList<>() : new ArrayList<>(list);
        } catch (Exception e) {
            // 索引损坏时按正文文件重建，避免记录在页面上全部消失
            return scanRecords();
        }
    }

    private void writeIndex(List<Map<String, Object>> index) throws IOException {
        writeAtomic(indexFile(), Json.write(index));
    }

    private List<Map<String, Object>> readFolders() {
        Path path = foldersFile();
        if (!Files.isRegularFile(path)) {
            return new ArrayList<>();
        }
        try {
            List<Map<String, Object>> list = Json.MAPPER.readValue(
                    Files.readString(path, StandardCharsets.UTF_8),
                    new TypeReference<List<Map<String, Object>>>() {
                    });
            List<Map<String, Object>> out = new ArrayList<>();
            if (list != null) {
                for (Map<String, Object> item : list) {
                    out.add(new LinkedHashMap<>(item));
                }
            }
            return out;
        } catch (Exception e) {
            return new ArrayList<>();
        }
    }

    private void writeFolders(List<Map<String, Object>> folders) throws IOException {
        Path target = foldersFile();
        Files.createDirectories(target.getParent());
        writeAtomic(target, Json.write(folders));
    }

    /** 没有索引（或索引损坏）时扫描正文文件重建元信息 */
    private List<Map<String, Object>> scanRecords() {
        List<Map<String, Object>> list = new ArrayList<>();
        if (!Files.isDirectory(root())) {
            return list;
        }
        try (var files = Files.list(root())) {
            files.filter((path) -> path.getFileName().toString().endsWith(".json"))
                    .filter((path) -> !"index.json".equals(path.getFileName().toString()))
                    .forEach((path) -> {
                        try {
                            Map<String, Object> record = Json.MAPPER.readValue(
                                    Files.readString(path, StandardCharsets.UTF_8),
                                    new TypeReference<Map<String, Object>>() {
                                    });
                            if (record != null) {
                                list.add(metadata(record));
                            }
                        } catch (Exception ignored) {
                            // 单个坏文件不影响其它记录
                        }
                    });
        } catch (Exception ignored) {
            // 目录读不了时返回空列表
        }
        list.sort(Comparator.comparingLong((Map<String, Object> item) -> longOf(item.get("createdAt"))).reversed());
        return list;
    }

    private Map<String, Object> metadata(Map<String, Object> record) {
        Map<String, Object> meta = new LinkedHashMap<>(record);
        meta.remove("text");
        return normalizeMeta(meta);
    }

    private Map<String, Object> normalizeMeta(Map<String, Object> raw) {
        Map<String, Object> meta = new LinkedHashMap<>(raw);
        String kind = string(meta.get("kind"));
        meta.put("kind", kind.isBlank() ? "transcript" : kind);
        if (!meta.containsKey("folderId")) {
            meta.put("folderId", null);
        }
        return meta;
    }

    private void writeAtomic(Path target, String content) throws IOException {
        if (target.getParent() != null && !Files.isDirectory(target.getParent())) {
            Files.createDirectories(target.getParent());
        }
        Path tmp = target.resolveSibling(target.getFileName() + ".tmp");
        Files.writeString(tmp, content, StandardCharsets.UTF_8);
        try {
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException e) {
            // 个别文件系统不支持原子移动，退回普通替换
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    private static String folderName(String name) {
        String value = name == null ? "" : name.trim();
        if (value.isEmpty()) {
            throw new ApiException(400, "请输入文件夹名称");
        }
        if (value.length() > 40) {
            throw new ApiException(400, "文件夹名称不能超过 40 个字");
        }
        return value;
    }

    private static String newId() {
        return Long.toHexString(System.currentTimeMillis()) + "-"
                + UUID.randomUUID().toString().substring(0, 8);
    }

    private static String safeId(String id) {
        String value = id == null ? "" : id.trim();
        if (!value.matches("[A-Za-z0-9_-]{1,80}")) {
            throw new ApiException(400, "文稿 id 不合法");
        }
        return value;
    }

    private static String safeFolderId(String id) {
        String value = id == null ? "" : id.trim();
        if (!value.matches("[A-Za-z0-9_-]{1,80}")) {
            throw new ApiException(400, "文件夹 id 不合法");
        }
        return value;
    }

    private static String string(Object value) {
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