// Made-up sites for the recorder's tests, imitating how shops, news, forms, dashboards, single-page apps and long lists
// are built. Each is a function of `c`, which makes the differences between testers:
//   c.T(text)      the text in the page's language        c.href(path)  an address, with the language in it
//   c.cls()        a generated class name                 c.id(name)    a generated id (same = true: one per load)
//   c.shuffle(a)   another order of a list                c.banner      something only some testers see
//   c.counters     other numbers in the labels            c.frame(name) an embedded page, c.frame(name, true) another site
//   c.t(truth, effect)  the ground truth: which element this is and what a click does (change, none, focus). The
//                       recorder never reads these attributes.
'use strict';
const http = require('http');

const sites = {
  shop: c => `
<style>body{margin:0;font:16px sans-serif}header{position:sticky;top:0;background:#fff;z-index:5;padding:10px;border-bottom:1px solid}
.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(240px,1fr));gap:16px;padding:20px}.c{border:1px solid #ccc;padding:16px}button,a.b{padding:10px;display:inline-block;margin:6px}
.drawer{display:none}@media(max-width:600px){.desk{display:none}.drawer{display:inline}}.s{height:260px;overflow:auto;border:1px solid;margin:20px}section{padding:20px}</style>
<header><span class=desk><a class=b ${c.t('nav-shop', 'none')} href="${c.href('/shop')}">${c.T('Shop')}</a><a class=b ${c.t('nav-help', 'none')} href="${c.href('/help')}">${c.T('Help')}</a></span>
<span class=drawer><button ${c.t('burger', 'none')} aria-label="${c.T('Menu')}">≡</button></span>
<a class=b ${c.t('basket', 'none')} href="${c.href('/basket')}">${c.T('Basket')} (<span>${c.counters ? 3 : 0}</span>)</a></header>
${c.banner ? `<section><h2>${c.T('Winter sale')}</h2><p>${c.T('A banner only some testers see.')}</p><a class=b href="${c.href('/shop')}">${c.T('See the sale')}</a></section>` : ''}
<section><h1>${c.T('Kettles')}</h1><p>${c.T('Long words about tea. '.repeat(20))}</p></section>
<div class=g>${c.shuffle([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]).map(i => `<div class="c ${c.cls()}"><h3>${c.T('Kettle ' + i)}</h3><div class=lazy style="height:20px"></div>
<button ${c.t('add' + i, 'change')} class="${c.cls()} add"><span>${c.T('Add to basket')}</span></button><a class=b ${c.t('more' + i, 'none')} href="${c.href('/kettle/' + i)}">${c.T('Details')}</a></div>`).join('')}</div>
<section><h2>${c.T('Questions')}</h2>${[1, 2, 3, 4].map(i => `<div><button ${c.t('q' + i, 'change')} class=acc>${c.T('Question ' + i)}?</button><div hidden style="height:120px">${c.T('Answer')}</div></div>`).join('')}</section>
<div class=s><h2>${c.T('Reviews')}</h2>${c.shuffle(Array.from({ length: 25 }, (_, i) => i + 1)).map(i => `<div style="padding:14px"><h4>${c.T('Review ' + i)}</h4><button ${c.t('helpful' + i, 'change')} class=hf>${c.T('Helpful')}</button></div>`).join('')}</div>
<section><h2>${c.T('Address')}</h2><input ${c.t('f-name', 'focus')} name=fullname placeholder="${c.T('Full name')}"><input ${c.t('f-street', 'focus')} id=${c.id('street', true)} placeholder="${c.T('Street')}"><label ${c.t('gift', 'change')}><input type=checkbox> ${c.T('Gift wrap')}</label></section>
<x-card></x-card><iframe src="${c.frame('pay')}" style="width:90%;height:260px"></iframe><iframe src="${c.frame('ad', true)}" style="width:90%;height:260px"></iframe><div style="height:700px">${c.T('Footer')}</div>
<script>customElements.define('x-card',class extends HTMLElement{connectedCallback(){const r=this.attachShadow({mode:'open'});r.innerHTML='<section><h2>${c.T('Newsletter')}</h2><button ${c.t('sh1', 'change')}>${c.T('Sign up')}</button><button ${c.t('sh2', 'none')}>${c.T('No thanks')}</button></section>';r.querySelector('button').onclick=e=>{e.target.after(document.createTextNode(' ok'))}}});
document.querySelectorAll('.acc').forEach(b=>b.onmousedown=()=>{b.nextElementSibling.hidden=!b.nextElementSibling.hidden});
document.querySelectorAll('.add').forEach(b=>b.onclick=()=>{const n=document.querySelector('header a[href$="basket"] span');n.textContent=+n.textContent+1});
document.querySelectorAll('.hf').forEach(b=>b.onclick=()=>b.classList.toggle('chosen'));
const io=new IntersectionObserver(es=>es.forEach(e=>{if(e.isIntersecting)setTimeout(()=>e.target.style.height='110px',120)}));document.querySelectorAll('.lazy').forEach(l=>io.observe(l));</script>`,

  // Image and title link to the same story, a sidebar repeating them, a ticking clock, a rotating ad, a carousel.
  news: c => `
<style>body{font:15px serif;margin:0}.wrap{display:flex}main{flex:2;padding:12px}aside{flex:1;padding:12px}article{border-bottom:1px solid #ccc;padding:10px}img{width:160px;height:80px;background:#ccc}.car{display:flex;overflow:hidden;width:300px}.car div{min-width:300px;height:60px}@media(max-width:600px){.wrap{display:block}}</style>
<header><nav>${['World', 'Sport', 'Money'].map(s => `<a ${c.t('nav-' + s, 'none')} href="${c.href('/' + s.toLowerCase())}">${c.T(s)}</a> `).join('')}</nav><time id=clock></time></header>
${c.banner ? `<div class=brk><h2>${c.T('Breaking')}</h2><a href="${c.href('/story/900')}">${c.T('Something just happened')}</a></div>` : ''}
<div class=wrap><main><h1>${c.T('Today')}</h1>
${c.shuffle([101, 102, 103, 104, 105, 106, 107, 108]).map(i => `<article class="${c.cls()}"><a ${c.t('img' + i, 'none')} href="${c.href('/story/' + i)}?utm_source=${c.id('u')}"><img src="/img/s${i}.jpg" alt="${c.T('Picture of story ' + i)}"></a>
<h2><a ${c.t('title' + i, 'none')} href="${c.href('/story/' + i)}?utm_source=${c.id('u')}">${c.T('Story number ' + i + ' has a headline')}</a></h2>
<a ${c.t('comments' + i, 'none')} href="${c.href('/story/' + i)}#comments">${(c.counters ? 40 : 4) + i} ${c.T('comments')}</a> <button ${c.t('save' + i, 'change')} class=save>${c.T('Save')}</button></article>`).join('')}</main>
<aside><div id=adslot></div><h3>${c.T('Most read')}</h3><ol>${c.shuffle([101, 102, 103]).map(i => `<li><a ${c.t('side' + i, 'none')} href="${c.href('/story/' + i)}">${c.T('Story number ' + i + ' has a headline')}</a></li>`).join('')}</ol>
<div class=car><div>${c.T('Slide one')}</div><div>${c.T('Slide two')}</div></div><button ${c.t('quiet', 'none')}>${c.T('Nothing here')}</button></aside></div>
<footer><nav>${['World', 'Sport', 'Money'].map(s => `<a ${c.t('foot-' + s, 'none')} href="${c.href('/' + s.toLowerCase())}">${c.T(s)}</a> `).join('')}</nav></footer>
<div style="height:200px"></div>
<script>let n=0;setInterval(()=>{clock.textContent=new Date().toISOString()},200);
setInterval(()=>{adslot.innerHTML='<div class=ad style="height:40px">Buy thing '+(++n)+'</div>'},700);
setInterval(()=>{const s=document.querySelectorAll('.car div');s[0].parentNode.appendChild(s[0]);s[0].classList.toggle('cur')},900);
document.querySelectorAll('.save').forEach(b=>b.onclick=()=>{b.textContent='${c.T('Saved')}'});</script>`,

  // A two-step form with every kind of field, an autocomplete that echoes what is typed, a live preview.
  form: c => `
<style>body{font:15px sans-serif}label{display:block;margin:8px 0}input,select,textarea{padding:8px}#sug div{padding:8px;border:1px solid #ddd;cursor:pointer}</style>
<div id=${c.id('app', true)}>
${c.banner ? `<div><h2>${c.T('New here?')}</h2><button type=button>${c.T('Take the tour')}</button></div>` : ''}
<h1>${c.T('Create account')}</h1>
<form onsubmit="return false">
 <fieldset><legend>${c.T('About you')}</legend>
  <label>${c.T('First name')} <input ${c.t('first', 'focus')} name=first id=${c.id('first')}></label>
  <label for=ln>${c.T('Last name')}</label><input ${c.t('last', 'focus')} id=ln name=last>
  <input ${c.t('email', 'focus')} type=email name=email placeholder="${c.T('Email address')}">
  <label>${c.T('Password')} <input ${c.t('pw', 'focus')} type=password name=pw id=pw></label><button type=button ${c.t('showpw', 'change')} onclick="pw.type=pw.type==='password'?'text':'password'">${c.T('Show')}</button>
  <label>${c.T('Country')} <select ${c.t('country', 'focus')} name=country><option>India</option><option>Portugal</option></select></label>
 </fieldset>
 <fieldset><legend>${c.T('Plan')}</legend>
  ${c.shuffle(['free', 'team', 'company']).map(p => `<label ${c.t('plan-' + p, 'change')}><input type=radio name=plan value=${p}> ${c.T(p + ' plan')}</label>`).join('')}
  <label ${c.t('news', 'change')}><input type=checkbox name=news> ${c.T('Send me news')}</label>
 </fieldset>
 <h2>${c.T('Search a city')}</h2><input ${c.t('city', 'focus')} id=city autocomplete=off placeholder="${c.T('City')}"><div id=sug></div>
 <h2 id=preview></h2>
 <label>${c.T('About')} <textarea ${c.t('about', 'focus')} name=about></textarea></label>
 <div contenteditable=true ${c.t('notes', 'focus')} style="border:1px solid;min-height:40px" aria-label="${c.T('Notes')}"><p>${c.T('Draft')}</p></div>
 <p><a ${c.t('terms', 'none')} href="${c.href('/terms')}">${c.T('Terms')}</a></p>
 <button ${c.t('next', 'change')} type=button onclick="step2.hidden=false">${c.T('Continue')}</button>
 <button ${c.t('dis', 'none')} type=button disabled>${c.T('Finish')}</button>
 <div id=step2 hidden><h2>${c.T('Step two')}</h2><button type=button ${c.t('back', 'change')} onclick="step2.hidden=true">${c.T('Back')}</button></div>
</form></div><div style="height:400px"></div>
<script>city.oninput=()=>{sug.innerHTML=city.value?[1,2,3].map(i=>'<div role=option data-truth="sug'+i+'">'+city.value+' '+i+'</div>').join(''):''};
document.querySelector('[name=first]').oninput=e=>preview.textContent='${c.T('Hello')} '+e.target.value;</script>`,

  // Side bar, tabs, a table whose rows have the same icon buttons, a modal, a menu with test ids.
  dashboard: c => `
<style>body{margin:0;font:14px sans-serif;display:flex;height:100vh;overflow:hidden}nav{width:180px;background:#eee;padding:10px}nav a{display:block;padding:8px}main{flex:1;overflow:auto;padding:16px}table{border-collapse:collapse}td{padding:10px;border-bottom:1px solid #ddd}.ov{position:fixed;inset:0;background:#0006;display:none}.ov.open{display:block}.ov>div{background:#fff;margin:100px auto;width:300px;padding:20px}.ic{cursor:pointer;display:inline-block;padding:6px}@media(max-width:600px){nav{width:90px}}</style>
<nav>${c.shuffle(['Overview', 'Orders', 'People', 'Reports']).map(s => `<a ${c.t('nav-' + s, 'none')} href="${c.href('/app/' + s.toLowerCase())}">${c.T(s)}${s === 'Orders' ? ` <b>${c.counters ? 19 : 2}</b>` : ''}</a>`).join('')}</nav>
<main><h1>${c.T('Orders')}</h1>${c.banner ? `<div><h3>${c.T('Trial ends soon')}</h3><button>${c.T('Upgrade')}</button></div>` : ''}
<div data-testid=toolbar><button data-testid=export-btn ${c.t('export', 'none')}>${c.T('Export')}</button> <button data-testid=new-btn ${c.t('new', 'change')} onclick="ov.classList.add('open')">${c.T('New order')}</button></div>
<div role=tablist>${['All', 'Open', 'Done'].map(s => `<button role=tab ${c.t('tab-' + s, 'change')} class=tab>${c.T(s)} (${c.counters ? 31 : 5})</button>`).join('')}</div>
<table><thead><tr><th>${c.T('Order')}</th><th>${c.T('Customer')}</th><th></th></tr></thead><tbody>
${c.shuffle(Array.from({ length: 30 }, (_, i) => 5001 + i)).map(i => `<tr class="${c.cls()}"><td><a ${c.t('order' + i, 'none')} href="${c.href('/app/orders/' + i)}">#${i}</a></td><td>${c.T('Customer ' + i)}</td><td>
<button ${c.t('edit' + i, 'change')} class=edit aria-label="${c.T('Edit')}"><svg width=14 height=14><path d="M1 13L13 1"/></svg></button>
<div class=ic ${c.t('del' + i, 'change')} onclick="this.closest('tr').style.opacity=this.closest('tr').style.opacity?'':.4"><svg width=14 height=14><circle cx=7 cy=7 r=6 /></svg></div></td></tr>`).join('')}</tbody></table></main>
<div class=ov id=ov><div role=dialog aria-label="${c.T('New order')}"><h2>${c.T('New order')}</h2><input name=ref placeholder="${c.T('Reference')}"><button ${c.t('close', 'change')} onclick="ov.classList.remove('open')">${c.T('Cancel')}</button><button ${c.t('create', 'none')}>${c.T('Create')}</button></div></div>
<script>document.querySelectorAll('.tab').forEach(b=>b.onclick=()=>{document.querySelectorAll('.tab').forEach(x=>x.setAttribute('aria-selected',x===b))});
document.querySelectorAll('.edit').forEach(b=>b.onclick=()=>ov.classList.add('open'));</script>`,

  // A single-page app: routes without loads, everything drawn again on each change, delegated handlers.
  spa: c => `
<style>body{font:15px sans-serif}.r{display:flex;gap:10px;padding:10px;border-bottom:1px solid #eee}.r span{flex:1}a{padding:6px}[data-act]{cursor:pointer}</style>
<div id=root></div>
<script>
const items=${JSON.stringify(c.shuffle([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]).map(i => ({ i, n: c.T('Task number ' + i), t: c.t('task' + i, 'change'), x: c.t('remove' + i, 'none'), l: c.t('open' + i, 'change') })))};
let filter='all';const done=new Set();let gen=${c.counters ? 500 : 0};
function draw(){const k=()=>'css-'+(++gen).toString(36)+'x'+Math.random().toString(36).slice(2,7);
root.innerHTML=\`<div class="\${k()}">${c.banner ? `<div><h2>${c.T('Tip')}</h2><button>${c.T('Got it')}</button></div>` : ''}<header><h1>${c.T('Tasks')}</h1>
<a ${c.t('r-all', 'change')} href="#/all" class="\${k()}">${c.T('All')}</a><a ${c.t('r-done', 'change')} href="#/done">${c.T('Done')} (\${done.size})</a></header><main>\`+items.filter(t=>filter==='all'||done.has(t.i)).map(t=>\`<div class="r \${k()}" id=":r\${gen}:">
<input type=checkbox data-toggle="\${t.i}" id="cb-\${k()}" \${done.has(t.i)?'checked':''}><span \${t.t} data-act="pick">\${t.n}</span><a \${t.l} href="#/task/\${t.i}">${c.T('Open')}</a><button \${t.x}>${c.T('Remove')}</button></div>\`).join('')+'</main></div>'}
root.addEventListener('click',e=>{const a=e.target.closest('a');if(a){e.preventDefault();history.pushState({},'',a.getAttribute('href'));filter=a.getAttribute('href')==='#/done'?'done':'all';draw();return}
const s=e.target.closest('[data-act]');if(s){const i=+s.parentNode.querySelector('[data-toggle]').dataset.toggle;done.has(i)?done.delete(i):done.add(i);draw()}});
draw();
</script>`,

  // A virtual list: a few row nodes, reused as it scrolls; rows are placed with transforms.
  vlist: c => `
<style>body{margin:0;font:14px sans-serif}.v{height:420px;overflow:auto;position:relative;margin:20px;border:1px solid}.sp{height:${40 * 500}px;position:relative}.row{position:absolute;left:0;right:0;height:40px;display:flex;gap:12px;align-items:center}.row span{flex:1}</style>
<h1>${c.T('Contacts')}</h1>${c.banner ? `<div style="height:60px"><h2>${c.T('Import your contacts')}</h2></div>` : ''}<div class=v><div class=sp></div></div>
<script>const v=document.querySelector('.v'),sp=document.querySelector('.sp'),pool=[];
for(let k=0;k<16;k++){const d=document.createElement('div');d.className='row ${c.cls()}';d.setAttribute('role','row');d.innerHTML='<span></span><a></a><button class=m></button>';sp.appendChild(d);pool.push(d)}
const T=${JSON.stringify(c.T('Person'))};
function draw(){const first=Math.floor(v.scrollTop/40);pool.forEach((d,k)=>{const i=first+((k-first)%16+16)%16;d.style.transform='translateY('+i*40+'px)';const [s,a,b]=d.children;s.textContent=T+' '+i;a.textContent='${c.T('Profile')}';a.href='${c.href('/p/')}'+i;a.dataset.truth='prof'+i;a.dataset.effect='none';b.dataset.truth='msg'+i;b.dataset.effect='change';b.textContent='${c.T('Message')}'})}
v.onscroll=draw;draw();sp.addEventListener('click',e=>{const b=e.target.closest('.m');if(b)b.textContent+='.';if(e.target.closest('a'))e.preventDefault()})</script>`,

  // Documentation: a table of contents, native details, right-to-left text, sticky heading, identical "Copy" buttons.
  docs: c => `
<style>body{font:15px sans-serif;direction:rtl;margin:0}.toc{position:fixed;right:0;top:0;width:180px;padding:10px}main{margin-right:200px;padding:10px}h2{position:sticky;top:0;background:#fff}pre{background:#f4f4f4;padding:10px;transform:translateZ(0)}.tr{transform:rotate(-4deg) scale(1.1);margin:30px}@media(max-width:600px){.toc{position:static}main{margin-right:0}}</style>
<div class=toc>${[1, 2, 3, 4, 5].map(i => `<a ${c.t('toc' + i, 'change')} href="#part${i}" style="display:block">${c.T('Part ' + i)}</a>`).join('')}</div>
<main><h1>${c.T('Guide')}</h1>${c.banner ? `<div><h2>${c.T('Version notice')}</h2><p>${c.T('This is old.')}</p></div>` : ''}
${[1, 2, 3, 4, 5].map(i => `<h2 id=part${i}>${c.T('Part ' + i)}</h2><p>${c.T('Some explanation that goes on for a while. '.repeat(12))}</p><pre>npm run part${i}</pre><button ${c.t('copy' + i, 'none')}>${c.T('Copy')}</button>
<details><summary ${c.t('more' + i, 'change')}>${c.T('More about this')}</summary><p>${c.T('Hidden words')}</p><button ${c.t('deep' + i, 'none')}>${c.T('Copy')}</button></details>`).join('')}
<div class=tr><button ${c.t('tilted', 'change')} onclick="this.textContent+='.'">${c.T('Tilted button')}</button></div>
<p ${c.t('para', 'none')}>${c.T('A plain paragraph people click for no reason.')}</p></main><div style="height:300px"></div>`,

  // Components: open and closed shadow roots, a canvas, nested components, a dialog, pointer-styled divs, a page that
  // stops events and rewrites prototypes.
  widgets: c => `
<style>body{font:15px sans-serif}.card{cursor:pointer;border:1px solid #888;padding:14px;margin:8px;width:240px}canvas{border:1px solid;display:block}dialog{padding:20px}</style>
${c.banner ? `<div class=card><h3>${c.T('Survey')}</h3></div>` : ''}
<h1>${c.T('Widgets')}</h1>
${c.shuffle(['Weather', 'Stocks', 'Calendar']).map(s => `<div class="card ${c.cls()}" ${c.t('card-' + s, 'change')} onclick="this.classList.toggle('open')"><h3>${c.T(s)}</h3><p>${c.T('Tap to expand')}</p></div>`).join('')}
<x-menu></x-menu><x-closed></x-closed>
<canvas id=cv width=300 height=120 ${c.t('canvas', 'change')}></canvas>
<p><button ${c.t('opendlg', 'change')} onclick="d.showModal()">${c.T('Open dialog')}</button></p><dialog id=d><h2>${c.T('Terms')}</h2><button ${c.t('accept', 'change')} onclick="d.close()">${c.T('Accept')}</button></dialog>
<p><button ${c.t('nothing', 'none')}>${c.T('Does nothing')}</button> <button ${c.t('stop', 'change')} id=stop>${c.T('Stops events')}</button> <a ${c.t('void', 'none')} href="javascript:void(0)">${c.T('Empty link')}</a></p>
<iframe src="${c.frame('pay')}" style="width:500px;height:220px"></iframe><iframe src="${c.frame('ad', true)}" style="width:500px;height:220px"></iframe>
<div style="height:500px"></div>
<script>customElements.define('x-menu',class extends HTMLElement{connectedCallback(){const r=this.attachShadow({mode:'open'});r.innerHTML='<style>button{margin:4px;padding:8px}</style><h2>${c.T('Menu')}</h2>'+['Cut','Copy','Paste'].map(s=>'<x-item data-n="'+s+'"></x-item>').join('')}});
customElements.define('x-item',class extends HTMLElement{connectedCallback(){const s=this.dataset.n;const r=this.attachShadow({mode:'open'});const T={Cut:'${c.T('Cut')}',Copy:'${c.T('Copy')}',Paste:'${c.T('Paste')}'};r.innerHTML='<button data-truth="item-'+s+'" data-effect=change>'+T[s]+'</button>';r.firstChild.onclick=()=>r.appendChild(document.createTextNode('✓'))}});
customElements.define('x-closed',class extends HTMLElement{connectedCallback(){const r=this.attachShadow({mode:'closed'});r.innerHTML='<button>A</button><button>B</button>'}});
const g=cv.getContext('2d');g.fillStyle='#39c';g.fillRect(10,10,80,80);cv.onclick=e=>{g.fillStyle='#c33';g.fillRect(e.offsetX,e.offsetY,20,20)};
document.getElementById("stop").addEventListener("click",e=>{e.target.textContent+="!";e.stopPropagation()});['pointerdown','pointerup','click','keydown','scroll'].forEach(t=>window.addEventListener(t,e=>{if(e.target.id==="stop")e.stopImmediatePropagation()},true));
Element.prototype.getAttribute=function(){return 'hijacked'};Element.prototype.getBoundingClientRect=function(){return new DOMRect(0,0,1,1)};window.JSON={stringify:()=>'x',parse:()=>({})};Element.prototype.closest=function(){return null};</script>`,
};

const frames = {
  pay: c => `<h3>${c.T('Payment')}</h3><div style="height:300px">${c.T('form')}</div>${[1, 2, 3].map(i => `<button ${c.t('pay' + i, 'change')} style="display:block;margin:12px;padding:10px" onclick="this.textContent+='*'">${c.T('Option ' + i)}</button>`).join('')}`,
  ad: c => `<h3>${c.T('Offer')}</h3><div style="height:300px">${c.T('words')}</div>${[1, 2, 3].map(i => `<button ${c.t('adbtn' + i, 'none')} style="display:block;margin:12px;padding:10px">${c.T('Choice ' + i)}</button>`).join('')}`,
};

/** What differs between the testers being compared. */
const VARIANTS = {
  base: {},
  reload: {},
  narrow: { width: 390, height: 760 },
  changed: { reorder: true, banner: true, counters: true },
  lang: { lang: 'fr' },
};

function context(q, origins) {
  const variant = q.get('v') || 'base';
  const v = VARIANTS[variant];
  let seed = +(q.get('seed') || 1);
  const first = seed;
  const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  rnd(); rnd();
  const word = () => Math.floor(rnd() * 36 ** 5).toString(36).padStart(5, 'k');
  const ids = {};
  // A language made by turning every word round: every label changes, nothing else does.
  const T = s => v.lang ? String(s).replace(/[A-Za-z]{2,}/g, w => w.split('').reverse().join('')) : String(s);
  return {
    T, banner: !!v.banner, counters: !!v.counters,
    href: p => (v.lang ? '/fr' : '') + p,
    cls: () => 'css-' + word(),
    id: (n, same) => same ? (ids[n] = ids[n] || n + '-' + word() + '9a') : ':r' + Math.floor(rnd() * 900) + ':',
    shuffle: a => { if (!v.reorder) return a; const b = [...a]; for (let i = b.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [b[i], b[j]] = [b[j], b[i]]; } return b; },
    frame: (name, other) => `${other ? origins.other : ''}/frame/${name}?v=${variant}&seed=${first + 1}`,
    t: (truth, effect) => `data-truth="${truth}" data-effect="${effect}"`,
  };
}
// Links are kept from leaving the page, except in-page ones.
const doc = (v, body) => `<!doctype html><html lang="${v.lang || 'en'}"><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><title>t</title><body>${body}
<script>addEventListener('click',e=>{const a=e.composedPath().find(n=>n.localName==='a');if(a&&a.protocol.startsWith('http')&&!(a.hash&&a.href.split('#')[0]===location.href.split('#')[0]))e.preventDefault()},false);</script></body></html>`;

/** Serves pages on two origins. `raw` gives whole documents for the scripted checks. */
async function serve(all, allFrames, raw = {}) {
  const origins = {};
  const handler = (req, res) => {
    const u = new URL(req.url, 'http://x');
    const [, kind, name] = u.pathname.split('/');
    res.setHeader('content-type', 'text/html; charset=utf-8');
    const v = VARIANTS[u.searchParams.get('v') || 'base'];
    if (kind === 'site' && all[name]) return res.end(doc(v, all[name](context(u.searchParams, origins))));
    if (kind === 'frame' && allFrames[name]) return res.end(doc(v, allFrames[name](context(u.searchParams, origins))));
    if (kind === 'raw' && raw[name]) return res.end(raw[name](u.searchParams, origins));
    res.statusCode = 404;
    res.end('');
  };
  const a = http.createServer(handler), b = http.createServer(handler);
  await new Promise(r => a.listen(0, '127.0.0.1', r));
  await new Promise(r => b.listen(0, r));
  origins.main = `http://127.0.0.1:${a.address().port}`;
  origins.other = `http://localhost:${b.address().port}`;
  return { origins, stop() { a.close(); b.close(); a.closeAllConnections(); b.closeAllConnections(); } };
}

module.exports = { sites, frames, VARIANTS, serve };
