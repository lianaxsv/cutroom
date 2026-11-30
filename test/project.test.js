import test from 'node:test';
import assert from 'node:assert/strict';
import {newProject,decide,duration,moveBeat,pacingSaved,originalDuration} from '../src/project.js';
const close=(a,b)=>assert.ok(Math.abs(a-b)<1e-8);
test('default project starts at 53 seconds',()=>close(duration(newProject()),53));
test('filler and pause cuts change duration; restoring pause adds it back',()=>{let p=newProject();p=decide(p,'filler','cut');p=decide(p,'pause','cut');close(duration(p),52);p=decide(p,'pause','keep');close(duration(p),52.6);});
test('alternate hook and pacing yield the Figma example',()=>{let p=decide(decide(newProject(),'filler','cut'),'pause','cut');p.take=2;p.pacing=[.5,1,1,1,.5];close(pacingSaved(p),3.2);close(duration(p),48);p=decide(p,'pause','keep');close(duration(p),48.6);});
test('reordering keeps all beats exactly once',()=>{const p=newProject();const order=moveBeat(p.order,'crash',1);assert.equal(order[1],'crash');assert.deepEqual([...order].sort(),[...p.order].sort());});
test('next project inherits preferences without previous cuts',()=>{const p=decide(newProject(),'pause','keep');const next=newProject(true,p.style);assert.equal(next.style.pauses,'Natural');assert.deepEqual(next.decisions,{});assert.equal(originalDuration(next),36);close(duration(decide(next,'next','cut')),35.3);});
