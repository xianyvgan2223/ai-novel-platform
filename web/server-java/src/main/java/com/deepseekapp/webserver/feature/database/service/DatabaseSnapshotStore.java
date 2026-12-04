package com.deepseekapp.webserver.feature.database.service;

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
import java.util.Set;
import java.util.UUID;
import java.util.regex.Pattern;

/**
 * 手机上传的整库 SQLite 快照存储。
 *
 * <p>每个快照由两个文件组成：{@code <id>.db} 是原始 SQLite 文件，
 * {@code <id>.json} 是同名元信息。列表只读 json，不必把几十 MB 的库读进内存；
 * 删除时两个文件一起删。</p>
 */
@Service
public class DatabaseSnapshotStore {

    private static final int MAX_SNAPSHOTS = 50;
    private static final Set<String> DB_KEYS = Set.of("deepseek", "novel");
    private static final Pattern SAFE_ID = Pattern.compile("[A-Za-z0-9_-]{1,80}");

    private final AppProperties props;
    private final Object lock = new Object();

    public DatabaseSnapshotStore(AppProperties props) {
        this.props = props;
    }

    /** 保存一份上传的数据库快照。 */
    public Map<String, Object> save(String db, String deviceId, String deviceName,
                                    String appVersion, String fileName, byte[] bytes) throws IOException {
        if (bytes == null || bytes.length == 0) {
            throw new ApiException(400, "数据库文件为空");
        }
        String key = DB_KEYS.contains(db) ? db : "deepseek";
        synchronized (lock) {
            Files.createDirectories(root());
            String id = newId();
            Map<String, Object> meta = new LinkedHashMap<>();
            meta.put("id", id);
            meta.put("db", key);
            meta.put("deviceId", safeText(deviceId, 80, "unknown"));
            meta.put("deviceName", safeText(deviceName, 60, "手机"));
            meta.put("appVersion", safeText(appVersion, 32, ""));
            meta.put("fileName", safeFileName(fileName, key));
            meta.put("size", bytes.length);
            meta.put("uploadedAt", System.currentTimeMillis());

            Path dbFile = file(id);
            writeAtomic(dbFile, bytes);
            try {
                writeAtomic(metaFile(id), Json.write(meta).getBytes(StandardCharsets.UTF_8));
            } catch (IOException e) {
                Files.deleteIfExists(dbFile);
                throw e;
            }
            trim();
            return meta;
        }
    }

    /** 全部快照，新→旧。 */
    public List<Map<String, Object>> list() {
        synchronized (lock) {
            return readAll();
        }
    }

    /** 单条快照元信息。 */
    public Map<String, Object> get(String id) {
        synchronized (lock) {
            Path meta = metaFile(id);
            if (!Files.isRegularFile(meta)) {
                throw new ApiException(404, "这份数据库不存在或已被删除");
            }
            try {
                Map<String, Object> record = Json.MAPPER.readValue(
                        Files.readString(meta, StandardCharsets.UTF_8),
                        new TypeReference<Map<String, Object>>() {
                        });
                if (record == null) {
                    throw new ApiException(404, "这份数据库不存在或已被删除");
                }
                return record;
            } catch (ApiException e) {
                throw e;
            } catch (Exception e) {
                throw new ApiException(500, "读取数据库信息失败：" + e.getMessage());
            }
        }
    }

    /** 快照对应的 .db 文件。 */
    public Path file(String id) {
        return root().resolve(safeId(id) + ".db");
    }

    /** 删除一份快照；不存在返回 false。 */
    public boolean delete(String id) {
        synchronized (lock) {
            String safe = safeId(id);
            try {
                boolean removedDb = Files.deleteIfExists(file(safe));
                boolean removedMeta = Files.deleteIfExists(metaFile(safe));
                return removedDb || removedMeta;
            } catch (IOException e) {
                throw new ApiException(500, "删除数据库失败：" + e.getMessage());
            }
        }
    }

    /* ───────────── 内部 ───────────── */

    private Path root() {
        return props.dataDirPath().resolve("database-snapshots");
    }

    private Path metaFile(String id) {
        return root().resolve(safeId(id) + ".json");
    }

    private List<Map<String, Object>> readAll() {
        List<Map<String, Object>> out = new ArrayList<>();
        if (!Files.isDirectory(root())) {
            return out;
        }
        try (var files = Files.list(root())) {
            files.filter((path) -> path.getFileName().toString().endsWith(".json"))
                    .forEach((path) -> {
                        try {
                            Map<String, Object> record = Json.MAPPER.readValue(
                                    Files.readString(path, StandardCharsets.UTF_8),
                                    new TypeReference<Map<String, Object>>() {
                                    });
                            if (record != null) {
                                String id = string(record.get("id"));
                                if (id.isEmpty()) {
                                    id = path.getFileName().toString().replaceFirst("\\.json$", "");
                                    record.put("id", id);
                                }
                                if (!id.isEmpty() && Files.isRegularFile(file(id))) {
                                    out.add(record);
                                }
                            }
                        } catch (Exception ignored) {
                            // 单个坏元信息不影响其它快照
                        }
                    });
        } catch (Exception ignored) {
            // 目录读不了时返回空列表
        }
        out.sort(Comparator.comparingLong((Map<String, Object> item) ->
                longOf(item.get("uploadedAt"))).reversed());
        return out;
    }

    /** 超过上限时删最旧的快照，避免无限占磁盘。 */
    private void trim() {
        List<Map<String, Object>> all = readAll();
        if (all.size() <= MAX_SNAPSHOTS) {
            return;
        }
        for (int i = MAX_SNAPSHOTS; i < all.size(); i++) {
            String id = string(all.get(i).get("id"));
            if (id.isEmpty()) {
                continue;
            }
            try {
                Files.deleteIfExists(file(id));
                Files.deleteIfExists(metaFile(id));
            } catch (IOException ignored) {
                // 单个文件删不掉不影响本次上传
            }
        }
    }

    private void writeAtomic(Path target, byte[] content) throws IOException {
        if (target.getParent() != null && !Files.isDirectory(target.getParent())) {
            Files.createDirectories(target.getParent());
        }
        Path tmp = target.resolveSibling(target.getFileName() + ".tmp");
        Files.write(tmp, content);
        try {
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException e) {
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    private static String safeId(String id) {
        String value = string(id);
        if (!SAFE_ID.matcher(value).matches()) {
            throw new ApiException(400, "数据库 id 不合法");
        }
        return value;
    }

    private static String safeFileName(String fileName, String db) {
        String value = string(fileName).replace('\\', '/');
        int slash = value.lastIndexOf('/');
        if (slash >= 0) {
            value = value.substring(slash + 1);
        }
        value = value.replaceAll("[\\\\/:*?\"<>|]", "_").trim();
        if (!value.toLowerCase().endsWith(".db")) {
            value = value + ".db";
        }
        if (value.length() > 80) {
            value = value.substring(0, 77) + ".db";
        }
        return value.isEmpty() ? db + ".db" : value;
    }

    private static String safeText(String value, int max, String fallback) {
        String text = string(value);
        if (text.isEmpty()) {
            return fallback;
        }
        return text.length() > max ? text.substring(0, max) : text;
    }

    private static String newId() {
        return Long.toHexString(System.currentTimeMillis()) + "-"
                + UUID.randomUUID().toString().substring(0, 8);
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
