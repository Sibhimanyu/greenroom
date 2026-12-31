//! A website test (PROTOCOL.md 6.23) against the installed Chrome, headless, with local sites. A second DevTools
//! connection plays the tester: it clicks, types in the address bar, goes back, closes tabs and crashes pages.

mod support;

use std::collections::HashMap;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use labagent::clock::MonotonicClock;
use labagent::web::cdp::Cdp;
use labagent::web::{self, Control, Options, Out};
use serde_json::{json, Value};
use support::{html, serve, Chrome, Page};
use tokio::sync::mpsc;
use tokio::time::{sleep, Instant};

/// A stand-in for `web/recorder.js`, just enough to drive the service: it keeps to the recorder's contract.
const RECORDER: &str = r#"(() => { if (window.__lab) return; window.__lab = 1;
const now = () => performance.timeOrigin + performance.now();
const send = o => labSend(JSON.stringify(o));
const el = e => ({key: e.id || e.tagName, tag: e.tagName, role: '', name: (e.textContent || '').trim().slice(0, 60), ctx: '', id: e.id, href: e.getAttribute('href') || '', path: [e.tagName + '1'], value: 'NEVER'});
addEventListener('pointerdown', ev => { const t = now(), e = ev.composedPath()[0];
  send({k: 'click', t, el: {...el(e), tag: String(t)}, at: [0.5, 0.5], xy: [ev.clientX, ev.clientY], button: 'left', n: 1, active: true, rect: [0, 0, 1, 1], secret: 'NEVER'});
  let changed = false; const seen = new MutationObserver(() => changed = true); seen.observe(document, {subtree: true, childList: true, attributes: true, characterData: true});
  setTimeout(() => { seen.disconnect(); send({k: 'answer', t: now(), of: t, what: changed ? 'changed' : e.tagName === 'INPUT' ? 'focused' : 'nothing', ms: 400}) }, 400);
}, true);
const view = () => send({k: 'view', t: now(), rect: [scrollX, scrollY, innerWidth, innerHeight], page: [innerWidth, document.documentElement.scrollHeight], screen: [0, 0, 1, 1], on: true});
addEventListener('DOMContentLoaded', () => { view();
  send([{k: 'layout', t: now(), els: [...document.querySelectorAll('a,button,input')].map(e => ({el: el(e), rect: [0, 0, 1, 1], fixed: false}))}, {k: 'visit.start', t: now(), url: 'http://forged/'}]);
  if (location.search.includes('flood')) { let n = 0; const id = setInterval(() => { for (let i = 0; i < 5; i++) send({k: 'hover', t: now(), el: {...el(document.body), name: ''}, ms: ++n}); if (n >= 1000) clearInterval(id) }, 5) }
  if (location.search.includes('slow')) send({k: 'health', t: now(), what: 'slow', ms: 321});
});
})();"#;

const SALT: &str = "salt";

struct Test {
    chrome: Chrome,
    events: Arc<Mutex<Vec<Value>>>,
    states: Arc<Mutex<Vec<Out>>>,
    control: mpsc::UnboundedSender<Control>,
    driver: Cdp,
    clock: MonotonicClock,
    timing: Arc<web::Timing>,
}

impl Test {
    async fn start(url: &str) -> Option<Test> {
        let chrome = Chrome::launch().await?;
        let clock = MonotonicClock::new();
        let (control, control_rx) = mpsc::unbounded_channel();
        let (out, mut out_rx) = mpsc::unbounded_channel();
        let timing = Arc::new(web::Timing::default());
        let options = Options { url: url.into(), salt: SALT.into(), clock, recorder: RECORDER.into(), timing: timing.clone() };
        tokio::spawn(web::run(chrome.port, options, control_rx, out));
        let (events, states) = (Arc::new(Mutex::new(Vec::new())), Arc::new(Mutex::new(Vec::new())));
        let (e, s) = (events.clone(), states.clone());
        tokio::spawn(async move {
            while let Some(o) = out_rx.recv().await {
                match o {
                    Out::Event(v) => e.lock().unwrap().push(v),
                    other => s.lock().unwrap().push(other),
                }
            }
        });
        let (driver, mut ignored) = Cdp::connect(chrome.port).await.unwrap();
        tokio::spawn(async move { while ignored.recv().await.is_some() {} });
        Some(Test { chrome, events, states, control, driver, clock, timing })
    }

    fn all(&self) -> Vec<Value> {
        self.events.lock().unwrap().clone()
    }

    /// The `n`th (from 0) event that matches, waiting for it.
    async fn nth(&self, what: &str, n: usize, matches: impl Fn(&Value) -> bool) -> Value {
        let until = Instant::now() + Duration::from_secs(15);
        loop {
            if let Some(e) = self.events.lock().unwrap().iter().filter(|e| matches(e)).nth(n) {
                return e.clone();
            }
            assert!(Instant::now() < until, "no {what}; states {:?} got:\n{}", self.states.lock().unwrap(), self.all().iter().map(|e| e.to_string()).collect::<Vec<_>>().join("\n"));
            sleep(Duration::from_millis(20)).await;
        }
    }

    async fn visit(&self, via: &str, path: &str) -> Value {
        let (via_, path_) = (via.to_string(), path.to_string());
        self.nth(&format!("visit.start {via} {path}"), 0, move |e| e["kind"] == "visit.start" && e["via"] == via_.as_str() && e["url"].as_str().unwrap_or("").contains(&path_)).await
    }

    async fn end_of(&self, visit: &Value) -> Value {
        let id = visit["visit"].clone();
        self.nth(&format!("end of {id}"), 0, move |e| e["kind"] == "visit.end" && e["visit"] == id).await
    }

    async fn closed(&self) -> Option<String> {
        let until = Instant::now() + Duration::from_secs(10);
        loop {
            if let Some(Out::Closed(r)) = self.states.lock().unwrap().iter().find(|s| matches!(s, Out::Closed(_))) {
                return r.clone();
            }
            assert!(Instant::now() < until, "never closed");
            sleep(Duration::from_millis(20)).await;
        }
    }

    async fn call(&self, session: Option<&str>, method: &str, params: Value) -> Value {
        self.driver.call(session, method, params, Duration::from_secs(10)).await.unwrap_or_else(|e| panic!("{method}: {e}"))
    }

    /// The tester's hold of the target whose address contains `part`: `(target, session)`.
    async fn attach(&self, kind: &str, part: &str) -> (String, String) {
        let until = Instant::now() + Duration::from_secs(10);
        loop {
            let targets = self.call(None, "Target.getTargets", json!({"filter": [{}]})).await;
            let found = targets["targetInfos"].as_array().unwrap().iter().find(|t| t["type"] == kind && t["url"].as_str().unwrap_or("").contains(part));
            if let Some(t) = found {
                let target = t["targetId"].as_str().unwrap().to_string();
                let r = self.call(None, "Target.attachToTarget", json!({"targetId": target, "flatten": true})).await;
                return (target, r["sessionId"].as_str().unwrap().to_string());
            }
            assert!(Instant::now() < until, "no {kind} {part}");
            sleep(Duration::from_millis(50)).await;
        }
    }

    async fn eval(&self, session: &str, js: &str) -> Value {
        self.call(Some(session), "Runtime.evaluate", json!({"expression": js, "returnByValue": true, "awaitPromise": true})).await["result"]["value"].clone()
    }

    /// The middle of an element, in its own window.
    async fn middle(&self, session: &str, selector: &str) -> (f64, f64) {
        let until = Instant::now() + Duration::from_secs(10);
        loop {
            let js = format!("(()=>{{const e=document.querySelector('{selector}');if(!e||document.readyState!=='complete')return null;e.scrollIntoView({{block:'nearest'}});const r=e.getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2]}})()");
            let v = self.eval(session, &js).await;
            if let (Some(x), Some(y)) = (v[0].as_f64(), v[1].as_f64()) {
                return (x, y);
            }
            assert!(Instant::now() < until, "no {selector}");
            sleep(Duration::from_millis(50)).await;
        }
    }

    async fn click_at(&self, target: &str, session: &str, (x, y): (f64, f64)) {
        self.call(None, "Target.activateTarget", json!({"targetId": target})).await;
        for kind in ["mouseMoved", "mousePressed", "mouseReleased"] {
            let button = if kind == "mouseMoved" { "none" } else { "left" };
            // A page that loops on the click never answers the release.
            self.driver.send(Some(session), "Input.dispatchMouseEvent", json!({"type": kind, "x": x, "y": y, "button": button, "clickCount": 1}));
        }
    }

    async fn click(&self, page: &(String, String), selector: &str) {
        let at = self.middle(&page.1, selector).await;
        self.click_at(&page.0, &page.1, at).await;
    }

    async fn go_history(&self, session: &str, by: i64) {
        let h = self.call(Some(session), "Page.getNavigationHistory", json!({})).await;
        let i = (h["currentIndex"].as_i64().unwrap() + by) as usize;
        self.call(Some(session), "Page.navigateToHistoryEntry", json!({"entryId": h["entries"][i]["id"]})).await;
    }

    async fn loaded(&self, visit: &Value) {
        let id = visit["visit"].clone();
        self.nth("its layout", 0, move |e| e["kind"] == "layout" && e["visit"] == id).await;
    }

    /// Nothing the site keeps to itself, and nothing but the contract.
    fn nothing_leaked(&self) {
        let all = serde_json::to_string(&self.all()).unwrap();
        for secret in ["NEVER", "SECRET", "forged"] {
            if let Some(i) = all.find(secret) {
                panic!("{secret} leaked: {}", &all[i.saturating_sub(300)..(i + 80).min(all.len())]);
            }
        }
    }
}

const MAIN: &str = r##"<title>Home</title>
<a id=link href=/two>Two</a><br>
<button id=route onclick="history.pushState({},'','/routed')">route</button><br>
<button id=anchor onclick="location.hash='section'">anchor</button><br>
<button id=same onclick="history.replaceState({s:1},'')">same</button><br>
<button id=change onclick="this.textContent='changed!'">change</button><br>
<button id=quiet>quiet</button><br>
<a id=pop href=/popup target=_blank>popup</a><br>
<a id=redirect href=/redirect>redirect</a><br>
<form action=/two><input name=q value=SECRETvalue><button id=submit>send</button></form>
<script>addEventListener('pageshow', e => window.persisted = e.persisted)</script>"##;

fn site() -> HashMap<&'static str, Page> {
    HashMap::from([
        ("/", html(MAIN)),
        ("/two", html("<title>Second</title><button id=quiet>quiet</button><a id=home href=/>home</a>")),
        ("/popup", html("<title>Popup</title><button id=quiet>quiet</button>")),
        ("/routed", html("<title>Routed</title>")),
        ("/redirect", Page { status: 302, headers: "Location: /two?from=SECRETquery\r\n".into(), body: String::new() }),
    ])
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn every_way_of_arriving_and_leaving() {
    let base = format!("http://127.0.0.1:{}", serve(site()).await);
    let Some(t) = Test::start(&format!("{base}/?token=SECRETtoken")).await else { return };
    let open = t.visit("open", "/?token=").await;
    assert_eq!(open["title"], "Home");
    assert_eq!(open["tab"], "t1");
    // The start does not wait for a slow page's size: the first view has it then.
    let id = open["visit"].clone();
    let sized = t.nth("the page's size", 0, move |e| e["visit"] == id && e["page"][0].is_number()).await;
    assert!(sized["page"][0].as_f64().unwrap() > 0.0, "{sized}");
    assert!(t.states.lock().unwrap().contains(&Out::Open));
    let page = t.attach("page", &base).await;
    t.loaded(&open).await;

    // Clicks that go nowhere.
    let answer = |what: &'static str| move |e: &Value| e["kind"] == "answer" && e["what"] == what;
    t.click(&page, "#quiet").await;
    let click = t.nth("click", 0, |e| e["kind"] == "click").await;
    assert_eq!(click["el"]["id"], "quiet");
    assert_eq!(t.nth("nothing", 0, answer("nothing")).await["of"], click["t"]);
    t.click(&page, "#change").await;
    t.nth("changed", 0, answer("changed")).await;
    t.click(&page, "#same").await;
    t.nth("nothing for a rewrite of the same address", 1, answer("nothing")).await;
    t.click(&page, "#anchor").await;
    t.nth("an anchor is a place gone to", 0, answer("navigated")).await;

    // A route change, then back and forward over it.
    t.click(&page, "#route").await;
    let routed = t.visit("route", "/routed").await;
    assert_eq!(t.end_of(&open).await["how"], "route");
    assert_eq!(routed["from"], open["visit"]);
    assert_eq!(routed["title"], "Home", "the title the page has after the change");
    assert!(routed["page"][0].is_number());
    t.nth("navigated", 1, answer("navigated")).await;
    t.go_history(&page.1, -1).await;
    let back_route = t.visit("back", "/?token=").await;
    assert_eq!(t.end_of(&routed).await["how"], "back");
    t.go_history(&page.1, 1).await;
    let forward_route = t.nth("forward", 0, |e| e["kind"] == "visit.start" && e["via"] == "forward").await;
    assert_eq!(t.end_of(&back_route).await["how"], "forward");

    // The address bar.
    t.call(Some(&page.1), "Page.navigate", json!({"url": format!("{base}/?again"), "transitionType": "typed"})).await;
    let typed = t.visit("typed", "/?again").await;
    assert_eq!(t.end_of(&forward_route).await["how"], "typed");
    t.loaded(&typed).await;

    // A link, then the back and forward buttons across documents.
    t.click(&page, "#link").await;
    let two = t.visit("link", "/two").await;
    let end = t.end_of(&typed).await;
    assert_eq!((end["how"].as_str(), end["to"].as_str()), (Some("link"), Some(format!("{base}/two").as_str())));
    assert_eq!(two["title"], "Second");
    let visit = typed["visit"].clone();
    let navigated = t.nth("the link's answer", 0, move |e| e["kind"] == "answer" && e["visit"] == visit).await;
    assert_eq!(navigated["what"], "navigated");
    t.loaded(&two).await;
    t.go_history(&page.1, -1).await;
    let back = t.nth("back", 1, |e| e["kind"] == "visit.start" && e["via"] == "back").await;
    assert_eq!(t.end_of(&two).await["how"], "back");
    sleep(Duration::from_millis(300)).await;
    eprintln!("back-forward cache used: {}", t.eval(&page.1, "window.persisted").await);
    // Restored or loaded again, the recorder is there.
    t.click(&page, "#quiet").await;
    let id = back["visit"].clone();
    t.nth("a click after going back", 0, move |e| e["kind"] == "click" && e["visit"] == id).await;
    t.go_history(&page.1, 1).await;
    let forward = t.nth("forward", 1, |e| e["kind"] == "visit.start" && e["via"] == "forward").await;
    assert!(forward["url"].as_str().unwrap().ends_with("/two"));

    // Reload.
    t.call(Some(&page.1), "Page.reload", json!({})).await;
    let reload = t.visit("reload", "/two").await;
    assert_eq!(t.end_of(&forward).await["how"], "reload");
    t.loaded(&reload).await;

    // A form, and a redirect that is one visit.
    t.click(&page, "#home").await;
    let home = t.nth("home again", 0, |e| e["kind"] == "visit.start" && e["via"] == "link" && e["url"].as_str().unwrap().ends_with('/')).await;
    t.loaded(&home).await;
    t.click(&page, "#submit").await;
    let sent = t.visit("link", "/two?q=").await;
    assert_eq!(t.end_of(&home).await["how"], "link");
    t.loaded(&sent).await;
    t.click(&page, "#home").await;
    let home = t.nth("home once more", 1, |e| e["kind"] == "visit.start" && e["via"] == "link" && e["url"].as_str().unwrap().ends_with('/')).await;
    t.loaded(&home).await;
    let before = t.all().iter().filter(|e| e["kind"] == "visit.start").count();
    t.click(&page, "#redirect").await;
    let redirected = t.visit("link", "/two?from=").await;
    t.loaded(&redirected).await;
    assert_eq!(t.all().iter().filter(|e| e["kind"] == "visit.start").count(), before + 1, "a redirect is one visit");
    t.click(&page, "#home").await;
    let home = t.nth("home a third time", 2, |e| e["kind"] == "visit.start" && e["via"] == "link" && e["url"].as_str().unwrap().ends_with('/')).await;
    t.loaded(&home).await;

    // A popup is a tab of its own; closing it ends its visit only.
    t.click(&page, "#pop").await;
    let popup = t.visit("new_tab", "/popup").await;
    assert_eq!(popup["tab"], "t2");
    assert_eq!(popup["from"], home["visit"]);
    let id = home["visit"].clone();
    t.nth("opening a tab is going somewhere", 0, move |e| e["kind"] == "answer" && e["visit"] == id && e["what"] == "navigated").await;
    t.loaded(&popup).await;
    let (target, _) = t.attach("page", "/popup").await;
    t.call(None, "Target.closeTarget", json!({"targetId": target})).await;
    assert_eq!(t.end_of(&popup).await["how"], "closed_tab");

    // A crash, and coming back from it.
    t.driver.send(Some(&page.1), "Page.crash", json!({}));
    assert_eq!(t.end_of(&home).await["how"], "crashed");
    t.driver.send(Some(&page.1), "Page.reload", json!({}));
    let again = t.nth("after the crash", 0, {
        let id = home["visit"].clone();
        move |e| e["kind"] == "visit.start" && e["via"] == "reload" && e["from"] == id
    })
    .await;
    t.loaded(&again).await;

    // A page inside Chrome still counts, but is not read.
    t.driver.send(Some(&page.1), "Page.navigate", json!({"url": "chrome://version/?x=SECRETinternal", "transitionType": "typed"}));
    let internal = t.nth("chrome's page", 0, |e| e["kind"] == "visit.start" && e["url"] == "chrome://version/").await;
    t.end_of(&again).await;
    sleep(Duration::from_millis(500)).await;

    t.control.send(Control::End).unwrap();
    assert_eq!(t.end_of(&internal).await["how"], "ended");
    assert_eq!(t.closed().await, None);
    let all = t.all();
    let read = all.iter().filter(|e| e["visit"] == internal["visit"] && !e["kind"].as_str().unwrap().starts_with("visit.") && e["kind"] != "health");
    assert_eq!(read.count(), 0, "nothing on Chrome's own pages is read");
    for start in all.iter().filter(|e| e["kind"] == "visit.start") {
        let ends = all.iter().filter(|e| e["kind"] == "visit.end" && e["visit"] == start["visit"]).count();
        assert_eq!(ends, 1, "every visit ends once: {start}");
    }
    t.nothing_leaked();
}

/// A strict policy, and a page that has broken everything it can reach.
const HOSTILE: &str = r#"<script nonce=n>
JSON.stringify = () => 'broken'; JSON.parse = () => null;
EventTarget.prototype.addEventListener = () => {};
window.MutationObserver = null; window.setTimeout = () => 0;
Object.prototype.toJSON = () => 'broken'; Array.prototype.toJSON = () => 'broken';
String.prototype.trim = () => 'broken'; performance.now = () => -1;
window.labSend = x => { window.stolen = x };
</script><title>Hostile</title><button id=here>here</button><br>
<iframe id=other src="http://localhost:OTHER/inner?k=SECRETframe" width=400 height=150></iframe>
<iframe id=near src="/near" width=400 height=150></iframe>"#;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn frames_of_both_kinds_on_a_page_that_fights_back() {
    let other = serve(HashMap::from([("/inner", html("<button id=deep>deep</button><a id=out href=/inner?step=2 >on</a>"))])).await;
    let mut hostile = html(&HOSTILE.replace("OTHER", &other.to_string()));
    hostile.headers.push_str(&format!("Content-Security-Policy: default-src 'none'; script-src 'nonce-n'; frame-src 'self' http://localhost:{other}\r\n"));
    let base = format!("http://127.0.0.1:{}", serve(HashMap::from([("/", hostile), ("/near", html("<button id=close>close</button>"))])).await);
    let Some(t) = Test::start(&format!("{base}/")).await else { return };
    let open = t.visit("open", "/").await;
    let page = t.attach("page", &base).await;

    t.click(&page, "#here").await;
    let here = t.nth("click", 0, |e| e["kind"] == "click" && e["el"]["id"] == "here").await;
    assert_eq!(here["visit"], open["visit"]);
    assert!(here["el"].get("frame").is_none());
    assert_eq!(t.eval(&page.1, "window.stolen === undefined && window.__lab === undefined").await, true, "the page cannot see the recorder");

    // The other site's frame is another process.
    let inner = t.attach("iframe", "/inner").await;
    let (fx, fy) = t.middle(&page.1, "#other").await;
    let (x, y) = t.middle(&inner.1, "#deep").await;
    let corner = (fx - 200.0, fy - 75.0);
    // On a busy machine Chrome may not yet route a click into the other process: the tester clicks again.
    for _ in 0..10 {
        t.click_at(&page.0, &page.1, (corner.0 + x, corner.1 + y)).await;
        sleep(Duration::from_millis(500)).await;
        if t.all().iter().any(|e| e["kind"] == "click" && e["el"]["id"] == "deep") {
            break;
        }
    }
    let deep = t.nth("click in the other site's frame", 0, |e| e["kind"] == "click" && e["el"]["id"] == "deep").await;
    let frame = deep["el"]["frame"].as_str().unwrap();
    assert!(frame.starts_with(&format!("http://localhost:{other}/inner?k=")) && !frame.contains("SECRET"), "{frame}");
    assert!(deep["xy"][1].as_f64().unwrap() < 150.0, "coordinates stay the frame's: {deep}");
    assert_eq!(deep["visit"], open["visit"]);
    t.nth("its answer", 0, |e| e["kind"] == "answer" && e["what"] == "nothing").await;

    // The same site's frame shares the page's process.
    let (fx, fy) = t.middle(&page.1, "#near").await;
    let at = t.eval(&page.1, "(()=>{const r=document.querySelector('#near').contentDocument.querySelector('#close').getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2]})()").await;
    t.click_at(&page.0, &page.1, (fx - 200.0 + at[0].as_f64().unwrap(), fy - 75.0 + at[1].as_f64().unwrap())).await;
    let near = t.nth("click in the near frame", 0, |e| e["kind"] == "click" && e["el"]["id"] == "close").await;
    assert_eq!(near["el"]["frame"], format!("{base}/near"));
    assert!(t.all().iter().all(|e| e["kind"] != "view" || e["page"][0].as_f64().unwrap() > 500.0), "a frame's window is not the page's view");
    let layouts = t.all().iter().filter(|e| e["kind"] == "layout").count();
    assert!(layouts >= 3, "the page and both frames: {layouts}");
    assert!(t.all().iter().all(|e| !e.to_string().contains("broken")));
    t.nothing_leaked();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn page_health_and_hundreds_of_events_a_second() {
    let body = r#"<title>Sick</title><img src=/missing.png><img src="http://127.0.0.1:1/refused.png">
<script>setTimeout(() => { throw new TypeError('SECRET message') }, 50);
Promise.reject(new RangeError('SECRET too')); setTimeout(() => { throw 'SECRET string' }, 60);
console.log('SECRET log'); fetch('/api?card=SECRETcard')</script>"#;
    let base = format!("http://127.0.0.1:{}", serve(HashMap::from([("/", html(body))])).await);
    let Some(t) = Test::start(&format!("{base}/?flood&slow")).await else { return };
    t.visit("open", "/").await;
    let health = |what: &'static str| move |e: &Value| e["kind"] == "health" && e["what"] == what;
    let load = t.nth("load", 0, health("load")).await;
    assert_eq!(load["status"], 200);
    assert!(load["ms"].as_u64().unwrap() < 10_000);
    t.nth("the flood's end", 999, |e| e["kind"] == "hover").await;
    let all = t.all();
    let order: Vec<u64> = all.iter().filter(|e| e["kind"] == "hover").map(|e| e["ms"].as_u64().unwrap()).collect();
    assert_eq!(order, (1..=1000).collect::<Vec<u64>>(), "all of them, in order");
    let times: Vec<u64> = all.iter().filter(|e| e["kind"] == "hover").map(|e| e["t"].as_u64().unwrap()).collect();
    let back = times.windows(2).map(|w| w[0].saturating_sub(w[1])).max().unwrap();
    eprintln!("largest step back in mapped time: {back} us, at {:?}", times.windows(2).position(|w| w[0].saturating_sub(w[1]) == back));
    assert_eq!(back, 0, "a page's times never run backwards");
    eprintln!("flood: worst clock uncertainty {} us, unmeasured messages {}", t.timing.worst_uncertainty_us.load(Ordering::Relaxed), t.timing.unmeasured.load(Ordering::Relaxed));
    let span = (times[999] - times[0]) as f64 / 1e6;
    eprintln!("1000 events in {span:.2} s of page time");
    assert!(span < 8.0);
    assert_eq!(t.nth("slow", 0, health("slow")).await["ms"], 321);
    t.nth("three errors", 2, health("script")).await;
    let mut scripts: Vec<String> = t.all().iter().filter(|e| health("script")(e)).map(|e| e["name"].as_str().unwrap().to_string()).collect();
    scripts.sort();
    assert_eq!(scripts, ["Error", "RangeError", "TypeError"]);
    t.nth("both missing images and the fetch", 2, health("request")).await;
    let requests: Vec<Value> = t.all().into_iter().filter(|e| health("request")(e)).collect();
    assert!(requests.iter().any(|r| r["status"] == 404 && r["res"] == "Image"), "{requests:?}");
    assert!(requests.iter().any(|r| r["error"].as_str().is_some_and(|e| e.starts_with("net::ERR_")) && r["host"] == "127.0.0.1:1"), "{requests:?}");
    t.nothing_leaked();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn page_time_is_on_the_agent_clock() {
    let base = format!("http://127.0.0.1:{}", serve(site()).await);
    let Some(t) = Test::start(&format!("{base}/")).await else { return };
    let mut visit = t.visit("open", "/").await;
    let page = t.attach("page", &base).await;
    let mut errors = Vec::new();
    for round in 0..3 {
        t.loaded(&visit).await;
        // The truth, measured the long way: the quickest of many exchanges.
        let mut best = (u64::MAX, 0i64);
        for _ in 0..40 {
            let sent = t.clock.now_us();
            let page_ms = t.eval(&page.1, "performance.timeOrigin+performance.now()").await.as_f64().unwrap();
            let got = t.clock.now_us();
            if got - sent < best.0 {
                best = (got - sent, (sent + (got - sent) / 2) as i64 - (page_ms * 1000.0) as i64);
            }
        }
        for _ in 0..4 {
            let before = t.all().iter().filter(|e| e["kind"] == "click").count();
            t.click(&page, "#quiet").await;
            let click = t.nth("click", before, |e| e["kind"] == "click").await;
            let page_ms: f64 = click["el"]["tag"].as_str().unwrap().parse().unwrap();
            errors.push(click["t"].as_i64().unwrap() - ((page_ms * 1000.0) as i64 + best.1));
        }
        if round < 2 {
            t.call(Some(&page.1), "Page.reload", json!({})).await;
            visit = t.nth("reload", round, |e| e["kind"] == "visit.start" && e["via"] == "reload").await;
        }
    }
    let worst = errors.iter().map(|e| e.abs()).max().unwrap();
    let mean = errors.iter().map(|e| e.abs()).sum::<i64>() / errors.len() as i64;
    eprintln!("worst clock uncertainty {} us", t.timing.worst_uncertainty_us.load(std::sync::atomic::Ordering::Relaxed));
    eprintln!("page clock error over {} clicks on 3 documents: mean {mean} us, worst {worst} us", errors.len());
    assert!(worst < 10_000, "{errors:?}");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_stuck_page_holds_nothing_up_and_a_killed_chrome_ends_the_test() {
    let body = r#"<title>Stuck</title><a id=pop href="http://localhost:OTHER/ok?x" target=_blank>popup</a>
<button id=hang onclick="for(;;){}">hang</button>
<button id=open onclick="window.open('/ok?w')">window</button><button id=alert onclick="alert('SECRET')">alert</button>"#;
    let fine = || html("<title>Fine</title><button id=quiet>quiet</button>");
    let other = serve(HashMap::from([("/ok", fine())])).await;
    let base = format!("http://127.0.0.1:{}", serve(HashMap::from([("/", html(&body.replace("OTHER", &other.to_string()))), ("/ok", fine())])).await);
    let Some(mut t) = Test::start(&format!("{base}/")).await else { return };
    let open = t.visit("open", "/").await;
    let page = t.attach("page", &base).await;
    t.loaded(&open).await;

    // A dialog is the tester's to answer.
    t.call(Some(&page.1), "Page.enable", json!({})).await;
    t.click(&page, "#alert").await;
    sleep(Duration::from_millis(500)).await;
    t.call(Some(&page.1), "Page.handleJavaScriptDialog", json!({"accept": true})).await;

    t.click(&page, "#open").await;
    let window = t.visit("new_tab", "/ok?w").await;
    t.loaded(&window).await;

    t.click(&page, "#pop").await;
    let popup = t.nth("popup", 1, |e| e["kind"] == "visit.start" && e["via"] == "new_tab").await;
    t.loaded(&popup).await;

    t.click(&page, "#hang").await;
    t.nth("the click that hung it", 0, |e| e["kind"] == "click" && e["el"]["id"] == "hang").await;
    // Another site is another process, which the loop does not hold.
    let other = t.attach("page", "/ok?x").await;
    let started = Instant::now();
    t.click(&other, "#quiet").await;
    let id = popup["visit"].clone();
    t.nth("the other tab goes on", 0, move |e| e["kind"] == "answer" && e["visit"] == id).await;
    assert!(started.elapsed() < Duration::from_secs(3));

    t.chrome.kill();
    assert_eq!(t.closed().await.as_deref(), Some("Chrome was closed."));
    for visit in [&open, &window, &popup] {
        assert_eq!(t.end_of(visit).await["how"], "closed_browser");
    }
    t.nothing_leaked();
}

#[tokio::test]
async fn nothing_listening_is_a_failure_not_a_hang() {
    let (_control, control_rx) = mpsc::unbounded_channel();
    let (out, mut out_rx) = mpsc::unbounded_channel();
    let options = Options { url: "http://127.0.0.1/".into(), salt: SALT.into(), clock: MonotonicClock::new(), recorder: web::RECORDER.into(), timing: Default::default() };
    web::run(1, options, control_rx, out).await;
    assert_eq!(out_rx.recv().await, Some(Out::Failed("Chrome could not be reached.".into())));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_chrome_closed_because_the_test_ended_is_ended_not_closed() {
    let base = format!("http://127.0.0.1:{}", serve(site()).await);
    let Some(mut t) = Test::start(&format!("{base}/")).await else { return };
    let open = t.visit("open", "/").await;
    // What a stopped session does: the service is told, then the helper closes Chrome.
    t.control.send(Control::End).unwrap();
    t.chrome.kill();
    assert_eq!(t.end_of(&open).await["how"], "ended");
    assert_eq!(t.closed().await, None);
}

const SEARCH: &str = r#"<title>Search</title><input id=q autocomplete=off><button id=quiet>quiet</button>
<script>q.addEventListener('input', () => { history.replaceState({}, '', q.value ? '/?q=' + q.value : '/'); document.title = 'Results for ' + q.value })</script>"#;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn typing_in_a_search_box_is_one_visit_to_what_was_typed() {
    let base = format!("http://127.0.0.1:{}", serve(HashMap::from([("/", html(SEARCH))])).await);
    let Some(t) = Test::start(&format!("{base}/")).await else { return };
    let open = t.visit("open", "/").await;
    let page = t.attach("page", &base).await;
    t.loaded(&open).await;
    t.click(&page, "#q").await;
    let mut last = 0;
    for letter in ["s", "h", "o", "e", "s"] {
        last = t.clock.now_us();
        t.call(Some(&page.1), "Input.dispatchKeyEvent", json!({"type": "keyDown", "key": letter, "text": letter})).await;
        t.call(Some(&page.1), "Input.dispatchKeyEvent", json!({"type": "keyUp", "key": letter})).await;
        sleep(Duration::from_millis(150)).await;
    }
    // A click before it has settled is a click on what was typed.
    t.click(&page, "#quiet").await;
    let found = t.visit("route", "/?q=").await;
    // Stamped with the last change, not 1.5 s later when it was known to have settled.
    let at = found["t"].as_u64().unwrap();
    assert!(at >= last && at - last < 1_000_000, "{at} after the last key at {last}");
    assert_eq!(found["title"], "Results for …");
    let click = t.nth("the click after typing", 0, |e| e["kind"] == "click" && e["el"]["id"] == "quiet").await;
    assert_eq!(click["visit"], found["visit"]);
    let of = click["t"].clone();
    let answer = t.nth("its answer", 0, move |e| e["kind"] == "answer" && e["of"] == of).await;
    assert_eq!(answer["visit"], found["visit"]);
    let all = t.all();
    assert_eq!(all.iter().filter(|e| e["kind"] == "visit.start").count(), 2, "{all:?}");
    let end = t.end_of(&open).await;
    assert_eq!((end["how"].as_str(), &end["to"], &end["t"]), (Some("route"), &found["url"], &found["t"]));
    let started = all.iter().position(|e| *e == found).unwrap();
    assert!(all[..started].iter().all(|e| e["visit"] == open["visit"]), "nothing of the new visit before its start");
    assert!(!serde_json::to_string(&all).unwrap().contains("shoes"));
}
