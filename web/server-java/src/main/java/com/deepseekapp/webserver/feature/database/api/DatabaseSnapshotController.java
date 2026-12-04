package com.deepseekapp.webserver.feature.database.api;

import com.deepseekapp.webserver.config.AppProperties;
import com.deepseekapp.webserver.feature.database.service.DatabaseSnapshotStore;
import com.deepseekapp.webserver.web.Api;
import com.deepseekapp.webserver.web.ApiException;
import com.deepseekapp.webserver.web.RequestDevice;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.servlet.mvc.method.annotation.StreamingResponseBody;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * 手机整库上传 / 电脑端查看删除 / 手机拉取数据库。
 *
 * <p>POST /api/db/upload 上传 SQLite 文件；
 * GET /api/db/list 列出全部快照；
 * GET /api/db/{id}/download 下载；
 * DELETE /api/db/{id} 删除。</p>
 */
@RestController
@RequestMapping("/api/db")
public class DatabaseSnapshotController {

    private final AppProperties props;
    private final DatabaseSnapshotStore store;

    public DatabaseSnapshotController(AppProperties props, DatabaseSnapshotStore store) {
        this.props = props;
        this.store = store;
    }

    @PostMapping("/upload")
    public Map<String, Object> upload(@RequestParam(defaultValue = "deepseek") String db,
                                      @RequestParam(required = false) String deviceName,
                                      @RequestParam(required = false) String appVersion,
                                      @RequestParam(required = false) String fileName,
                                      HttpServletRequest request) throws IOException {
        long max = props.maxUploadBytes();
        if (request.getContentLengthLong() > max) {
            throw new ApiException(413, "文件超过上限 " + props.getMaxUploadMb() + "MB");
        }
        byte[] body = readLimited(request.getInputStream(), max);
        if (body.length == 0) {
            throw new ApiException(400, "请求体为空，请以 application/octet-stream 上传 .db 文件");
        }
        String deviceId = RequestDevice.deviceId(request, props);
        return Api.ok(store.save(db, deviceId, deviceName, appVersion, fileName, body));
    }

    @GetMapping("/list")
    public Map<String, Object> list() {
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("snapshots", store.list());
        return Api.ok(data);
    }

    @DeleteMapping("/{id}")
    public Map<String, Object> delete(@PathVariable("id") String id) {
        boolean deleted = store.delete(id);
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("id", id);
        data.put("deleted", deleted);
        return Api.ok(data);
    }

    @GetMapping("/{id}/download")
    public ResponseEntity<StreamingResponseBody> download(@PathVariable("id") String id) {
        Map<String, Object> meta = store.get(id);
        Path file = store.file(id);
        if (!Files.isRegularFile(file)) {
            throw new ApiException(404, "这份数据库不存在或已被删除");
        }
        String fileName = String.valueOf(meta.getOrDefault("fileName", "database.db"));
        long size;
        try {
            size = Files.size(file);
        } catch (IOException e) {
            throw new ApiException(500, "读取数据库大小失败：" + e.getMessage());
        }

        HttpHeaders headers = new HttpHeaders();
        headers.setContentType(MediaType.parseMediaType("application/vnd.sqlite3"));
        String encoded = URLEncoder.encode(fileName, StandardCharsets.UTF_8).replace("+", "%20");
        headers.set("X-Export-File", encoded);
        headers.set(HttpHeaders.CONTENT_DISPOSITION,
                "attachment; filename*=UTF-8''" + encoded);
        headers.setContentLength(size);

        StreamingResponseBody body = outputStream -> {
            try (InputStream in = Files.newInputStream(file)) {
                in.transferTo(outputStream);
            }
        };
        return new ResponseEntity<>(body, headers, HttpStatus.OK);
    }

    private byte[] readLimited(InputStream input, long max) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        byte[] buffer = new byte[64 * 1024];
        long total = 0;
        int read;
        while ((read = input.read(buffer)) != -1) {
            total += read;
            if (total > max) {
                throw new ApiException(413, "文件超过上限 " + props.getMaxUploadMb() + "MB");
            }
            output.write(buffer, 0, read);
        }
        return output.toByteArray();
    }
}
