"use client";
// Local recording replaces Reactor's server clip API.
import {useEffect, useRef, useState} from 'react';
import {useLocalCanvas} from '@/lib/local-model';
export function SnapClip({durationSeconds=10}:{durationSeconds?:number}){
 const model=useLocalCanvas();
 const [url,setUrl]=useState(''),[busy,setBusy]=useState(false),[error,setError]=useState('');
 const recorder=useRef<MediaRecorder|null>(null), timer=useRef<ReturnType<typeof setTimeout>|null>(null);
 const stream=useRef<MediaStream|null>(null), extension=useRef('webm'), alive=useRef(true);
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;if(timer.current)clearTimeout(timer.current);if(recorder.current?.state==='recording')recorder.current.stop();stream.current?.getTracks().forEach(t=>t.stop());};},[]);
 useEffect(()=>()=>{if(url)URL.revokeObjectURL(url);},[url]);
 useEffect(()=>{if(!model.running&&recorder.current?.state==='recording')recorder.current.stop();},[model.running]);
 function record(){
  setError('');
  try{
   if(!model.canvas||!model.metadata)throw Error('Wait for live model frames before recording.');
   if(typeof MediaRecorder==='undefined'||!model.canvas.captureStream)throw Error('Browser recording is unsupported.');
   const mime=['video/webm;codecs=vp9','video/webm;codecs=vp8','video/mp4'].find(t=>MediaRecorder.isTypeSupported(t));
   if(!mime)throw Error('No recording codec available.');
   extension.current=mime.includes('mp4')?'mp4':'webm';
   stream.current=model.canvas.captureStream(16);const rec=new MediaRecorder(stream.current,{mimeType:mime});recorder.current=rec;
   const chunks:Blob[]=[];rec.ondataavailable=e=>{if(e.data.size)chunks.push(e.data);};
   rec.onstop=()=>{if(timer.current)clearTimeout(timer.current);timer.current=null;stream.current?.getTracks().forEach(t=>t.stop());if(!alive.current)return;setBusy(false);if(chunks.length)setUrl(URL.createObjectURL(new Blob(chunks,{type:mime})));};
   rec.onerror=()=>{setError('Recording failed.');setBusy(false);stream.current?.getTracks().forEach(t=>t.stop());};
   rec.start(500);setBusy(true);timer.current=setTimeout(()=>{if(rec.state==='recording')rec.stop();},durationSeconds*1000);
  }catch(e){setError(String(e));}
 }
 return <section className="rounded-xl border border-white/10 bg-white/[0.02] p-4 text-sm text-white/70"><h2 className="font-medium text-white">Capture</h2><p className="my-2">Record the next {durationSeconds} seconds of displayed video locally.</p><button className="rounded border border-white/20 px-3 py-2 disabled:opacity-30" disabled={!model.metadata||busy} onClick={record}>{busy?'Recording…':'Record clip'}</button>{url&&<div className="mt-3 space-y-3"><video className="w-full" src={url} controls/><a className="inline-block underline" href={url} download={'lingbot-local.'+extension.current}>Download {extension.current.toUpperCase()}</a></div>}{error&&<p role="alert" className="mt-2 text-red-400">{error}</p>}</section>;
}
