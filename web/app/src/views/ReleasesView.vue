<script setup lang="ts">
/**
 * 版本包页：查看服务端 app-update 目录里的所有 Release APK。
 *
 * 只做展示和删除；当前 latest.json 指向的版本不可删除，
 * 避免把 App 内更新接口的下载目标删掉。
 */
import { computed, onMounted, ref } from 'vue';
import { ElMessage, ElMessageBox } from 'element-plus';
import { Delete, Refresh } from '@element-plus/icons-vue';
import { api, formatTime } from '@/api';
import type { AppRelease } from '@/api';
import PageHeader from '@/components/PageHeader.vue';

const releases = ref<AppRelease[]>([]);
const loading = ref(false);
const busyFile = ref('');

const totalSize = computed(() =>
  releases.value.reduce((sum, item) => sum + (Number(item.size) || 0), 0),
);

async function load() {
  loading.value = true;
  try {
    const res = await api.appReleases();
    releases.value = res.releases ?? [];
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    loading.value = false;
  }
}

async function remove(row: unknown) {
  const item = row as AppRelease;
  if (item.isLatest) return;
  try {
    await ElMessageBox.confirm(
      `删除版本包「${item.fileName}」？删除后无法再通过服务端下载这个版本。`,
      '删除版本包',
      { type: 'warning', confirmButtonText: '删除', cancelButtonText: '取消' },
    );
  } catch {
    return;
  }
  busyFile.value = item.fileName;
  try {
    await api.deleteAppRelease(item.fileName);
    releases.value = releases.value.filter((release) => release.fileName !== item.fileName);
    ElMessage.success('已删除 ' + item.fileName);
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    busyFile.value = '';
  }
}

function sizeText(bytes: number): string {
  if (!bytes || bytes <= 0) return '0 B';
  if (bytes < 1024) return bytes + ' B';
  if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
  return (bytes / 1024 / 1024).toFixed(2) + ' MB';
}

onMounted(load);
</script>

<template>
  <div class="page">
    <PageHeader
      title="版本包"
      desc="服务端 app-update 目录里的 Release APK。当前最新版本不可删除，历史版本可以清理。"
    >
      <template #actions>
        <el-button :icon="Refresh" :loading="loading" @click="load">刷新</el-button>
      </template>
    </PageHeader>

    <div class="card card-flush">
      <div class="card-head">
        <h3>Release APK</h3>
        <span class="text-muted" style="font-size: 12.5px">
          {{ releases.length }} 个 · 合计 {{ sizeText(totalSize) }}
        </span>
      </div>

      <el-table v-if="releases.length" v-loading="loading" :data="releases" style="width: 100%">
        <el-table-column label="版本" min-width="190">
          <template #default="{ row }">
            <div class="release-version">
              <span class="ver">{{ row.versionName }}</span>
              <span v-if="row.versionCode" class="code mono">versionCode {{ row.versionCode }}</span>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="文件" min-width="240">
          <template #default="{ row }">
            <span class="mono release-file">{{ row.fileName }}</span>
          </template>
        </el-table-column>
        <el-table-column label="大小" width="110" align="right">
          <template #default="{ row }">
            <span class="tnum">{{ sizeText(row.size) }}</span>
          </template>
        </el-table-column>
        <el-table-column label="修改时间" width="160">
          <template #default="{ row }">
            <span class="text-muted">{{ formatTime(row.modifiedAt) }}</span>
          </template>
        </el-table-column>
        <el-table-column label="状态" width="110">
          <template #default="{ row }">
            <el-tag v-if="row.isLatest" size="small" type="success" effect="light">当前最新</el-tag>
            <span v-else class="text-muted" style="font-size: 12px">历史版本</span>
          </template>
        </el-table-column>
        <el-table-column label="操作" width="100" align="right">
          <template #default="{ row }">
            <el-tooltip v-if="row.isLatest" content="当前最新版本不可删除，请先发布新版本" placement="top">
              <span>
                <el-button size="small" text type="danger" :icon="Delete" disabled>删除</el-button>
              </span>
            </el-tooltip>
            <el-button
              v-else
              size="small"
              text
              type="danger"
              :icon="Delete"
              :loading="busyFile === row.fileName"
              @click="remove(row)"
            >
              删除
            </el-button>
          </template>
        </el-table-column>
      </el-table>

      <div v-else-if="!loading" class="empty-hint">
        还没有 Release APK。发布新版本后，安装包会出现在这里。
      </div>

      <div class="card-body release-note">
        <span>当前最新版本由 app-update/latest.json 决定。</span>
        <span>删除历史版本不会影响 App 内更新，但会释放对应安装包占用的磁盘空间。</span>
      </div>
    </div>
  </div>
</template>

<style scoped>
.release-version {
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.release-version .ver {
  font-size: 13.5px;
  font-weight: 600;
  color: var(--ink-1);
}

.release-version .code {
  font-size: 10.5px;
  color: var(--ink-4);
}

.release-file {
  font-size: 12px;
  color: var(--ink-2);
  word-break: break-all;
}

.release-note {
  display: flex;
  flex-direction: column;
  gap: 3px;
  padding-top: 0;
  font-size: 11.5px;
  color: var(--ink-4);
}

.empty-hint {
  padding: 42px 20px;
  text-align: center;
  font-size: 12.5px;
  color: var(--ink-4);
}
</style>
