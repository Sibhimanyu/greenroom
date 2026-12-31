// What the recording, Recently deleted and account pages share: who is here, signing in, and a page of words.
"use strict";
(function (root) {
  root.RoomsPage = (net, run, page) => {
    const el = net.el, app = document.getElementById("app"), D = root.RoomsDraw;
    const S = root.RoomsShell;
    let head = null, who = null;
    const main = (...kids) => {
      if (!head || !head.isConnected) head = S.header(el, { on: page, who, signOut: () => net.signOut() });
      const body = el("main", { class: "page narrowpage" }, kids);
      app.replaceChildren(head, body);
      return body;
    };
    const only = (title, text, ...acts) => app.replaceChildren(S.full(el, "empty-room", el("h1", {}, title), text && el("p", {}, text), el("div", { class: "row" }, acts)));
    const yours = () => el("a", { class: "pill white", href: "/rooms/" }, "Your rooms");
    const retry = () => only("Can\u2019t reach Greenroom", "Check your connection.", el("button", { type: "button", class: "pill glass", onclick: () => location.reload() }, "Try again"), yours());
    async function signin() {
      only("Sign in", "Use the account that is on your Mac.");
      app.firstChild.append(el("div", { class: "box" }, el("div", { id: "signinBox", class: "signin" })));
      try { await net.signin("signinBox", location.pathname + location.search + location.hash); }
      catch (_) { app.firstChild.append(el("p", {}, "Couldn\u2019t load the sign-in form. Check your connection.")); }
    }
    app.replaceChildren(S.header(el, { on: page }), el("main", { class: "page narrowpage" }, root.GrLoad.ghost("rows")));
    net.me().then((me) => {
      if (me.error) return retry();
      if (!me.signedIn) return signin();
      who = me;
      run({ el, D, me, main, only, yours, retry, signin, api: root.GreenroomSignin.api, when: root.GreenroomSignin.when });
    });
  };
})(window);
