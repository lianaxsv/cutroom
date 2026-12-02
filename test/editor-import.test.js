import test from 'node:test';
import assert from 'node:assert/strict';
import {JSDOM} from 'jsdom';
import {projectFromImport} from '../src/edit-model.js';

test('first-import preferences persist and a new project clears the previous reorder undo',async()=>{
 const dom=new JSDOM('<div id="app"></div>',{url:'http://localhost:8000/'});
 globalThis.document=dom.window.document;
 globalThis.localStorage=dom.window.localStorage;
 const realCreate=URL.createObjectURL;
 const realRevoke=URL.revokeObjectURL;
 URL.createObjectURL=()=> 'blob:import-test';
 URL.revokeObjectURL=()=>{};
 const data={id:'b'.repeat(32),duration:2,segments:[{start:0,end:2,text:'New recording.',words:[]}],silences:[]};
 globalThis.fetch=async url=>({ok:true,json:async()=>{
  if(url==='/api/import')return {job:'import-job'};
  if(url==='/api/job/import-job')return {...data,progress:100};
  return {url:'/media/edited.mp4'};
 }});
 const click=action=>{
  const control=document.querySelector(`[data-action="${action}"]`);
  assert.ok(control,`Missing control ${action}`);
  control.click();
 };
 const importVideo=async()=>{
  click('go:Choose');
  const input=document.querySelector('#file');
  const file=new Blob(['test video']);
  file.name='new.mp4';
  Object.defineProperty(input,'files',{value:[file]});
  input.dispatchEvent(new dom.window.Event('change',{bubbles:true}));
  for(let tries=0;tries<100&&!document.querySelector('[data-screen="Ready"]');tries++) {
   await new Promise(resolve=>setTimeout(resolve,10));
  }
  assert.ok(document.querySelector('[data-screen="Ready"]'));
 };
 try {
  await import('../src/real-editor.js?first-import');
  click('pref:pauses');
  assert.match(document.querySelector('[data-action="pref:pauses"]').textContent,/Natural/);
  assert.equal(JSON.parse(localStorage.getItem('cutroom-real-style')).pauses,'Natural');
  await importVideo();
  assert.equal(JSON.parse(localStorage.getItem('cutroom-real')).style.pauses,'Natural');

  const previous=projectFromImport({id:'a'.repeat(32),duration:6,segments:[
   {start:0,end:2,text:'First beat.',words:[]},
   {start:2,end:6,text:'Second beat.',words:[]},
  ],silences:[]},'Previous project');
  localStorage.setItem('cutroom-real',JSON.stringify(previous));
  document.body.innerHTML='<div id="app"></div>';
  await import('../src/real-editor.js?second-import');
  click('go:Story');
  click('move:1:-1');
  assert.ok(document.querySelector('[data-action="undo-order"]'));
  click('go:Room');
  await importVideo();
  click('go:Edit');
  click('go:Story');
  assert.equal(document.querySelector('[data-action="undo-order"]'),null);
  assert.deepEqual(JSON.parse(localStorage.getItem('cutroom-real')).order,['beat-0']);
 } finally {
  URL.createObjectURL=realCreate;
  URL.revokeObjectURL=realRevoke;
  dom.window.close();
 }
});
