// Tradebook website: list filters and "Copy /way" buttons. Pages work without this.
(function () {
  // <input data-filter="selector">: hide rows (in every table the selector matches) whose
  // data-search doesn't contain every word typed. Optional toggle buttons in
  // <div data-kind-for="selector"> (button[data-kind]) keep only rows whose data-kinds has any
  // pressed kind (none pressed: all). <span data-count-for="selector"> shows how many are left.
  document.querySelectorAll("input[data-filter]").forEach(function (input) {
    var sel = input.getAttribute("data-filter");
    var rows = Array.prototype.slice.call(document.querySelectorAll(sel + " tbody tr"));
    var bar = document.querySelector('[data-kind-for="' + sel + '"]');
    var buttons = bar ? Array.prototype.slice.call(bar.querySelectorAll("button[data-kind]")) : [];
    var counter = document.querySelector('[data-count-for="' + sel + '"]');
    if (bar) bar.hidden = false;
    // data-remember="key": keep the pressed buttons in this browser, for every list with that key.
    var remember = bar && bar.getAttribute("data-remember");
    var storeKey = remember ? "tradebook." + remember : null;
    if (storeKey) {
      var saved = "";
      try { saved = window.localStorage.getItem(storeKey) || ""; } catch (e) { saved = ""; }
      buttons.forEach(function (b) {
        if (saved.split(" ").indexOf(b.getAttribute("data-kind")) !== -1) b.setAttribute("aria-pressed", "true");
      });
    }
    function save() {
      if (!storeKey) return;
      var pressed = buttons.filter(function (b) { return b.getAttribute("aria-pressed") === "true"; })
        .map(function (b) { return b.getAttribute("data-kind"); }).join(" ");
      try { window.localStorage.setItem(storeKey, pressed); } catch (e) { /* private window: not kept */ }
    }
    function apply() {
      var words = input.value.toLowerCase().split(/\s+/).filter(Boolean);
      var kinds = buttons.filter(function (b) { return b.getAttribute("aria-pressed") === "true"; })
        .map(function (b) { return b.getAttribute("data-kind"); });
      var shown = 0;
      rows.forEach(function (row) {
        var text = row.getAttribute("data-search") || "";
        var have = (row.getAttribute("data-kinds") || "").split(" ");
        var ok = words.every(function (w) { return text.indexOf(w) !== -1; }) &&
          (!kinds.length || kinds.some(function (k) { return have.indexOf(k) !== -1; }));
        row.hidden = !ok;
        if (ok) shown++;
      });
      if (counter) counter.textContent = (words.length || kinds.length) ? shown + " of " + rows.length + " shown" : "";
    }
    input.addEventListener("input", apply);
    buttons.forEach(function (b) {
      b.addEventListener("click", function () {
        b.setAttribute("aria-pressed", b.getAttribute("aria-pressed") === "true" ? "false" : "true");
        save();
        apply();
      });
    });
    if (storeKey) apply();
  });

  // Search (window.TB_INDEX: [kind, id, name, detail, quality, icon]; data/search-index.js). Every
  // typed word must appear in the name or detail; names starting with the first word come first.
  var root = (document.querySelector("link[rel=stylesheet]").getAttribute("href") || "").split("static/")[0];
  var esc = function (s) {
    return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; });
  };
  var KINDS = { i: ["item/", "Item"], v: ["vendor/", "Vendor"], t: ["trainer/", "Trainer"], r: ["recipe/", "Recipe"] };
  var findHits = function (text) {
    var index = window.TB_INDEX || [];
    var words = text.toLowerCase().split(/\s+/).filter(Boolean);
    if (!words.length) return null;
    var hits = [];
    for (var i = 0; i < index.length; i++) {
      var name = index[i][2].toLowerCase();
      var hay = name + " " + index[i][3].toLowerCase();
      if (words.every(function (w) { return hay.indexOf(w) !== -1; })) {
        hits.push([name.indexOf(words[0]) === 0 ? 0 : 1, index[i]]);
      }
    }
    hits.sort(function (a, b) { return a[0] - b[0]; });
    return hits.map(function (h) { return h[1]; });
  };
  var hitHref = function (r) { return root + (KINDS[r[0]] || KINDS.v)[0] + r[1] + "/"; };
  var hitIcon = function (r) {
    return r[5] ? '<img class="icon i18 q' + r[4] + '-edge" src="https://render.worldofwarcraft.com/us/icons/18/' +
      encodeURIComponent(r[5]) + '.jpg" width="18" height="18" alt="" loading="lazy">' : "";
  };
  var hitKind = function (r) { return (KINDS[r[0]] || ["", ""])[1] + (r[3] ? " \u00b7 " + r[3] : ""); };
  var hitClass = function (r) { return (r[0] === "i" || r[0] === "r") ? "q" + r[4] : ""; };

  // Search page (or ?q= from a link)
  var box = document.getElementById("search-box");
  if (box) {
    var list = document.getElementById("search-results");
    var count = document.getElementById("search-count");
    var LIMIT = 100;
    var run = function () {
      var hits = findHits(box.value);
      if (!hits) { list.innerHTML = ""; count.textContent = ""; return; }
      count.textContent = hits.length + (hits.length === 1 ? " result" : " results") +
        (hits.length > LIMIT ? " (first " + LIMIT + " shown)" : "");
      list.innerHTML = hits.slice(0, LIMIT).map(function (r) {
        return '<li>' + hitIcon(r) + '<a class="' + hitClass(r) + '" href="' + hitHref(r) + '">' + esc(r[2]) +
          '</a> <span class="muted">' + esc(hitKind(r)) + "</span></li>";
      }).join("");
    };
    var q = new URLSearchParams(window.location.search).get("q");
    if (q) box.value = q;
    box.addEventListener("input", run);
    if (window.TB_INDEX) run(); else window.addEventListener("load", run);
  }

  // Home page: the first results under the box as you type. The index (about 650 KB) loads only
  // once the box is used; Enter (or the button) opens the full search page.
  var homeBox = document.getElementById("home-q");
  if (homeBox) {
    var homeHits = document.getElementById("home-hits");
    var SHOW = 8;
    var loading = false;
    var showHits = function () {
      var text = homeBox.value.trim();
      if (!text) { homeHits.hidden = true; homeHits.innerHTML = ""; return; }
      if (!window.TB_INDEX) {
        homeHits.hidden = false;
        homeHits.innerHTML = '<li class="hit-none">Loading search\u2026</li>';
        return;
      }
      var hits = findHits(text) || [];
      var all = root + "search/?q=" + encodeURIComponent(text);
      homeHits.hidden = false;
      if (!hits.length) {
        homeHits.innerHTML = '<li class="hit-none">Nothing found for \u201c' + esc(text) + '\u201d.</li>';
        return;
      }
      homeHits.innerHTML = hits.slice(0, SHOW).map(function (r) {
        return '<li><a href="' + hitHref(r) + '">' + hitIcon(r) + '<span class="hit-name ' + hitClass(r) + '">' + esc(r[2]) +
          '</span><span class="hit-kind">' + esc(hitKind(r)) + "</span></a></li>";
      }).join("") + '<li><a class="hit-all" href="' + all + '">' +
        (hits.length > SHOW ? "All " + hits.length + " results" : "Open in search") + "</a></li>";
    };
    var loadIndex = function () {
      if (loading || window.TB_INDEX) return;
      loading = true;
      var build = document.querySelector('meta[name="tb-build"]');
      var s = document.createElement("script");
      s.src = root + "data/search-index.js" + (build ? "?v=" + encodeURIComponent(build.content) : "");
      s.onload = showHits;
      s.onerror = function () { loading = false; };
      document.head.appendChild(s);
    };
    homeBox.addEventListener("focus", loadIndex);
    homeBox.addEventListener("input", function () { loadIndex(); showHits(); });
    var links = function () { return Array.prototype.slice.call(homeHits.querySelectorAll("a")); };
    var wrap = homeBox.closest(".home-search-wrap");
    wrap.addEventListener("keydown", function (e) {
      var a = links();
      var i = a.indexOf(document.activeElement);
      if (e.key === "ArrowDown" && a.length) { e.preventDefault(); a[Math.min(i + 1, a.length - 1)].focus(); }
      else if (e.key === "ArrowUp" && i !== -1) { e.preventDefault(); if (i === 0) homeBox.focus(); else a[i - 1].focus(); }
      else if (e.key === "Escape") { homeHits.hidden = true; homeBox.focus(); }
    });
    document.addEventListener("click", function (e) {
      if (!wrap.contains(e.target)) homeHits.hidden = true;
    });
    homeBox.addEventListener("focus", function () { if (homeBox.value.trim()) showHits(); });
  }

  // Line charts ([data-chart]: points { x (SVG units), date, version, vendors, trainers }): a
  // crosshair that snaps to the nearest release and one tooltip with both series, on hover and
  // on keyboard focus (left/right arrows). Every value is also in the chart's table view.
  document.querySelectorAll("[data-chart]").forEach(function (chart) {
    var points = JSON.parse(chart.getAttribute("data-chart"));
    var svg = chart.querySelector("svg");
    var line = chart.querySelector(".crosshair");
    var tip = chart.querySelector(".chart-tip");
    var plot = chart.querySelector(".chart-plot");
    var keys = [["vendors", "Vendors", "#CF7E3C"], ["trainers", "Trainers", "#2FAE93"]];
    var current = points.length - 1;
    function show(i) {
      current = i;
      var p = points[i];
      line.setAttribute("x1", p.x);
      line.setAttribute("x2", p.x);
      line.removeAttribute("hidden");
      tip.textContent = "";
      var head = document.createElement("div");
      head.className = "tip-head";
      head.textContent = p.date + " · " + p.version;
      tip.appendChild(head);
      keys.forEach(function (k) {
        var row = document.createElement("div");
        row.className = "tip-row";
        var key = document.createElement("i");
        key.style.background = k[2];
        var value = document.createElement("strong");
        value.textContent = p[k[0]].toLocaleString();
        var label = document.createElement("span");
        label.textContent = " " + k[1];
        row.appendChild(key);
        row.appendChild(value);
        row.appendChild(label);
        tip.appendChild(row);
      });
      tip.hidden = false;
      var scale = svg.getBoundingClientRect().width / svg.viewBox.baseVal.width;
      var left = p.x * scale;
      var width = tip.offsetWidth;
      tip.style.left = Math.max(0, Math.min(left - width / 2, plot.clientWidth - width)) + "px";
    }
    function hide() {
      line.setAttribute("hidden", "");
      tip.hidden = true;
    }
    svg.addEventListener("pointermove", function (e) {
      var box = svg.getBoundingClientRect();
      var x = (e.clientX - box.left) * svg.viewBox.baseVal.width / box.width;
      var best = 0;
      points.forEach(function (p, i) { if (Math.abs(p.x - x) < Math.abs(points[best].x - x)) best = i; });
      show(best);
    });
    svg.addEventListener("pointerleave", hide);
    svg.addEventListener("focus", function () { show(current); });
    svg.addEventListener("blur", hide);
    svg.addEventListener("keydown", function (e) {
      if (e.key === "ArrowLeft" && current > 0) { show(current - 1); e.preventDefault(); }
      if (e.key === "ArrowRight" && current < points.length - 1) { show(current + 1); e.preventDefault(); }
    });
  });

  // <button class="copy" data-copy="...">: copy the text, say so for a moment.
  document.querySelectorAll("button.copy").forEach(function (button) {
    button.addEventListener("click", function () {
      var text = button.getAttribute("data-copy");
      var label = button.textContent;
      function done() {
        button.textContent = "Copied";
        button.classList.add("done");
        setTimeout(function () { button.textContent = label; button.classList.remove("done"); }, 1500);
      }
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done, function () { window.prompt("Copy this:", text); });
      } else {
        window.prompt("Copy this:", text);
      }
    });
  });
})();
