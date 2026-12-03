'use strict';
const $ = id => document.getElementById(id);
const canvas = $('world'), ctx = canvas.getContext('2d', {alpha: false});
const allowed = new Set(['KeyW','KeyA','KeyS','KeyD','KeyQ','KeyE','ArrowUp','ArrowDown','ArrowLeft','ArrowRight','ShiftLeft','ShiftRight']);
const held = new Set(), packets = [], frames = [];
const virtualHeld = new Set();
let controlsArmed = false, imageId = null, uploading = false, uploadSequence = 0;
let ws, session = 0, running = false, decoding = false, lastBitmap = null;
let dx = 0, dy = 0, seq = 0, pointer = null, dropped = 0, painted = 0;
let targetFps = 16, nextDue = 0, prefilled = false, fpsWindow = performance.now();
let retryTimer, reconnectDelay = 1000;
const textDecoder = new TextDecoder();
const keysNow = () => [...new Set([...held,...virtualHeld])];
const keyNames = keys => keys.length ? keys.map(k=>k.replace('Key','').replace('Arrow','')).join(' + ') : '—';
function armControls() { controlsArmed=true; if(document.activeElement!==canvas) canvas.focus(); $('focus-state').textContent='WASD 已启用 · 按住移动'; $('capture-controls').classList.add('armed'); }
function disarmControls() { controlsArmed=false; release(); $('focus-state').textContent='输入文字时暂停控制，点击画面恢复'; $('capture-controls').classList.remove('armed'); }
function formRequest(type) { return {type,scene:$('scene').value,prompt:$('prompt').value,...(imageId?{image_id:imageId}:{})}; }
function status(message, error = false) { $('status').textContent = message; $('status').classList.toggle('error', error); }
function overlay(title, message) { $('overlay').classList.remove('hidden'); $('phase-title').textContent = title; $('phase-message').textContent = message; }
function send(message) { if (ws?.readyState === WebSocket.OPEN && ws.bufferedAmount < 65536) ws.send(JSON.stringify(message)); }
function clearFrames() {
  while (frames.length) frames.shift().bitmap.close();
  packets.length = 0;
  if (lastBitmap) lastBitmap.close();
  lastBitmap = null; nextDue = 0; prefilled = false; painted = 0; fpsWindow = performance.now();
  targetFps = 16; ctx.fillStyle = '#111923'; ctx.fillRect(0, 0, canvas.width, canvas.height);
  $('buffer').textContent = '0'; $('playback').textContent = '—';
  $('generation').textContent = $('memory').textContent = '—';
  $('latency').textContent = 'Waiting for a chunk'; $('peak').textContent = 'PyTorch live tensors';
  $('chunk').textContent = 'WAITING FOR FRAMES'; $('applied').textContent = 'No camera input applied';
  canvas.removeAttribute('data-frame-id'); canvas.removeAttribute('data-session');
}
function input() {
  $('local-input').textContent = keyNames(keysNow());
  if (running && session) send({type:'input', session, keys:keysNow(), dx:Math.max(-1200,Math.min(1200,dx)), dy:Math.max(-1200,Math.min(1200,dy)), seq:++seq});
  dx = dy = 0;
}
function release() { held.clear(); virtualHeld.clear(); dx = dy = 0; pointer = null; input(); updateKeys(); }
function updateKeys() {
  for (const element of document.querySelectorAll('kbd')) {
    const key = element.textContent;
    const code = ({'←':'ArrowLeft','→':'ArrowRight','↑':'ArrowUp','↓':'ArrowDown'})[key] || `Key${key}`;
    const keys = new Set(keysNow());
    element.classList.toggle('held', keys.has(code) || (key === 'Shift' && (keys.has('ShiftLeft') || keys.has('ShiftRight'))));
  }
}
function prepare() { release(); session = 0; clearFrames(); dropped = 0; running = true; overlay('Starting your world…','Loading and warming real inference. This can take about two minutes on the first Start.'); }
$('start').onclick = () => { if(uploading) return; prepare(); send(formRequest('start')); armControls(); };
$('reset').onclick = () => { if(uploading) return; prepare(); send(formRequest('reset')); armControls(); };
$('stop').onclick = () => { release(); running = false; session = 0; send({type:'stop'}); clearFrames(); overlay('World stopped.','The model stays loaded for the next session.'); };
const codeFor = event => allowed.has(event.code) ? event.code : ({w:'KeyW',a:'KeyA',s:'KeyS',d:'KeyD',q:'KeyQ',e:'KeyE',arrowup:'ArrowUp',arrowdown:'ArrowDown',arrowleft:'ArrowLeft',arrowright:'ArrowRight'})[event.key?.toLowerCase()];
document.addEventListener('keydown', event => {
  const code = codeFor(event);
  if (!running || !controlsArmed || event.ctrlKey || event.altKey || event.metaKey || /INPUT|TEXTAREA|SELECT/.test(event.target.tagName) || event.target.isContentEditable || !code) return;
  event.preventDefault(); held.add(code); input(); updateKeys();
}, true);
document.addEventListener('keyup', event => { if (held.delete(codeFor(event))) { event.preventDefault(); input(); updateKeys(); } }, true);
document.addEventListener('focusin', event => { if(/INPUT|TEXTAREA|SELECT/.test(event.target.tagName) || event.target.isContentEditable) disarmControls(); });
window.addEventListener('blur', disarmControls);
document.addEventListener('visibilitychange', () => { if (document.hidden) release(); });
canvas.addEventListener('focus', armControls);
$('capture-controls').onclick = armControls;
canvas.addEventListener('pointerdown', event => { armControls(); canvas.setPointerCapture(event.pointerId); pointer = [event.clientX, event.clientY]; });
canvas.addEventListener('pointermove', event => { if (pointer) { dx += event.clientX-pointer[0]; dy += event.clientY-pointer[1]; pointer = [event.clientX,event.clientY]; } });
canvas.addEventListener('pointerup', () => { pointer = null; input(); });
canvas.addEventListener('pointercancel', () => { pointer = null; input(); });
setInterval(input, 50);
for(const button of document.querySelectorAll('[data-control]')) {
  button.addEventListener('pointerdown', event => { event.preventDefault(); if(!running) { status('先点击 Start 开始世界'); return; } armControls(); button.setPointerCapture(event.pointerId); virtualHeld.add(button.dataset.control); button.classList.add('held'); input(); updateKeys(); });
  const up = () => { virtualHeld.delete(button.dataset.control); button.classList.remove('held'); input(); updateKeys(); };
  button.addEventListener('pointerup',up); button.addEventListener('pointercancel',up); button.addEventListener('lostpointercapture',up);
}
function usePreset() { imageId=null; uploadSequence++; uploading=false; $('start').disabled=ws?.readyState!==WebSocket.OPEN; $('reset').disabled=!running; $('seed-upload').value=''; $('seed-preview').src=`/api/scenes/${$('scene').value}/image`; $('seed-info').textContent=$('scene').value==='starry'?'星空金叶湖 · AI 制作的初始参考图':'预设初始图片 · 下一次 Start / Reset 使用'; $('clear-upload').disabled=true; }
$('scene').onchange=usePreset; $('clear-upload').onclick=usePreset;
$('seed-upload').onchange = async () => {
  const file=$('seed-upload').files[0]; if(!file) return;
  if(file.size>8*1024*1024) { status('图片超过 8 MiB，请选择较小的 PNG/JPG',true); $('seed-upload').value=''; return; }
  const requestId=++uploadSequence; uploading=true; $('start').disabled=$('reset').disabled=true; $('seed-info').textContent='正在上传并处理图片…';
  try {
    const response=await fetch('/api/images',{method:'POST',headers:{'Content-Type':file.type||'application/octet-stream'},body:file});
    const data=await response.json(); if(!response.ok) throw new Error(data.detail||'Upload failed');
    if(requestId!==uploadSequence) return;
    imageId=data.image_id; $('seed-preview').src=data.url; $('seed-info').textContent=`已上传 ${data.original_size.join('×')} → ${data.seed_size.join('×')} · 点击 Start / Reset 应用`; $('clear-upload').disabled=false; status('图片已就绪；预览是实际输入的裁切结果。');
  } catch(error) { if(requestId===uploadSequence) { $('seed-info').textContent='上传失败，当前初始图保持不变'; status(error.message,true); } }
  finally { if(requestId===uploadSequence) { uploading=false; $('start').disabled=ws?.readyState!==WebSocket.OPEN; $('reset').disabled=!running; } }
};

async function decodePackets() {
  if (decoding) return;
  decoding = true;
  try {
    while (packets.length) {
      const packet = packets.shift();
      const metadata = packet.metadata;
      if (metadata.session !== session || !running) continue;
      const bitmap = await createImageBitmap(new Blob([packet.jpeg], {type:'image/jpeg'}));
      if (metadata.session !== session || !running) { bitmap.close(); continue; }
      if (frames.length >= 32) { frames.shift().bitmap.close(); dropped++; }
      frames.push({bitmap, metadata});
    }
  } catch (error) { status(`Frame decode error: ${error.message}`, true); }
  finally { decoding = false; }
}
function present(now) {
  if (!prefilled && frames.length >= 4) {
    targetFps = Math.min(16,Math.max(.5,frames[0].metadata.generation_fps || 16));
    prefilled = true; nextDue = now;
  }
  if (prefilled && frames.length && now >= nextDue) {
    const {bitmap, metadata:m} = frames.shift();
    if (lastBitmap) lastBitmap.close();
    lastBitmap = bitmap;
    if (canvas.width !== bitmap.width || canvas.height !== bitmap.height) { canvas.width = bitmap.width; canvas.height = bitmap.height; }
    ctx.drawImage(bitmap, 0, 0); painted++;
    if (m.generation_fps > 0) targetFps = .85 * targetFps + .15 * Math.min(16,Math.max(.5,m.generation_fps));
    const period = 1000 / targetFps;
    nextDue += period;
    if (now-nextDue > 2*period) nextDue = now+period;
    $('overlay').classList.add('hidden');
    $('generation').textContent = m.generation_fps?.toFixed(1) ?? '—';
    $('latency').textContent = m.chunk_ms ? `${Math.round(m.chunk_ms)} ms / chunk` : 'First chunk';
    $('memory').textContent = m.gpu_allocated_gib.toFixed(1);
    $('peak').textContent = `Peak ${m.gpu_peak_allocated_gib.toFixed(1)} · reserved ${m.gpu_reserved_gib.toFixed(1)}`;
    $('resolution').textContent = `${bitmap.width} × ${bitmap.height} stream · ${m.model_width} × ${m.model_height} model`;
    $('chunk').textContent = `CHUNK ${m.chunk} · FRAME ${m.index} · ROLLOUT ${m.rollout}`;
    const applied = [...new Set([...(m.applied?.held || []),...(m.applied?.latched_taps || []),...Object.keys(m.applied?.carried || {})])];
    const mouseLook = m.applied?.slots?.some(slot=>slot.yaw || slot.pitch);
    $('applied').textContent = applied.length ? `Applied: ${applied.map(k=>k.replace('Key','').replace('Arrow','')).join(' + ')}` : mouseLook ? 'Applied: camera rotation' : 'Camera holding position';
    canvas.dataset.frameId = String(m.frame_id);
    canvas.dataset.session = String(m.session);
  }
  if (now-fpsWindow >= 1000) { $('playback').textContent = running ? (painted*1000/(now-fpsWindow)).toFixed(1) : '—'; painted=0; fpsWindow=now; }
  $('buffer').textContent = String(frames.length);
  $('drops').textContent = `${dropped} client drops`;
  requestAnimationFrame(present);
}
function connect() {
  clearTimeout(retryTimer);
  ws = new WebSocket(`${location.protocol === 'https:' ? 'wss:' : 'ws:'}//${location.host}/ws`);
  ws.binaryType = 'arraybuffer';
  ws.onopen = () => { reconnectDelay=1000; $('connection').textContent='Connected · localhost'; $('led').className='online'; $('start').disabled=false; status('Connected. Start a world to load real inference.'); if (!running) overlay('Your next world starts here.','Choose a scene and start the model.'); };
  ws.onmessage = event => {
    if (typeof event.data !== 'string') {
      try {
        const size = new DataView(event.data).getUint32(0);
        if (size > 65536 || size+4 >= event.data.byteLength) throw new Error('Invalid frame envelope');
        const metadata = JSON.parse(textDecoder.decode(new Uint8Array(event.data,4,size)));
        send({type:'ack', session:metadata.session, frame_id:metadata.frame_id});
        if (!running || !session || metadata.session !== session) return;
        if (packets.length >= 4) { packets.shift(); dropped++; }
        packets.push({metadata, jpeg:event.data.slice(4+size)}); decodePackets();
      } catch (error) { status(error.message,true); }
      return;
    }
    const message = JSON.parse(event.data);
    if (message.type === 'session') { session=message.session; $('reset').disabled=false; $('stop').disabled=false; }
    if (message.type === 'warning') status(message.message,true);
    if (message.type !== 'status') return;
    if(message.owns_session===false && running && session>0 && message.session>=session) { release(); running=false; session=0; clearFrames(); overlay('当前页面未控制世界','在当前页面点击 Start 即可重新获取控制。'); $('reset').disabled=$('stop').disabled=true; status('当前页面未控制世界；点击 Start 接管'); return; }
    $('server-input').textContent=keyNames(message.received_keys||[]);
    if(message.active_prompt) $('active-prompt').textContent=message.active_prompt;
    if (message.phase === 'idle' && !running) { $('reset').disabled=true; $('stop').disabled=true; status(`${message.message} · model loads: ${message.model_loads}`); }
    if (message.session !== session || !running) return;
    status(`${message.message} · model loads: ${message.model_loads} · server queue: ${message.server_buffer} · in flight: ${message.network_inflight}/4 · transport drops: ${message.transport_dropped}`,
           message.phase === 'error');
    if (message.phase === 'warming') overlay('Warming your world…',`Warm-up ${message.warm_progress || 0}/${message.warm_chunks || 6} chunks. Keyboard input is already connected.`);
    if (message.phase === 'loading') overlay('Loading LingBot-World…','Weights load once in this process. T5 stays on the CPU.');
    if (message.phase === 'error') { release(); running=false; clearFrames(); overlay('Inference stopped.',message.message); }
  };
  ws.onerror = () => status('WebSocket connection error. Check the SSH tunnel and server.', true);
  ws.onclose = event => {
    release(); running=false; session=0; clearFrames(); $('led').className='error'; $('connection').textContent='Disconnected';
    $('start').disabled=$('reset').disabled=$('stop').disabled=true;
    const busy = event.code === 4409;
    overlay('Connection closed.', busy ? 'One GPU serves one browser. Close the other connected demo tab.' : 'Check that the server and SSH tunnel are running.');
    status(busy ? 'GPU session is owned by another browser.' : 'Disconnected; reconnecting…',true);
    retryTimer=setTimeout(connect,reconnectDelay); reconnectDelay=Math.min(10000,reconnectDelay*1.5);
  };
}
window.addEventListener('beforeunload', () => { clearTimeout(retryTimer); ws?.close(); });
clearFrames(); requestAnimationFrame(present); connect();
