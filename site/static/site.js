// Tradebook website: the growth chart (About) and "Copy /way" buttons. Menus, search, tables and live
// prices are in site/src (app.js). Pages work without this.
(function () {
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
  document.addEventListener("click", function (e) {
    var button = e.target.closest && e.target.closest("button.copy[data-copy]");
    if (!button || button.classList.contains("done") || button.classList.contains("tm-way")) return;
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
})();
