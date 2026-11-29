import test from 'node:test';
import assert from 'node:assert/strict';
import {projectFromImport,timeline,editedDuration} from '../src/edit-model.js';
const fixture=()=>projectFromImport({id:'x',duration:6,segments:[{start:0,end:2,text:'um hello',words:[{start:0,end:.4,text:'um'}]},{start:3,end:5,text:'hello'}]},'test');
test('actual timestamps and silence cuts',()=>{const p=fixture();assert.equal(editedDuration(p),6);for(const s of p.suggestions)p.decisions[s.id]='cut';assert.ok(Math.abs(editedDuration(p)-4.6)<1e-8);p.decisions['pause-1']='keep';assert.ok(Math.abs(editedDuration(p)-5.6)<1e-8)});
test('reorder changes actual clip order',()=>{const p=fixture();p.order.reverse();assert.deepEqual(timeline(p),[[2,6],[0,2]])});
test('pacing shortens silence without changing speech speed',()=>{const p=fixture();p.pacing['beat-1']=.5;assert.equal(editedDuration(p),5.5)});
test('overlapping cuts are not double counted',()=>{const p=fixture();p.suggestions.push({id:'x',start:0,end:1});p.decisions.x='cut';p.decisions['filler-0-0']='cut';assert.equal(editedDuration(p),5)});
test('alternate take selection removes the other real time interval',()=>{const p=projectFromImport({duration:6,segments:[{start:0,end:2,text:'Hello again'},{start:2,end:6,text:'Hello again'}]},'test');const s=p.suggestions.find(s=>s.type==='Retake');assert.ok(s);p.alternates[s.id]=s.alternates[1];assert.deepEqual(timeline(p),[[2,6]]);delete p.alternates[s.id];assert.equal(editedDuration(p),6)});
