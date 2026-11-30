// Tradebook website: list filters and "Copy /way" buttons. Pages work without this.
(function () {
  // <input data-filter="#table-id">: hide rows whose data-search doesn't contain every word typed.
  document.querySelectorAll("input[data-filter]").forEach(function (input) {
    var table = document.querySelector(input.getAttribute("data-filter"));
    if (!table) return;
    var rows = Array.prototype.slice.call(table.querySelectorAll("tbody tr"));
    input.addEventListener("input", function () {
      var words = input.value.toLowerCase().split(/\s+/).filter(Boolean);
      rows.forEach(function (row) {
        var text = row.getAttribute("data-search") || "";
        row.hidden = !words.every(function (w) { return text.indexOf(w) !== -1; });
      });
    });
  });

  // Search page: words typed (or ?q= from the header box) against window.TB_INDEX
  // ([kind, id, name, detail, quality]; data/search-index.js). Names starting with the
  // words come first.
  var box = document.getElementById("search-box");
  if (box) {
    var list = document.getElementById("search-results");
    var count = document.getElementById("search-count");
    var root = (document.querySelector("link[rel=stylesheet]").getAttribute("href") || "").replace("static/site.css", "");
    var LIMIT = 100;
    var esc = function (s) {
      return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; });
    };
    var run = function () {
      var index = window.TB_INDEX || [];
      var words = box.value.toLowerCase().split(/\s+/).filter(Boolean);
      if (!words.length) { list.innerHTML = ""; count.textContent = ""; return; }
      var hits = [];
      for (var i = 0; i < index.length; i++) {
        var name = index[i][2].toLowerCase();
        var hay = name + " " + index[i][3].toLowerCase();
        if (words.every(function (w) { return hay.indexOf(w) !== -1; })) {
          hits.push([name.indexOf(words[0]) === 0 ? 0 : 1, index[i]]);
        }
      }
      hits.sort(function (a, b) { return a[0] - b[0]; });
      count.textContent = hits.length + (hits.length === 1 ? " result" : " results") +
        (hits.length > LIMIT ? " (first " + LIMIT + " shown)" : "");
      list.innerHTML = hits.slice(0, LIMIT).map(function (h) {
        var r = h[1];
        var item = r[0] === "i";
        var href = root + (item ? "item/" : "vendor/") + r[1] + "/";
        var cls = item ? "q" + r[4] : "";
        return '<li><a class="' + cls + '" href="' + href + '">' + esc(r[2]) + '</a> <span class="muted">' +
          (item ? "Item" : "Vendor") + (r[3] ? " &middot; " + esc(r[3]) : "") + "</span></li>";
      }).join("");
    };
    var q = new URLSearchParams(window.location.search).get("q");
    if (q) box.value = q;
    box.addEventListener("input", run);
    if (window.TB_INDEX) run(); else window.addEventListener("load", run);
  }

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
