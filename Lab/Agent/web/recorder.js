(() => { if (window.__lab) return; 
const clean=s=>(s||'').replace(/\s+/g,' ').trim().slice(0,60);
const name=e=>clean(e.getAttribute('aria-label')||e.getAttribute('placeholder')||e.getAttribute('alt')||(e.matches('input,textarea,select,[contenteditable]')?'':e.textContent));
const up=e=>e.parentElement||(e.getRootNode().host||null);
const actionable=e=>{for(let n=e;n;n=up(n)) if(n.matches('a,button,input,select,textarea,label,summary,[role=button],[role=link],[onclick]')) return n; return e};
const path=e=>{const p=[];for(let n=e;n&&n!==document.documentElement;n=up(n)){let i=1,s=n;while(s=s.previousElementSibling) if(s.tagName===n.tagName)i++;p.unshift(n.tagName+i)}return p};
const ctx=e=>{for(let n=up(e);n&&n!==document.body;n=up(n)){const h=n.querySelector('h1,h2,h3,h4,legend,th');if(h&&!h.contains(e)&&h!==e)return clean(h.textContent)}return ''};
const print=e=>({tag:e.tagName,id:/\d{3,}|[a-f0-9]{8}/.test(e.id)?'':e.id,name:name(e),ctx:ctx(e),href:e.getAttribute('href')||'',path:path(e)});
const all=(root=document,o=[])=>{for(const e of root.querySelectorAll('*')){o.push(e);if(e.shadowRoot)all(e.shadowRoot,o)}return o};
const score=(e,f)=>{const g=print(e);let s=0;if(f.id&&f.id===g.id)s+=6;if(f.name)s+=f.name===g.name?5:-2;if(f.ctx)s+=f.ctx===g.ctx?4:-3;if(f.href)s+=f.href===g.href?1:-1;
 let k=0;while(k<f.path.length&&k<g.path.length&&f.path[f.path.length-1-k]===g.path[g.path.length-1-k])k++;return s+2*k/Math.max(f.path.length,g.path.length)};
const resolve=f=>{const c=all().filter(e=>e.tagName===f.tag).map(e=>[score(e,f),e]).sort((a,b)=>b[0]-a[0]);if(!c.length||c[0][0]<3)return null;if(c[1]&&c[0][0]-c[1][0]<0.15)return null;return c[0][1]};
const send=o=>window.labSend(JSON.stringify(o));
window.__lab={resolve,print};
addEventListener('pointerdown',ev=>{const raw=ev.composedPath()[0],e=actionable(raw),r=e.getBoundingClientRect();
 send({k:'click',f:print(e),u:(ev.clientX-r.left)/r.width,v:(ev.clientY-r.top)/r.height,x:ev.clientX,y:ev.clientY,px:ev.clientX+scrollX,py:ev.clientY+scrollY,acts:e!==raw||e.matches('a,button,input,select,textarea,label,summary,[role=button]')})},true);
let last=null;const view=()=>{const n={a:scrollY,b:scrollY+innerHeight,t:Date.now(),on:document.visibilityState==='visible'};if(last&&last.a===n.a&&last.b===n.b&&last.on===n.on)return;last=n;send({k:'view',...n})};
if(window===top){addEventListener('scroll',view,{passive:true,capture:true});addEventListener('visibilitychange',view);addEventListener('resize',view);addEventListener('DOMContentLoaded',view)}
})();
