(function () {
  "use strict";

  const SAMPLE_ITEMS = [
    {
      id: "img-1",
      kind: "image",
      label: "Image 1440×900",
      caption: "Image 1440×900 · 312 KB · CleanShot",
      shortcut: "⇧⌘1",
      pinned: false,
      search: "image 1440x900 cleanshot screenshot architecture"
    },
    {
      id: "txt-1",
      kind: "text",
      label: "swift build -c release --arch arm64 --arch x86_64",
      shortcut: "⇧⌘2",
      pinned: false,
      search: "swift build release arm64 x86_64 terminal"
    },
    {
      id: "file-1",
      kind: "file",
      label: "~/Desktop/release-notes-v1.md",
      shortcut: "⇧⌘3",
      pinned: false,
      search: "desktop release-notes-v1.md finder"
    },
    {
      id: "txt-2",
      kind: "text",
      label: "https://pasteslip.com",
      shortcut: "⇧⌘4",
      pinned: false,
      search: "https pasteslip.com safari"
    },
    {
      id: "pin-1",
      kind: "text",
      label: "pablo@pabloio.com",
      shortcut: "⇧⌘a",
      pinned: true,
      search: "pablo@pabloio.com email"
    },
    {
      id: "pin-2",
      kind: "text",
      label: "lipo -archs .build/PasteSlip.app/Contents/MacOS/PasteSlip",
      shortcut: "⇧⌘s",
      pinned: true,
      search: "lipo archs pasteslip universal binary"
    },
    {
      id: "pin-3",
      kind: "text",
      label: "com.pabloio.pasteslip",
      shortcut: "⇧⌘d",
      pinned: true,
      search: "com.pabloio.pasteslip bundle identifier"
    }
  ];

  const historyEl = document.getElementById("demo-history");
  const pinsEl = document.getElementById("demo-pins");
  const pinnedWrapEl = document.getElementById("demo-pinned-wrap");
  const searchEl = document.getElementById("demo-search");
  const previewEl = document.getElementById("demo-preview");
  const previewCaptionEl = document.getElementById("demo-preview-caption");
  const copyBtn = document.getElementById("copy-install");
  const installCmd = document.getElementById("install-cmd");

  let activeId = "img-1";

  function isSubsequence(needle, haystack) {
    let i = 0;
    for (let j = 0; j < haystack.length && i < needle.length; j += 1) {
      if (haystack[j] === needle[i]) i += 1;
    }
    return i === needle.length;
  }

  function filterItems(query) {
    const q = query.trim().toLowerCase();
    if (!q) return SAMPLE_ITEMS;
    return SAMPLE_ITEMS.filter((item) => {
      const hay = (item.label + " " + item.search).toLowerCase();
      return hay.includes(q) || isSubsequence(q, hay);
    });
  }

  function updatePreview(item) {
    if (!previewEl || !previewCaptionEl) return;
    if (item && item.kind === "image") {
      previewCaptionEl.textContent = item.caption;
      previewEl.hidden = false;
    } else {
      previewEl.hidden = true;
    }
  }

  function buildRow(item) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "ps-row" + (item.id === activeId ? " is-active" : "");
    btn.setAttribute("role", "option");
    btn.setAttribute("aria-selected", item.id === activeId ? "true" : "false");

    const main = document.createElement("span");
    main.className = "ps-row-main";

    if (item.kind === "image") {
      const thumb = document.createElement("img");
      thumb.className = "ps-row-thumb";
      thumb.src = "/preview-demo.svg";
      thumb.alt = "";
      main.appendChild(thumb);
    }

    const label = document.createElement("span");
    label.className = "ps-row-text";
    label.textContent = item.label;
    main.appendChild(label);

    const key = document.createElement("span");
    key.className = "ps-row-key";
    key.textContent = item.shortcut;

    btn.appendChild(main);
    btn.appendChild(key);

    const activate = () => {
      activeId = item.id;
      document.querySelectorAll(".ps-row").forEach((el) => {
        el.classList.remove("is-active");
        el.setAttribute("aria-selected", "false");
      });
      btn.classList.add("is-active");
      btn.setAttribute("aria-selected", "true");
      updatePreview(item);
    };

    btn.addEventListener("mouseenter", activate);
    btn.addEventListener("focus", activate);
    btn.addEventListener("click", activate);

    return btn;
  }

  function render() {
    if (!historyEl || !pinsEl || !pinnedWrapEl) return;
    const matches = filterItems(searchEl ? searchEl.value : "");
    const history = matches.filter((i) => !i.pinned);
    const pins = matches.filter((i) => i.pinned);

    if (!matches.some((i) => i.id === activeId)) {
      activeId = matches.length ? matches[0].id : null;
    }

    historyEl.replaceChildren();
    if (history.length === 0 && pins.length === 0) {
      const empty = document.createElement("div");
      empty.className = "ps-empty";
      empty.textContent = "No matches";
      historyEl.appendChild(empty);
    } else {
      history.forEach((item) => historyEl.appendChild(buildRow(item)));
    }

    pinsEl.replaceChildren();
    if (pins.length === 0) {
      pinnedWrapEl.hidden = true;
    } else {
      pinnedWrapEl.hidden = false;
      pins.forEach((item) => pinsEl.appendChild(buildRow(item)));
    }

    const current = matches.find((i) => i.id === activeId) || null;
    updatePreview(current);
  }

  if (searchEl) {
    searchEl.addEventListener("input", render);
  }

  if (copyBtn && installCmd) {
    copyBtn.addEventListener("click", () => {
      const text = installCmd.textContent || "";
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(() => {
          copyBtn.textContent = "Copied";
          window.setTimeout(() => {
            copyBtn.textContent = "Copy";
          }, 1800);
        });
      }
    });
  }

  render();
})();
