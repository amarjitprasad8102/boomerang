const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { JSDOM } = require('jsdom');
const source = fs.readFileSync(path.join(__dirname,'../chrome-extension/panel.js'),'utf8');
const action = source.slice(source.indexOf('function pageAction('),source.indexOf('async function execute('));
function page(html) {
  const dom = new JSDOM(html,{url:'https://example.test/',runScripts:'outside-only'});
  dom.window.HTMLElement.prototype.getBoundingClientRect = () => ({width:100,height:30,top:0,bottom:30,left:0,right:100});
  dom.window.eval(action+';globalThis.act=pageAction;');
  return dom.window;
}
test('manifest requests selected-tab access and no external AI host',() => {
  const manifest = JSON.parse(fs.readFileSync(path.join(__dirname,'../chrome-extension/manifest.json'),'utf8'));
  assert.equal(manifest.manifest_version,3);
  assert.ok(manifest.description.length <=132);
  assert.deepEqual(manifest.host_permissions,['http://127.0.0.1:19471/*']);
  assert.ok(manifest.permissions.includes('activeTab'));
  assert.ok(!manifest.permissions.includes('debugger'));
});
test('read returns numbered elements and text; fill dispatches input without submit',() => {
  const w = page('<form><input aria-label="Name"><button>Submit</button></form>');
  const snapshot = w.act('browser_read',{});
  assert.equal(snapshot.elements[0].label,'Name');
  let inputs=0,submits=0;
  w.document.querySelector('input').addEventListener('input',()=>inputs++);
  w.document.querySelector('form').addEventListener('submit',e=>{e.preventDefault();submits++;});
  w.act('browser_type',{id:0,text:'Ada'});
  assert.equal(w.document.querySelector('input').value,'Ada'); assert.equal(inputs,1); assert.equal(submits,0);
});
test('password, removed elements, invalid IDs and arbitrary actions are refused',() => {
  const w = page('<input type="password"><button>Go</button>');
  w.act('browser_read',{});
  assert.throws(()=>w.act('browser_type',{id:0,text:'secret'}),/sensitive/);
  w.document.querySelector('button').remove();
  assert.throws(()=>w.act('browser_click',{id:1}),/stale/);
  assert.throws(()=>w.act('browser_click',{id:-1}),/Read/);
});
test('click invalidates the element snapshot',() => {
  const w = page('<button>Go</button>'); let clicks=0;
  w.document.querySelector('button').addEventListener('click',()=>clicks++);
  w.act('browser_read',{}); w.act('browser_click',{id:0});
  assert.equal(clicks,1);
  assert.throws(()=>w.act('browser_click',{id:0}),/stale/);
});
test('read caps returned page text',() => {
  const w = page('<p>Text</p>');
  Object.defineProperty(w.document.body,'innerText',{value:'x'.repeat(30000)});
  assert.equal(w.act('browser_read',{}).text.length,18000);
});
