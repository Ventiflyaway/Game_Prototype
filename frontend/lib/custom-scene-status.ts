/** A selected file and an edited prompt are a draft, not server acknowledgements. */
export function customSceneStatus({
  connected, busy, prompt, hasImage,
}: {connected:boolean; busy:boolean; prompt:string; hasImage:boolean}) {
  const reason = !connected ? '先点击 Connect 连接后端。'
    : busy ? '正在上传并启动，请稍候。'
    : !prompt.trim() ? '请填写自定义提示词（Base / Prose）。'
    : !hasImage ? '请选择一张 PNG/JPG 初始图片。'
    : null;
  return {canStart:reason===null, reason};
}
