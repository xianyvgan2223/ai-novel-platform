<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { ElMessage } from 'element-plus';
import {
  MODEL_OPTIONS, REASONING_OPTIONS, biliSummarySettings, saveBiliSummarySettings,
} from '@/views/bili/biliSettings';

const props = defineProps<{ modelValue: boolean }>();
const emit = defineEmits<{ (event: 'update:modelValue', value: boolean): void }>();

const visible = computed({
  get: () => props.modelValue,
  set: (value: boolean) => emit('update:modelValue', value),
});

const form = ref({ ...biliSummarySettings });
const saving = ref(false);

watch(
  () => props.modelValue,
  (open) => {
    if (open) form.value = { ...biliSummarySettings };
  },
);

async function save(): Promise<void> {
  if (saving.value) return;
  saving.value = true;
  try {
    const next = {
      ...form.value,
      temperature: Math.min(2, Math.max(0, Number(form.value.temperature) || 0)),
      maxTokens: Math.min(32768, Math.max(256, Number(form.value.maxTokens) || 4096)),
      systemPrompt: form.value.systemPrompt.trim(),
    };
    Object.assign(biliSummarySettings, next);
    await saveBiliSummarySettings();
    ElMessage.success('B站 AI 总结设置已保存');
    visible.value = false;
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    saving.value = false;
  }
}
</script>

<template>
  <el-drawer v-model="visible" title="B站 AI 总结设置" size="420px" append-to-body>
    <el-form label-position="top" class="settings-form">
      <el-form-item label="模型">
        <el-select v-model="form.model" filterable allow-create class="full">
          <el-option v-for="item in MODEL_OPTIONS" :key="item.id" :label="item.label" :value="item.id" />
        </el-select>
        <div class="hint">deepseek-pro 推理更强，适合长文稿总结。</div>
      </el-form-item>

      <el-form-item :label="`温度：${Number(form.temperature).toFixed(1)}`">
        <el-slider v-model="form.temperature" :min="0" :max="1.5" :step="0.1" />
        <div class="hint">总结建议 0.2~0.5，越低越贴近原文。</div>
      </el-form-item>

      <el-form-item label="最大输出 tokens">
        <el-input-number v-model="form.maxTokens" :min="512" :max="32768" :step="512" controls-position="right" class="full" />
      </el-form-item>

      <el-form-item label="深度思考">
        <el-switch v-model="form.enableThinking" />
        <div class="hint">关闭后直接输出，耗时更短；开启后长文稿分析更稳。</div>
      </el-form-item>

      <el-form-item label="思考深度">
        <el-select v-model="form.reasoningEffort" class="full" :disabled="!form.enableThinking">
          <el-option v-for="item in REASONING_OPTIONS" :key="item.value" :label="item.label" :value="item.value" />
        </el-select>
        <div class="hint">none 不思考、low 浅、high 标准、max 最深。</div>
      </el-form-item>

      <el-form-item label="补充系统提示词">
        <el-input
          v-model="form.systemPrompt"
          type="textarea"
          :rows="5"
          resize="vertical"
          placeholder="留空使用内置总结规则；填写后追加在内置规则后面"
        />
        <div class="hint">例如：总结时优先保留可执行步骤和数字。</div>
      </el-form-item>
    </el-form>

    <template #footer>
      <el-button @click="visible = false">取消</el-button>
      <el-button type="primary" :loading="saving" @click="save">保存</el-button>
    </template>
  </el-drawer>
</template>

<style scoped>
.full { width: 100%; }
.hint { margin-top: 4px; font-size: 11.5px; line-height: 1.6; color: var(--ink-4); }
</style>