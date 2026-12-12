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
