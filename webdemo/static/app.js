'use strict';
const $ = id => document.getElementById(id);
const canvas = $('world'), ctx = canvas.getContext('2d', {alpha: false});
const allowed = new Set(['KeyW','KeyA','KeyS','KeyD','KeyQ','KeyE','ArrowUp','ArrowDown','ArrowLeft','ArrowRight','ShiftLeft','ShiftRight']);
const held = new Set(), packets = [], frames = [];
let ws, session = 0, running = false, decoding = false, lastBitmap = null;
let dx = 0, dy = 0, seq = 0, pointer = null, dropped = 0, painted = 0;
let targetFps = 16, nextDue = 0, prefilled = false, fpsWindow = performance.now();
let retryTimer, reconnectDelay = 1000;
const textDecoder = new TextDecoder();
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
  if (running && session) send({type:'input', session, keys:[...held], dx:Math.max(-1200,Math.min(1200,dx)), dy:Math.max(-1200,Math.min(1200,dy)), seq:++seq});
  dx = dy = 0;
}
function release() { held.clear(); dx = dy = 0; pointer = null; input(); updateKeys(); }
function updateKeys() {
  for (const element of document.querySelectorAll('kbd')) {
    const key = element.textContent;
    const code = ({'←':'ArrowLeft','→':'ArrowRight','↑':'ArrowUp','↓':'ArrowDown'})[key] || `Key${key}`;
    element.classList.toggle('held', held.has(code) || (key === 'Shift' && (held.has('ShiftLeft') || held.has('ShiftRight'))));
  }
}
function prepare() { release(); session = 0; clearFrames(); dropped = 0; running = true; overlay('Starting your world…','Loading and warming real inference. This can take about two minutes on the first Start.'); }
$('start').onclick = () => { prepare(); send({type:'start', scene:$('scene').value, prompt:$('prompt').value}); canvas.focus(); };
$('reset').onclick = () => { prepare(); send({type:'reset'}); canvas.focus(); };
$('stop').onclick = () => { release(); running = false; session = 0; send({type:'stop'}); clearFrames(); overlay('World stopped.','The model stays loaded for the next session.'); };
document.addEventListener('keydown', event => {
  if (!running || /INPUT|TEXTAREA|SELECT/.test(event.target.tagName) || event.target.isContentEditable || !allowed.has(event.code)) return;
  event.preventDefault(); held.add(event.code); input(); updateKeys();
});
document.addEventListener('keyup', event => { if (held.delete(event.code)) { event.preventDefault(); input(); updateKeys(); } });
window.addEventListener('blur', release);
document.addEventListener('visibilitychange', () => { if (document.hidden) release(); });
canvas.addEventListener('pointerdown', event => { canvas.focus(); canvas.setPointerCapture(event.pointerId); pointer = [event.clientX, event.clientY]; });
canvas.addEventListener('pointermove', event => { if (pointer) { dx += event.clientX-pointer[0]; dy += event.clientY-pointer[1]; pointer = [event.clientX,event.clientY]; } });
canvas.addEventListener('pointerup', () => { pointer = null; input(); });
canvas.addEventListener('pointercancel', () => { pointer = null; input(); });
setInterval(input, 50);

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
    const applied = [...new Set([...(m.applied?.held || []),...Object.keys(m.applied?.carried || {})])];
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
