// Theme switch, copy buttons, the docs menu on small screens, and the
// "on this page" highlight.
const root = document.documentElement;
const words =
  root.lang === "vi"
    ? { copied: "Đã chép", select: "Hãy chọn và chép", close: "Đóng mục lục" }
    : { copied: "Copied", select: "Select and copy", close: "Close menu" };

// Keep the place in the page when switching language: anchors are the same.
document.querySelector(".lang")?.addEventListener("click", (e) => {
  e.currentTarget.hash = location.hash;
});

document.querySelector(".theme")?.addEventListener("click", () => {
  const next = root.dataset.theme === "dark" ? "light" : "dark";
  root.dataset.theme = next;
  localStorage.setItem("tla-zig-theme", next);
});

for (const button of document.querySelectorAll(".copy")) {
  const label = button.textContent;
  button.addEventListener("click", async () => {
    const code = button.parentElement.querySelector("code").innerText.replace(/\n$/, "");
    try {
      await navigator.clipboard.writeText(code);
      button.textContent = words.copied;
      button.dataset.done = "";
    } catch {
      button.textContent = words.select;
    }
    setTimeout(() => {
      button.textContent = label;
      delete button.dataset.done;
    }, 1600);
  });
}

const toggle = document.querySelector(".side-toggle");
const side = document.querySelector(".side");
const menuLabel = toggle?.textContent;
toggle?.addEventListener("click", () => {
  const open = side.classList.toggle("open");
  toggle.setAttribute("aria-expanded", String(open));
  toggle.textContent = open ? words.close : menuLabel;
});

const tocLinks = [...document.querySelectorAll(".toc a")];
if (tocLinks.length && "IntersectionObserver" in window) {
  const byId = new Map(tocLinks.map((a) => [decodeURIComponent(a.hash.slice(1)), a]));
  const observer = new IntersectionObserver(
    (entries) => {
      for (const e of entries) {
        if (!e.isIntersecting) continue;
        for (const a of tocLinks) delete a.dataset.active;
        byId.get(e.target.id)?.setAttribute("data-active", "");
      }
    },
    { rootMargin: "-10% 0px -75% 0px" },
  );
  for (const id of byId.keys()) {
    const h = document.getElementById(id);
    if (h) observer.observe(h);
  }
}
