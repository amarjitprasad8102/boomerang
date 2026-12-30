const $ = id => document.getElementById(id);
let token = '', tabId = null, running = false, timer = null, epoch = 0;
async function api(path, body) {
  const response = await fetch(`http://127.0.0.1:19471${path}`, {
    method: body === undefined ? 'GET' : 'POST',
    headers: { Authorization: `Bearer ${token}`, ...(body === undefined ? {} : { 'Content-Type': 'application/json' }) },
    body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(4000)
  });
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || `Mac returned ${response.status}`);
  return data;
}
function log(text) {
  const li = document.createElement('li'); li.textContent = text;
  $('activity').prepend(li);
  while ($('activity').children.length > 12) $('activity').lastElementChild.remove();
}
// Serialized by Chrome in an isolated world. No dynamic code or page-provided scripts.
function pageAction(name, args) {
  const visible = el => {
    const r = el.getBoundingClientRect(), style = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && r.bottom > 0 && r.right > 0 && r.top < innerHeight && r.left < innerWidth && style.visibility !== 'hidden' && style.display !== 'none';
  };
  const snapshot = () => {
    const elements = [...document.querySelectorAll('a,button,input,textarea,select,[role="button"],[contenteditable="true"]')].filter(visible).slice(0,150);
    globalThis.__boomerangElements = elements;
    globalThis.__boomerangURL = location.href;
    return { title: document.title, url: location.href, text: (document.body?.innerText || '').slice(0,18000),
      elements: elements.map((el,id) => ({ id, tag:el.tagName.toLowerCase(), type:el.type || '', label:(el.getAttribute('aria-label') || el.innerText || el.placeholder || el.name || '').slice(0,160), disabled:!!el.disabled })) };
  };
  if (name === 'browser_read') return snapshot();
  if (name === 'browser_scroll') {
    if (!['up','down'].includes(args.direction)) throw new Error('Invalid scroll direction');
    scrollBy({top:(args.direction === 'up' ? -1 : 1)*innerHeight*.7,behavior:'instant'});
    globalThis.__boomerangElements = null;
    return { result:'Scrolled. Read again for current elements.' };
  }
  if (!Number.isInteger(args.id) || args.id < 0 || globalThis.__boomerangURL !== location.href) throw new Error('Read the page again before acting');
  const el = globalThis.__boomerangElements?.[args.id];
  if (!el?.isConnected || !visible(el) || el.disabled) throw new Error('Element is stale or unavailable. Read the page again.');
  if (el.type === 'password' || el.type === 'file' || /cc-|one-time-code/.test(el.autocomplete || '')) throw new Error('Enter sensitive information yourself');
  if (name === 'browser_click') {
    el.click(); globalThis.__boomerangElements = null;
    return {result:'Click dispatched. Read the page again to verify.'};
  }
  if (name === 'browser_type') {
    if (typeof args.text !== 'string' || args.text.length > 20000) throw new Error('Invalid text');
    el.focus();
    if (el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement) {
      const proto = el instanceof HTMLInputElement ? HTMLInputElement.prototype : HTMLTextAreaElement.prototype;
      Object.getOwnPropertyDescriptor(proto,'value').set.call(el,args.text);
    } else if (el.isContentEditable) el.textContent = args.text;
    else throw new Error('This element is not a text field');
    el.dispatchEvent(new Event('input',{bubbles:true})); el.dispatchEvent(new Event('change',{bubbles:true}));
    return {result:'Filled without submitting.'};
  }
  throw new Error('Unsupported browser action');
}
async function execute(job, currentEpoch) {
  if (!running || epoch !== currentEpoch) throw new Error('Browser control stopped');
  if (!['browser_read','browser_click','browser_type','browser_scroll'].includes(job.name)) throw new Error('Unsupported action');
  const tab = await chrome.tabs.get(tabId);
  if (!/^https?:\/\//.test(tab.url || '')) throw new Error('Only normal web pages can be controlled');
  const results = await chrome.scripting.executeScript({target:{tabId},func:pageAction,args:[job.name,job.args || {}]});
  return results[0]?.result || {error:'Page did not return a result'};
}
async function poll(currentEpoch) {
  if (!running || currentEpoch !== epoch) return;
  try {
    const {job} = await api('/poll');
    if (job && running && currentEpoch === epoch) {
      let result;
      try { result = await execute(job,currentEpoch); log(job.name.replace('browser_','')+' completed'); }
      catch(error) { result = {error:error.message}; log(error.message); }
      if (running && currentEpoch === epoch) await api('/result',{id:job.id,result});
    }
  } catch(error) { $('error').textContent = error.message; await stop(); return; }
  if (running && currentEpoch === epoch) timer = setTimeout(() => poll(currentEpoch),350);
}
async function stop() {
  running = false; epoch++; clearTimeout(timer);
  $('status').textContent = 'Browser control stopped'; $('connect').disabled = false;
  try { await api('/stop',{}); } catch { /* Mac may already be closed. */ }
}
$('connect').onclick = async () => {
  $('error').textContent = ''; token = $('token').value.trim();
  if (!token) { $('error').textContent = 'Paste the pairing code from Boomerang for Mac.'; return; }
  try {
    const saved = await chrome.storage.session.get('selectedTab'); tabId = saved.selectedTab;
    if (!tabId) throw new Error('Click the Boomerang toolbar icon on a web page first.');
    const [probe] = await chrome.scripting.executeScript({target:{tabId},func:() => ({title:document.title,url:location.href})});
    if (!/^https?:\/\//.test(probe.result.url)) throw new Error('Open a normal web page first.');
    await api('/ping'); await chrome.storage.session.set({pairingCode:token});
    running = true; epoch++; $('connect').disabled = true; $('session').hidden = false;
    $('tabTitle').textContent = probe.result.title; $('status').textContent = 'This tab is enabled';
    log('Control enabled for '+probe.result.title); poll(epoch);
  } catch(error) { $('error').textContent = error.message; }
};
$('stop').onclick = stop;
$('send').onclick = async () => {
  $('error').textContent = ''; const text = $('task').value.trim(); if (!text || !running) return;
  try { await api('/task',{text}); log('Task sent to Mac'); $('task').value = ''; }
  catch(error) { $('error').textContent = error.message; }
};
chrome.tabs.onRemoved.addListener(id => { if (id === tabId) stop(); });
chrome.tabs.onUpdated.addListener((id,info) => { if (id === tabId && info.status === 'loading') { log('Page changed. Permission may need renewal via the toolbar icon.'); } });
window.addEventListener('pagehide',() => { running = false; clearTimeout(timer); });
const saved = await chrome.storage.session.get('pairingCode'); $('token').value = saved.pairingCode || '';
