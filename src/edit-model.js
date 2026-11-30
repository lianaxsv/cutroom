const norm=s=>String(s||'').toLowerCase().replace(/[’']/g,"'").replace(/[^a-z0-9']/g,'').trim();
const fillerWords=/^(?:u+m+|u+h+|e+r+m+|e+h+|h+m+|m+h+m+|like|basically|literally|actually)$/i;
const fillerPhrases=['you know','i mean','sort of','kind of','or whatever'];
const asideCue=/\b(?:by the way|side note|on a side note|as an aside|speaking of which|totally unrelated|off topic|random thought|fun fact|not related|that's a different story)\b/i;
const restartCue=/\b(?:let me start again|let me try that again|sorry,? i mean|wait,? no|let me rephrase|what i meant was)\b/i;
const tokens=s=>String(s||'').toLowerCase().match(/[a-z0-9]+(?:'[a-z]+)?/g)||[];
function similarity(a,b){const x=tokens(a),y=tokens(b);if(Math.min(x.length,y.length)<3)return 0;const xs=new Set(x.slice(0,-1).map((v,i)=>v+' '+x[i+1])),ys=new Set(y.slice(0,-1).map((v,i)=>v+' '+y[i+1]));const common=[...xs].filter(v=>ys.has(v)).length;return Math.max(2*common/(xs.size+ys.size||1),common/Math.min(xs.size,ys.size));}
export function projectFromImport(data,title,style={pace:'Natural',pauses:'Natural',asides:'Keep'}) {
 const segments=data.segments||[], beats=[], suggestions=[], wordTrack=[],phraseGaps=[];let prev=0;
 function add(s){if(Number.isFinite(s.start)&&Number.isFinite(s.end)&&s.end-s.start>=.04&&s.start>=0&&s.end<=data.duration+.05)suggestions.push({...s,end:Math.min(s.end,data.duration)});}
 for(const [i,s] of segments.entries()){
  const start=Math.max(prev,s.start),end=Math.min(data.duration,s.end);if(end<=start)continue;
  const beat={id:`beat-${i}`,start:prev,end,text:s.text,name:`Beat ${i+1}`};beats.push(beat);
  if(start-prev>=.35){const gap={id:`pause-${i}`,type:'Pause',start:prev,end:start,text:'Silence between phrases',reason:'Gap before the next spoken phrase'};if(!data.silences)add(gap);else phraseGaps.push(gap);}
  const words=(s.words||[]).filter(w=>Number.isFinite(w.start)&&Number.isFinite(w.end)&&w.end>w.start);wordTrack.push(...words);
  for(let j=0;j<words.length;j++){
   const w=words[j], single=norm(w.text),phrase=fillerPhrases.find(f=>words.slice(j,j+f.split(' ').length).map(x=>norm(x.text)).join(' ')===f);
   if(phrase){const last=words[j+phrase.split(' ').length-1];add({id:`filler-${i}-${j}`,type:'Filler',start:w.start,end:last.end,text:words.slice(j,j+phrase.split(' ').length).map(x=>x.text).join(' '),reason:'Possible conversational filler'});j+=phrase.split(' ').length-1;}
   else if(fillerWords.test(single)&&!(single==='like'&&/^(?:i|you|we|they|he|she|would|really|don't|doesn't|didn't)$/.test(norm(words[j-1]?.text))&&!/[,–—]/.test(w.text)))add({id:`filler-${i}-${j}`,type:'Filler',start:w.start,end:w.end,text:w.text,reason:'Possible filler word. Check the context before removing.'});
  }
  if(asideCue.test(s.text)){const cue=s.text.match(asideCue);const first=words.findIndex((w,j)=>norm(w.text)===norm(cue[0].split(' ')[0])&&words.slice(j,j+cue[0].split(' ').length).map(x=>norm(x.text)).join(' ')===cue[0].split(' ').map(norm).join(' '));const a=first>=0?words[first].start:start;add({id:`aside-${i}`,type:'Aside',start:a,end,text:cue[0],reason:'Possible side comment; review before cutting.'});}
  const last=beats.at(-2);if(last&&(norm(last.text)===norm(beat.text)||similarity(last.text,beat.text)>=.65||restartCue.test(beat.text)))add({id:`retake-${i}`,type:'Retake',start:last.start,end:last.end,text:'Possible alternate take',alternates:[last.id,beat.id],reason:'Nearby phrases repeat or indicate a restart.'});
  // Detect immediate repeated words or a repeated 2–5 word phrase within the same beat.
  for(let j=0;j<words.length-1;j++){
   for(let n=Math.min(5,Math.floor((words.length-j)/2));n>=1;n--){
    const a=words.slice(j,j+n).map(x=>norm(x.text)),b=words.slice(j+n,j+2*n).map(x=>norm(x.text));
    if(a.every((v,k)=>v&&v===b[k])&&a.join(' ').length>=3&&!a.every(x=>fillerWords.test(x))){add({id:`repeat-${i}-${j}`,type:'Retake',start:words[j].start,end:words[j+n-1].end,text:words.slice(j,j+n).map(x=>x.text).join(' '),reason:'Repeated word or phrase; the second version remains.'});j+=n-1;break;}
   }
  }
  prev=end;
 }
 if(!beats.length)beats.push({id:'beat-0',start:0,end:data.duration,text:'',name:'Beat 1'});else beats.at(-1).end=data.duration;
 for(const [i,[start,end]] of (data.silences||[]).entries())if(end-start>=.35)add({id:`silence-${i}`,type:'Pause',start,end,text:'Detected silence',reason:'Low audio energy during this interval'});
 const sorted=wordTrack.sort((a,b)=>a.start-b.start);for(let i=1;i<sorted.length;i++){const a=sorted[i-1].end,b=sorted[i].start;if(b-a>=.45&&!suggestions.some(s=>s.type==='Pause'&&Math.max(s.start,a)<Math.min(s.end,b)))add({id:`word-gap-${i}`,type:'Pause',start:a,end:b,text:'Pause between words',reason:'Gap in AI word timestamps'});}
 for(const gap of phraseGaps)if(!suggestions.some(s=>s.type==='Pause'&&Math.max(s.start,gap.start)<Math.min(s.end,gap.end)))add(gap);
 suggestions.sort((a,b)=>a.start-b.start);
 return {...data,title,style,beats,suggestions,order:beats.map(b=>b.id),decisions:{},speed:{},pacing:{},alternates:{},liveVersion:1,annotationVersion:2};
}
export function refreshAnnotations(p,data=p){
 const rebuilt=projectFromImport(data,p.title,p.style),old=p.suggestions||[];
 // Keep existing edits and IDs; add only new, non-overlapping findings of the same type.
 const next=[...old];for(const s of rebuilt.suggestions){if(!next.some(x=>x.id===s.id||(x.type===s.type&&Math.max(x.start,s.start)<Math.min(x.end,s.end))))next.push(s.alternates&&!s.alternates.every(id=>p.beats.some(b=>b.id===id))?{...s,alternates:undefined}:s);}
 return {...p,segments:data.segments||p.segments,silences:data.silences||p.silences,suggestions:next.sort((a,b)=>a.start-b.start),annotationVersion:2,warning:data.warning??null};
}
export const beatSpeed=(p,id)=>Math.min(2,Math.max(.5,p.speed?.[id]??(p.style.pace==='Brisk'?1.25:p.style.pace==='Relaxed'?.8:1)));
export function effectiveDecision(p,s){return p.decisions[s.id]||(s.type==='Pause'&&p.style.pauses==='Tight'?'cut':s.type==='Aside'&&p.style.asides==='Cut'?'cut':undefined)}
export function timeline(p){
 const cuts=p.suggestions.filter(s=>effectiveDecision(p,s)==='cut').map(s=>[s.start,s.end]);
 for(const [key,id] of Object.entries(p.alternates)){const s=p.suggestions.find(x=>x.id===key);for(const other of s?.alternates||[])if(other!==id){const b=p.beats.find(x=>x.id===other);if(b)cuts.push([b.start,b.end]);}}
 const out=[];const push=(a,b,rate)=>{if(b-a<=.01)return;const last=out.at(-1);if(last&&Math.abs(last[1]-a)<.001&&(last[2]??1)===rate)last[1]=b;else out.push(rate===1?[a,b]:[a,b,rate]);};
 for(const id of p.order){const b=p.beats.find(x=>x.id===id);if(!b)continue;const rate=beatSpeed(p,id);let cursor=b.start;for(const [a,z] of cuts.slice().sort((a,b)=>a[0]-b[0])){if(z<=cursor||a>=b.end)continue;if(a>cursor)push(cursor,Math.min(a,b.end),rate);cursor=Math.max(cursor,z);}if(cursor<b.end)push(cursor,b.end,rate);}return out.filter(([a,b,r=1])=>(b-a)/r>=1/30);
}
export const editedDuration=p=>timeline(p).reduce((n,[a,b,r=1])=>n+(b-a)/r,0);
export const sourceToEdited=(p,t)=>{let offset=0;for(const [a,b,r=1] of timeline(p)){if(t>=a&&t<b)return offset+(t-a)/r;offset+=(b-a)/r;}return null;};
export const stamp=t=>`${Math.floor(t/60)}:${(t%60).toFixed(1).padStart(4,'0')}`;
