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

	// Colour mode: blue, green or black, remembered (applied before paint by the head script).
	// Picking one also turns the scan tint back on.
	var modes = document.querySelectorAll(".modes button");
	function mark() { modes.forEach(function (x) { x.setAttribute("aria-pressed", x.dataset.mode === (root.dataset.mode || "blue")); }); }
	modes.forEach(function (b) {
		b.addEventListener("click", function () { root.dataset.mode = b.dataset.mode; localStorage.setItem("mode", b.dataset.mode); root.classList.add("mf"); localStorage.setItem("film", "on"); mark(); });
	});
	mark();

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
	// Transcribed tables in articles: numbers right-aligned, net changes coloured, row and column
	// lit under the mouse, headers sort (click again to reverse, a third time for printed order),
	// the right edge of a header drags to resize (double-click it to undo), big tables get a filter.
	function num(v) {
		v = v.replace(/\[\?\]/g, "").replace(/[,$()*†x]/g, "").replace("−", "-").trim();
		var fr = { "¼": .25, "½": .5, "¾": .75, "⅛": .125, "⅜": .375, "⅝": .625, "⅞": .875 };
		var m = v.match(/^([-+]?)(\d*)\s*([¼½¾⅛⅜⅝⅞]|\d+\/\d+)?$/);
		if (!m || (m[2] === "" && !m[3])) return NaN;
		var n = m[2] === "" ? 0 : parseInt(m[2], 10);
		if (m[3]) { if (fr[m[3]] !== undefined) n += fr[m[3]]; else { var p = m[3].split("/"); n += p[0] / p[1]; } }
		return m[1] === "-" ? -n : n;
	}
	document.querySelectorAll(".article-body table").forEach(function (t) {
		var head = t.tHead && t.tHead.rows[0], body = t.tBodies[0];
		if (!head || !body) return;
		var rows = Array.prototype.slice.call(body.rows), net = -1;
		Array.prototype.forEach.call(head.cells, function (th, i) { if (/^net/i.test(th.textContent.trim())) net = i; });
		rows.forEach(function (tr) {
			Array.prototype.forEach.call(tr.cells, function (td, i) {
				var v = td.textContent.trim();
				if (!isNaN(num(v)) || v === ".." || v === "...") td.classList.add("n");
				if (i === net) { if (/^[-−]/.test(v)) td.classList.add("down"); else if (/^\+/.test(v)) td.classList.add("up"); }
			});
		});
		t.classList.add("live");
		var wrap = t.parentNode.classList.contains("table") ? t.parentNode : null;
		if (wrap && rows.length > 25) {
			wrap.classList.add("big");
			var tools = document.createElement("div");
			tools.className = "table-tools";
			tools.innerHTML = '<input type="search" placeholder="Filter rows (e.g. Steel)" aria-label="Filter rows"><span class="count"></span>';
			wrap.parentNode.insertBefore(tools, wrap);
			var input = tools.querySelector("input"), count = tools.querySelector(".count");
			count.textContent = rows.length + " rows";
			input.addEventListener("input", function () {
				var q = input.value.trim().toLowerCase(), shown = 0;
				rows.forEach(function (tr) { tr.hidden = q !== "" && tr.textContent.toLowerCase().indexOf(q) < 0; if (!tr.hidden) shown++; });
				count.textContent = q === "" ? rows.length + " rows" : shown + " of " + rows.length + " rows";
			});
		}
		// Column under the mouse.
		var hot = -1;
		function light(i) {
			if (i === hot) return;
			[head].concat(rows).forEach(function (tr) {
				if (hot >= 0 && tr.cells[hot]) tr.cells[hot].classList.remove("col-hot");
				if (i >= 0 && tr.cells[i]) tr.cells[i].classList.add("col-hot");
			});
			hot = i;
		}
		t.addEventListener("mouseover", function (e) { var c = e.target.closest("td, th"); if (c && t.contains(c)) light(c.cellIndex); });
		t.addEventListener("mouseleave", function () { light(-1); });
		// Sorting.
		Array.prototype.forEach.call(head.cells, function (th, i) {
			th.addEventListener("click", function (e) {
				if (e.target.classList.contains("grip")) return;
				var dir = th.dataset.sort === "asc" ? "desc" : th.dataset.sort === "desc" ? "" : "asc";
				Array.prototype.forEach.call(head.cells, function (h) { delete h.dataset.sort; });
				var order = rows.slice();
				if (dir) {
					th.dataset.sort = dir;
					var numeric = rows.some(function (r) { return r.cells[i] && !isNaN(num(r.cells[i].textContent)); });
					order.sort(function (a, b) {
						var x = a.cells[i] ? a.cells[i].textContent.trim() : "", y = b.cells[i] ? b.cells[i].textContent.trim() : "";
						var r;
						if (numeric) {
							var nx = num(x), ny = num(y);
							if (isNaN(nx) && isNaN(ny)) r = 0; else if (isNaN(nx)) return 1; else if (isNaN(ny)) return -1; else r = nx - ny;
						} else r = x.localeCompare(y);
						return dir === "asc" ? r : -r;
					});
				}
				order.forEach(function (r) { body.appendChild(r); });
			});
			// Resizing.
			var grip = document.createElement("span");
			grip.className = "grip";
			grip.title = "Drag to resize; double-click to reset";
			th.appendChild(grip);
			grip.addEventListener("pointerdown", function (e) {
				e.preventDefault();
				if (!t.classList.contains("fixed")) {
					var widths = Array.prototype.map.call(head.cells, function (h) { return h.offsetWidth; });
					Array.prototype.forEach.call(head.cells, function (h, k) { h.style.width = widths[k] + "px"; });
					t.style.width = t.offsetWidth + "px";
					t.classList.add("fixed");
				}
				var x0 = e.clientX, w0 = th.offsetWidth, tw0 = t.offsetWidth;
				grip.classList.add("on");
				grip.setPointerCapture(e.pointerId);
				function move(ev) {
					var w = Math.max(28, w0 + ev.clientX - x0);
					th.style.width = w + "px";
					t.style.width = (tw0 + w - w0) + "px";
				}
				function up() { grip.classList.remove("on"); grip.removeEventListener("pointermove", move); grip.removeEventListener("pointerup", up); }
				grip.addEventListener("pointermove", move);
				grip.addEventListener("pointerup", up);
			});
			grip.addEventListener("dblclick", function () {
				t.classList.remove("fixed");
				t.style.width = "";
				Array.prototype.forEach.call(head.cells, function (h) { h.style.width = ""; });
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

	// Front page: today's date beside the nameplate.
	document.querySelectorAll("[data-today]").forEach(function (p) {
		var d = new Date();
		p.textContent = d.toLocaleDateString("en-US", { weekday: "long" });
		p.appendChild(document.createElement("br"));
		p.appendChild(document.createTextNode(d.toLocaleDateString("en-US", { year: "numeric", month: "long", day: "numeric" })));
	});

	// Microfilm reader: a frame, or Earlier and Later, puts that day's page in the reader.
	document.querySelectorAll("[data-reel]").forEach(function (reel) {
		var frames = Array.prototype.slice.call(reel.querySelectorAll(".frame"));
		var page = reel.querySelector(".reader-page"), text = reel.querySelector(".reader-text"), strip = reel.querySelector(".film");
		var at = Math.max(0, frames.findIndex(function (f) { return f.hasAttribute("aria-current"); }));
		function show(i) {
			var f = frames[i], img = page.querySelector("img");
			frames[at].removeAttribute("aria-current");
			f.setAttribute("aria-current", "true");
			at = i;
			img.src = f.dataset.page;
			img.alt = f.dataset.paper + ", " + f.dataset.date + ", front page";
			page.href = text.querySelector(".cta").href = f.href;
			text.querySelector(".kicker").textContent = f.dataset.date;
			text.querySelector("h3").textContent = f.dataset.title;
			text.querySelector(".meta").textContent = f.dataset.paper;
			reel.querySelectorAll("[data-turn]").forEach(function (b) { b.disabled = !frames[at + +b.dataset.turn]; });
			strip.scrollLeft = f.offsetLeft - strip.offsetLeft - (strip.clientWidth - f.offsetWidth) / 2;
		}
		frames.forEach(function (f, i) {
			f.addEventListener("click", function (e) {
				if (e.ctrlKey || e.metaKey || e.shiftKey) return;
				e.preventDefault();
				show(i);
			});
		});
		reel.querySelectorAll("[data-turn]").forEach(function (b) {
			b.addEventListener("click", function () { if (frames[at + +b.dataset.turn]) show(at + +b.dataset.turn); });
		});
		strip.scrollLeft = frames[at].offsetLeft - strip.offsetLeft - (strip.clientWidth - frames[at].offsetWidth) / 2;
	});

	// Search page: look ?q= up in /search.json. Every word must be found; a match in a title counts most.
	var found = document.getElementById("search-results");
	var q = found && (new URLSearchParams(location.search).get("q") || "").trim();
	if (q) {
		document.querySelectorAll(".search input").forEach(function (i) { i.value = q; });
		var note = document.getElementById("search-note");
		note.textContent = "Searching\u2026";
		fetch("/search.json").then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); }).then(function (data) {
			var total = searchFor(q, data);
			note.textContent = total ? total + (total === 1 ? " result" : " results") + " for \u201c" + q + "\u201d" : "Nothing found for \u201c" + q + "\u201d. Search covers headlines, summaries, names, companies and dates, not every word of every page.";
		}).catch(function () { note.textContent = "The search list did not load. Please try again."; });
	}
	function plain(s) { return s.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[\u2018\u2019']/g, ""); }
	function niceDate(iso) { var p = iso.split("-"); return new Date(+p[0], p[1] - 1, +p[2]).toLocaleDateString("en-US", { year: "numeric", month: "long", day: "numeric" }); }
	// "October 29, 1929", "29 Oct 1929", "10/29/1929", "1929-10-29", "Oct 1929", "1929" -> a prefix of an ISO date.
	function dateIn(text) {
		var m, two = function (n) { return ("0" + n).slice(-2); };
		if ((m = text.match(/^(1[89]\d\d)(?:-(\d\d?))?(?:-(\d\d?))?$/))) return m[1] + (m[2] ? "-" + two(m[2]) : "") + (m[3] ? "-" + two(m[3]) : "");
		if ((m = text.match(/^(\d\d?)\/(\d\d?)\/(1[89]\d\d)$/))) return m[3] + "-" + two(m[1]) + "-" + two(m[2]);
		var months = "jan feb mar apr may jun jul aug sep oct nov dec".split(" ");
		m = text.toLowerCase().match(/^([a-z]{3})[a-z]*\.?\s+(?:(\d\d?)(?:st|nd|rd|th)?,?\s+)?(1[89]\d\d)$/);
		if (!m && (m = text.toLowerCase().match(/^(\d\d?)\s+([a-z]{3})[a-z]*\.?,?\s+(1[89]\d\d)$/))) m = [m[0], m[2], m[1], m[3]];
		if (!m || months.indexOf(m[1]) < 0) return "";
		return m[3] + "-" + two(months.indexOf(m[1]) + 1) + (m[2] ? "-" + two(m[2]) : "");
	}
	function searchFor(q, data) {
		var words = plain(q).split(/[^a-z0-9$.&]+/).filter(Boolean), date = dateIn(q), count = 0;
		function score(title, more) {
			var t = plain(title), m = plain(more), n = 0;
			if (!words.length) return 0;
			for (var i = 0; i < words.length; i++) {
				if (t.indexOf(words[i]) >= 0) n += 3; else if (m.indexOf(words[i]) >= 0) n += 1; else return 0;
			}
			return n + (t.indexOf(plain(q)) >= 0 ? 4 : 0);
		}
		function list(head, items, max) {
			if (!items.length) return;
			count += items.length;
			var h = document.createElement("h2"), ul = document.createElement("ul");
			h.textContent = head;
			items.slice(0, max).forEach(function (it) {
				var li = document.createElement("li"), a = document.createElement("a");
				a.href = it.url; a.textContent = it.title; li.appendChild(a);
				if (it.meta) { var s = document.createElement("span"); s.className = "meta"; s.textContent = it.meta; li.appendChild(s); }
				if (it.text) { var p = document.createElement("p"); p.textContent = it.text; li.appendChild(p); }
				ul.appendChild(li);
			});
			found.appendChild(h); found.appendChild(ul);
			if (items.length > max) { var more = document.createElement("p"); more.className = "note"; more.textContent = "Showing the first " + max + " of " + items.length + ". Add a word to narrow it down."; found.appendChild(more); }
		}
		function ranked(rows, make) {
			return rows.map(function (r) { return { r: r, n: score(r[0], r[2]) }; }).filter(function (x) { return x.n > 0; }).sort(function (a, b) { return b.n - a.n; }).map(function (x) { return make(x.r); });
		}
		function article(r) { return { title: r[0], url: r[1], text: r[2], meta: (data.papers[r[4]] || r[4]) + ", " + niceDate(r[3]) }; }
		if (date) list("Days", data.days.filter(function (d) { return d.indexOf(date) === 0; }).map(function (d) { return { title: niceDate(d), url: "/" + d.replace(/-/g, "/") + "/" }; }), 40);
		list("Names and companies", ranked(data.names, function (r) { return { title: r[0], url: r[1] }; }), 20);
		var arts = date ? data.articles.filter(function (r) { return r[3].indexOf(date) === 0; }).map(article) : ranked(data.articles, article);
		list("Articles", arts, 60);
		return count;
	}
})();
