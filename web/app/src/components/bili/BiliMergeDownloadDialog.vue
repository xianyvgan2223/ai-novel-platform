<!-- 合并下载 AI 总结：先调整顺序（时间正序/倒序或拖动），再合成一个 txt -->
<script setup lang="ts">
import { ref, watch } from 'vue';
import { Rank } from '@element-plus/icons-vue';
import { formatTime } from '@/api';
import type { BiliTranscriptSummary } from '@/api';

const props = defineProps<{
  modelValue: boolean;
  items: BiliTranscriptSummary[];
}>();

const emit = defineEmits<{
  'update:modelValue': [boolean];
  confirm: [BiliTranscriptSummary[]];
}>();

const order = ref<BiliTranscriptSummary[]>([]);
const dragIndex = ref(-1);
const overIndex = ref(-1);

watch(
  () => props.modelValue,
  (open) => {
    if (!open) return;
    order.value = [...props.items];
    dragIndex.value = -1;
    overIndex.value = -1;
  },
);

function close(): void {
  emit('update:modelValue', false);
}

function sortAsc(): void {
  order.value = [...order.value].sort((a, b) => a.createdAt - b.createdAt);
  dragIndex.value = -1;
  overIndex.value = -1;
}

function sortDesc(): void {
  order.value = [...order.value].sort((a, b) => b.createdAt - a.createdAt);
  dragIndex.value = -1;
  overIndex.value = -1;
}

function onDragStart(index: number, event: DragEvent): void {
  dragIndex.value = index;
  if (event.dataTransfer) {
    event.dataTransfer.effectAllowed = 'move';
    event.dataTransfer.setData('text/plain', String(index));
  }
}

function onDragOver(index: number, event: DragEvent): void {
  event.preventDefault();
  if (event.dataTransfer) event.dataTransfer.dropEffect = 'move';
  overIndex.value = index;
}

function onDrop(index: number): void {
  const from = dragIndex.value;
  dragIndex.value = -1;
  overIndex.value = -1;
  if (from < 0 || from === index) return;
  const list = [...order.value];
  const [moved] = list.splice(from, 1);
  list.splice(index, 0, moved);
  order.value = list;
}

function confirm(): void {
  if (!order.value.length) return;
  emit('confirm', [...order.value]);
  close();
}
</script>

<template>
  <el-dialog
    :model-value="modelValue"
    title="合并下载 AI 总结"
    width="620px"
    @update:model-value="(value) => emit('update:modelValue', Boolean(value))"
  >
    <div class="merge-tools">
      <span class="merge-hint">按下面的顺序拼接；可以拖动左侧手柄调整，或按时间快速排序。</span>
      <div class="merge-sort">
        <el-button size="small" @click="sortAsc">时间正序</el-button>
        <el-button size="small" @click="sortDesc">时间倒序</el-button>
      </div>
    </div>

    <div class="merge-list">
      <div
        v-for="(item, index) in order"
        :key="item.id"
        class="merge-row"
        :class="{ dragging: dragIndex === index, 'drop-on': overIndex === index }"
        draggable="true"
        @dragstart="onDragStart(index, $event)"
        @dragover="onDragOver(index, $event)"
        @drop="onDrop(index)"
        @dragend="dragIndex = -1; overIndex = -1"
      >
        <span class="merge-index">{{ index + 1 }}</span>
        <span class="merge-handle" title="拖动调整顺序"><el-icon><Rank /></el-icon></span>
        <div class="merge-body">
          <div class="merge-title" :title="item.title">{{ item.title || '未命名 AI 总结' }}</div>
          <div class="merge-meta">{{ item.chars }} 字 · {{ formatTime(item.createdAt) }}</div>
        </div>
      </div>
    </div>

    <template #footer>
      <span class="merge-count">共 {{ order.length }} 篇</span>
      <el-button @click="close">取消</el-button>
      <el-button type="primary" @click="confirm">下载合并 txt</el-button>
    </template>
  </el-dialog>
</template>

<style scoped>
.merge-tools {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 10px;
}

.merge-hint {
  font-size: 11.5px;
  line-height: 1.6;
  color: var(--ink-4);
}

.merge-sort {
  display: flex;
  gap: 6px;
  flex: 0 0 auto;
}

.merge-list {
  display: flex;
  flex-direction: column;
  gap: 6px;
  max-height: 340px;
  overflow-y: auto;
}

.merge-row {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 7px 10px;
  border: 1px solid var(--line);
  border-radius: 8px;
  background: var(--bg-card);
  cursor: default;
}

.merge-row.dragging { opacity: 0.45; }

.merge-row.drop-on {
  border-color: var(--brand);
  background: var(--brand-soft);
}

.merge-index {
  flex: 0 0 auto;
  width: 18px;
  font-size: 11px;
  color: var(--ink-4);
  text-align: right;
  font-variant-numeric: tabular-nums;
}

.merge-handle {
  flex: 0 0 auto;
  display: flex;
  color: var(--ink-4);
  cursor: grab;
}

.merge-handle:active { cursor: grabbing; }

.merge-body {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.merge-title {
  font-size: 12.5px;
  color: var(--ink-1);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.merge-meta {
  font-size: 10.5px;
  color: var(--ink-4);
}

.merge-count {
  margin-right: auto;
  font-size: 11px;
  color: var(--ink-4);
}
</style>
