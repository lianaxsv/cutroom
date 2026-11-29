import test from 'node:test';
import assert from 'node:assert/strict';
import {JSDOM} from 'jsdom';
import {projectFromImport} from '../src/edit-model.js';

test('editor navigation, review, reorder, export link and persistence',async()=>{
 const dom=new JSDOM('<div id="app"></div>',{url:'http://localhost:8000/'});
 globalThis.document=dom.window.document;globalThis.localStorage=dom.window.localStorage;
 const requests=[];globalThis.fetch=async(url,options)=>{requests.push(JSON.parse(options.body));return {ok:true,json:async()=>({url:'/media/edited-'+requests.length+'.mp4'})}};
 const p=projectFromImport({id:'test',duration:6,segments:[{start:0,end:2,text:'um hello',words:[{start:0,end:.4,text:'um'}]},{start:3,end:5,text:'hello'}]},'test');
 localStorage.setItem('cutroom-real',JSON.stringify(p));await import('../src/real-editor.js');
 const click=a=>document.querySelector(`[data-action="${a}"]`).click();
 click('go:Edit');assert.ok(document.querySelector('textarea')||document.querySelector('.transcript-copy'));if(document.querySelector('[data-action="edit-text:beat-0"]')){assert.ok(document.querySelector('.word-highlight.filler'));click('edit-text:beat-0');assert.ok(document.querySelector('textarea'));click('edit-text:beat-0');}
 click('go:Review');click('decision:cut');click('decision:keep');
 click('go:Story');click('move:1:-1');await new Promise(r=>setTimeout(r,500));assert.ok(document.querySelector('.live-preview video').src.includes('edited-'));assert.deepEqual(requests.at(-1).clips,[[2,6],[.4,2]]);
 click('go:Pacing');click('pace:0.75');await new Promise(r=>setTimeout(r,500));assert.equal(requests.at(-1).clips[0][2],.75);assert.ok(document.querySelector('.live-preview video'));
 click('go:Compare');assert.equal(document.querySelectorAll('.cr-compare-grid video').length,2);
 click('toggle:filler-0-0');click('go:Export');click('render');await new Promise(r=>setTimeout(r,0));assert.ok(document.querySelector('a[download]'));
 const saved=JSON.parse(localStorage.getItem('cutroom-real'));assert.equal(saved.decisions['filler-0-0'],'keep');assert.deepEqual(saved.order,['beat-1','beat-0']);
});
