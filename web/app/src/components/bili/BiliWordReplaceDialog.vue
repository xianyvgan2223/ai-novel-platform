<!-- 文字稿词替换：一次性替换全文所有匹配，交由父组件决定是否回写服务端 -->
<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { ElMessage } from 'element-plus';

const props = defineProps<{
  modelValue: boolean;
  text: string;
}>();

const emit = defineEmits<{
  'update:modelValue': [boolean];
  apply: [string];
}>();

const find = ref('');
const replace = ref('');
const caseSensitive = ref(false);

watch(
  () => props.modelValue,
  (open) => {
    if (!open) return;
    find.value = '';
    replace.value = '';
    caseSensitive.value = false;
  },
);

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function matcher(): RegExp {
  return new RegExp(escapeRegExp(find.value), caseSensitive.value ? 'g' : 'gi');
}

const matchCount = computed(() => {
  if (!find.value) return 0;
  return props.text.match(matcher())?.length ?? 0;
});

function close(): void {
  emit('update:modelValue', false);
}

function apply(): void {
  if (!find.value) {
    ElMessage.warning('请输入要替换的词');
    return;
  }
  if (!matchCount.value) {
    ElMessage.warning('文稿里没有找到这个词');
    return;
  }
  // 用函数式替换，避免替换词里的 $1 被当成正则引用
  const next = props.text.replace(matcher(), () => replace.value);
  emit('apply', next);
  close();
}
</script>

<template>
  <el-dialog
    :model-value="modelValue"
    title="替换文字稿中的词"
    width="520px"
    @update:model-value="(value) => emit('update:modelValue', Boolean(value))"
  >
    <div class="replace-form">
      <el-input v-model="find" placeholder="要替换的词，例如识别错的专有名词" clearable />
      <el-input v-model="replace" placeholder="替换为（留空表示删除这个词）" clearable />
      <div class="replace-meta">
        <el-checkbox v-model="caseSensitive">区分大小写</el-checkbox>
        <span>当前文稿匹配 {{ matchCount }} 处</span>
      </div>
      <p class="replace-hint">会一次性替换全文所有匹配项，并同步保存到这条文稿。</p>
    </div>
    <template #footer>
      <el-button @click="close">取消</el-button>
      <el-button type="primary" :disabled="!find || !matchCount" @click="apply">全部替换</el-button>
    </template>
  </el-dialog>
</template>

<style scoped>
.replace-form {
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.replace-meta {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  font-size: 11.5px;
  color: var(--ink-3);
}

.replace-hint {
  margin: 0;
  font-size: 11.5px;
  line-height: 1.7;
  color: var(--ink-4);
}
</style>
