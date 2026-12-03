"use client";
// Local transport adapter for the Apache-2.0 Reactor reference controller.
// No Reactor SDK, cloud session, API key, telemetry or paid endpoint is used.
import React, {createContext, useContext, useEffect, useRef, useState} from 'react';

export type FileRef = {image_id: string; width: number; height: number; preview_url:string};
export type LingbotWorld2Message =
 | {type:'state'; has_prompt:boolean; has_image:boolean; running:boolean; started:boolean; paused:boolean; camera_pose_active:boolean}
 | {type:'conditions_ready'; has_prompt:boolean; has_image:boolean}
 | {type:'generation_started'; chunk_num:number}
 | {type:'chunk_complete'; chunk_index:number; active_action:string}
 | {type:'generation_complete'}
 | {type:'command_error'; command:string; reason:string};
type Message = LingbotWorld2Message;
type Meta = {session:number; frame_id:number; chunk:number; index:number; rollout:number; generation_fps?:number; chunk_ms?:number; gpu_allocated_gib?:number; model_width:number; model_height:number; applied?:{held?:string[]; api_pose?:number[]}};
type Packet = {metadata:Meta; jpeg:ArrayBuffer};
type ErrorInfo = {code:string; message:string};
type Reply = Record<string, unknown> & {width?:number; height?:number};

class LocalModel {
  ws:WebSocket|null=null;
  status:'disconnected'|'connecting'|'waiting'|'ready'='disconnected';
  lastError:ErrorInfo|null=null;
  session=0; running=false; paused=false; hasImage=false; hasPrompt=false;
  metadata:Meta|null=null; detail='Connect to your AutoDL backend';
  playbackFps=0; drops=0; networkDrops=0; appliedPrompt='';
  canvas:HTMLCanvasElement|null=null;
  listeners=new Set<()=>void>(); messages=new Set<(m:Message)=>void>();
  pending=new Map<number,{resolve:(v:Reply|undefined)=>void; timer:ReturnType<typeof setTimeout>}>();
  requestId=0; heartbeat:ReturnType<typeof setInterval>|null=null;
  packets:Packet[]=[]; frames:{bitmap:ImageBitmap; metadata:Meta}[]=[];
  decoding=false; epoch=0; raf=0; lastDue=0; fpsAt=0; painted=0; chunk=-1;
  notify=()=>{for(const f of this.listeners)f();};
  emit=(m:Message)=>{for(const f of this.messages)f(m);};
  send=(m:unknown)=>{if(this.ws?.readyState===WebSocket.OPEN)this.ws.send(JSON.stringify(m));};
  fail=(command:string,reason:string)=>{this.lastError={code:'LOCAL_COMMAND_ERROR',message:reason};this.emit({type:'command_error',command,reason});this.notify();};
  clearFrames=()=>{this.epoch++;this.packets=[];for(const f of this.frames)f.bitmap.close();this.frames=[];this.metadata=null;this.chunk=-1;this.lastDue=0;if(this.canvas){const c=this.canvas.getContext('2d');c?.clearRect(0,0,this.canvas.width,this.canvas.height);}};
  condition=()=>this.emit({type:'conditions_ready',has_image:this.hasImage,has_prompt:this.hasPrompt});
  connect=async()=>{
    if(this.ws&&this.ws.readyState!==WebSocket.CLOSED)return;
    this.status='connecting';this.notify();
    const ws=new WebSocket(`${location.protocol==='https:'?'wss':'ws'}://${location.host}/ws`);this.ws=ws;ws.binaryType='arraybuffer';
    ws.onopen=()=>{this.status='ready';this.detail='Connected · self-hosted GPU';this.notify();this.heartbeat=setInterval(()=>{if(this.running)this.send({type:'heartbeat',session:this.session});},250);};
    ws.onmessage=(e)=>{
      if(typeof e.data!=='string'){
        try{const size=new DataView(e.data).getUint32(0);if(size>65536||size+4>=e.data.byteLength)throw Error('Invalid frame packet');
          const metadata=JSON.parse(new TextDecoder().decode(new Uint8Array(e.data,4,size))) as Meta;
          this.send({type:'ack',session:metadata.session,frame_id:metadata.frame_id});
          if(!this.running||metadata.session!==this.session)return;
          if(this.packets.length>=4){this.packets.shift();this.drops++;}
          this.packets.push({metadata,jpeg:e.data.slice(4+size)});void this.decode();
        }catch(err){this.fail('video',String(err));}return;
      }
      const m=JSON.parse(e.data);
      if(m.type==='reply'){
        const p=this.pending.get(m.request_id);if(!p)return;clearTimeout(p.timer);this.pending.delete(m.request_id);
        if(m.error){this.fail(m.command,m.error);p.resolve(undefined);}else p.resolve(m.result||{});return;
      }
      if(m.type==='session'){this.session=m.session;this.running=true;this.clearFrames();return;}
      if(m.type==='warning'){this.fail('server',m.message);return;}
      if(m.type!=='status')return;
      if(!this.running&&m.phase==='idle')this.detail=m.message;
      if(this.running&&m.owns_session===false&&m.session>=this.session){this.running=false;this.clearFrames();this.emit({type:'generation_complete'});this.detail='Another tab owns the world. Start here to take control.';}
      if(m.session===this.session){
        this.detail=m.message;this.networkDrops=m.transport_dropped||0;this.appliedPrompt=m.active_prompt||'';
        if(m.phase==='warming')this.detail+=` · ${m.warm_progress||0}/${m.warm_chunks||6} warm-up chunks`;
        if(m.phase==='error'){this.running=false;this.fail('inference',m.message);this.emit({type:'generation_complete'});}
        this.paused=!!m.paused;
      }
      this.emit({type:'state',has_image:this.hasImage,has_prompt:this.hasPrompt,running:this.running,started:this.running,paused:this.paused,camera_pose_active:!!m.camera_pose_active});this.notify();
    };
    ws.onerror=()=>{this.detail='Cannot reach backend. Check SSH forwarding on port 8765.';this.notify();};
    ws.onclose=()=>{if(this.ws!==ws)return;this.ws=null;this.status='disconnected';this.running=false;this.hasImage=this.hasPrompt=false;this.session=0;this.clearFrames();if(this.heartbeat)clearInterval(this.heartbeat);this.heartbeat=null;for(const p of this.pending.values()){clearTimeout(p.timer);p.resolve(undefined);}this.pending.clear();this.detail='Disconnected · reconnect to start a new session';this.notify();};
  };
  disconnect=()=>{this.send({type:'stop'});this.ws?.close();};
  sendCommand=async(command:string,payload:Record<string,unknown>={}):Promise<Reply|undefined>=>{
    if(this.ws?.readyState!==WebSocket.OPEN){this.fail(command,'Connect to the local backend first');return;}
    const request_id=++this.requestId;
    const result=await new Promise<Reply|undefined>(resolve=>{const timer=setTimeout(()=>{this.pending.delete(request_id);this.fail(command,'Command timed out');resolve(undefined);},15000);this.pending.set(request_id,{resolve,timer});this.send({type:'command',command,payload,request_id,session:this.session});});
    if(!result)return;
    if(command==='set_image'){this.hasImage=true;this.condition();}
    if(command==='set_prompt'){this.hasPrompt=true;this.condition();}
    if(command==='start'){this.running=true;this.paused=false;this.emit({type:'generation_started',chunk_num:22});}
    if(command==='reset'){this.running=false;this.paused=false;this.clearFrames();this.emit({type:'generation_complete'});this.condition();}
    if(command==='pause'||command==='resume')this.paused=command==='pause';
    this.notify();return result;
  };
  uploadFile=async(file:File):Promise<FileRef>=>{
    const r=await fetch('/api/images',{method:'POST',headers:{'Content-Type':file.type||'application/octet-stream'},body:file});const data=await r.json();if(!r.ok)throw Error(data.detail||'Image upload failed');return{image_id:data.image_id,width:data.seed_size[0],height:data.seed_size[1],preview_url:data.url};
  };
  decode=async()=>{if(this.decoding)return;this.decoding=true;try{while(this.packets.length){const p=this.packets.shift()!;const epoch=this.epoch;const bitmap=await createImageBitmap(new Blob([p.jpeg],{type:'image/jpeg'}));if(epoch!==this.epoch||p.metadata.session!==this.session||!this.running){bitmap.close();continue;}if(this.frames.length>=32){this.frames.shift()!.bitmap.close();this.drops++;}this.frames.push({bitmap,metadata:p.metadata});}}catch(e){this.fail('decode',String(e));}finally{this.decoding=false;}};
  present=(now:number)=>{
    if(this.running&&this.frames.length&&(!this.lastDue||now>=this.lastDue)){
      const {bitmap,metadata:m}=this.frames.shift()!;
      if(this.canvas){const c=this.canvas; if(c.width!==bitmap.width||c.height!==bitmap.height){c.width=bitmap.width;c.height=bitmap.height;}c.getContext('2d',{alpha:false})?.drawImage(bitmap,0,0);c.dataset.frameId=String(m.frame_id);c.dataset.session=String(m.session);}
      bitmap.close();this.metadata=m;this.painted++;const fps=Math.max(.5,Math.min(16,m.generation_fps||7));this.lastDue=Math.max(this.lastDue+1000/fps,now-1000/fps);
      if(m.chunk!==this.chunk){this.chunk=m.chunk;this.emit({type:'chunk_complete',chunk_index:m.chunk%22,active_action:m.applied?.held?.join('+')||'still'});}
    }
    if(now-this.fpsAt>=1000){this.playbackFps=this.painted*1000/(now-this.fpsAt);this.painted=0;this.fpsAt=now;this.notify();}
    this.raf=requestAnimationFrame(this.present);
  };
}
const Context=createContext<LocalModel|null>(null);
function useModel(){const m=useContext(Context);if(!m)throw Error('Missing local model provider');const [,set]=useState(0);useEffect(()=>{const f=()=>set(x=>x+1);m.listeners.add(f);return()=>{m.listeners.delete(f);};},[m]);return m;}
export function LingbotWorld2Provider({children}:{children:React.ReactNode}){const ref=useRef<LocalModel|null>(null);if(!ref.current)ref.current=new LocalModel();const m=ref.current;useEffect(()=>{m.raf=requestAnimationFrame(m.present);const close=()=>m.disconnect();window.addEventListener('beforeunload',close);return()=>{cancelAnimationFrame(m.raf);window.removeEventListener('beforeunload',close);m.disconnect();};},[m]);return <Context.Provider value={m}>{children}</Context.Provider>;}
export function useLingbotWorld2(){const m=useModel();return {status:m.status,lastError:m.lastError,connect:m.connect,disconnect:m.disconnect,sendCommand:m.sendCommand,uploadFile:m.uploadFile,
 setImage:(p:{image:FileRef})=>m.sendCommand('set_image',p) as Promise<{width:number;height:number}|undefined>,
 setPrompt:(p:{prompt:string})=>m.sendCommand('set_prompt',p),
 start:()=>m.sendCommand('start'),reset:()=>m.sendCommand('reset'),pause:()=>m.sendCommand('pause'),resume:()=>m.sendCommand('resume'),
 setCameraPose:(p:{camera_pose:number[]})=>m.sendCommand('set_camera_pose',p),
 setMoveLongitudinal:(p:{move_longitudinal:string})=>m.sendCommand('set_move_longitudinal',p),setMoveLateral:(p:{move_lateral:string})=>m.sendCommand('set_move_lateral',p),
 setRotationSpeedDeg:(p:{rotation_speed_deg:number})=>m.sendCommand('set_rotation_speed_deg',p),setSeed:(p:{seed:number})=>m.sendCommand('set_seed',p),
 setAttnWindow:(p:{attn_window:string})=>m.sendCommand('set_attn_window',p),setKvCacheReset:(p:{mode:string})=>m.sendCommand('set_kv_cache_reset',p),triggerKvCacheReset:()=>m.sendCommand('trigger_kv_cache_reset')};}
export function useLingbotWorld2Message(callback:(m:Message)=>void){const m=useModel();const cb=useRef(callback);cb.current=callback;useEffect(()=>{const f=(v:Message)=>cb.current(v);m.messages.add(f);return()=>{m.messages.delete(f);};},[m]);}
export function LingbotWorld2MainVideoView({style}:{style?:React.CSSProperties;videoObjectFit?:string}){const m=useModel();return <div style={style}><canvas ref={c=>{m.canvas=c;}} width={832} height={464} aria-label="Live generated world" className="w-full h-full object-contain" tabIndex={0}/>{!m.metadata&&<div className="absolute inset-0 flex items-center justify-center px-8 text-center text-white/60 pointer-events-none">{m.detail}</div>}</div>;}
export function LocalMetrics(){const m=useModel();const f=m.metadata;return <div className="px-4 py-2 text-sm text-white/60 flex flex-wrap gap-x-5 gap-y-1" aria-live="polite"><span>{m.detail}</span><span>Playback {m.playbackFps.toFixed(1)} FPS</span><span>Model {f?.generation_fps?.toFixed(1)||'—'} FPS</span><span>GPU {f?.gpu_allocated_gib?.toFixed(1)||'—'} GiB</span><span>Rollout {f?.rollout??'—'} · frame {f?.frame_id??'—'}</span><span>Drops {m.drops+m.networkDrops}</span>{f&&<span>{m.canvas?.width}×{m.canvas?.height} stream · {f.model_width}×{f.model_height} model</span>}<span>Applied: {f?.applied?.held?.join(' + ')|| (f?.applied?.api_pose?.length?'camera pose':'still')}</span><details className="w-full"><summary>Actual model prompt</summary><p className="whitespace-pre-wrap">{m.appliedPrompt||'No active prompt'}</p></details></div>;}
export function useLocalCanvas(){return useModel();}
