// Held-out sites: written before the recorder was first run, and not looked at while fixing it. Their first score is
// the honest one. `c` is described in sites.js.
'use strict';
const list = (n, f) => Array.from({ length: n }, (_, i) => f(i + 1)).join('');

const sites = {
  // A booking page: a calendar of identical day cells, time slots, a stepper.
  booking: c => `
<style>.cal{display:grid;grid-template-columns:repeat(7,1fr);gap:4px;max-width:520px}.cal button{padding:10px}.slots button{margin:4px;padding:10px 16px}</style>
<header><a ${c.t('home', 'none')} href="${c.href('/')}">${c.T('Stay Inn')}</a> <a ${c.t('trips', 'none')} href="${c.href('/trips')}">${c.T('My trips')}<span class=badge> ${c.counters ? 7 : 2}</span></a></header>
${c.banner ? `<div class=${c.cls()}><h2>${c.T('Summer offer')}</h2><a href="${c.href('/offer')}">${c.T('Book now')}</a></div>` : ''}
<main>
 <h1>${c.T('Choose your dates')}</h1>
 ${['March', 'April'].map(m => `<section><h3>${c.T(m)}</h3><div class=cal>${list(28, d => `<button ${c.t('day-' + m + d, 'change')} class="${c.cls()}" onclick="this.classList.toggle('on')"><span>${d}</span></button>`)}</div></section>`).join('')}
 <section><h2>${c.T('Guests')}</h2>
  ${c.shuffle(['Adults', 'Children', 'Rooms']).map(g => `<div class=row><span>${c.T(g)}</span> <button ${c.t('less-' + g, 'change')} aria-label="${c.T('Fewer ' + g)}">−</button> <output>1</output> <button ${c.t('more-' + g, 'change')} aria-label="${c.T('More ' + g)}">+</button></div>`).join('')}
 </section>
 <section><h2>${c.T('Arrival time')}</h2><div class=slots>${list(8, i => `<button ${c.t('slot' + i, 'change')} onclick="this.setAttribute('aria-pressed',this.getAttribute('aria-pressed')!=='true')">${9 + i}:00</button>`)}</div></section>
 <form onsubmit="return false"><h2>${c.T('Your details')}</h2>
  <label for=gn>${c.T('Guest name')}</label> <input ${c.t('guest', 'focus')} id=gn name=guest>
  <p><label ${c.t('breakfast', 'change')}><input type=checkbox name=breakfast> ${c.T('Add breakfast')}</label></p>
  <button type=button ${c.t('terms', 'none')}>${c.T('Read the terms')}</button>
  <button type=button ${c.t('reserve', 'change')} onclick="this.textContent='${c.T('Reserved')}'">${c.T('Reserve')}</button>
 </form>
</main>
<footer><a ${c.t('f-help', 'none')} href="${c.href('/help')}">${c.T('Help')}</a> <a ${c.t('f-trips', 'none')} href="${c.href('/trips')}">${c.T('My trips')}</a></footer>
<script>document.addEventListener('click',e=>{const b=e.target.closest('.row button');if(b){const o=b.parentNode.querySelector('output');o.textContent=+o.textContent+(b.textContent==='+'?1:-1)}});</script>`,

  // A social feed: like counters, menus, identical actions under every post, a fixed bar, a dialog.
  social: c => `
<style>.post{border-bottom:1px solid #ddd;padding:16px;max-width:600px;margin:auto}.post button{margin-right:8px;padding:8px}.menu{border:1px solid;padding:8px;width:160px}nav{position:fixed;bottom:0;left:0;right:0;background:#eee;padding:8px}</style>
<div id=root>
 ${c.banner ? `<div class=post><h2>${c.T('Who to follow')}</h2><button>${c.T('Follow')}</button></div>` : ''}
 <h1>${c.T('Home')}</h1>
 <div id=feed>${c.shuffle([1, 2, 3, 4, 5, 6, 7, 8]).map(i => `
  <article class="${c.cls()} post" data-post-id="p${1000 + i}">
   <a ${c.t('author' + i, 'none')} href="${c.href('/u/author' + i)}">${c.T('Writer number ' + i)}</a>
   <p>${c.T('A short post about something that happened today, number ' + i)}</p>
   <button ${c.t('like' + i, 'change')} onclick="this.querySelector('span').textContent=1+ +this.querySelector('span').textContent">♥ <span>${i * (c.counters ? 13 : 3)}</span></button>
   <button ${c.t('reply' + i, 'change')} aria-expanded=false onclick="const r=this.parentNode.querySelector('.rep');r.hidden=!r.hidden">${c.T('Reply')}</button>
   <button ${c.t('share' + i, 'none')}>${c.T('Share')}</button>
   <button ${c.t('more' + i, 'change')} aria-label="${c.T('More options')}" onclick="this.nextElementSibling.hidden=!this.nextElementSibling.hidden">⋯</button><div class=menu hidden><button ${c.t('mute' + i, 'none')}>${c.T('Mute')}</button></div>
   <div class=rep hidden><textarea ${c.t('replybox' + i, 'focus')} placeholder="${c.T('Write a reply')}"></textarea></div>
  </article>`).join('')}</div>
 <div style="height:400px">${c.T('End')}</div>
 <nav><a ${c.t('t-home', 'none')} href="${c.href('/')}">${c.T('Home')}</a> <a ${c.t('t-inbox', 'none')} href="${c.href('/inbox')}">${c.T('Inbox')} (${c.counters ? 12 : 3})</a> <button ${c.t('compose', 'change')} onclick="document.getElementById('dlg').showModal()">${c.T('Compose')}</button></nav>
 <dialog id=dlg><h2>${c.T('New post')}</h2><textarea name=body></textarea><button ${c.t('dlg-close', 'change')} onclick="this.closest('dialog').close()">${c.T('Close')}</button></dialog>
</div>`,

  // A settings page: switches drawn with divs, tabs, rows that look alike, web components.
  settings: c => `
<style>.row{display:flex;justify-content:space-between;padding:12px;border-bottom:1px solid #eee;max-width:640px}.sw{width:44px;height:24px;border-radius:12px;background:#bbb;cursor:pointer}.sw[aria-checked=true]{background:#3a3}.tabs button{padding:10px}</style>
${c.banner ? `<div role=alert><p>${c.T('Please confirm your phone')}</p><button>${c.T('Confirm')}</button></div>` : ''}
<aside><ul>${c.shuffle(['Profile', 'Privacy', 'Billing', 'Devices']).map(s => `<li><a ${c.t('nav-' + s, 'change')} href="#/${s.toLowerCase()}">${c.T(s)}</a></li>`).join('')}</ul></aside>
<main>
 <div class=tabs role=tablist>${['General', 'Alerts'].map((s, i) => `<button role=tab ${c.t('tab-' + s, 'none')} aria-selected=${i === 0} id=${c.id('tab' + i, true)}>${c.T(s)}</button>`).join('')}</div>
 ${['Email', 'Push', 'Text messages'].map(g => `<section><h2>${c.T(g)}</h2>${c.shuffle(['Comments', 'Mentions', 'Offers']).map(n => `<div class=row><span>${c.T(n)}</span><div class=sw ${c.t('sw-' + g.slice(0, 3) + '-' + n, 'change')} role=switch tabindex=0 aria-checked=false aria-label="${c.T(n)}" onclick="this.setAttribute('aria-checked',this.getAttribute('aria-checked')!=='true')"></div></div>`).join('')}</section>`).join('')}
 <section><h2>${c.T('Sessions')}</h2><table>${c.shuffle([1, 2, 3, 4, 5]).map(i => `<tr data-row-key="s${i}"><td>${c.T('Laptop ' + i)}</td><td><button ${c.t('signout' + i, 'none')}>${c.T('Sign out')}</button></td></tr>`).join('')}</table></section>
 <x-save></x-save>
</main>
<script>customElements.define('x-save',class extends HTMLElement{connectedCallback(){const r=this.attachShadow({mode:'open'});r.innerHTML='<div><button ${c.t('save', 'change')}>${c.T('Save changes')}</button> <button ${c.t('discard', 'none')}>${c.T('Discard')}</button><p></p></div>';r.querySelector('button').onclick=()=>{r.querySelector('p').textContent+='${c.T('Saved')}'}}});</script>`,

  // A restaurant menu: sticky category bar, a long list, a cart that stays in the corner.
  menu: c => `
<style>.cats{position:sticky;top:0;background:#fff;border-bottom:1px solid;padding:8px}.dish{display:flex;gap:12px;padding:14px;border-bottom:1px solid #eee}.dish img{width:80px;height:60px;background:#ddd}.cart{position:fixed;right:10px;bottom:10px;background:#222;color:#fff;padding:12px}
@media(max-width:600px){.dish{flex-direction:column}}</style>
<div class=cats>${['Starters', 'Mains', 'Desserts'].map(s => `<a ${c.t('cat-' + s, 'change')} href="#${s}">${c.T(s)}</a> `).join('')}</div>
${c.banner ? `<aside><h2>${c.T('Free delivery today')}</h2><button>${c.T('Details')}</button></aside>` : ''}
${['Starters', 'Mains', 'Desserts'].map(s => `<section id=${s}><h2>${c.T(s)}</h2>${c.shuffle([1, 2, 3, 4, 5, 6]).map(i => `
 <div class="dish ${c.cls()}"><img src="/img/${s}-${i}.png" alt=""><div><h3>${c.T(s + ' dish ' + i)}</h3><p>${c.T('Tasty and fresh')}</p></div>
 <button ${c.t('add-' + s + i, 'change')} onclick="document.querySelector('.cart b').textContent++">${c.T('Add')} · $${c.counters ? i + 5 : i + 3}.50</button> <button ${c.t('info-' + s + i, 'none')} aria-label="${c.T('About this dish')}">i</button></div>`).join('')}</section>`).join('')}
<button class=cart ${c.t('cart', 'none')}>${c.T('Cart')} <b>${c.counters ? 4 : 0}</b></button>
<div style="height:300px"></div>`,

  // Travel results: an inner scrolling filter box, cards with image and title links to one place, an embedded map.
  travel: c => `
<style>.wrap{display:flex;gap:16px}.filters{width:220px;height:300px;overflow:auto;border:1px solid}.card{border:1px solid #ccc;margin:8px;padding:8px}.card img{width:200px;height:90px;background:#ddd;display:block}@media(max-width:600px){.wrap{display:block}.filters{width:auto}}</style>
<header><h1>${c.T('Hotels in Lisbon')}</h1></header>
<div class=wrap>
 <div class=filters>${['Price', 'Stars', 'Extras'].map(g => `<fieldset><legend>${c.T(g)}</legend>${list(6, i => `<label ${c.t('flt-' + g + i, 'change')} style="display:block"><input type=checkbox name="${g.toLowerCase()}" value="v${i}"> ${c.T(g + ' choice ' + i)} (${c.counters ? i * 7 : i * 2})</label>`)}</fieldset>`).join('')}</div>
 <main>${c.banner ? `<div class=card><h2>${c.T('Sponsored stay')}</h2><a href="${c.href('/hotel/999')}">${c.T('View deal')}</a></div>` : ''}
  ${c.shuffle([11, 12, 13, 14, 15, 16, 17, 18, 19, 20]).map(i => `<div class="card ${c.cls()}">
   <a ${c.t('pic' + i, 'none')} href="${c.href('/hotel/' + i)}?ref=${c.id('r')}"><img src="/img/h${i}.png" alt="${c.T('Hotel ' + i)}"></a>
   <h3><a ${c.t('name' + i, 'none')} href="${c.href('/hotel/' + i)}?ref=${c.id('r')}">${c.T('Hotel ' + i)}</a></h3>
   <button ${c.t('fav' + i, 'change')} aria-pressed=false aria-label="${c.T('Save')}" onclick="this.setAttribute('aria-pressed',this.getAttribute('aria-pressed')!=='true')">☆</button>
   <button ${c.t('rooms' + i, 'change')} onclick="this.nextElementSibling.hidden=!this.nextElementSibling.hidden">${c.T('See rooms')}</button><div hidden><button ${c.t('pick' + i, 'none')}>${c.T('Select')}</button></div></div>`).join('')}
 </main>
</div>
<iframe src="${c.frame('map')}" style="width:600px;height:260px"></iframe>
<div style="height:200px"></div>`,
};

// Frames used by the held-out sites.
const frames = {
  map: c => `<h3>${c.T('Map')}</h3>${[1, 2, 3].map(i => `<button ${c.t('pin' + i, 'change')} onclick="this.textContent+='*'">${c.T('Pin ' + i)}</button>`).join('')}`,
};

module.exports = { sites, frames };
