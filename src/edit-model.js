export function projectFromImport(data,title,style={pace:'Natural',pauses:'Natural',asides:'Keep'}) {
 const segments=data.segments||[], beats=[], suggestions=[]; let prev=0;
 for (const [i,s] of segments.entries()) {
  const start=Math.max(prev,s.start), end=Math.min(data.duration,s.end); if(end<=start)continue;
  if(start-prev>=.35&&!data.silences)suggestions.push({id:`pause-${i}`,type:'Pause',start:prev,end:start,text:'Silence between phrases'});
  const beat={id:`beat-${i}`,start:prev,end,text:s.text,name:`Beat ${i+1}`}; beats.push(beat);
  if(/^(?:by the way|side note|as an aside|speaking of which)\b/i.test(s.text.trim()))suggestions.push({id:`aside-${i}`,type:'Aside',start,end,text:s.text});
  for(const [j,w] of (s.words||[]).entries())if(/^(um+|uh+|erm+|like|hmm+)\W*$/i.test(w.text)&&w.end>w.start)suggestions.push({id:`filler-${i}-${j}`,type:'Filler',start:w.start,end:w.end,text:w.text});
  const last=beats.at(-2);if(last&&last.text.toLowerCase().replace(/\W/g,'')===beat.text.toLowerCase().replace(/\W/g,''))suggestions.push({id:`retake-${i}`,type:'Retake',start:last.start,end:last.end,text:'Repeated phrase',alternates:[last.id,beat.id]});
  prev=end;
 }
 if(!beats.length)beats.push({id:'beat-0',start:0,end:data.duration,text:'',name:'Beat 1'});else beats.at(-1).end=data.duration;
 for(const [i,[start,end]] of (data.silences||[]).entries())if(end-start>=.35)suggestions.push({id:`silence-${i}`,type:'Pause',start,end,text:'Detected silence'});
 suggestions.sort((a,b)=>a.start-b.start);
 return {...data,title,style,beats,suggestions,order:beats.map(b=>b.id),decisions:{},speed:{},pacing:{},alternates:{},liveVersion:1};
}
export const beatSpeed=(p,id)=>Math.min(2,Math.max(.5,p.speed?.[id]??(p.style.pace==='Brisk'?1.25:p.style.pace==='Relaxed'?.8:1)));
export function effectiveDecision(p,s){return p.decisions[s.id]||(s.type==='Pause'&&p.style.pauses==='Tight'?'cut':s.type==='Aside'&&p.style.asides==='Cut'?'cut':undefined)}
export function timeline(p){
 const cuts=p.suggestions.filter(s=>effectiveDecision(p,s)==='cut').map(s=>[s.start,s.end]);
 for(const [key,id] of Object.entries(p.alternates)){const s=p.suggestions.find(x=>x.id===key);for(const other of s?.alternates||[])if(other!==id){const b=p.beats.find(x=>x.id===other);cuts.push([b.start,b.end]);}}
 const out=[];const push=(a,b,rate)=>{if(b-a<=.01)return;const last=out.at(-1);if(last&&Math.abs(last[1]-a)<.001&&(last[2]??1)===rate)last[1]=b;else out.push(rate===1?[a,b]:[a,b,rate]);};
 for(const id of p.order){const b=p.beats.find(x=>x.id===id);if(!b)continue;const rate=beatSpeed(p,id);let cursor=b.start;for(const [a,z] of cuts.slice().sort((a,b)=>a[0]-b[0])){if(z<=cursor||a>=b.end)continue;if(a>cursor)push(cursor,Math.min(a,b.end),rate);cursor=Math.max(cursor,z);}if(cursor<b.end)push(cursor,b.end,rate);}return out.filter(([a,b,r=1])=>(b-a)/r>=1/30);
}
export const editedDuration=p=>timeline(p).reduce((n,[a,b,r=1])=>n+(b-a)/r,0);
export const sourceToEdited=(p,t)=>{let offset=0;for(const [a,b,r=1] of timeline(p)){if(t>=a&&t<b)return offset+(t-a)/r;offset+=(b-a)/r;}return null;};
export const stamp=t=>`${Math.floor(t/60)}:${(t%60).toFixed(1).padStart(4,'0')}`;
