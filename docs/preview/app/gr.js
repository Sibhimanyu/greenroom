/* Greenroom web redesign mocks: shared icons and small interactions. */
(function(){
var P={
home:'<path d="M4 10.5 12 4l8 6.5V19a1 1 0 0 1-1 1h-4.5v-5.5h-5V20H5a1 1 0 0 1-1-1z"/>',
sessions:'<rect x="3.5" y="5" width="17" height="14" rx="3.5"/><path d="m10.5 9.5 4 2.5-4 2.5z"/>',
calendar:'<rect x="4" y="5.5" width="16" height="14.5" rx="3.5"/><path d="M8 3.5v4M16 3.5v4M4 10.5h16"/><circle cx="12" cy="15" r="1.2"/>',
shared:'<circle cx="9" cy="9" r="3.2"/><path d="M3.5 19c.6-3 2.8-4.6 5.5-4.6s4.9 1.6 5.5 4.6"/><path d="M15.5 6.2a3 3 0 0 1 0 5.6M17.5 14.8c1.6.6 2.6 2 3 4.2"/>',
search:'<circle cx="11" cy="11" r="6.5"/><path d="m16 16 4 4"/>',
heart:'<path d="M12 19.5s-7.5-4.4-7.5-10A4.2 4.2 0 0 1 12 7a4.2 4.2 0 0 1 7.5 2.5c0 5.6-7.5 10-7.5 10z"/>',
feedback:'<path d="M5 5.5h14a1.5 1.5 0 0 1 1.5 1.5v9a1.5 1.5 0 0 1-1.5 1.5h-7.5L7 20.5v-3H5A1.5 1.5 0 0 1 3.5 16V7A1.5 1.5 0 0 1 5 5.5z"/><path d="M8.5 10h7M8.5 13h4"/>',
down:'<path d="m7 10 5 5 5-5"/>',up:'<path d="M6 15l6-6 6 6"/>',right:'<path d="m10 7 5 5-5 5"/>',left:'<path d="m14 7-5 5 5 5"/>',up:'<path d="m7 14 5-5 5 5"/>',
plus:'<path d="M12 5v14M5 12h14"/>',
share:'<path d="M12 4v11M8 8l4-4 4 4"/><path d="M6 12v6.5A1.5 1.5 0 0 0 7.5 20h9a1.5 1.5 0 0 0 1.5-1.5V12"/>',
play:'<path d="M8 5.5v13l10.5-6.5z" fill="currentColor"/>',pause:'<path d="M8 5.5v13M16 5.5v13" stroke-width="3"/>',
note:'<path d="M6 4.5h8.5L19 9v10a1.5 1.5 0 0 1-1.5 1.5h-11A1.5 1.5 0 0 1 5 19V6a1.5 1.5 0 0 1 1-1.5z"/><path d="M14 4.5V9h5M8.5 13h7M8.5 16.5h5"/>',
question:'<circle cx="12" cy="12" r="8.5"/><path d="M9.6 9.6a2.5 2.5 0 1 1 3.4 2.3c-.6.3-1 .8-1 1.5v.4"/><circle cx="12" cy="16.8" r=".6" fill="currentColor"/>',
clip:'<circle cx="6.5" cy="7" r="2.5"/><circle cx="6.5" cy="17" r="2.5"/><path d="M8.6 8.4 20 17M8.6 15.6 20 7"/>',
cloud:'<path d="M7.5 18.5h9.8a3.7 3.7 0 0 0 .5-7.4A5.5 5.5 0 0 0 7.2 9.8a4.4 4.4 0 0 0 .3 8.7z"/>',
youtube:'<rect x="3" y="6" width="18" height="12.5" rx="4"/><path d="m10.5 9.7 4.2 2.55-4.2 2.55z" fill="currentColor"/>',
external:'<path d="M13.5 4.5H19.5V10.5M19 5l-8 8"/><path d="M17 13.5V18a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 5 18V9a1.5 1.5 0 0 1 1.5-1.5H11"/>',
edit:'<path d="M5 19l1-4L15.5 5.5a2 2 0 0 1 3 3L9 18z"/><path d="M13.5 7.5l3 3"/>',
trash:'<path d="M5 7h14M10 4.5h4M7 7l.8 11.2A1.5 1.5 0 0 0 9.3 19.6h5.4a1.5 1.5 0 0 0 1.5-1.4L17 7"/>',
more:'<circle cx="6" cy="12" r="1.3" fill="currentColor"/><circle cx="12" cy="12" r="1.3" fill="currentColor"/><circle cx="18" cy="12" r="1.3" fill="currentColor"/>',
check:'<path d="m5 12.5 4.5 4.5L19 7.5"/>',x:'<path d="M6 6l12 12M18 6 6 18"/>',
clock:'<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
eye:'<path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z"/><circle cx="12" cy="12" r="3"/>',
mic:'<rect x="9" y="3.5" width="6" height="11" rx="3"/><path d="M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v2.5"/>',
camera:'<rect x="3" y="7" width="13" height="10.5" rx="3"/><path d="m16 11 5-3v8.5l-5-3"/>',
screen:'<rect x="3" y="4.5" width="18" height="12" rx="2.5"/><path d="M8.5 20h7M12 16.5V20"/>',
qr:'<rect x="4" y="4" width="6" height="6" rx="1.3"/><rect x="14" y="4" width="6" height="6" rx="1.3"/><rect x="4" y="14" width="6" height="6" rx="1.3"/><path d="M14 14h2.5v2.5H14zM17.5 17.5H20V20h-2.5zM14 19v1M20 14v1"/>',
link:'<path d="M10 14a3.5 3.5 0 0 0 5 0l3-3a3.5 3.5 0 0 0-5-5l-.8.8"/><path d="M14 10a3.5 3.5 0 0 0-5 0l-3 3a3.5 3.5 0 0 0 5 5l.8-.8"/>',
copy:'<rect x="8.5" y="8.5" width="11" height="11" rx="2.5"/><path d="M15.5 8.5V6a1.5 1.5 0 0 0-1.5-1.5H6A1.5 1.5 0 0 0 4.5 6v8A1.5 1.5 0 0 0 6 15.5h2.5"/>',
user:'<circle cx="12" cy="8.5" r="3.7"/><path d="M5 20c.8-3.6 3.6-5.6 7-5.6s6.2 2 7 5.6"/>',
gear:'<circle cx="12" cy="12" r="3"/><path d="M12 3.5v2M12 18.5v2M3.5 12h2M18.5 12h2M6 6l1.4 1.4M16.6 16.6 18 18M6 18l1.4-1.4M16.6 7.4 18 6"/>',
logout:'<path d="M14 4.5H18a1.5 1.5 0 0 1 1.5 1.5v12A1.5 1.5 0 0 1 18 19.5h-4"/><path d="M10 8l-4 4 4 4M6 12h9"/>',
laptop:'<rect x="5" y="5" width="14" height="10" rx="2"/><path d="M3 18.5h18"/>',
layers:'<path d="m12 4 8.5 4.5L12 13 3.5 8.5z"/><path d="m3.5 12.5 8.5 4.5 8.5-4.5"/><path d="m3.5 16 8.5 4.5 8.5-4.5" opacity=".5"/>',
folder:'<path d="M3.5 7.5A1.5 1.5 0 0 1 5 6h4.5l2 2.2H19a1.5 1.5 0 0 1 1.5 1.5V17a1.5 1.5 0 0 1-1.5 1.5H5A1.5 1.5 0 0 1 3.5 17z"/>',
send:'<path d="M4.5 12 20 4.5 15 20l-3-6.5z"/><path d="m12 13.5 8-9"/>',
smile:'<circle cx="12" cy="12" r="8.5"/><path d="M8.5 14c.8 1.3 2 2 3.5 2s2.7-.7 3.5-2"/><circle cx="9.3" cy="10" r=".8" fill="currentColor"/><circle cx="14.7" cy="10" r=".8" fill="currentColor"/>',
chat:'<path d="M20 11.5c0 4-3.6 7-8 7-1.2 0-2.3-.2-3.3-.6L4 19l1.2-3.5C4.4 14.3 4 13 4 11.5c0-4 3.6-7 8-7s8 3 8 7z"/>',
reply:'<path d="M9.5 6 4.5 11l5 5"/><path d="M4.5 11H14a5.5 5.5 0 0 1 5.5 5.5V18"/>',
layout:'<rect x="3.5" y="5" width="17" height="14" rx="2.5"/><path d="M13 5v14M13 12h7.5"/>',
scissors:'<circle cx="6.5" cy="7" r="2.5"/><circle cx="6.5" cy="17" r="2.5"/><path d="M8.6 8.4 20 17M8.6 15.6 20 7"/>',
flag:'<path d="M5.5 20.5V4.5M5.5 5h11l-2 4 2 4h-11"/>',
sound:'<path d="M4.5 9.5h3l4.5-4v13l-4.5-4h-3z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/>',
projector:'<rect x="3" y="8" width="18" height="9" rx="3"/><circle cx="15.5" cy="12.5" r="2.5"/><path d="M6.5 12.5h3M6 17v2M18 17v2"/>',
sidebar:'<rect x="3.5" y="5" width="17" height="14" rx="3"/><path d="M9.5 5v14"/>',
record:'<circle cx="12" cy="12" r="5.5" fill="currentColor" stroke="none"/>',
stop:'<rect x="6.5" y="6.5" width="11" height="11" rx="2.5" fill="currentColor" stroke="none"/>',
sparkle:'<path d="M12 3.5 13.8 10 20.5 12l-6.7 2L12 20.5 10.2 14 3.5 12l6.7-2z"/>',
hand:'<path d="M8 13V6.5a1.5 1.5 0 0 1 3 0V11M11 10V5a1.5 1.5 0 0 1 3 0v5M14 10V6.5a1.5 1.5 0 0 1 3 0V14c0 3.6-2.4 6.5-6 6.5-2.4 0-4-1.2-5.2-3.2L4 14.6a1.4 1.4 0 0 1 2.3-1.6L8 15"/>',
keyboard:'<rect x="3" y="6.5" width="18" height="11" rx="2.5"/><path d="M7 10h.01M10.3 10h.01M13.6 10h.01M17 10h.01M7.5 14h9"/>',
image:'<rect x="3.5" y="5" width="17" height="14" rx="3"/><circle cx="9" cy="10" r="1.6"/><path d="m4.5 17.5 5-4.5 3.5 3 2.5-2 4 3.5"/>'
};
var s='<svg width="0" height="0" style="position:absolute" aria-hidden="true"><defs>';
for(var k in P)s+='<symbol id="i-'+k+'" viewBox="0 0 24 24">'+P[k]+'</symbol>';
s+='<symbol id="gr-mark" viewBox="0 0 965 1000"><path fill="var(--mark-a,#00401C)" d="M0 240C0 107.5 107.5 0 240 0h345c38.7 0 70 31.3 70 70v95c0 38.7-31.3 70-70 70H275c-22.1 0-40 17.9-40 40v450c0 22.1 17.9 40 40 40h415c22.1 0 40-17.9 40-40V598.4c0-12.8-11.9-22.3-24.4-19.5l-153.3 34.3c-37.8 8.4-75.2-15.3-83.6-53.1-8.4-37.7 15.3-75.2 53-83.6l205.1-45.8c2.1-.5 4.3-.7 6.5-.7H910c30.4 0 55 24.6 55 55v375c0 77.3-62.7 140-140 140H240C107.5 1000 0 892.5 0 760Z"/><path fill="var(--mark-b,#78C000)" d="M730 230c0-41.4 33.6-75 75-75h85c41.4 0 75 33.6 75 75v85c0 41.4-33.6 75-75 75h-85c-41.4 0-75-33.6-75-75Z"/></symbol>';
s+='<symbol id="hs-mark" viewBox="0 0 200 200"><path fill="currentColor" fill-rule="evenodd" d="M174 100 L175.38 101.97 L176.68 104.02 L177.85 106.13 L178.86 108.29 L179.68 110.49 L180.28 112.72 L180.65 114.95 L180.76 117.17 L180.6 119.35 L180.17 121.48 L179.48 123.54 L178.52 125.51 L177.31 127.38 L175.88 129.13 L174.25 130.75 L172.44 132.25 L170.48 133.62 L168.41 134.86 L166.27 135.98 L164.09 137 L161.89 137.93 L159.73 138.79 L157.62 139.6 L155.59 140.39 L153.66 141.17 L151.85 141.99 L150.17 142.85 L148.63 143.79 L147.23 144.82 L145.96 145.96 L144.82 147.23 L143.79 148.63 L142.85 150.17 L141.99 151.85 L141.17 153.66 L140.39 155.59 L139.6 157.62 L138.79 159.73 L137.93 161.89 L137 164.09 L135.98 166.27 L134.86 168.41 L133.62 170.48 L132.25 172.44 L130.75 174.25 L129.13 175.88 L127.38 177.31 L125.51 178.52 L123.54 179.48 L121.48 180.17 L119.35 180.6 L117.17 180.76 L114.95 180.65 L112.72 180.28 L110.49 179.68 L108.29 178.86 L106.13 177.85 L104.02 176.68 L101.97 175.38 L100 174 L98.1 172.57 L96.27 171.12 L94.51 169.7 L92.82 168.33 L91.17 167.06 L89.56 165.9 L87.98 164.88 L86.39 164.01 L84.8 163.31 L83.18 162.79 L81.51 162.43 L79.78 162.24 L77.98 162.2 L76.09 162.29 L74.12 162.49 L72.05 162.77 L69.9 163.1 L67.67 163.46 L65.36 163.8 L63 164.09 L60.6 164.3 L58.18 164.39 L55.77 164.35 L53.39 164.15 L51.08 163.76 L48.85 163.17 L46.73 162.37 L44.76 161.35 L42.94 160.13 L41.31 158.69 L39.87 157.06 L38.65 155.24 L37.63 153.27 L36.83 151.15 L36.24 148.92 L35.85 146.61 L35.65 144.23 L35.61 141.82 L35.7 139.4 L35.91 137 L36.2 134.64 L36.54 132.33 L36.9 130.1 L37.23 127.95 L37.51 125.88 L37.71 123.91 L37.8 122.02 L37.76 120.22 L37.57 118.49 L37.21 116.82 L36.69 115.2 L35.99 113.61 L35.12 112.02 L34.1 110.44 L32.94 108.83 L31.67 107.18 L30.3 105.49 L28.88 103.73 L27.43 101.9 L26 100 L24.62 98.03 L23.32 95.98 L22.15 93.87 L21.14 91.71 L20.32 89.51 L19.72 87.28 L19.35 85.05 L19.24 82.83 L19.4 80.65 L19.83 78.52 L20.52 76.46 L21.48 74.49 L22.69 72.62 L24.12 70.87 L25.75 69.25 L27.56 67.75 L29.52 66.38 L31.59 65.14 L33.73 64.02 L35.91 63 L38.11 62.07 L40.27 61.21 L42.38 60.4 L44.41 59.61 L46.34 58.83 L48.15 58.01 L49.83 57.15 L51.37 56.21 L52.77 55.18 L54.04 54.04 L55.18 52.77 L56.21 51.37 L57.15 49.83 L58.01 48.15 L58.83 46.34 L59.61 44.41 L60.4 42.38 L61.21 40.27 L62.07 38.11 L63 35.91 L64.02 33.73 L65.14 31.59 L66.38 29.52 L67.75 27.56 L69.25 25.75 L70.87 24.12 L72.62 22.69 L74.49 21.48 L76.46 20.52 L78.52 19.83 L80.65 19.4 L82.83 19.24 L85.05 19.35 L87.28 19.72 L89.51 20.32 L91.71 21.14 L93.87 22.15 L95.98 23.32 L98.03 24.62 L100 26 L101.9 27.43 L103.73 28.88 L105.49 30.3 L107.18 31.67 L108.83 32.94 L110.44 34.1 L112.02 35.12 L113.61 35.99 L115.2 36.69 L116.82 37.21 L118.49 37.57 L120.22 37.76 L122.02 37.8 L123.91 37.71 L125.88 37.51 L127.95 37.23 L130.1 36.9 L132.33 36.54 L134.64 36.2 L137 35.91 L139.4 35.7 L141.82 35.61 L144.23 35.65 L146.61 35.85 L148.92 36.24 L151.15 36.83 L153.27 37.63 L155.24 38.65 L157.06 39.87 L158.69 41.31 L160.13 42.94 L161.35 44.76 L162.37 46.73 L163.17 48.85 L163.76 51.08 L164.15 53.39 L164.35 55.77 L164.39 58.18 L164.3 60.6 L164.09 63 L163.8 65.36 L163.46 67.67 L163.1 69.9 L162.77 72.05 L162.49 74.12 L162.29 76.09 L162.2 77.98 L162.24 79.78 L162.43 81.51 L162.79 83.18 L163.31 84.8 L164.01 86.39 L164.88 87.98 L165.9 89.56 L167.06 91.17 L168.33 92.82 L169.7 94.51 L171.12 96.27 L172.57 98.1ZM71.26 126.31C61.09 103.47 65.51 79.61 83.14 60.82L90.13 67.28C79.98 81.38 77.71 94.71 82.92 103.33A16.25 16.25 0 1 1 71.26 126.31ZM115.26 121.31C105.09 98.47 109.51 74.61 127.14 55.82L134.13 62.28C123.98 76.38 121.71 89.71 126.92 98.33A16.25 16.25 0 1 1 115.26 121.31Z"/></symbol>';
s+='</defs></svg>';
document.write(s);
if(location.hash==='#phone')document.documentElement.classList.add('embed');

window.addEventListener('DOMContentLoaded',function(){
  var $$=function(q,r){return Array.prototype.slice.call((r||document).querySelectorAll(q))};
  // menus
  $$('[data-menu]').forEach(function(b){
    var m=document.getElementById(b.getAttribute('data-menu'));
    b.setAttribute('aria-expanded','false');
    b.addEventListener('click',function(e){e.stopPropagation();var o=!m.classList.contains('open');$$('.menu.open').forEach(function(x){x.classList.remove('open')});m.classList.toggle('open',o);b.setAttribute('aria-expanded',o)});
  });
  document.addEventListener('click',function(e){$$('.menu.open').forEach(function(m){if(!m.contains(e.target))m.classList.remove('open')})});
  // dialogs
  $$('[data-open]').forEach(function(b){b.addEventListener('click',function(){var d=document.getElementById(b.getAttribute('data-open'));d.classList.add('open');var f=d.querySelector('[autofocus]')||d.querySelector('input,button');if(f)f.focus()})});
  $$('.scrim').forEach(function(s){s.addEventListener('click',function(e){if(e.target===s||e.target.closest('[data-close]'))s.classList.remove('open')})});
  document.addEventListener('keydown',function(e){if(e.key==='Escape')$$('.scrim.open').forEach(function(s){s.classList.remove('open')})});
  // switches
  $$('.sw').forEach(function(w){w.setAttribute('role','switch');w.addEventListener('click',function(){w.setAttribute('aria-checked',w.getAttribute('aria-checked')!=='true')})});
  // tabs: [role=tablist] buttons with aria-controls
  $$('[role=tablist]').forEach(function(t){
    var tabs=$$('[role=tab]',t);
    tabs.forEach(function(b,i){
      b.addEventListener('click',function(){tabs.forEach(function(x){x.setAttribute('aria-selected',x===b);x.tabIndex=x===b?0:-1;var p=x.getAttribute('aria-controls');if(p){var el=document.getElementById(p);if(el)el.hidden=x!==b}})});
      b.addEventListener('keydown',function(e){var j=e.key==='ArrowRight'?i+1:e.key==='ArrowLeft'?i-1:e.key==='Home'?0:e.key==='End'?tabs.length-1:null;if(j===null)return;e.preventDefault();j=(j+tabs.length)%tabs.length;tabs[j].focus();tabs[j].click()});
    });
  });
  // six-digit boxes
  $$('.code').forEach(function(c){
    var ins=$$('input',c);
    ins.forEach(function(inp,i){
      inp.addEventListener('input',function(){inp.value=inp.value.replace(/\D/g,'').slice(-1);if(inp.value&&ins[i+1])ins[i+1].focus()});
      inp.addEventListener('keydown',function(e){if(e.key==='Backspace'&&!inp.value&&ins[i-1])ins[i-1].focus();if(e.key==='ArrowLeft'&&ins[i-1])ins[i-1].focus();if(e.key==='ArrowRight'&&ins[i+1])ins[i+1].focus()});
      inp.addEventListener('paste',function(e){var d=(e.clipboardData.getData('text')||'').replace(/\D/g,'').slice(0,6);if(!d)return;e.preventDefault();ins.forEach(function(x,j){x.value=d[j]||''});ins[Math.min(d.length,5)].focus()});
    });
  });

  // Heresay: every "App feedback" opener carries the tiny Heresay mark (the SDK fills it in the real app)
  $$('[data-heresay-mark]').forEach(function(m){if(!m.firstChild)m.innerHTML='<svg viewBox="0 0 200 200" aria-hidden="true"><use href="#hs-mark"/></svg>'});
  $$('[data-heresay-open]').forEach(function(b){b.addEventListener('click',function(){gtoast('Heresay opens here, in a centred window')})});
  // one toast helper for the mocks
  function gtoast(t,undo){var x=document.querySelector('.gtoast');if(!x){x=document.createElement('div');x.className='toast gtoast';x.setAttribute('role','status');document.body.appendChild(x)}x.textContent=t;
    if(undo){var u=document.createElement('button');u.type='button';u.className='undo';u.textContent='Undo';u.addEventListener('click',function(){undo();x.style.display='none'});x.appendChild(u)}
    x.style.display='flex';clearTimeout(x._t);x._t=setTimeout(function(){x.style.display='none'},undo?6000:2600)}
  // steps inside one dialog (Add to Screen: pick, review, progress, done)
  function stepTo(d,name){var ps=d.querySelectorAll('[data-step]');if(!ps.length)return;var first=null;ps.forEach(function(p){if(!first)first=p.getAttribute('data-step');p.hidden=p.getAttribute('data-step')!==(name||first)});var cur=d.querySelector('[data-step]:not([hidden])'),t=d.querySelector('.dh h2');if(cur&&t&&cur.getAttribute('data-title'))t.innerHTML=cur.getAttribute('data-title')}
  document.addEventListener('click',function(e){var b=e.target.closest('[data-step-go]');if(!b)return;var d=b.closest('.dialog');if(d)stepTo(d,b.getAttribute('data-step-go'))});
  // on a phone some menus open as a full-screen sheet, as in the app's phone layout
  var phone=window.matchMedia('(max-width:760px)');
  document.addEventListener('click',function(e){
    var o=e.target.closest('[data-open]');if(o){var dd=document.getElementById(o.getAttribute('data-open'));if(dd)stepTo(dd.querySelector('.dialog')||dd,null)}
    var b=e.target.closest('[data-ph-sheet]');if(!b||!phone.matches)return;
    var d=document.getElementById(b.getAttribute('data-ph-sheet'));if(!d)return;
    e.preventDefault();e.stopPropagation();$$('.menu.open').forEach(function(x){x.classList.remove('open')});
    var q=b.getAttribute('data-q'),t=d.querySelector('[data-fill]');if(!q){var r=b.closest('.qrow'),l=r&&r.querySelector('.qlink');if(l)q=l.textContent}if(q&&t)t.textContent=q;
    d.classList.add('open');var f=d.querySelector('[autofocus]')||d.querySelector('button');if(f)f.focus();
  },true);
  // a plain toast for actions that just happen (no dialog)
  document.addEventListener('click',function(e){var b=e.target.closest('[data-gtoast]');if(!b)return;var m=b.closest('.menu');if(m)m.classList.remove('open');var c=b.closest('.scrim');if(c&&b.hasAttribute('data-close'))c.classList.remove('open');gtoast(b.getAttribute('data-gtoast'),b.hasAttribute('data-gtoast-undo')?function(){}:null)});
  // act now, offer Undo: for removals other people can see
  document.addEventListener('click',function(e){var b=e.target.closest('[data-undo]');if(!b)return;var it=b.closest('[data-undo-item],.qrow');if(it)it.hidden=true;var m=b.closest('.menu');if(m)m.classList.remove('open');gtoast(b.getAttribute('data-undo'),function(){if(it)it.hidden=false})});
  window.gtoast=gtoast;
  // pick, then switch: a live change to the room needs a second, deliberate press (no holding)
  $$('[data-take-group]').forEach(function(g){
    var bar=g.querySelector('.take'),name=bar&&bar.querySelector('b'),items=$$('[data-take]',g),next=null;
    function clear(){items.forEach(function(i){i.classList.remove('next')});next=null;if(bar)bar.hidden=true}
    items.forEach(function(i){i.addEventListener('click',function(){
      if(i.getAttribute('aria-pressed')==='true'){clear();return}
      items.forEach(function(x){x.classList.toggle('next',x===i)});next=i;if(name)name.textContent=i.getAttribute('data-take');if(bar){bar.hidden=false;var go=bar.querySelector('[data-take-go]');if(go)go.focus()}
    })});
    if(!bar)return;
    bar.querySelector('[data-take-cancel]').addEventListener('click',clear);
    bar.querySelector('[data-take-go]').addEventListener('click',function(){if(!next)return;items.forEach(function(x){x.setAttribute('aria-pressed',x===next)});var t=(g.getAttribute('data-take-done')||'Switched to ')+next.getAttribute('data-take');clear();gtoast(t)});
    g.addEventListener('keydown',function(e){if(e.key==='Escape'&&next){e.stopPropagation();clear()}});
  });
  // vote buttons
  $$('[data-vote]').forEach(function(b){b.addEventListener('click',function(){var on=b.getAttribute('aria-pressed')!=='true';b.setAttribute('aria-pressed',on);var n=b.querySelector('b');n.textContent=+n.textContent+(on?1:-1)})});
});
})();
