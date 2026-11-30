export const titles = ['The biology behind coffee','How I learned to code'];
export const beats = [
{id:'hook',name:'Hook',length:6,text:'Most people don’t know what a cup of coffee is actually doing to their brain.',image:'cup'},
{id:'adeno',name:'Adenosine',length:8,text:'Your brain makes adenosine. As it builds up and binds to receptors, your brain gets the signal that you’re tired.',image:'cafe'},
{id:'signal',name:'Blocking the signal',length:12.2,text:'Caffeine blocks those receptors, so the signal never gets through.',image:'diagram'},
{id:'crash',name:'The crash',length:6,text:'When caffeine wears off, all that adenosine is still there.',image:'speaker'},
{id:'genetics',name:'Genetics',length:7.5,text:'Everyone processes caffeine at a different rate.',image:'cafe'},
{id:'close',name:'Tolerance',length:13.3,text:'Over time your body adjusts to caffeine. That is why tolerance builds.',image:'cup'}];
export const suggestions = {filler:{label:'Filler',title:'“Like,”',detail:'A filler word at 0:11. Removing it saves 0.4 seconds.',seconds:.4,at:11},pause:{label:'Pause',title:'0.6 seconds of silence',detail:'Beat 3 · Blocking the signal',seconds:.6,at:20},aside:{label:'Aside',title:'Personal aside',detail:'Keep the personal example or remove it for a shorter cut.',seconds:1.5,at:36},next:{label:'Pause',title:'0.7 seconds of silence',detail:'Opening beat · based on your pause preference',seconds:.7,at:4}};
export function newProject(next=false,style={pace:'Natural',pauses:'Tight',asides:'Keep'}) {return {next,title:titles[Number(next)],decisions:{},order:beats.map(b=>b.id),take:1,pacing:[0,0,0,0,0],style:{...style},captions:true,resolution:'1080p',aspect:'9:16',saved:false};}
export const originalDuration=p=>p.next?36:53;
export const pacingSaved=p=>p.pacing.reduce((a,b)=>a+b,0)*.8;
export const removed=p=>Object.entries(p.decisions).reduce((sum,[k,v])=>sum+(v==='cut'?(suggestions[k]?.seconds||0):0),0)+(p.take===2&&!p.next ? .8 : 0)+pacingSaved(p);
export const duration=p=>Math.max(0,originalDuration(p)-removed(p));
export const time=n=>Math.floor(n/60)+':'+(n%60).toFixed(1).padStart(4,'0');
export function moveBeat(order,id,index){const out=order.filter(x=>x!==id);out.splice(Math.max(0,Math.min(index,out.length)),0,id);return out;}
export function decide(p,id,value){return {...p,decisions:{...p.decisions,[id]:value},style:{...p.style,...(id==='pause'||id==='next'?{pauses:value==='cut'?'Tight':'Natural'}:id==='aside'?{asides:value==='cut'?'Cut':'Keep'}:{})}};}
export function load(){try{return JSON.parse(localStorage.getItem('cutroom-project'))||newProject();}catch{return newProject();}}
export function save(p){try{localStorage.setItem('cutroom-project',JSON.stringify(p));}catch{}}
