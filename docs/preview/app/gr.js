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
down:'<path d="m7 10 5 5 5-5"/>',right:'<path d="m10 7 5 5-5 5"/>',left:'<path d="m14 7-5 5 5 5"/>',up:'<path d="m7 14 5-5 5 5"/>',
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
  $$('[data-open]').forEach(function(b){b.addEventListener('click',function(){var d=document.getElementById(b.getAttribute('data-open'));d.classList.add('open');var f=d.querySelector('input,button');if(f)f.focus()})});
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
  // vote buttons
  $$('[data-vote]').forEach(function(b){b.addEventListener('click',function(){var on=b.getAttribute('aria-pressed')!=='true';b.setAttribute('aria-pressed',on);var n=b.querySelector('b');n.textContent=+n.textContent+(on?1:-1)})});
});
})();
