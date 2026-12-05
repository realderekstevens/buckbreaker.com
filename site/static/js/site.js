// buckbreaker.com — small progressive extras. The site works without this file.
(function () {
	var root = document.documentElement;
	root.classList.add("js");

	// Microfilm mode: on by default, remembered.
	if (localStorage.getItem("film") === "off") root.classList.remove("mf");
	document.querySelectorAll("[data-film]").forEach(function (b) {
		b.addEventListener("click", function () {
			var on = root.classList.toggle("mf");
			localStorage.setItem("film", on ? "on" : "off");
		});
	});

	// Left/right arrow keys follow the page's prev/next links.
	document.addEventListener("keydown", function (e) {
		if (e.altKey || e.ctrlKey || e.metaKey || /INPUT|TEXTAREA|SELECT/.test(e.target.tagName)) return;
		if (document.querySelector(".zoom")) { if (e.key === "Escape") closeZoom(); return; }
		var rel = e.key === "ArrowLeft" ? "prev" : e.key === "ArrowRight" ? "next" : null;
		var a = rel && document.querySelector('a[rel="' + rel + '"]');
		if (a) location.href = a.href;
	});

	// Hovering an article in the list highlights its box on the scan, and the other way round.
	document.querySelectorAll("[data-article]").forEach(function (el) {
		var slug = el.getAttribute("data-article");
		function set(on) {
			document.querySelectorAll('[data-article="' + slug + '"]').forEach(function (x) { x.classList.toggle("hot", on); });
		}
		el.addEventListener("mouseenter", function () { set(true); });
		el.addEventListener("mouseleave", function () { set(false); });
	});

	// Zoom: load the full-resolution scan on demand, drag to pan.
	var zoomEl = null;
	function closeZoom() { if (zoomEl) { zoomEl.remove(); zoomEl = null; } }
	document.querySelectorAll("[data-zoom]").forEach(function (link) {
		link.addEventListener("click", function (e) {
			e.preventDefault();
			zoomEl = document.createElement("div");
			zoomEl.className = "zoom";
			zoomEl.innerHTML = '<button class="btn close" type="button">Close ✕</button><div class="wait">Loading full resolution…</div>';
			var img = new Image();
			img.alt = link.querySelector("img") ? link.querySelector("img").alt : "";
			img.onload = function () {
				var w = zoomEl && zoomEl.querySelector(".wait");
				if (w) w.remove();
				var rect = link.getBoundingClientRect();
				var fx = (e.clientX - rect.left) / rect.width, fy = (e.clientY - rect.top) / rect.height;
				zoomEl.scrollLeft = img.width * fx - innerWidth / 2;
				zoomEl.scrollTop = img.height * fy - innerHeight / 2;
			};
			img.src = link.getAttribute("data-zoom");
			zoomEl.appendChild(img);
			zoomEl.querySelector(".close").onclick = closeZoom;
			document.body.appendChild(zoomEl);

			var down = null;
			zoomEl.addEventListener("pointerdown", function (ev) {
				if (ev.target.closest(".close")) return;
				down = { x: ev.clientX, y: ev.clientY, l: zoomEl.scrollLeft, t: zoomEl.scrollTop, moved: false };
				zoomEl.classList.add("drag");
				zoomEl.setPointerCapture(ev.pointerId);
			});
			zoomEl.addEventListener("pointermove", function (ev) {
				if (!down) return;
				var dx = ev.clientX - down.x, dy = ev.clientY - down.y;
				if (Math.abs(dx) + Math.abs(dy) > 4) down.moved = true;
				zoomEl.scrollLeft = down.l - dx;
				zoomEl.scrollTop = down.t - dy;
			});
			zoomEl.addEventListener("pointerup", function () {
				var clickOnly = down && !down.moved;
				down = null;
				zoomEl.classList.remove("drag");
				if (clickOnly) closeZoom();
			});
		});
	});

	// Market tables: right-align numbers, colour net changes, filter rows.
	document.querySelectorAll(".market-table table").forEach(function (t) {
		var net = -1;
		t.querySelectorAll("thead th").forEach(function (th, i) { if (/^net/i.test(th.textContent.trim())) net = i; });
		t.querySelectorAll("tbody tr").forEach(function (tr) {
			Array.prototype.forEach.call(tr.cells, function (td, i) {
				var v = td.textContent.trim();
				if (/^[-+−$(]?[\d.,¼½¾⅛⅜⅝⅞\/]+[%)]?(\[\?\])?$/.test(v) || v === "..") td.classList.add("n");
				if (i === net) { if (/^[-−]/.test(v)) td.classList.add("down"); else if (/^\+/.test(v)) td.classList.add("up"); }
			});
		});
	});
	document.querySelectorAll(".market-table .filter").forEach(function (input) {
		var rows = input.parentNode.querySelectorAll("tbody tr");
		input.addEventListener("input", function () {
			var q = input.value.trim().toLowerCase();
			rows.forEach(function (tr) { tr.hidden = q !== "" && tr.textContent.toLowerCase().indexOf(q) < 0; });
		});
	});
})();
