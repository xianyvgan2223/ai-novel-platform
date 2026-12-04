<script setup lang="ts">
/**
 * 数据库页：手机 App 上传的整库 SQLite 快照列表。
 *
 * 只做展示、下载和删除；上传入口在手机端「设置 → 数据库」。
 * 与旧的按行同步完全独立，不参与设备槽位数据浏览。
 */
import { onMounted, ref } from 'vue';
import { ElMessage, ElMessageBox } from 'element-plus';
import { Delete, Download, Refresh } from '@element-plus/icons-vue';
import { api, formatTime } from '@/api';
import type { DbSnapshot } from '@/api';
import PageHeader from '@/components/PageHeader.vue';

const snapshots = ref<DbSnapshot[]>([]);
const loading = ref(false);
const busyId = ref('');
const downloadingId = ref('');

async function load() {
  loading.value = true;
  try {
    const res = await api.dbSnapshots();
    snapshots.value = res.snapshots ?? [];
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    loading.value = false;
  }
}

async function remove(row: unknown) {
  const item = row as DbSnapshot;
  try {
    await ElMessageBox.confirm(
      `删除「${item.fileName}」？它来自 ${item.deviceName || item.deviceId}，删除后手机端也无法再拉取这份备份。`,
      '删除数据库',
      { type: 'warning', confirmButtonText: '删除', cancelButtonText: '取消' },
    );
  } catch {
    return;
  }
  busyId.value = item.id;
  try {
    await api.deleteDbSnapshot(item.id);
    snapshots.value = snapshots.value.filter((row) => row.id !== item.id);
    ElMessage.success('已删除');
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    busyId.value = '';
  }
}

async function downloadItem(row: unknown) {
  const item = row as DbSnapshot;
  downloadingId.value = item.id;
  try {
    await api.downloadDbSnapshot(item.id, item.fileName || `${item.db}.db`);
    ElMessage.success('已开始下载');
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    downloadingId.value = '';
  }
}

function dbLabel(db: string): string {
  return db === 'novel' ? 'novel.db' : 'deepseek.db';
}

function sizeText(bytes: number): string {
  if (!bytes) return '0 KB';
  if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
  return (bytes / 1024 / 1024).toFixed(1) + ' MB';
}

onMounted(load);
</script>

<template>
  <div class="page">
    <PageHeader
      title="数据库"
      desc="手机 App 上传的整库备份会显示在这里；可下载或删除。上传入口在手机端「设置 → 数据库」。"
    >
      <template #actions>
        <el-button :icon="Refresh" :loading="loading" @click="load">刷新</el-button>
      </template>
    </PageHeader>

    <div class="card card-flush">
      <div class="card-head">
        <h3>已上传的数据库</h3>
        <span class="text-muted" style="font-size: 12.5px">{{ snapshots.length }} 份</span>
      </div>

      <el-table v-if="snapshots.length" v-loading="loading" :data="snapshots" style="width: 100%">
        <el-table-column label="文件" min-width="230">
          <template #default="{ row }">
            <div class="db-file">
              <span class="db-name">{{ row.fileName || dbLabel(row.db) }}</span>
              <span class="db-id mono">{{ row.id }}</span>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="数据库" width="120">
          <template #default="{ row }">
            <el-tag size="small" effect="plain">{{ dbLabel(row.db) }}</el-tag>
          </template>
        </el-table-column>
        <el-table-column label="来源设备" min-width="190">
          <template #default="{ row }">
            <div class="db-device">
              <span>{{ row.deviceName || '手机' }}</span>
              <span class="mono text-muted">{{ row.deviceId }}</span>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="版本" width="90">
          <template #default="{ row }">
            <span class="mono text-muted">{{ row.appVersion || '—' }}</span>
          </template>
        </el-table-column>
        <el-table-column label="大小" width="100" align="right">
          <template #default="{ row }">
            <span class="tnum">{{ sizeText(row.size) }}</span>
          </template>
        </el-table-column>
        <el-table-column label="上传时间" width="160">
          <template #default="{ row }">
            <span class="text-muted">{{ formatTime(row.uploadedAt) }}</span>
          </template>
        </el-table-column>
        <el-table-column label="操作" width="150" align="right">
          <template #default="{ row }">
            <el-button
              size="small"
              text
              :icon="Download"
              :loading="downloadingId === row.id"
              @click="downloadItem(row)"
            >
              下载
            </el-button>
            <el-button
              size="small"
              text
              type="danger"
              :icon="Delete"
              :loading="busyId === row.id"
              @click="remove(row)"
            >
              删除
            </el-button>
          </template>
        </el-table-column>
      </el-table>

      <div v-else-if="!loading" class="empty-hint">
        还没有上传的数据库。请在手机 App「设置 → 数据库」上传当前数据库。
      </div>
    </div>
  </div>
</template>

<style scoped>
.db-file {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}

.db-name {
  font-size: 13px;
  color: var(--ink-1);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.db-id {
  font-size: 10.5px;
  color: var(--ink-4);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.db-device {
  display: flex;
  flex-direction: column;
  gap: 2px;
  font-size: 12.5px;
  color: var(--ink-2);
}

.db-device .mono {
  font-size: 10.5px;
}

.empty-hint {
  padding: 42px 20px;
  text-align: center;
  font-size: 12.5px;
  color: var(--ink-4);
}
</style>
