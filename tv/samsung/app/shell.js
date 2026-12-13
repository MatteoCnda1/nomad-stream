// Coque de l'appli Nomad pour les télés Samsung (Tizen) : elle ouvre la page télé de la passerelle
// dans un cadre plein écran et lui transmet ce que seule une appli installée sait faire
// (touches multimédias de la télécommande, fermeture de l'appli).
(function () {
  var TARGET = "@TARGET@"; // remplacé à l'empaquetage
  var frame = document.getElementById("f");
  var txt = document.getElementById("txt");
  var sub = document.getElementById("sub");
  var origin = TARGET.replace(/^(https?:\/\/[^\/]+).*$/, "$1");
  var loaded = false;

  var KEYS = ["MediaPlayPause", "MediaPlay", "MediaPause", "MediaStop", "MediaFastForward", "MediaRewind",
    "MediaTrackPrevious", "MediaTrackNext", "ColorF0Red", "ColorF1Green", "ColorF2Yellow", "ColorF3Blue", "Info"];
  for (var i = 0; i < KEYS.length; i++) {
    try { tizen.tvinputdevice.registerKey(KEYS[i]); } catch (e) { /* télé sans cette touche */ }
  }

  function exit() {
    try { tizen.application.getCurrentApplication().exit(); } catch (e) { /* hors télé */ }
  }

  // Cadre plein écran sans bordure, réglé aussi ici : sur la télé (Tizen 3.0), les styles de la page
  // n'ont pas été appliqués au cadre (300 × 150 avec une bordure grise)
  var html = document.documentElement;
  var body = document.body;
  html.style.margin = body.style.margin = "0";
  html.style.padding = body.style.padding = "0";
  html.style.overflow = body.style.overflow = "hidden";
  html.style.background = body.style.background = "#0c0c0e";
  frame.style.position = "fixed";
  frame.style.top = frame.style.left = "0";
  frame.style.border = "0";
  frame.style.margin = frame.style.padding = "0";
  frame.style.background = "#0c0c0e";
  frame.setAttribute("frameborder", "0");
  function size() {
    var w = window.innerWidth || screen.width || 1920;
    var h = window.innerHeight || screen.height || 1080;
    frame.style.width = w + "px";
    frame.style.height = h + "px";
    frame.width = w;
    frame.height = h;
  }
  size();
  window.addEventListener("resize", size);

  function focusFrame() {
    try { frame.contentWindow.focus(); } catch (e) { /* cadre pas encore prêt */ }
  }

  // La passerelle répond-elle ? (une image ne dépend pas des règles CORS)
  function probe() {
    var img = new Image();
    var done = false;
    var timer = setTimeout(function () { if (!done) { done = true; fail(); } }, 8000);
    img.onload = function () { if (done) return; done = true; clearTimeout(timer); open(); };
    img.onerror = function () { if (done) return; done = true; clearTimeout(timer); fail(); };
    img.src = origin + "/icon-192.png?t=" + Date.now();
  }

  function fail() {
    txt.textContent = "Nomad ne répond pas";
    sub.textContent = "Vérifiez que la télé est bien connectée au Wi-Fi de la maison. Nouvel essai dans quelques secondes… (Retour pour quitter)";
    setTimeout(probe, 5000);
  }

  function open() {
    txt.textContent = "Chargement…";
    sub.textContent = "";
    frame.onload = function () {
      loaded = true;
      frame.style.visibility = "visible";
      focusFrame();
    };
    frame.src = TARGET + (TARGET.indexOf("?") < 0 ? "?" : "&") + "app=1";
  }

  window.addEventListener("message", function (e) {
    if (e.origin !== origin) return;
    if (e.data === "nomad:exit") exit();
    if (e.data === "nomad:focus") focusFrame();
  });

  // Touche reçue par la coque (page pas encore chargée, ou cadre qui a perdu le focus) :
  // transmise à la page, qui la traite comme les autres
  document.addEventListener("keydown", function (e) {
    if (!loaded) {
      if (e.keyCode === 10009) exit();
      return;
    }
    try { frame.contentWindow.postMessage({ nomadKey: e.keyCode }, origin); } catch (x) { /* ignore */ }
    focusFrame();
    e.preventDefault();
  });

  probe();
})();
