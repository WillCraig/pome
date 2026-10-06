(function () {
  const root = document.documentElement;
  const meta = document.querySelector('meta[name="color-scheme"]');
  const toggle = document.querySelector("[data-theme-toggle]");
  const media = window.matchMedia("(prefers-color-scheme: dark)");

  function storedTheme() {
    try {
      const value = localStorage.getItem("color-scheme");
      return value === "light" || value === "dark" ? value : null;
    } catch (error) {
      return null;
    }
  }

  function applyTheme(value) {
    root.classList.remove("theme-light", "theme-dark");
    if (value === "light" || value === "dark") {
      root.classList.add(value === "dark" ? "theme-dark" : "theme-light");
      if (meta) meta.setAttribute("content", value);
    } else if (meta) {
      meta.setAttribute("content", "light dark");
    }
    if (!toggle) return;
    const pinned = value === "light" || value === "dark";
    const opposite = media.matches ? "light" : "dark";
    toggle.setAttribute("aria-pressed", pinned ? "true" : "false");
    if (pinned) {
      toggle.textContent = "System";
      toggle.setAttribute("aria-label", "Use the system color theme");
    } else if (opposite === "dark") {
      toggle.textContent = "Dark";
      toggle.setAttribute("aria-label", "Switch to the dark theme");
    } else {
      toggle.textContent = "Light";
      toggle.setAttribute("aria-label", "Switch to the light theme");
    }
  }

  if (toggle) {
    applyTheme(storedTheme());
    toggle.addEventListener("click", function () {
      const current = storedTheme();
      if (current) {
        try { localStorage.removeItem("color-scheme"); } catch (error) {}
        applyTheme(null);
        return;
      }
      const opposite = media.matches ? "light" : "dark";
      try { localStorage.setItem("color-scheme", opposite); } catch (error) {}
      applyTheme(opposite);
    });
    media.addEventListener("change", function () {
      if (!storedTheme()) applyTheme(null);
    });
  }

  const links = Array.prototype.slice.call(document.querySelectorAll('.site-nav a[href^="#"]'));
  const sections = links.map(function (link) {
    return document.querySelector(link.getAttribute("href"));
  }).filter(Boolean);
  if (sections.length && "IntersectionObserver" in window) {
    const spy = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        links.forEach(function (link) {
          link.removeAttribute("aria-current");
        });
        const active = links.find(function (link) {
          return link.getAttribute("href") === "#" + entry.target.id;
        });
        if (active) active.setAttribute("aria-current", "true");
      });
    }, { rootMargin: "-45% 0px -48% 0px", threshold: 0 });
    sections.forEach(function (section) { spy.observe(section); });
  }

  document.querySelectorAll(".snippet pre, .install-block pre").forEach(function (pre) {
    const host = pre.parentElement;
    if (!host) return;
    const button = document.createElement("button");
    button.type = "button";
    button.className = "copy";
    button.textContent = "Copy";
    button.addEventListener("click", function () {
      const text = pre.innerText;
      const done = function (ok) {
        button.textContent = ok ? "Copied" : "Select";
        window.setTimeout(function () { button.textContent = "Copy"; }, 1600);
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(function () { done(true); }, function () { done(false); });
      } else {
        done(false);
      }
    });
    host.appendChild(button);
  });

  const view = document.querySelector("#demo");
  const code = view ? view.querySelector("code") : null;
  const replay = document.querySelector("[data-replay]");
  const sr = document.querySelector("#demo-sr");
  if (!view || !code || !replay) return;

  const original = code.innerHTML;
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  let generation = 0;

  function segmentsFrom(html) {
    const holder = document.createElement("template");
    holder.innerHTML = html;
    const segments = [];
    function walk(node, className) {
      node.childNodes.forEach(function (child) {
        if (child.nodeType === 3) {
          segments.push({ className: className, text: child.textContent });
        } else if (child.nodeType === 1) {
          walk(child, child.className || className);
        }
      });
    }
    walk(holder.content, "");
    return segments;
  }

  function wait(ms, gen) {
    return new Promise(function (resolve) {
      window.setTimeout(function () {
        resolve(gen === generation);
      }, ms);
    });
  }

  async function play() {
    const gen = ++generation;
    const segments = segmentsFrom(original);
    code.textContent = "";
    view.setAttribute("aria-hidden", "true");
    if (sr) sr.textContent = segments.map(function (segment) { return segment.text; }).join("");
    replay.disabled = true;
    view.setAttribute("aria-busy", "true");
    let current = null;
    let currentClass = null;
    for (let index = 0; index < segments.length; index += 1) {
      const segment = segments[index];
      if (gen !== generation) return;
      if (!current || currentClass !== segment.className) {
        current = document.createElement("span");
        if (segment.className) current.className = segment.className;
        currentClass = segment.className;
        code.appendChild(current);
      }
      for (let charIndex = 0; charIndex < segment.text.length; charIndex += 1) {
        if (gen !== generation) return;
        current.append(segment.text[charIndex]);
        const caret = code.querySelector(".caret");
        if (caret) caret.remove();
        const mark = document.createElement("span");
        mark.className = "caret";
        mark.setAttribute("aria-hidden", "true");
        code.appendChild(mark);
        const character = segment.text[charIndex];
        const delay = character === "\n" ? 28 : (segment.className === "cmd" ? 14 : 7);
        const keepGoing = await wait(delay, gen);
        if (!keepGoing) return;
      }
      if (segment.className === "cmd") {
        const keepGoing = await wait(220, gen);
        if (!keepGoing) return;
      }
    }
    replay.disabled = false;
    view.removeAttribute("aria-busy");
    view.removeAttribute("aria-hidden");
    if (sr) sr.textContent = "";
  }

  if (reduce) return;

  replay.addEventListener("click", function () {
    play().catch(function () {
      generation += 1;
      code.innerHTML = original;
      replay.disabled = false;
      view.removeAttribute("aria-busy");
      view.removeAttribute("aria-hidden");
      if (sr) sr.textContent = "";
    });
  });

  play().catch(function () {
    code.innerHTML = original;
    replay.disabled = false;
    view.removeAttribute("aria-busy");
    view.removeAttribute("aria-hidden");
    if (sr) sr.textContent = "";
  });
})();
