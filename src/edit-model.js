export function projectFromImport(data,title,style={pace:'Natural',pauses:'Tight',asides:'Keep'}) {
 const segments=data.segments||[], beats=[], suggestions=[]; let prev=0;
 for (const [i,s] of segments.entries()) {
  const start=Math.max(prev,s.start), end=Math.min(data.duration,s.end); if(end<=start)continue;
  if(start-prev>=.35&&!data.silences)suggestions.push({id:`pause-${i}`,type:'Pause',start:prev,end:start,text:'Silence between phrases'});
  const beat={id:`beat-${i}`,start:prev,end,text:s.text,name:`Beat ${i+1}`}; beats.push(beat);
  for(const [j,w] of (s.words||[]).entries())if(/^(um+|uh+|erm+|like|hmm+)\W*$/i.test(w.text)&&w.end>w.start)suggestions.push({id:`filler-${i}-${j}`,type:'Filler',start:w.start,end:w.end,text:w.text});
  const last=beats.at(-2);if(last&&last.text.toLowerCase().replace(/\W/g,'')===beat.text.toLowerCase().replace(/\W/g,''))suggestions.push({id:`retake-${i}`,type:'Retake',start:last.start,end:last.end,text:'Repeated phrase',alternates:[last.id,beat.id]});
  prev=end;
 }
 if(!beats.length)beats.push({id:'beat-0',start:0,end:data.duration,text:'',name:'Beat 1'});else beats.at(-1).end=data.duration;
 for(const [i,[start,end]] of (data.silences||[]).entries())if(end-start>=.35)suggestions.push({id:`silence-${i}`,type:'Pause',start,end,text:'Detected silence'});
 suggestions.sort((a,b)=>a.start-b.start);
 return {...data,title,style,beats,suggestions,order:beats.map(b=>b.id),decisions:{},pacing:{},alternates:{}};
}
export function timeline(p){
 const cuts=p.suggestions.filter(s=>p.decisions[s.id]==='cut').map(s=>[s.start,s.end]);
 for(const s of p.suggestions.filter(s=>s.type==='Pause'&&p.decisions[s.id]!=='keep')){const beat=p.beats.find(b=>s.start>=b.start&&s.start<b.end);const v=p.pacing[beat?.id]||0;if(v)cuts.push([s.start,s.start+(s.end-s.start)*v]);}
 for(const [key,id] of Object.entries(p.alternates)){const s=p.suggestions.find(x=>x.id===key);for(const other of s?.alternates||[])if(other!==id){const b=p.beats.find(x=>x.id===other);cuts.push([b.start,b.end]);}}
 const out=[];for(const id of p.order){const b=p.beats.find(x=>x.id===id);if(!b)continue;let cursor=b.start;for(const [a,z] of cuts.slice().sort((a,b)=>a[0]-b[0])){if(z<=cursor||a>=b.end)continue;if(a>cursor)out.push([cursor,Math.min(a,b.end)]);cursor=Math.max(cursor,z);}if(cursor<b.end)out.push([cursor,b.end]);}return out.filter(([a,b])=>b-a>.01);
}
export const editedDuration=p=>timeline(p).reduce((n,[a,b])=>n+b-a,0);
export const stamp=t=>`${Math.floor(t/60)}:${(t%60).toFixed(1).padStart(4,'0')}`;
