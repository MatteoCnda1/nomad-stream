/* Nomad Stream : page télé (/tv/).
 *
 * Pilotée entièrement à la télécommande : flèches, OK, Retour, touches Lecture/Pause.
 * Elle s'ouvre dans l'appli Nomad des télés Samsung (coque Tizen, tv/samsung/), ou dans le
 * navigateur d'une télé ou d'un ordinateur (souris acceptée).
 *
 * Écrite en JavaScript ES5 sans compilation : le navigateur des télés Samsung 2017 est un
 * Chrome 47 (ni modules, ni let/const, ni classes, ni async, ni URLSearchParams,
 * ni NodeList.forEach, ni String.padStart). `npm run check:tv` le vérifie.
 */
(function () {
  "use strict";

  var QS = location.search;
  var IN_APP = /[?&]app=1/.test(QS);
  var DEBUG = /[?&]debug=1/.test(QS);

  var K = {
    LEFT: 37, UP: 38, RIGHT: 39, DOWN: 40, ENTER: 13,
    BACK: 10009, BACKSPACE: 8, ESC: 27,
    PLAY: 415, PAUSE: 19, PLAYPAUSE: 10252, STOP: 413, FF: 417, RW: 412
  };

  // ---------------------------------------------------------------- Utilitaires

  function byId(id) { return document.getElementById(id); }

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = text;
    return e;
  }

  function clear(node) { while (node.firstChild) node.removeChild(node.firstChild); }

  function pad2(n) { return n < 10 ? "0" + n : String(n); }

  // 754 -> "12:34", 4354 -> "1:12:34"
  function clock(sec) {
    sec = Math.max(0, Math.floor(sec || 0));
    var h = Math.floor(sec / 3600);
    var m = Math.floor((sec % 3600) / 60);
    return (h ? h + ":" + pad2(m) : m) + ":" + pad2(sec % 60);
  }

  // Durée en millisecondes -> "1 h 52" ou "42 min"
  function duration(ms) {
    var m = Math.round((ms || 0) / 60000);
    if (m < 60) return m + " min";
    return Math.floor(m / 60) + " h " + pad2(m % 60);
  }

  function closest(e, cls) {
    while (e && e.nodeType === 1) {
      if (e.classList.contains(cls)) return e;
      e = e.parentNode;
    }
    return null;
  }

  function each(list, fn) { for (var i = 0; i < list.length; i++) fn(list[i], i); }

  function debug(type, data) {
    if (!DEBUG) return;
    try {
      var x = new XMLHttpRequest();
      x.open("POST", "/log", true);
      x.setRequestHeader("Content-Type", "application/json");
      x.send(JSON.stringify({ batch: [{ type: type, ms: Date.now(), data: data }] }));
    } catch (e) { /* journal facultatif */ }
  }
  window.onerror = function (m, src, line, col) { debug("erreur", { m: String(m), src: src, l: line, c: col }); };

  function request(method, url, body, cb) {
    var x = new XMLHttpRequest();
    x.open(method, url, true);
    x.timeout = 30000;
    if (body !== null && body !== undefined) x.setRequestHeader("Content-Type", "application/json");
    x.onload = function () {
      var data = null;
      try { data = JSON.parse(x.responseText); } catch (e) { /* réponse vide */ }
      if (x.status === 401) authRequired();
      cb(x.status >= 200 && x.status < 300 ? null : { status: x.status, data: data || {} }, data);
    };
    x.onerror = x.ontimeout = function () { cb({ status: 0, data: {} }, null); };
    x.send(body !== null && body !== undefined ? JSON.stringify(body) : null);
  }
  function getJSON(url, cb) { request("GET", url, null, cb); }
  function postJSON(url, body, cb) { request("POST", url, body, cb || function () {}); }

  function storeGet(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function storeSet(k, v) { try { localStorage.setItem(k, v); } catch (e) { /* stockage plein */ } }

  // Identifiant de l'appareil auprès de la passerelle (positions de lecture, sessions Plex)
  function deviceId() {
    var id = storeGet("nomad-device-id");
    if (id && /^[A-Za-z0-9-]{8,64}$/.test(id)) return id;
    id = "tv";
    for (var i = 0; i < 22; i++) id += Math.floor(Math.random() * 16).toString(16);
    storeSet("nomad-device-id", id);
    return id;
  }

  var toastTimer = null;
  function toast(text) {
    byId("toasttext").textContent = text;
    byId("toast").className = "show";
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { byId("toast").className = ""; }, 3500);
  }

  // Page dessinée pour 1920 x 1080 : réduite si la fenêtre est plus petite (navigateur, ordinateur)
  function fit() {
    var z = Math.min(window.innerWidth / 1920, window.innerHeight / 1080);
    document.body.style.zoom = z > 0.99 && z < 1.01 ? "" : String(z);
  }
  window.addEventListener("resize", fit);
  fit();

  // ---------------------------------------------------------------- Focus et navigation

  var focused = null;
  var layer = null; // zone où la navigation est confinée (lecteur, panneau) ; null : barre + page
  var lastInView = null; // dernier élément choisi dans la page (retour depuis la barre du haut)

  function focusables() {
    var root = layer || byId("app");
    var out = [];
    each(root.querySelectorAll(".f"), function (e) {
      if (e.offsetParent !== null) out.push(e); // masqués exclus
    });
    return out;
  }

  function setFocus(e, fromPointer) {
    if (!e) return;
    if (focused && focused !== e) focused.classList.remove("focus");
    focused = e;
    e.classList.add("focus");
    if (!layer && !closest(e, "nav-item")) lastInView = e;
    if (!fromPointer) reveal(e);
    if (e._onFocus) e._onFocus();
  }

  function focusFirst(root) {
    var list = (root || byId("app")).querySelectorAll(".f");
    for (var i = 0; i < list.length; i++) {
      if (list[i].offsetParent !== null && !closest(list[i], "nav-item")) return setFocus(list[i]);
    }
    if (list.length) setFocus(list[0]);
  }

  // Position verticale d'un élément dans un conteneur positionné
  function topIn(e, container) {
    var t = 0;
    while (e && e !== container) { t += e.offsetTop; e = e.offsetParent; }
    return t;
  }

  // Fait défiler la rangée et la page pour garder l'élément visible
  function reveal(e) {
    var strip = closest(e, "strip");
    if (strip) {
      var left = e.offsetLeft;
      var right = left + e.offsetWidth;
      var w = strip.clientWidth;
      if (right + 90 > strip.scrollLeft + w) strip.scrollLeft = right + 90 - w;
      if (left - 90 < strip.scrollLeft) strip.scrollLeft = Math.max(0, left - 90);
    }
    var view = byId("view");
    if (layer || !view.contains(e)) return lazyImages();
    var anchor = closest(e, "row") || e;
    var top = topIn(anchor, view);
    var h = anchor.offsetHeight;
    if (top - 150 < view.scrollTop) view.scrollTop = Math.max(0, top - 150);
    else if (top + h + 50 > view.scrollTop + 1080) view.scrollTop = top + h + 50 - 1080;
    if (top < 700) view.scrollTop = Math.min(view.scrollTop, Math.max(0, top - 150));
    byId("nav").classList.toggle("solid", view.scrollTop > 20);
    lazyImages();
  }

  // Navigation spatiale : l'élément le plus proche dans la direction demandée,
  // d'abord sur la même ligne (ou colonne), sinon sur la plus proche
  function move(dir) {
    var all = focusables();
    if (!all.length) return;
    if (!focused || all.indexOf(focused) < 0) return setFocus(all[0]);
    // La barre du haut reste à l'écran quand la page défile : on ne passe de l'une à l'autre
    // que par le haut de la page (Haut) ou depuis la barre (Bas, retour à l'élément quitté)
    var inNav = !!closest(focused, "nav-item");
    var list = [];
    each(all, function (e) { if (!!closest(e, "nav-item") === inNav) list.push(e); });
    if (inNav && dir === "up") return;
    if (inNav && dir === "down") {
      if (lastInView && byId("view").contains(lastInView) && lastInView.offsetParent !== null) return setFocus(lastInView);
      return focusFirst(byId("view"));
    }
    var a = focused.getBoundingClientRect();
    var horizontal = dir === "left" || dir === "right";
    var cands = [];
    for (var i = 0; i < list.length; i++) {
      var e = list[i];
      if (e === focused) continue;
      var b = e.getBoundingClientRect();
      var main;
      var cross;
      var overlap;
      if (dir === "left") { if (b.left + b.right >= a.left + a.right - 2) continue; main = a.left - b.right; }
      if (dir === "right") { if (b.left + b.right <= a.left + a.right + 2) continue; main = b.left - a.right; }
      if (dir === "up") { if (b.top + b.bottom >= a.top + a.bottom - 2) continue; main = a.top - b.bottom; }
      if (dir === "down") { if (b.top + b.bottom <= a.top + a.bottom + 2) continue; main = b.top - a.bottom; }
      if (horizontal) {
        cross = Math.abs((b.top + b.bottom) - (a.top + a.bottom)) / 2;
        overlap = b.top < a.bottom - 4 && b.bottom > a.top + 4;
      } else {
        cross = Math.abs((b.left + b.right) - (a.left + a.right)) / 2;
        overlap = b.left < a.right - 4 && b.right > a.left + 4;
      }
      cands.push({ e: e, r: b, main: Math.max(0, main), cross: cross, overlap: overlap });
    }
    if (!cands.length) {
      if (!inNav && !layer && dir === "up") {
        var tab = byId("nav").querySelector(".nav-item.current") || byId("nav").querySelector(".nav-item");
        if (tab && tab.offsetParent !== null) setFocus(tab);
      }
      return;
    }
    var pool = [];
    var j;
    if (horizontal) {
      for (j = 0; j < cands.length; j++) if (cands[j].overlap) pool.push(cands[j]);
      if (pool.length) {
        pool.sort(function (x, y) { return x.main - y.main; });
        return setFocus(pool[0].e);
      }
    }
    // Rangée la plus proche (les éléments à sa hauteur), puis le mieux aligné dans cette rangée
    var near = cands[0];
    for (j = 1; j < cands.length; j++) if (cands[j].main < near.main) near = cands[j];
    var n = near.r;
    pool = [];
    for (j = 0; j < cands.length; j++) {
      var r = cands[j].r;
      var same = horizontal ? r.left < n.right && r.right > n.left : r.top < n.bottom && r.bottom > n.top;
      if (same) pool.push(cands[j]);
    }
    pool.sort(function (x, y) { return x.cross - y.cross; });
    setFocus(pool[0].e);
  }

  function activate(e) {
    e = e || focused;
    if (e && e._action) e._action();
  }

  // Souris (navigateur d'ordinateur, pointeur du navigateur de la télé)
  document.addEventListener("mouseover", function (ev) {
    var t = closest(ev.target, "f");
    if (t && t !== focused && (!layer || layer.contains(t))) setFocus(t, true);
  });
  document.addEventListener("click", function (ev) {
    var t = closest(ev.target, "f");
    if (t && (!layer || layer.contains(t))) { setFocus(t, true); activate(t); }
  });

  // Chargement des images au fil du défilement (pas d'IntersectionObserver sur ces télés)
  function lazyImages() {
    var view = byId("view");
    var top = view.scrollTop;
    each(view.querySelectorAll("img[data-src]"), function (img) {
      var y = topIn(img, view);
      if (y < top - 600 || y > top + 2200) return;
      var strip = closest(img, "strip");
      if (strip) {
        var card = closest(img, "card");
        if (card && card.offsetLeft > strip.scrollLeft + 3200) return;
      }
      img.src = img.getAttribute("data-src");
      img.removeAttribute("data-src");
    });
  }

  // ---------------------------------------------------------------- Profils

  var profile = null;

  function setProfile(p) {
    profile = p;
    document.cookie = p
      ? "nomad_profile=" + p.id + "; path=/; max-age=31536000"
      : "nomad_profile=; path=/; max-age=0";
    if (p) storeSet("nomad-tv-profile", p.id);
  }

  function avatar(p) {
    var a = el("div", "avatar", (p.name || "?").charAt(0).toUpperCase());
    a.style.backgroundColor = /^#[0-9a-fA-F]{6}$/.test(p.color || "") ? p.color : "#e5131d";
    return a;
  }

  // ---------------------------------------------------------------- Écrans et historique

  var stack = [];
  var current = null;

  function show(name, args, opts) {
    opts = opts || {};
    if (opts.root) stack = [];
    else if (current && !opts.replace) {
      current.focusKey = focused ? focused.getAttribute("data-k") : null;
      current.scroll = byId("view").scrollTop;
      stack.push(current);
    }
    current = { name: name, args: args || {} };
    render(current, false);
  }

  function back() {
    if (stack.length) {
      current = stack.pop();
      render(current, true);
      return;
    }
    // Écran de départ : Retour remonte d'abord à la barre du haut, puis quitte l'appli
    if (focused && closest(focused, "nav-item")) return exitApp();
    var tab = byId("nav").querySelector(".nav-item.current");
    if (tab && tab.offsetParent !== null) setFocus(tab);
    else exitApp();
  }

  function exitApp() {
    if (window.NomadAndroid) { window.NomadAndroid.exit(); return; } // appli Android TV (tv/android/)
    if (IN_APP && window.parent !== window) window.parent.postMessage("nomad:exit", "*");
    else {
      try { window.tizen.application.getCurrentApplication().exit(); } catch (e) { /* navigateur */ }
    }
  }

  function render(entry, restoring) {
    var view = byId("view");
    clear(view);
    view.scrollTop = 0;
    focused = null;
    SCREENS[entry.name](view, entry.args, function ready() {
      if (entry !== current) return;
      var target = null;
      if (restoring && entry.focusKey) target = view.querySelector('[data-k="' + entry.focusKey + '"]');
      if (restoring && entry.scroll) view.scrollTop = entry.scroll;
      if (target) setFocus(target);
      else focusFirst(view);
      lazyImages();
    });
  }

  // Le même écran, avec ses données à jour (après une lecture)
  function refresh() {
    if (!current) return;
    current.focusKey = focused ? focused.getAttribute("data-k") : null;
    current.scroll = byId("view").scrollTop;
    render(current, true);
  }

  function loading(view, text) {
    clear(view);
    view.appendChild(el("div", "loading", text || "Chargement…"));
  }

  function failure(view, text, retry) {
    clear(view);
    var box = el("div", "empty");
    box.appendChild(el("div", null, text));
    var b = button("Réessayer", retry, "primary");
    b.style.marginTop = "40px";
    box.appendChild(b);
    view.appendChild(box);
    setFocus(b);
  }

  function button(label, action, extra) {
    var b = el("div", "btn f" + (extra ? " " + extra : ""), label);
    b._action = action;
    return b;
  }

  var authShown = false;
  function authRequired() {
    if (authShown) return;
    authShown = true;
    var view = byId("view");
    byId("nav").className = "hidden";
    clear(view);
    var box = el("div", "empty");
    box.appendChild(el("div", null, "Nomad demande un code d'accès."));
    box.appendChild(el("div", null, "La télé ne sait pas encore le saisir : désactivez le code d'accès de la passerelle pour l'utiliser ici."));
    view.appendChild(box);
  }

  // Demandes de films et séries acceptées par ce serveur (Seerr configuré) : null tant qu'inconnu
  var canRequest = null;
  function checkRequests(cb) {
    getJSON("/api/request/status", function (err, d) {
      if (!err) canRequest = !!(d && d.enabled);
      cb();
    });
  }

  // Barre du haut : Accueil, Films, Séries, Animés, Rechercher, Demander, profil
  function nav(currentTab) {
    var n = byId("nav");
    clear(n);
    n.className = "";
    n.appendChild(el("div", "logo", "Nomad"));
    var tabs = [["home", "Accueil"], ["movies", "Films"], ["shows", "Séries"], ["anime", "Animés"], ["search", "Rechercher"]];
    if (canRequest) tabs.push(["ask", "Demander"]);
    each(tabs, function (t) {
      var b = el("div", "tab f nav-item" + (t[0] === currentTab ? " current" : ""), t[1]);
      b.setAttribute("data-k", "nav-" + t[0]);
      b._action = function () {
        if (t[0] === "home" || t[0] === "search" || t[0] === "ask") show(t[0], {}, { root: true });
        else show("grid", { kind: t[0] }, { root: true });
      };
      n.appendChild(b);
    });
    n.appendChild(el("div", "spacer"));
    if (profile) {
      var who = el("div", "who f nav-item");
      who.setAttribute("data-k", "nav-profile");
      who.appendChild(avatar(profile));
      who.appendChild(el("span", null, profile.name));
      who._action = function () { show("profiles", { force: true }, { root: true }); };
      n.appendChild(who);
    }
  }

  function hideNav() { byId("nav").className = "hidden"; }

  // Vignette d'un film, d'une série ou d'un épisode
  function card(item, o) {
    var c = el("div", "card f" + (o.wide ? " wide" : ""));
    c.setAttribute("data-k", (o.key || "i") + item.id);
    var pic = el("div", "pic");
    var src = o.image || item.thumb;
    if (src) {
      var img = el("img");
      img.setAttribute("data-src", src);
      img.onerror = function () { img.style.visibility = "hidden"; };
      pic.appendChild(img);
    } else {
      pic.appendChild(el("div", "ph", item.title));
    }
    var pct = item.progressPercent || 0;
    if (o.progress && pct > 0 && pct < 100) {
      var bar = el("div", "bar");
      var fill = el("i");
      fill.style.width = Math.max(3, pct) + "%";
      bar.appendChild(fill);
      pic.appendChild(bar);
    }
    if (o.seen && item.watched) pic.appendChild(el("div", "seen", "✓"));
    c.appendChild(pic);
    var t = el("div", "t");
    t.appendChild(el("b", null, o.title || item.title));
    if (o.sub) t.appendChild(document.createTextNode(" " + o.sub));
    c.appendChild(t);
    c._action = o.action;
    return c;
  }

  function row(title, items) {
    var r = el("div", "row");
    r.appendChild(el("h2", null, title));
    var s = el("div", "strip");
    s.style.position = "relative";
    each(items, function (c) { s.appendChild(c); });
    r.appendChild(s);
    return r;
  }

  function episodeLabel(item) {
    if (item.seasonNumber === undefined || item.seasonNumber === null) return "";
    return "S" + item.seasonNumber + " · É" + item.episodeNumber;
  }

  function openItem(item) {
    if (item.type === "show") show("show", { id: item.id });
    else if (item.type === "movie") show("movie", { id: item.id });
    else if (item.type === "episode") play(item.id, {});
  }

  var SCREENS = {};

  // « Qui regarde ? »
  SCREENS.profiles = function (view, args, ready) {
    hideNav();
    loading(view);
    getJSON("/api/profiles", function (err, data) {
      var list = (data && data.profiles) || [];
      if (err && err.status !== 404) return failure(view, "La passerelle Nomad ne répond pas.", function () { show("profiles", args, { replace: true }); });
      if (!list.length) {
        setProfile(null);
        return checkRequests(function () { show("home", {}, { root: true }); });
      }
      var last = storeGet("nomad-tv-profile");
      if (list.length === 1 && !args.force) {
        setProfile(list[0]);
        return checkRequests(function () { show("home", {}, { root: true }); });
      }
      clear(view);
      var box = el("div", "profiles");
      box.appendChild(el("h1", null, "Qui regarde ?"));
      var target = null;
      each(list, function (p) {
        var c = el("div", "profile f");
        c.setAttribute("data-k", p.id);
        c.appendChild(avatar(p));
        c.appendChild(el("div", null, p.name));
        c._action = function () {
          setProfile(p);
          if (canRequest !== null) return show("home", {}, { root: true });
          checkRequests(function () { show("home", {}, { root: true }); });
        };
        if (p.id === last) target = c;
        box.appendChild(c);
      });
      view.appendChild(box);
      ready();
      if (target) setFocus(target);
    });
  };

  // Accueil : reprendre, ajouts récents
  SCREENS.home = function (view, args, ready) {
    nav("home");
    loading(view);
    var entry = current;
    getJSON("/api/hubs", function (err, d) {
      if (entry !== current) return;
      if (err) return failure(view, "Impossible de charger l'accueil.", refresh);
      clear(view);
      var s = el("div", "screen");
      var resume = [];
      each(d.onDeck || [], function (it) {
        var ep = it.type === "episode";
        resume.push(card(it, {
          key: "d", wide: true, progress: true,
          image: ep ? (it.thumb || it.art) : (it.art || it.thumb),
          title: ep ? (it.grandparentTitle || it.title) : it.title,
          sub: ep ? episodeLabel(it) : (it.year ? String(it.year) : ""),
          action: function () { play(it.id, {}); }
        }));
      });
      if (resume.length) s.appendChild(row("Reprendre", resume));
      var movies = [];
      each(d.recentMovies || [], function (it) {
        movies.push(card(it, { key: "m", progress: true, seen: true, sub: it.year ? String(it.year) : "", action: function () { openItem(it); } }));
      });
      if (movies.length) s.appendChild(row("Films ajoutés récemment", movies));
      function showRow(title, list, key) {
        var cards = [];
        each(list || [], function (it) {
          cards.push(card(it, { key: key, sub: it.year ? String(it.year) : "", action: function () { show("show", { id: it.id }); } }));
        });
        if (cards.length) s.appendChild(row(title, cards));
        return cards.length;
      }
      var shows = showRow("Séries ajoutées récemment", d.recentSeries || d.recentShows, "s");
      shows += showRow("Animés ajoutés récemment", d.recentAnime, "a");
      if (!resume.length && !movies.length && !shows) s.appendChild(el("div", "empty", "Rien à afficher pour l'instant."));
      view.appendChild(s);
      ready();
    });
  };

  // Tous les films, toutes les séries ou tous les animés, par pages
  var KINDS = {
    movies: { title: "Films", count: " films", url: "/api/movies?" },
    shows: { title: "Séries", count: " séries", url: "/api/shows?kind=series&" },
    anime: { title: "Animés", count: " animés", url: "/api/shows?kind=anime&" }
  };
  var SORTS = [["addedAt:desc", "Récemment ajoutés"], ["titleSort:asc", "Titre A → Z"], ["year:desc", "Année"]];
  SCREENS.grid = function (view, args, ready) {
    var kind = KINDS[args.kind] ? args.kind : "movies";
    nav(kind);
    var sort = storeGet("nomad-tv-sort-" + kind) || "addedAt:desc";
    var entry = current;
    var s = el("div", "screen");
    var head = el("div", "grid-head");
    head.appendChild(el("h1", null, KINDS[kind].title));
    each(SORTS, function (o) {
      var b = button(o[1], function () {
        storeSet("nomad-tv-sort-" + kind, o[0]);
        show("grid", args, { replace: true });
      }, "small" + (o[0] === sort ? " selected" : ""));
      b.setAttribute("data-k", "sort-" + o[0]);
      head.appendChild(b);
    });
    var count = el("div", "count", "");
    head.appendChild(count);
    s.appendChild(head);
    var grid = el("div", "grid");
    s.appendChild(grid);
    loading(view);
    var loaded = 0;
    var total = Infinity;
    var busy = false;
    var first = true;
    function more() {
      if (busy || loaded >= total) return;
      busy = true;
      var url = KINDS[kind].url + "offset=" + loaded + "&limit=60&sort=" + encodeURIComponent(sort);
      getJSON(url, function (err, d) {
        busy = false;
        if (entry !== current) return;
        if (err) {
          if (first) failure(view, "Impossible de charger la liste.", refresh);
          return;
        }
        total = d.totalSize || 0;
        count.textContent = total + KINDS[kind].count;
        each(d.items || [], function (it) {
          var index = loaded;
          var c = card(it, { key: "g", progress: true, seen: kind === "movies", sub: it.year ? String(it.year) : "", action: function () { openItem(it); } });
          c._onFocus = function () { if (index >= loaded - 14) more(); };
          grid.appendChild(c);
          loaded++;
        });
        if (!d.items || !d.items.length) total = loaded;
        if (first) {
          first = false;
          clear(view);
          view.appendChild(s);
          if (!loaded) grid.appendChild(el("div", "empty", "Aucun titre."));
          ready();
        } else {
          lazyImages();
        }
      });
    }
    more();
  };

  // Fiche d'un film
  SCREENS.movie = function (view, args, ready) {
    hideNav();
    loading(view);
    var entry = current;
    getJSON("/api/metadata/" + encodeURIComponent(args.id), function (err, m) {
      if (entry !== current) return;
      if (err) return failure(view, "Impossible d'ouvrir ce film.", refresh);
      clear(view);
      var d = detailFrame(m);
      var actions = el("div", "actions");
      if (m.missing) {
        actions.appendChild(el("div", "meta", "Le fichier de ce film n'est plus sur le serveur."));
      } else if (m.viewOffset > 5000 && !m.watched) {
        actions.appendChild(button("▶  Reprendre à " + clock(m.viewOffset / 1000), function () { play(m.id, { media: m }); }, "primary"));
        actions.appendChild(button("Depuis le début", function () { play(m.id, { media: m, from: 0 }); }));
      } else {
        actions.appendChild(button("▶  Lecture", function () { play(m.id, { media: m, from: 0 }); }, "primary"));
      }
      d.info.appendChild(actions);
      view.appendChild(d.root);
      ready();
    });
  };

  function detailFrame(m) {
    var root = el("div", "detail");
    if (m.art) {
      var bg = el("div", "backdrop");
      bg.style.backgroundImage = "url(\"" + m.art + "\")";
      root.appendChild(bg);
    }
    root.appendChild(el("div", "shade"));
    root.appendChild(el("div", "shade2"));
    var info = el("div", "info");
    info.appendChild(el("h1", null, m.title));
    var meta = el("div", "meta");
    var bits = [];
    if (m.year) bits.push(String(m.year));
    if (m.type === "movie" && m.duration) bits.push(duration(m.duration));
    if (m.rating) bits.push("★ " + String(Math.round(m.rating * 10) / 10).replace(".", ","));
    if (m.contentRating) bits.push(m.contentRating);
    if (m.genres && m.genres.length) bits.push(m.genres.slice(0, 3).join(", "));
    each(bits, function (b) { meta.appendChild(el("span", null, b)); });
    info.appendChild(meta);
    if (m.summary) info.appendChild(el("div", "summary", m.summary));
    root.appendChild(info);
    return { root: root, info: info };
  }

  // Épisode proposé par le bouton principal : même règle que l'appli (src/utils/episodes.ts) :
  // - le dernier regardé, s'il est entamé : on le reprend ;
  // - sinon le premier non vu après lui, ou à défaut le premier non vu de la série ;
  // - série entièrement vue : on la revoit, en partant de l'épisode qui suit le dernier revu.
  // Les épisodes spéciaux (saison 0) ne sont proposés que si on vient d'en entamer un.
  function pickUpNext(episodes) {
    if (!episodes.length) return null;
    var regular = [];
    each(episodes, function (e) { if (e.seasonNumber !== 0) regular.push(e); });
    var pool = regular.length ? regular : episodes;
    var started = function (e) { return e.progressPercent > 0; };
    var latest = null;
    each(episodes, function (e) {
      if (!e.watched && !started(e)) return;
      if (!latest || (e.lastViewedAt || 0) >= (latest.lastViewedAt || 0)) latest = e;
    });
    if (!latest) return { episode: pool[0], action: "play" };
    if (started(latest)) return { episode: latest, action: "resume" };
    var after = pool.slice(pool.indexOf(latest) + 1);
    var next = null;
    var i;
    for (i = 0; i < after.length && !next; i++) if (!after[i].watched) next = after[i];
    for (i = 0; i < pool.length && !next; i++) if (!pool[i].watched) next = pool[i];
    if (next) return { episode: next, action: started(next) ? "resume" : "play" };
    return { episode: after[0] || pool[0], action: "replay" };
  }

  // Saisons dans l'ordre, les épisodes spéciaux en dernier
  function sortSeasons(seasons) {
    return seasons.slice().sort(function (a, b) {
      return (a.seasonNumber === 0 ? 1 : 0) - (b.seasonNumber === 0 ? 1 : 0) || a.seasonNumber - b.seasonNumber;
    });
  }

  // Fiche d'une série : saisons et épisodes
  SCREENS.show = function (view, args, ready) {
    hideNav();
    loading(view);
    var entry = current;
    getJSON("/api/shows/" + encodeURIComponent(args.id), function (err, d) {
      if (entry !== current) return;
      if (err || !d || !d.show) return failure(view, "Impossible d'ouvrir cette série.", refresh);
      clear(view);
      var episodes = d.episodes || [];
      var seasons = sortSeasons(d.seasons || []);
      var pick = pickUpNext(episodes);
      var up = pick && pick.episode;
      var frame = detailFrame(d.show);
      var actions = el("div", "actions");
      if (up) {
        var verb = { resume: "Reprendre ", play: "Regarder ", replay: "Revoir " }[pick.action];
        var b = button("▶  " + verb + episodeLabel(up), function () { play(up.id, pick.action === "resume" ? {} : { from: 0 }); }, "primary");
        b.setAttribute("data-k", "up");
        actions.appendChild(b);
      } else {
        actions.appendChild(el("div", "meta", "Aucun épisode disponible."));
      }
      frame.info.appendChild(actions);
      var tabs = el("div", "seasons");
      var epRow = el("div", "row");
      epRow.style.marginTop = "10px";
      var shown = args.season !== undefined ? args.season : (up ? up.seasonNumber : (seasons[0] && seasons[0].seasonNumber));
      var timer = null;
      function drawEpisodes(n) {
        shown = n;
        args.season = n;
        clear(epRow);
        var cards = [];
        each(episodes, function (e) {
          if (e.seasonNumber !== n) return;
          cards.push(card(e, {
            key: "e", wide: true, progress: true, seen: true,
            title: "É" + e.episodeNumber + " · " + e.title,
            sub: e.duration ? duration(e.duration) : "",
            action: function () { play(e.id, {}); }
          }));
        });
        var r = row("", cards);
        r.removeChild(r.firstChild);
        while (r.firstChild) epRow.appendChild(r.firstChild);
        each(tabs.querySelectorAll(".btn"), function (t) {
          if (t.getAttribute("data-n") === String(n)) t.classList.add("selected");
          else t.classList.remove("selected");
        });
        lazyImages();
      }
      each(seasons, function (se) {
        var t = button(se.seasonNumber === 0 ? "Épisodes spéciaux" : (se.title || "Saison " + se.seasonNumber), function () { drawEpisodes(se.seasonNumber); }, "small");
        t.setAttribute("data-k", "season-" + se.seasonNumber);
        t.setAttribute("data-n", String(se.seasonNumber));
        // Passer sur une saison affiche ses épisodes
        t._onFocus = function () {
          clearTimeout(timer);
          timer = setTimeout(function () { if (shown !== se.seasonNumber) drawEpisodes(se.seasonNumber); }, 250);
        };
        tabs.appendChild(t);
      });
      var wrap = el("div", "row");
      wrap.appendChild(tabs);
      wrap.appendChild(epRow);
      frame.root.appendChild(wrap);
      view.appendChild(frame.root);
      if (shown !== undefined) drawEpisodes(shown);
      ready();
    });
  };

  // Clavier à l'écran, commun à « Rechercher » et « Demander ». Lettres dans l'ordre alphabétique,
  // plus simple à parcourir à la télécommande qu'un clavier de machine à écrire.
  var KEY_ROWS = ["ABCDEFGHIJKLM", "NOPQRSTUVWXYZ", "0123456789"];
  var MAX_QUERY = 60;

  // Écran de recherche : `o.search(q, cb)` rend la liste des blocs à afficher sous le clavier
  function searchScreen(view, args, ready, o) {
    nav(o.tab);
    clear(view);
    var entry = current;
    var token = 0;
    var timer = null;
    var s = el("div", "screen");
    var field = el("div", "field");
    var results = el("div", "results");
    function draw() {
      field.className = "field" + (args.q ? "" : " none");
      field.textContent = args.q || o.placeholder;
    }
    function run(done) {
      var mine = ++token;
      var q = (args.q || "").replace(/^\s+|\s+$/g, "");
      if (q.length < 2) {
        clear(results);
        results.appendChild(el("div", "hint", o.hint));
        if (done) done();
        return;
      }
      // Les résultats précédents restent affichés pendant la frappe
      if (!results.querySelector(".card")) {
        clear(results);
        results.appendChild(el("div", "hint", "Recherche…"));
      }
      o.search(q, function (err, blocks) {
        if (mine !== token || entry !== current) return;
        clear(results);
        if (err) results.appendChild(el("div", "hint", "La recherche ne répond pas. Réessayez dans un instant."));
        each(blocks || [], function (b) { results.appendChild(b); });
        lazyImages();
        if (done) done();
      });
    }
    function type(q) {
      args.q = q.slice(0, MAX_QUERY);
      draw();
      clearTimeout(timer);
      timer = setTimeout(run, 450);
    }
    var keys = el("div", "keys");
    each(KEY_ROWS, function (letters, i) {
      var line = el("div", "line");
      each(letters.split(""), function (ch) {
        var k = el("div", "key f", ch);
        k.setAttribute("data-k", "key-" + ch);
        k._action = function () { type((args.q || "") + ch); };
        line.appendChild(k);
      });
      if (i === 2) {
        each([
          ["Espace", function () { if (args.q && !/ $/.test(args.q)) type(args.q + " "); }],
          ["Effacer", function () { type((args.q || "").slice(0, -1)); }],
          ["Tout effacer", function () { type(""); }]
        ], function (b, j) {
          var w = el("div", "key long f", b[0]);
          w.setAttribute("data-k", "key-cmd" + j);
          w._action = b[1];
          line.appendChild(w);
        });
      }
      keys.appendChild(line);
    });
    s.appendChild(field);
    s.appendChild(keys);
    s.appendChild(results);
    view.appendChild(s);
    draw();
    // Retour d'une fiche : résultats redessinés avant de rendre le focus à l'élément quitté
    run(ready);
  }

  function hintBlock(text) { return el("div", "hint", text); }

  // Recherche dans la bibliothèque ; ce qui n'y est pas se demande d'ici
  SCREENS.search = function (view, args, ready) {
    searchScreen(view, args, ready, {
      tab: "search",
      placeholder: "Quel film ou quelle série ?",
      hint: "Choisissez les premières lettres du titre avec les flèches et OK.",
      search: function (q, cb) {
        getJSON("/api/search?types=movie,show&q=" + encodeURIComponent(q), function (err, d) {
          if (err) return cb(err);
          var blocks = [];
          function add(title, list, key) {
            var cards = [];
            each(list || [], function (it) {
              if (cards.length >= 30) return;
              cards.push(card(it, { key: key, sub: it.year ? String(it.year) : "", action: function () { openItem(it); } }));
            });
            if (cards.length) blocks.push(row(title, cards));
          }
          // Le type du meilleur résultat d'abord
          var showsFirst = d.top && d.top.type === "show";
          if (showsFirst) add("Séries et animés", d.shows, "s");
          add("Films", d.movies, "m");
          if (!showsFirst) add("Séries et animés", d.shows, "s");
          if (!blocks.length) blocks.push(hintBlock("Rien dans Nomad pour « " + q + " »."));
          if (canRequest) {
            var ask = el("div", "askline");
            var b = button("Pas trouvé ? Demander « " + q + " »", function () { show("ask", { q: q }); });
            b.setAttribute("data-k", "ask");
            ask.appendChild(b);
            blocks.push(ask);
          }
          cb(null, blocks);
        });
      }
    });
  };

  var STATUS = {
    none: "À demander", pending: "En attente", processing: "En cours",
    partial: "En partie", available: "Disponible", blocked: "Bloqué"
  };

  // Demander un film ou une série absent de Nomad (Seerr, puis Radarr ou Sonarr)
  SCREENS.ask = function (view, args, ready) {
    searchScreen(view, args, ready, {
      tab: "ask",
      placeholder: "Quel titre voulez-vous demander ?",
      hint: "Écrivez le titre d'un film ou d'une série qui n'est pas dans Nomad.",
      search: function (q, cb) {
        getJSON("/api/request/search?q=" + encodeURIComponent(q), function (err, d) {
          if (err) return cb(err);
          var grid = el("div", "grid");
          each((d && d.results) || [], function (r) {
            var c = card({ id: r.type + r.tmdbId, title: r.title, thumb: r.poster }, {
              key: "q",
              sub: (r.type === "movie" ? "Film" : "Série") + (r.year ? " · " + r.year : ""),
              action: function () { show("request", { item: r }); }
            });
            c.querySelector(".pic").appendChild(el("div", "badge " + r.status, STATUS[r.status] || ""));
            grid.appendChild(c);
          });
          cb(null, [grid.firstChild ? grid : hintBlock("Aucun titre trouvé pour « " + q + " ».")]);
        });
      }
    });
  };

  // Fiche d'un titre à demander : un bouton pour un film, un bouton par saison pour une série
  SCREENS.request = function (view, args, ready) {
    hideNav();
    loading(view);
    var entry = current;
    if (args.item.type === "movie") return draw(args.item);
    getJSON("/api/request/show/" + args.item.tmdbId, function (err, d) {
      if (entry !== current) return;
      if (err || !d) return failure(view, "Impossible d'ouvrir cette série.", refresh);
      draw(d);
    });

    function send(body, button, done) {
      if (button._busy) return;
      button._busy = true;
      var label = button.textContent;
      button.textContent = "Envoi…";
      request("POST", "/api/request", body, function (err, d) {
        button._busy = false;
        if (err) {
          button.textContent = label;
          toast((err.data && err.data.error) || "La demande n'est pas partie. Réessayez.");
          return;
        }
        toast("C'est demandé ! Le titre arrivera dans Nomad une fois téléchargé.");
        done((d && d.status) || "pending");
      });
    }

    function draw(m) {
      clear(view);
      var isShow = m.type === "show";
      var frame = detailFrame({ title: m.title, year: m.year, type: m.type, summary: m.overview });
      if (m.poster) {
        var img = el("img", "poster");
        img.src = m.poster.replace("/w342/", "/w500/");
        frame.root.appendChild(img);
      }
      var actions = el("div", "actions");
      frame.info.appendChild(actions);
      if (m.plexId) {
        actions.appendChild(button("▶  Ouvrir dans Nomad", function () { show(isShow ? "show" : "movie", { id: m.plexId }); }, "primary"));
      }
      if (!isShow) {
        var done = {
          available: "Ce film est déjà dans Nomad.", partial: "Ce film est déjà dans Nomad.",
          blocked: "Ce film ne peut pas être demandé."
        };
        if (m.status === "none") {
          var ask = button("Demander ce film", function () {
            send({ type: "movie", tmdbId: m.tmdbId }, ask, function (status) {
              m.status = status;
              draw(m);
            });
          }, "primary");
          actions.appendChild(ask);
        } else {
          actions.appendChild(el("div", "meta", done[m.status] || "Déjà demandé : il arrivera dans Nomad une fois téléchargé."));
        }
      } else if (!m.seasons.length) {
        actions.appendChild(el("div", "meta", "Aucune saison annoncée pour l'instant."));
      } else {
        each(m.seasons, function (se) {
          var name = se.name + " · " + se.episodes + " épisode" + (se.episodes > 1 ? "s" : "");
          var line = button("", function () {
            if (se.status !== "none") return toast(se.name + " : " + (STATUS[se.status] || "").toLowerCase());
            send({ type: "show", tmdbId: m.tmdbId, seasons: [se.number] }, line, function (status) {
              se.status = status;
              label();
            });
          }, "season");
          function label() {
            line.textContent = se.status === "none" ? "Demander " + name : name + " · " + STATUS[se.status];
            line.classList.toggle("done", se.status !== "none");
          }
          line.setAttribute("data-k", "ask-" + se.number);
          label();
          actions.appendChild(line);
        });
      }
      // Un film déjà demandé n'a pas d'autre bouton : il en faut un pour garder la télécommande utile
      if (!actions.querySelector(".f")) actions.appendChild(button("Retour", back));
      view.appendChild(frame.root);
      ready();
    }
  };

  // ---------------------------------------------------------------- Lecteur

  var video = byId("video");
  var P = { open: false, loadId: 0 };
  var txAvailable = null; // null : pas encore demandé
  var preferHlsJs = false; // le lecteur intégré a échoué une fois : hls.js pour la suite

  function playerEl(id) { return byId(id); }

  // Langue préférée du profil (profile.lang, ex. "fr") : piste audio dans cette langue si le titre
  // en a une (sans sous-titres), sinon sous-titres complets dans cette langue sur l'audio d'origine
  var LANG_CODES = { fr: ["fr", "fre", "fra"], en: ["en", "eng"], es: ["es", "spa"], it: ["it", "ita"], de: ["de", "ger", "deu"] };
  var LANG_NAMES = { fr: /fran[cç]ais|french/i, en: /anglais|english/i, es: /espagnol|spanish|espa[nñ]ol/i, it: /italien|italian/i, de: /allemand|german|deutsch/i };
  var REGIONAL = /canada|qu[ée]bec|vfq/i;
  function inLang(x, lang) {
    var codes = LANG_CODES[lang] || [lang];
    if (codes.indexOf(String(x.languageCode || "").toLowerCase()) >= 0) return true;
    var re = LANG_NAMES[lang];
    return !!(re && (re.test(x.language || "") || (x.languageCode === "und" && re.test(x.title || ""))));
  }
  function preferredTracks(m, audio, subtitle) {
    var lang = profile && profile.lang;
    if (!lang) return { audio: audio, subtitle: subtitle };
    var cur = null, found = null;
    each(m.audioStreams || [], function (x) {
      if (x.id === audio) cur = x;
      // Version de France préférée à celle du Québec quand les deux existent
      if (inLang(x, lang) && (found === null || (REGIONAL.test(found.title || "") && !REGIONAL.test(x.title || "")))) found = x;
    });
    if (cur && inLang(cur, lang)) return { audio: audio, subtitle: null };
    if (found) return { audio: found.id, subtitle: null };
    var full = null, forced = null;
    each(m.subtitleStreams || [], function (x) {
      if (!inLang(x, lang)) return;
      if (x.forced || /forc/i.test(x.title || "")) { if (forced === null) forced = x; }
      else if (full === null) full = x;
    });
    var sub = full || forced;
    return { audio: audio, subtitle: sub ? sub.id : subtitle };
  }

  function play(id, opts) {
    openPlayer();
    centerSpinner("Préparation…");
    var token = ++P.loadId;
    function go(m) {
      if (token !== P.loadId || !P.open) return;
      P.media = m;
      var a = null;
      var s = null;
      each(m.audioStreams || [], function (x) { if (x.selected && a === null) a = x.id; });
      if (a === null && m.audioStreams && m.audioStreams.length) a = m.audioStreams[0].id;
      each(m.subtitleStreams || [], function (x) { if (x.selected && s === null) s = x.id; });
      var pref = preferredTracks(m, a, s);
      P.defaultAudio = a;
      a = pref.audio;
      s = pref.subtitle;
      P.audio = a;
      P.subtitle = s;
      P.dirty = false;
      P.restarts = [];
      var resumeAt = m.viewOffset > 5000 && !m.watched ? m.viewOffset / 1000 : 0;
      playerEl("ptitle").textContent = m.type === "episode" ? (m.grandparentTitle || m.title) : m.title;
      playerEl("psub").textContent = m.type === "episode"
        ? episodeLabel(m) + " · " + m.title
        : (m.year ? String(m.year) : "");
      start(opts.from !== undefined ? opts.from : resumeAt);
    }
    // Toujours relue : la position de reprise dépend du profil et vient peut-être de changer
    getJSON("/api/metadata/" + encodeURIComponent(id), function (err, m) {
      if (token !== P.loadId) return;
      if (err) return playerError("Impossible d'ouvrir ce titre.", function () { play(id, opts); });
      go(m);
    });
  }

  function openPlayer() {
    if (P.open) return;
    P.open = true;
    P.lastFocus = focused;
    byId("player").className = "";
    byId("app").style.visibility = "hidden";
    layer = byId("player");
    focused = null;
    P.report = setInterval(function () { if (!video.paused && P.media) timeline("playing"); }, 10000);
    P.ping = setInterval(pingPlex, 30000);
    P.tick = setInterval(tick, 500);
    showOsd();
  }

  function closePlayer() {
    if (!P.open) return;
    if (P.media && P.started) timeline("stopped");
    P.loadId++;
    teardown();
    clearInterval(P.report);
    clearInterval(P.ping);
    clearInterval(P.tick);
    clearTimeout(P.nextTimer);
    clearTimeout(P.osdTimer);
    P.open = false;
    P.media = null;
    P.started = false;
    byId("player").className = "hidden";
    playerEl("ppanel").className = "panel hidden";
    playerEl("pcenter").className = "center hidden";
    byId("app").style.visibility = "";
    layer = null;
    focused = null;
    refresh(); // progression à jour
  }

  function position() {
    if (P.seekTarget !== null && P.seekTarget !== undefined) return P.seekTarget;
    return video.currentTime || P.position || 0;
  }

  function totalTime() {
    var d = video.duration;
    if (d && isFinite(d) && d > 1) return d;
    return P.media ? (P.media.duration || 0) / 1000 : 0;
  }

  function timeline(state) {
    var m = P.media;
    if (!m) return;
    if (state !== "stopped" && !P.started) return;
    P.position = position();
    postJSON("/api/timeline", {
      ratingKey: m.id, key: m.key, state: state,
      time: Math.round(P.position * 1000), duration: Math.round(totalTime() * 1000),
      client: deviceId()
    });
  }

  function pingPlex() {
    if (!P.session) return;
    var session = P.session;
    request("GET", "/api/stream/hls/ping?session=" + session, null, function (err) {
      if (err && err.status === 410 && P.session === session) P.expired = true;
    });
  }

  // Arrête le flux en cours (conversion de la passerelle, session Plex, hls.js)
  function teardown() {
    P.src = null;
    if (P.hls) { try { P.hls.destroy(); } catch (e) { /* déjà détruit */ } P.hls = null; }
    if (P.job) { postJSON("/api/tx/" + P.job + "/stop", null); P.job = null; }
    if (P.session) { request("GET", "/api/stream/hls/stop?session=" + P.session, null, function () {}); P.session = null; }
    P.expired = false;
    P.waitingSince = 0;
    try { video.pause(); } catch (e) { /* rien à arrêter */ }
    video.removeAttribute("src");
    try { video.load(); } catch (e) { /* rien à décharger */ }
  }

  function canDirectPlay(m) {
    return ["mp4", "m4v", "mov"].indexOf(m.container || "") >= 0 &&
      m.videoCodec === "h264" && ["aac", "mp3"].indexOf(m.audioCodec || "") >= 0 &&
      P.audio === P.defaultAudio && P.subtitle === null;
  }

  // Lance la lecture à `at` secondes : fichier tel quel, conversion par l'iGPU de la passerelle,
  // ou conversion par Plex (sous-titres incrustés, ou repli)
  function start(at) {
    var m = P.media;
    var token = ++P.loadId;
    teardown();
    P.position = at;
    P.seekTarget = null;
    P.started = false;
    P.native = !preferHlsJs;
    hidePanel();
    centerSpinner("Préparation du flux…");
    if (m.missing) return playerError("Le fichier de ce titre n'est plus sur le disque du serveur.");
    debug("lecture", { id: m.id, at: at, audio: P.audio, sub: P.subtitle });

    if (canDirectPlay(m) && m.directStreamUrl) {
      P.mode = "direct";
      return attach(m.directStreamUrl, at);
    }

    function viaPlex() {
      if (token !== P.loadId) return;
      P.mode = "plex";
      P.session = "nomad-" + Math.random().toString(36).slice(2, 12);
      var q = "id=" + encodeURIComponent(m.id) + "&session=" + P.session + "&client=" + deviceId() +
        "&quality=720p&offset=" + Math.floor(at);
      if (m.mediaIndex) q += "&mediaIndex=" + m.mediaIndex;
      if (P.dirty && m.partId) {
        q += "&partId=" + m.partId + "&subtitleStreamID=" + (P.subtitle === null ? 0 : P.subtitle);
        if (P.audio !== null) q += "&audioStreamID=" + P.audio;
      }
      // La liste de Plex couvre tout le titre : pour reprendre en cours de route, le lecteur de la
      // télé télécharge d'abord tous les segments précédents (23 s pour 22 min). hls.js part
      // directement du bon segment.
      if (at > 10) P.native = false;
      attach("/api/stream/hls/start.m3u8?" + q, at);
    }

    function viaGateway() {
      var audioIndex;
      each(m.audioStreams || [], function (x) { if (x.id === P.audio) audioIndex = x.index; });
      postJSON("/api/tx/start", { id: m.id, audioIndex: audioIndex, start: at }, function (err, d) {
        if (token !== P.loadId) {
          if (!err && d && d.job) postJSON("/api/tx/" + d.job + "/stop", null);
          return;
        }
        if (err && err.status === 404 && /introuvable/i.test(err.data.error || "")) {
          return playerError("Le fichier de ce titre n'est plus sur le disque du serveur.");
        }
        if (err && err.status === 503 && err.data.busy) {
          return playerError(err.data.error || "Le serveur est occupé. Réessayez dans quelques minutes.", function () { start(at); });
        }
        if (err || !d || !d.job) return viaPlex();
        P.job = d.job;
        P.mode = "abr";
        // Le lecteur de la télé démarre sur la première qualité annoncée : la meilleure jusqu'au 1080p
        var best = null;
        each(d.variants || [], function (v) { if (v.kbps <= 8000 && (!best || v.kbps > best.kbps)) best = v; });
        attach(d.master + (best ? "?first=" + best.index : ""), at);
      });
    }

    if (P.subtitle !== null) return viaPlex();
    if (txAvailable === false) return viaPlex();
    if (txAvailable === true) return viaGateway();
    getJSON("/api/tx/available", function (err, d) {
      txAvailable = !err && !!(d && d.available);
      if (token !== P.loadId) return;
      if (txAvailable) viaGateway();
      else viaPlex();
    });
  }

  function attach(src, at) {
    P.src = src;
    P.startAt = at;
    var useHlsJs = !P.native && src.indexOf(".m3u8") >= 0;
    if (useHlsJs) return attachHlsJs(src, at);
    video.src = src;
    if (at > 0) {
      var seekOnce = function () {
        video.removeEventListener("loadedmetadata", seekOnce);
        try { video.currentTime = at; } catch (e) { /* position refusée */ }
      };
      video.addEventListener("loadedmetadata", seekOnce);
    }
    safePlay();
  }

  // Repli si le lecteur intégré refuse le flux : hls.js (Media Source Extensions)
  function attachHlsJs(src, at) {
    loadHlsJs(function (ok) {
      if (!ok || !window.Hls || !window.Hls.isSupported()) return playerError("Cette télé ne sait pas lire ce flux vidéo.");
      var hls = new window.Hls({ startPosition: at > 0 ? at : -1, maxBufferLength: 60, backBufferLength: 30 });
      P.hls = hls;
      hls.on(window.Hls.Events.MANIFEST_PARSED, safePlay);
      hls.on(window.Hls.Events.ERROR, function (ev, data) {
        if (!data.fatal || P.hls !== hls) return;
        debug("hls.js", { type: data.type, details: data.details });
        if (data.type === window.Hls.ErrorTypes.MEDIA_ERROR) return hls.recoverMediaError();
        restartAfterFailure();
      });
      hls.loadSource(src);
      hls.attachMedia(video);
    });
  }

  var hlsJsState = null; // null, "loading", "ok", "ko"
  var hlsJsWaiting = [];
  function loadHlsJs(cb) {
    if (hlsJsState === "ok" || hlsJsState === "ko") return cb(hlsJsState === "ok");
    hlsJsWaiting.push(cb);
    if (hlsJsState === "loading") return;
    hlsJsState = "loading";
    var s = document.createElement("script");
    s.src = "hls.min.js";
    s.onload = function () { hlsJsState = "ok"; each(hlsJsWaiting.splice(0), function (f) { f(true); }); };
    s.onerror = function () { hlsJsState = "ko"; each(hlsJsWaiting.splice(0), function (f) { f(false); }); };
    document.head.appendChild(s);
  }

  function safePlay() {
    var p = video.play();
    if (p && p.catch) p.catch(function () { /* l'état s'affiche dans l'OSD */ });
  }

  // Nouvelle tentative au même endroit (3 au plus en 2 minutes), en passant à hls.js si besoin
  function restartAfterFailure() {
    var now = Date.now();
    var recent = [];
    each(P.restarts || [], function (t) { if (now - t < 120000) recent.push(t); });
    P.restarts = recent;
    if (recent.length >= 3) return playerError("La lecture n'arrive pas à continuer. Vérifiez la connexion de la télé.", function () { P.restarts = []; start(position()); });
    P.restarts.push(now);
    var at = position();
    debug("relance", { mode: P.mode, native: P.native, at: at });
    if (P.native && P.src && P.src.indexOf(".m3u8") >= 0) {
      // Le lecteur intégré a échoué : même flux, lu par hls.js
      preferHlsJs = true;
      P.native = false;
      var src = P.src;
      if (P.hls) { try { P.hls.destroy(); } catch (e) { /* ignore */ } P.hls = null; }
      video.removeAttribute("src");
      try { video.load(); } catch (e) { /* ignore */ }
      return attach(src, at);
    }
    start(at);
  }

  video.addEventListener("error", function () {
    if (!P.open || !P.src || P.hls || !video.getAttribute("src")) return;
    debug("erreur vidéo", { code: video.error && video.error.code, mode: P.mode });
    restartAfterFailure();
  });
  video.addEventListener("playing", function () {
    P.started = true;
    P.waitingSince = 0;
    hideCenter();
    timeline("playing");
    scheduleIdle();
  });
  video.addEventListener("pause", function () { if (P.started) timeline("paused"); showOsd(); });
  video.addEventListener("waiting", function () { P.waitingSince = Date.now(); });
  video.addEventListener("ended", function () { onEnded(); });

  // Chaque demi-seconde : OSD, chargement qui traîne, lecture figée
  function tick() {
    if (!P.open || !P.media) return;
    var t = position();
    var total = totalTime();
    playerEl("ptime").textContent = clock(t) + " / " + clock(total);
    var pct = total ? Math.min(100, (t / total) * 100) : 0;
    playerEl("ppos").style.width = pct + "%";
    playerEl("pknob").style.left = pct + "%";
    var buf = 0;
    try { if (video.buffered.length) buf = video.buffered.end(video.buffered.length - 1); } catch (e) { /* rien */ }
    playerEl("pbuf").style.width = (total ? Math.min(100, (buf / total) * 100) : 0) + "%";
    var state = P.seekTarget !== null && P.seekTarget !== undefined ? "Déplacement…"
      : !P.started ? "Chargement…"
      : video.paused ? "Pause"
      : P.waitingSince ? "Chargement…" : "Lecture";
    playerEl("pstate").textContent = state;
    if (P.waitingSince && P.started && Date.now() - P.waitingSince > 1500 && playerEl("pcenter").className.indexOf("hidden") >= 0) centerSpinner("Chargement…", true);
    // Lecture figée : nouvel essai (plus de patience au démarrage, Plex peut être lent à incruster)
    if (P.waitingSince && Date.now() - P.waitingSince > (P.started ? 25000 : 45000)) {
      P.waitingSince = 0;
      restartAfterFailure();
    }
    if (P.started && !P.waitingSince && !video.paused && playerEl("pcenter").getAttribute("data-spin") === "1") hideCenter();
    if (P.started && total && t >= total - 0.3 && video.paused && !P.ending) onEnded();
  }

  // --- Affichage par-dessus la vidéo ---

  function showOsd() {
    byId("player").classList.remove("idle");
    scheduleIdle();
  }

  function scheduleIdle() {
    clearTimeout(P.osdTimer);
    P.osdTimer = setTimeout(function () {
      if (!video.paused && P.started && playerEl("ppanel").className.indexOf("hidden") >= 0) byId("player").classList.add("idle");
    }, 4000);
  }

  function centerSpinner(text, soft) {
    var c = playerEl("pcenter");
    clear(c);
    var box = el("div", "box");
    box.appendChild(el("div", "spinner"));
    box.firstChild.style.margin = "0 auto 24px";
    box.appendChild(el("div", "msg", text));
    c.appendChild(box);
    c.className = "center";
    c.setAttribute("data-spin", "1");
    if (!soft && layer === c) layer = byId("player");
  }

  function hideCenter() {
    var c = playerEl("pcenter");
    if (c.getAttribute("data-spin") !== "1") return;
    c.className = "center hidden";
    c.removeAttribute("data-spin");
  }

  // Message avec boutons au centre de l'écran (erreur, épisode suivant)
  function centerDialog(text, small, buttons) {
    var c = playerEl("pcenter");
    clear(c);
    c.removeAttribute("data-spin");
    var box = el("div", "box");
    var msg = el("div", "msg", text);
    if (small) msg.appendChild(el("small", null, small));
    box.appendChild(msg);
    var first = null;
    each(buttons, function (b) {
      var btn = button(b[0], b[1], b[2]);
      box.appendChild(btn);
      if (!first) first = btn;
    });
    c.appendChild(box);
    c.className = "center";
    layer = c;
    setFocus(first);
    showOsd();
    return msg;
  }

  function playerError(text, retry) {
    teardown();
    var buttons = [];
    if (retry) buttons.push(["Réessayer", function () { layer = byId("player"); retry(); }, "primary"]);
    buttons.push(["Retour", closePlayer, retry ? "" : "primary"]);
    centerDialog(text, null, buttons);
  }

  // --- Fin de lecture : épisode suivant ---

  function onEnded() {
    if (P.ending || !P.media) return;
    P.ending = true;
    var m = P.media;
    P.position = totalTime();
    timeline("stopped");
    P.started = false;
    if (m.type !== "episode") { P.ending = false; return closePlayer(); }
    getJSON("/api/metadata/" + encodeURIComponent(m.id) + "/next", function (err, d) {
      P.ending = false;
      if (!P.open || P.media !== m) return;
      var next = !err && d && d.next;
      if (!next) return closePlayer();
      var left = 10;
      var label = episodeLabel(next) + " · " + next.title;
      var msg = centerDialog("Épisode suivant dans " + left + " s", label, [
        ["▶  Lire maintenant", function () { clearTimeout(P.nextTimer); play(next.id, { from: 0 }); }, "primary"],
        ["Retour", function () { clearTimeout(P.nextTimer); closePlayer(); }]
      ]);
      var countdown = function () {
        left--;
        if (left <= 0) return play(next.id, { from: 0 });
        msg.firstChild.textContent = "Épisode suivant dans " + left + " s";
        P.nextTimer = setTimeout(countdown, 1000);
      };
      P.nextTimer = setTimeout(countdown, 1000);
    });
  }

  // --- Commandes ---

  function togglePlay() {
    if (!P.started && !video.paused) return;
    if (video.paused) {
      if (P.expired) return start(position()); // pause très longue : Plex a fermé la session
      safePlay();
    } else {
      video.pause();
    }
    showOsd();
  }

  // Les appuis répétés s'additionnent ; le saut part 0,7 s après le dernier
  function seekBy(delta) {
    if (!P.started) return;
    var total = totalTime();
    var base = P.seekTarget !== null && P.seekTarget !== undefined ? P.seekTarget : video.currentTime;
    P.seekTarget = Math.max(0, Math.min(total ? total - 3 : base + delta, base + delta));
    showOsd();
    tick();
    clearTimeout(P.seekTimer);
    P.seekTimer = setTimeout(function () {
      var target = P.seekTarget;
      P.seekTarget = null;
      if (target === null || target === undefined) return;
      P.position = target;
      try { video.currentTime = target; } catch (e) { start(target); }
    }, 700);
  }

  // Panneau audio et sous-titres
  function showPanel() {
    var m = P.media;
    if (!m) return;
    var audio = m.audioStreams || [];
    var subs = m.subtitleStreams || [];
    if (audio.length < 2 && !subs.length) { toast("Pas d'autre piste audio ni de sous-titres"); return; }
    var p = playerEl("ppanel");
    clear(p);
    var target = null;
    function option(list, label, on, action) {
      var o = el("div", "opt f" + (on ? " on" : ""), label);
      o._action = action;
      list.appendChild(o);
      if (on && !target) target = o;
    }
    if (audio.length > 1) {
      p.appendChild(el("h3", null, "Audio"));
      var la = el("div", "list");
      each(audio, function (a) {
        option(la, a.title || a.language || "Piste " + a.index, a.id === P.audio, function () { choose(a.id, P.subtitle); });
      });
      p.appendChild(la);
    }
    if (subs.length) {
      p.appendChild(el("h3", null, "Sous-titres"));
      var ls = el("div", "list");
      option(ls, "Désactivés", P.subtitle === null, function () { choose(P.audio, null); });
      each(subs, function (s) {
        option(ls, s.title || s.language || "Piste " + s.index, s.id === P.subtitle, function () { choose(P.audio, s.id); });
      });
      p.appendChild(ls);
    }
    p.className = "panel";
    layer = p;
    setFocus(target || p.querySelector(".f"));
    showOsd();
  }

  function hidePanel() {
    var p = playerEl("ppanel");
    if (p.className.indexOf("hidden") >= 0) return;
    p.className = "panel hidden";
    layer = byId("player");
    focused = null;
    scheduleIdle();
  }

  function choose(audio, subtitle) {
    hidePanel();
    if (audio === P.audio && subtitle === P.subtitle) return;
    var text = subtitle === null ? "Sous-titres désactivés" : "Sous-titres incrustés dans l'image";
    if (audio !== P.audio) {
      each(P.media.audioStreams || [], function (a) {
        if (a.id === audio) text = "Audio : " + (a.title || a.language || "piste " + a.index);
      });
    }
    P.audio = audio;
    P.subtitle = subtitle;
    P.dirty = true;
    toast(text);
    start(position());
  }

  function playerKey(code) {
    var c = playerEl("pcenter");
    var dialog = c.className.indexOf("hidden") < 0 && c.getAttribute("data-spin") !== "1";
    var panel = playerEl("ppanel").className.indexOf("hidden") < 0;
    if (panel || dialog) {
      if (code === K.UP) move("up");
      else if (code === K.DOWN) move("down");
      else if (code === K.LEFT) move("left");
      else if (code === K.RIGHT) move("right");
      else if (code === K.ENTER) activate();
      else if (code === K.BACK || code === K.ESC || code === K.BACKSPACE) {
        if (panel) hidePanel();
        else { clearTimeout(P.nextTimer); closePlayer(); }
      } else return false;
      return true;
    }
    showOsd();
    switch (code) {
      case K.ENTER:
      case K.PLAYPAUSE: togglePlay(); return true;
      case K.PLAY: if (video.paused) togglePlay(); return true;
      case K.PAUSE: if (!video.paused) togglePlay(); return true;
      case K.LEFT:
      case K.RW: seekBy(-10); return true;
      case K.RIGHT:
      case K.FF: seekBy(30); return true;
      case K.DOWN: showPanel(); return true;
      case K.UP: return true;
      case K.BACK:
      case K.ESC:
      case K.BACKSPACE:
      case K.STOP: closePlayer(); return true;
    }
    return false;
  }

  // ---------------------------------------------------------------- Touches

  function onKey(code) {
    if (authShown) {
      if (code === K.BACK || code === K.ESC) { exitApp(); return true; }
      return false;
    }
    if (P.open) return playerKey(code);
    switch (code) {
      case K.LEFT: move("left"); return true;
      case K.RIGHT: move("right"); return true;
      case K.UP: move("up"); return true;
      case K.DOWN: move("down"); return true;
      case K.ENTER: activate(); return true;
      case K.BACK:
      case K.ESC:
      case K.BACKSPACE: back(); return true;
    }
    return false;
  }

  // Mode débogage (?debug=1) : état de l'écran après chaque touche, pour suivre la télé à distance
  function visibleText(id) {
    var e = byId(id);
    return e && e.offsetParent !== null ? (e.textContent || "").replace(/\s+/g, " ").slice(0, 120) : null;
  }
  function snapshot(key) {
    var f = focused;
    var r = f && f.getBoundingClientRect();
    var s = {
      key: key, screen: current && current.name,
      focus: f ? (f.getAttribute("data-k") || (f.textContent || "").replace(/\s+/g, " ").slice(0, 50)) : null,
      rect: r ? [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)] : null,
      scroll: Math.round(byId("view").scrollTop), win: [window.innerWidth, window.innerHeight],
      zoom: document.body.style.zoom, toast: byId("toast").className === "show" ? byId("toasttext").textContent : null
    };
    if (P.open) {
      var b = video.buffered;
      s.player = {
        mode: P.mode, native: P.native, rs: video.readyState, t: Math.round(video.currentTime * 10) / 10,
        d: Math.round(video.duration || 0), paused: video.paused, size: [video.videoWidth, video.videoHeight],
        buf: b && b.length ? Math.round(b.end(b.length - 1)) : 0, center: visibleText("pcenter"),
        panel: visibleText("ppanel"), osd: visibleText("pstate")
      };
    }
    return s;
  }
  function traceKey(code) {
    if (DEBUG) setTimeout(function () { debug("etat", snapshot(code)); }, 400);
  }

  document.addEventListener("keydown", function (e) {
    traceKey(e.keyCode);
    if (onKey(e.keyCode)) e.preventDefault();
  });

  // Touches relayées par la coque de l'appli (quand le cadre n'avait pas le focus)
  window.addEventListener("message", function (e) {
    if (e.source !== window.parent || !e.data || typeof e.data.nomadKey !== "number") return;
    traceKey("relais " + e.data.nomadKey);
    onKey(e.data.nomadKey);
  });
  if (DEBUG) {
    setInterval(function () { if (P.open) debug("lecteur", snapshot(null).player); }, 5000);
    each(["loadedmetadata", "playing", "waiting", "stalled", "seeked", "ended"], function (ev) {
      video.addEventListener(ev, function () { debug("video " + ev, { t: Math.round(video.currentTime * 10) / 10, rs: video.readyState }); });
    });
  }

  // Appli mise en arrière-plan (touche Accueil) : pause et position enregistrée
  document.addEventListener("visibilitychange", function () {
    if (document.hidden && P.open && !video.paused) video.pause();
  });
  window.addEventListener("pagehide", function () {
    if (!P.open) return;
    if (P.media && P.started && navigator.sendBeacon) {
      var body = JSON.stringify({
        ratingKey: P.media.id, key: P.media.key, state: "stopped",
        time: Math.round(position() * 1000), duration: Math.round(totalTime() * 1000), client: deviceId()
      });
      navigator.sendBeacon("/api/timeline", new Blob([body], { type: "application/json" }));
    }
    if (P.job && navigator.sendBeacon) navigator.sendBeacon("/api/tx/" + P.job + "/stop");
    if (P.session && navigator.sendBeacon) navigator.sendBeacon("/api/stream/hls/stop?session=" + P.session);
  });

  debug("demarrage", { ua: navigator.userAgent, w: window.innerWidth, h: window.innerHeight, app: IN_APP, tizen: typeof window.tizen });
  if (DEBUG) setTimeout(function () { debug("etat", snapshot("depart")); }, 3000);
  show("profiles", {});
})();
