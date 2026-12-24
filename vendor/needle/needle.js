// Needle: the Patchwork command bar.
//
// One dependency-free custom element, <pw-command-bar>, that every Patchwork
// app embeds. It searches the app it is in and every peer app the person can
// open, and routes a peer result into that app in a new tab.
//
// Light DOM on purpose. The design guide (internal-docs design/README.md) says
// token names are the same in every app and each app sets its own values, so
// the bar must inherit the host app's tokens. A shadow root would cut it off
// from them and each app would have to re-declare every value.
//
// The element carries no policy. Each app answers for its own records, as the
// signed-in person, with its own policies (Weave: app/policies/admin). The bar
// only asks and draws.

const RECENT_KEY = "patchwork:command-bar:recent";
const RECENT_MAX = 5;

/** Peers get their own budget: a slow app must never hold up the bar. */
const PEER_TIMEOUT_MS = 2500;
const DEBOUNCE_MS = 180;
const MIN_LENGTH = 2;

/** Rows the bar draws itself, with no template in the host page. */
const BUILT_IN_ICON = "circle-dot";

export class CommandBar extends HTMLElement {
  #dialog;
  #input;
  #list;
  #staticPane;
  #resultsPane;
  #emptyNote;
  #controller = null;
  #timer = null;
  #selected = -1;
  /** Whether the person moved the highlight themselves, rather than it being the default. */
  #moved = false;
  #optionCount = 0;
  #recent = [];
  // Whether this page has seen the recent-pick key hold its own person's copy.
  // A key that was there and is gone is the site's data cleared, which is not
  // the same as a browser that stores nothing.
  #claimed = false;
  #peers = [];
  #sources = [];
  /** Every app the registry names: where a row may point, and what to call it. */
  #apps = [];
  #ready = false;
  /** Query whose results are currently drawn, so a late reply cannot overwrite a newer one. */
  #drawnFor = "";

  connectedCallback() {
    // connectedCallback runs again on every insertion; setup must be idempotent.
    if (this.#ready) return;
    this.#ready = true;

    this.#dialog = this.querySelector("[data-command-bar-dialog]");
    this.#input = this.querySelector("[data-command-bar-input]");
    this.#list = this.querySelector("[data-command-bar-list]");
    this.#staticPane = this.querySelector("[data-command-bar-static]");
    this.#resultsPane = this.querySelector("[data-command-bar-results]");
    this.#emptyNote = this.querySelector("[data-command-bar-empty]");

    if (!this.#dialog || !this.#input) {
      console.warn("pw-command-bar: no dialog or input in the element; the bar stays off.");
      return;
    }

    this.#recent = this.#loadRecent();
    if (!this.#personKey()) {
      console.warn(
        "pw-command-bar: no `person` attribute, so recent picks are not kept. " +
          "Set it to a value that is stable for the signed-in person (see docs/PROTOCOL.md)."
      );
    }

    // Reading the registry must never take the bar down with it. Whatever is
    // wrong in it, the static commands in the page still work, and an app
    // keeps its ⌘K. Without this guard a single bad entry throws inside
    // connectedCallback, the listeners below are never added, and the bar is
    // silently dead: no error the person can see, and nothing happens when
    // they type.
    this.#apps = [];
    try {
      this.#sources = this.#readSources();
    } catch (error) {
      console.warn("pw-command-bar: the registry could not be read; this app only.", error);
      this.#sources = [];
      this.#apps = [];
    }
    this.#peers = this.#sources.filter((source) => source.kind === "peer");

    window.addEventListener("keydown", this.#onKeydown);
    window.addEventListener("click", this.#onTriggerClick);
    // Another tab wrote the key: a sign in, a sign out, or the site's data
    // cleared. Whichever it was, this page may no longer be holding these rows.
    window.addEventListener("storage", this.#onStorage);
    // A page out of the back/forward cache runs no connectedCallback, so this
    // is where it asks again who the picks belong to.
    window.addEventListener("pageshow", this.#onPageShow);

    this.#input.addEventListener("input", () => this.#onInput());
    this.#input.addEventListener("keydown", (event) => this.#onInputKeydown(event));
    this.#list?.addEventListener("click", (event) => this.#onListClick(event));
    this.#list?.addEventListener("mousemove", (event) => this.#onListHover(event));

    this.#installLightDismiss();
  }

  disconnectedCallback() {
    window.removeEventListener("keydown", this.#onKeydown);
    window.removeEventListener("click", this.#onTriggerClick);
    window.removeEventListener("storage", this.#onStorage);
    window.removeEventListener("pageshow", this.#onPageShow);
    this.#controller?.abort();
    clearTimeout(this.#timer);
    this.#ready = false;
  }

  // ── Where results come from ────────────────────────────────────────────

  // Two kinds of source, both declared by the host app's server, never by the
  // person typing:
  //
  //   local — this app's own search endpoint, a path on this origin.
  //   peer  — another Patchwork app, by absolute origin, from the registry.
  //
  // The registry is the allowlist. A result is only ever opened at an origin
  // that is in it, so a peer that is compromised or returns a bad row cannot
  // send anybody to an unrelated site (see #safeUrl).
  #readSources() {
    const sources = [];
    const localName = this.getAttribute("app-name");

    const localPath = this.getAttribute("local-search");
    const localSource = localPath
      ? {
          kind: "local",
          key: "local",
          name: localName || "This app",
          origin: window.location.origin,
          url: new URL(localPath, window.location.origin),
          // Filled in below from this app's own registry entry, if it has one.
          hue: this.#hueOf(this.getAttribute("app-hue"))
        }
      : null;
    if (localSource) sources.push(localSource);

    const raw = this.querySelector("[data-command-bar-registry]")?.textContent;
    if (!raw) return sources;

    let registry;
    try {
      registry = JSON.parse(raw);
    } catch (error) {
      console.warn("pw-command-bar: the registry is not valid JSON; peers are off.", error);
      return sources;
    }

    for (const app of registry.apps || []) {
      if (!app.origin) continue;
      let origin;
      try {
        origin = new URL(app.origin).origin;
      } catch {
        continue;
      }
      if (!/^https?:/.test(origin)) continue;

      // Every app in the registry is a place rows may point at, and a name to
      // call it by. An app with no `search` is one of those and nothing more:
      // it is never asked. That covers an app that has no search endpoint yet,
      // and one that cannot host a bar but is still worth opening.
      this.#apps.push({
        key: app.key,
        name: app.name || app.key,
        origin,
        hue: this.#hueOf(app.hue),
        // The public id prefixes this app owns. A prefix belongs to one model
        // in one app (internal-docs/encoded-id-prefixes.md), so a pasted id
        // names its app with no need to ask anybody.
        prefixes: Array.isArray(app.prefixes) ? app.prefixes : [],
        // The id shapes that are not encoded ids, as anchored patterns.
        idPatterns: this.#patternsOf(app.idPatterns)
      });

      if (!app.search) continue;
      // This app's own rows come from `local`, so it is not also a peer.
      if (origin === window.location.origin) continue;

      let url;
      try {
        url = new URL(app.search, origin);
      } catch {
        continue;
      }
      sources.push({
        kind: "peer",
        key: app.key,
        name: app.name || app.key,
        origin,
        url,
        icon: app.icon,
        hue: this.#hueOf(app.hue)
      });
    }

    // A registry that names this app gives it its own patch, so the app you
    // are in is one patch among the others rather than the odd grey one.
    if (localSource && !localSource.hue) {
      localSource.hue =
        this.#apps.find((candidate) => candidate.origin === window.location.origin)?.hue || null;
    }
    return sources;
  }

  // A hue is a token name such as "grape", and nothing else: it goes into a
  // style property, so anything that is not a plain name is dropped.
  #hueOf(value) {
    return /^[a-z][a-z-]*$/.test(value || "") ? value : null;
  }

  /* A bad pattern in the registry must cost one app its id shapes, not the
   * whole bar, so each is compiled on its own. The length cap keeps a typo
   * from becoming a pattern that takes a long time to run on every keystroke. */
  #patternsOf(value) {
    if (!Array.isArray(value)) return [];
    const compiled = [];
    for (const source of value) {
      if (typeof source !== "string" || source.length > 120) continue;
      try {
        compiled.push(new RegExp(`^(?:${source})$`, "i"));
      } catch {
        // A pattern that does not compile is simply not offered.
      }
    }
    return compiled;
  }

  // ── Opening and closing ───────────────────────────────────────────────

  // Bound fields, not methods: these two are added to and removed from window,
  // so they need one stable reference each. A private method cannot be
  // reassigned, so binding one in connectedCallback would throw.
  #onKeydown = (event) => {
    if (!(event.metaKey || event.ctrlKey)) return;
    if (event.key?.toLowerCase() !== "k") return;
    event.preventDefault();
    this.#dialog.open ? this.close() : this.open();
  };

  #onStorage = (event) => {
    if (event.key !== null && event.key !== RECENT_KEY) return;
    this.#dropRecentIfNotOurs();
    if (this.#recent.length === 0) this.#drawRecent();
  };

  #onPageShow = (event) => {
    if (!event.persisted) return;
    this.#recent = this.#loadRecent();
  };

  #onTriggerClick = (event) => {
    if (event.target.closest?.("[data-command-bar-trigger]")) this.open();
  };

  open() {
    if (this.#dialog.open) return;
    // A tab that stayed open across a sign out still holds the last person's
    // picks. Read the owner again, every time, before any of them is drawn.
    this.#dropRecentIfNotOurs();
    // showModal gives the inert page, the focus containment, the top layer and
    // Esc for free. Never add role="dialog", aria-modal or a focus trap.
    this.#dialog.showModal();
    this.#moved = false;
    this.#input.value = "";
    this.#filterStatic();
    this.#clearResults();
    this.#input.focus();
  }

  close() {
    this.#controller?.abort();
    clearTimeout(this.#timer);
    this.#dialog.close();
  }

  // closedby="any" is on the dialog in the markup. Safari has no support for it
  // yet, so light dismiss gets the pointer-position fallback. Press and release
  // must both be outside, so selecting text and letting go on the backdrop does
  // not dismiss the bar.
  #installLightDismiss() {
    if ("closedBy" in HTMLDialogElement.prototype) return;
    const outside = (event) => {
      const box = this.#dialog.getBoundingClientRect();
      return (
        event.clientX < box.left ||
        event.clientX > box.right ||
        event.clientY < box.top ||
        event.clientY > box.bottom
      );
    };
    let pressedOutside = false;
    this.#dialog.addEventListener("pointerdown", (event) => {
      pressedOutside = outside(event);
    });
    this.#dialog.addEventListener("pointerup", (event) => {
      if (pressedOutside && outside(event)) this.close();
    });
  }

  // ── Typing ────────────────────────────────────────────────────────────

  #onInput() {
    this.#moved = false;
    this.#filterStatic();
    clearTimeout(this.#timer);
    this.#controller?.abort();

    const query = this.#query;
    if (query.length < MIN_LENGTH) {
      this.#clearResults();
      return;
    }

    // A search is about to run, so the box is not empty of answers yet. Without
    // this the note shows for the length of the debounce on every keystroke,
    // which is the same lie as showing it while an app is still answering.
    if (this.#sources.length > 0) this.#emptyNote.hidden = true;

    this.#timer = setTimeout(() => this.#search(query), DEBOUNCE_MS);
  }

  #onInputKeydown(event) {
    const items = this.#visibleItems();
    switch (event.key) {
      case "ArrowDown":
        event.preventDefault();
        this.#moved = true;
        this.#select(Math.min(this.#selected + 1, items.length - 1), items);
        break;
      case "ArrowUp":
        event.preventDefault();
        this.#moved = true;
        this.#select(Math.max(this.#selected - 1, 0), items);
        break;
      case "Home":
        if (!event.shiftKey) return;
        event.preventDefault();
        this.#moved = true;
        this.#select(0, items);
        break;
      case "End":
        if (!event.shiftKey) return;
        event.preventDefault();
        this.#moved = true;
        this.#select(items.length - 1, items);
        break;
      case "Enter": {
        const item = items[this.#selected];
        if (!item) return;
        event.preventDefault();
        // ⌘↵ forces a new tab even for a row in this app.
        this.#run(item, { newTab: event.metaKey || event.ctrlKey });
        break;
      }
    }
  }

  get #query() {
    return this.#input.value.trim();
  }

  // Static commands live in the page already, one .cmdk-item each. Typing
  // filters them on their label and data-keywords.
  #filterStatic() {
    const query = this.#query.toLowerCase();

    for (const item of this.#staticPane?.querySelectorAll(".cmdk-item") || []) {
      const haystack = `${item.textContent} ${item.dataset.keywords || ""}`.toLowerCase();
      item.hidden = query.length > 0 && !haystack.includes(query);
    }
    for (const section of this.#staticPane?.querySelectorAll(".cmdk-section") || []) {
      const rows = section.querySelectorAll(".cmdk-item");
      section.hidden = rows.length > 0 && Array.from(rows).every((row) => row.hidden);
    }
    // Recent belongs to the empty box only. Once there is a query, the live
    // results answer it, and a remembered row would be a stale duplicate that
    // happens to match on its path.
    const recentPane = this.#staticPane?.querySelector("[data-command-bar-recent]");
    if (query.length === 0 && this.#recent.length > 0) {
      this.#drawRecent();
    } else if (recentPane) {
      recentPane.hidden = true;
      recentPane.replaceChildren();
    }

    this.#emptyNote.hidden = this.#visibleItems().length > 0;
    this.#select(0, this.#visibleItems(), { scroll: false });
  }

  #drawRecent() {
    const pane = this.#staticPane?.querySelector("[data-command-bar-recent]");
    if (!pane) return;
    // The last guard before a label reaches the screen. open() is not enough:
    // the bar stays open while a person types, and every keystroke that empties
    // the box draws these rows again, which is a redraw open() never sees.
    this.#dropRecentIfNotOurs();
    if (this.#recent.length === 0) {
      pane.hidden = true;
      pane.replaceChildren();
      return;
    }
    pane.replaceChildren();
    const rows = this.#recent.map((entry) => this.#rowFor(entry)).filter(Boolean);
    if (rows.length === 0) {
      pane.hidden = true;
      return;
    }
    pane.hidden = false;
    pane.append(this.#sectionTitle("Recent"), ...rows);
  }

  // ── Asking every source at once ───────────────────────────────────────

  // A pasted public id names its own app. `usr_k5qx9z` is Weave's and nobody
  // else's, because a prefix belongs to one model in one app
  // (internal-docs/encoded-id-prefixes.md). So the bar can say where it goes
  // without asking any app, and it says so straight away, above the search
  // results that are still arriving.
  //
  // It does not claim the record exists. The app that owns it decides that,
  // and says so on the page that opens.
  #idRow(query) {
    const owner = this.#idOwner(query);
    if (!owner) return null;

    const { app, hint } = owner;
    return {
      type: "public-id",
      label: `Open ${query} in ${app.name}`,
      hint,
      href: `${app.origin}/id/${encodeURIComponent(query)}`,
      source: { kind: "id", key: app.key, name: app.name, origin: app.origin, hue: app.hue },
      away: app.origin !== window.location.origin,
      opensName: app.name,
      opensHue: app.hue
    };
  }

  /* Which app owns a pasted id, by the two id shapes the company uses.
   *
   * An encoded id is `prefix_body`, and the underscore is part of the rule:
   * "The `_` is the separator between the prefix and the id"
   * (internal-docs/encoded-id-prefixes.md). Matching without it would read
   * `session` as the prefix `ses`, `capture` as `cap` and `appears` as `app`,
   * all three of which are live prefixes, so ordinary words would be offered
   * as ids. The separator is what makes the test safe.
   *
   * The other shapes (Weave's `PWL…`, Krater's `PTN-…`, Quilt's `QLT-…`) are
   * not encoded ids and have no prefix to take. Each app names its own in the
   * registry as an anchored pattern. The registry is written by the app's
   * server from a file in this repo, the same trusted path as the origin
   * allowlist, so a pattern from it is compiled, not treated as hostile. */
  #idOwner(query) {
    // internal-docs says a prefix is 2 to 6 letters, but Weave ships
    // `takeout_` and `rvkcall_`, which are 7. The bar matches what exists.
    const encoded = query.match(/^([A-Za-z]{2,8})_([A-Za-z0-9]{4,})$/);
    if (encoded) {
      const prefix = encoded[1].toLowerCase();
      const app = this.#apps.find((candidate) =>
        candidate.prefixes.some((owned) => owned.toLowerCase() === prefix)
      );
      return app ? { app, hint: `${prefix}_ is ${app.name}` } : null;
    }

    for (const app of this.#apps) {
      for (const pattern of app.idPatterns) {
        if (pattern.test(query)) return { app, hint: `a ${app.name} id` };
      }
    }
    return null;
  }

  async #search(query) {
    this.#controller = new AbortController();
    const signal = this.#controller.signal;

    // Every source is asked at the same time and each one draws as it answers,
    // so one slow or broken app only costs its own rows.
    const found = new Map();
    const failed = [];
    let pending = this.#sources.length;

    this.#draw(query, found, failed, pending);

    await Promise.all(
      this.#sources.map(async (source) => {
        try {
          const rows = await this.#ask(source, query, signal);
          found.set(source.key, { source, rows });
        } catch (error) {
          if (error.name === "AbortError") return;
          if (error.name === "SignedOutError") {
            failed.push({ source, reason: "signed-out" });
          } else {
            failed.push({ source, reason: "error" });
            console.warn(`pw-command-bar: ${source.key} search failed`, error);
          }
        }
        pending -= 1;
        if (signal.aborted) return;
        this.#draw(query, found, failed, pending);
      })
    );
  }

  async #ask(source, query, signal) {
    const url = new URL(source.url);
    url.searchParams.set("q", query);

    // A peer gets its own deadline on top of the shared abort signal.
    const timeout = source.kind === "peer" ? AbortSignal.timeout(PEER_TIMEOUT_MS) : null;
    const response = await fetch(url, {
      method: "GET",
      headers: { Accept: "application/json" },
      // The peer is a different origin on the same site, so its own Lax session
      // cookie still rides along and it answers as the person who is signed in
      // there. Nothing is sent about who the person is here.
      credentials: "include",
      mode: source.kind === "peer" ? "cors" : "same-origin",
      redirect: "manual",
      signal: timeout ? AbortSignal.any([signal, timeout]) : signal
    });

    // 401 means nobody is signed in there, and signing in is the thing that
    // would help, so the bar offers it.
    if (response.status === 401) {
      const error = new Error(`${source.key}: signed out`);
      error.name = "SignedOutError";
      throw error;
    }

    // 403 means the person IS signed in there and may not search. That is not
    // a fault and not something to offer a fix for, so it reads as no rows.
    // The bar must not tell them apart from "nothing matched", because the
    // difference is itself something they may not be allowed to know.
    if (response.status === 403) return [];

    // A redirect means the app answered its JSON endpoint with a sign-in page
    // or a flash. Cross-origin that is opaque, so the reason cannot be read.
    // The protocol forbids it (docs/PROTOCOL.md); guessing "sign in" here is
    // how an ordinary member gets told to sign in to an app they are already
    // in. Say the one true thing instead: it did not answer.
    if (response.type === "opaqueredirect" || response.redirected) {
      throw new Error(`${source.key}: answered with a redirect, not JSON`);
    }

    if (!response.ok) throw new Error(`${source.key}: HTTP ${response.status}`);

    const payload = await response.json();
    const rows = Array.isArray(payload) ? payload : payload.results || [];
    return rows.map((row) => this.#normalize(row, source)).filter(Boolean);
  }

  // The wire shape is the one every Patchwork app already serves:
  // { type, label, hint, path }. `path` may be a path or an absolute URL, and
  // either way it is resolved against the source's own origin, never this one.
  #normalize(row, source) {
    if (!row || typeof row.label !== "string") return null;
    const href = this.#safeUrl(row.url || row.path, source);
    if (!href) return null;

    // Which app the row opens, which is not always the app that answered.
    // Weave's search returns "Open this person in Selvage" rows today, and
    // dropping them would take away a feature people use.
    const origin = new URL(href).origin;
    const opens = this.#apps.find((candidate) => candidate.origin === origin);

    return {
      type: String(row.type || "record"),
      label: row.label,
      hint: typeof row.hint === "string" ? row.hint : "",
      href,
      source,
      // A new tab is about leaving this page, so it follows the origin of the
      // row, not which app answered.
      away: origin !== window.location.origin,
      opensName: opens?.name || new URL(href).host,
      opensHue: opens?.hue || null
    };
  }

  // A row may only point at an origin the registry names, or at the origin
  // that served it. The registry is the allowlist, so a peer that is wrong or
  // compromised cannot use the bar to send anybody to an unrelated site, and
  // javascript: and data: URLs are dropped.
  #safeUrl(value, source) {
    if (typeof value !== "string" || value === "") return null;
    let url;
    try {
      url = new URL(value, source.origin);
    } catch {
      return null;
    }
    if (!/^https?:$/.test(url.protocol)) return null;

    const known =
      url.origin === source.origin ||
      url.origin === window.location.origin ||
      this.#apps.some((candidate) => candidate.origin === url.origin);
    return known ? url.href : null;
  }

  // ── Drawing ───────────────────────────────────────────────────────────

  #draw(query, found, failed, pending = 0) {
    if (query !== this.#query) return; // a newer query is already in the box
    this.#drawnFor = query;

    // Peers answer one at a time, and each answer redraws. Hold the row the
    // person moved to, so a slow app landing a moment before they press Enter
    // does not open something else.
    //
    // Only a row they chose themselves. The highlight on an untouched list is
    // the default, not a choice, and holding that would pin whichever app
    // happened to answer first: the top row would stop being the top row.
    const held = this.#moved ? this.#visibleItems()[this.#selected]?.dataset.href : null;

    this.#resultsPane.replaceChildren();

    // A pasted id goes on top. It is the most exact thing a person can type,
    // and it is known at once, with nothing to wait for.
    const id = this.#idRow(query);
    if (id) this.#resultsPane.append(this.#section(id.source, id.type, [id]));

    // This app first, then peers in registry order, so the rows do not jump
    // around as each app answers.
    for (const source of this.#sources) {
      const entry = found.get(source.key);
      if (!entry || entry.rows.length === 0) continue;
      for (const [type, rows] of this.#byType(entry.rows)) {
        this.#resultsPane.append(this.#section(source, type, rows));
      }
    }

    // Registry order here too, so a notice does not jump about between
    // redraws as the apps answer in whatever order they happen to.
    for (const source of this.#sources) {
      const trouble = failed.find((entry) => entry.source.key === source.key);
      if (trouble) this.#resultsPane.append(this.#notice(source, trouble.reason));
    }

    const items = this.#visibleItems();

    // "Nothing matches" is a claim about every app, so it waits until every
    // app has answered. Said while an app is still thinking it is simply
    // false, and the person retypes or gives up before the answer lands.
    this.#setSearching(pending > 0 && items.length === 0);
    this.#emptyNote.hidden = items.length > 0 || pending > 0;

    const heldIndex = held ? items.findIndex((item) => item.dataset.href === held) : -1;
    this.#select(heldIndex >= 0 ? heldIndex : 0, items, { scroll: heldIndex < 0 });
  }

  // Said once, politely, and only while there is nothing else on screen.
  #setSearching(on) {
    let note = this.#resultsPane.querySelector("[data-command-bar-searching]");
    if (!on) {
      note?.remove();
      return;
    }
    if (note) return;
    note = document.createElement("p");
    note.className = "cmdk-note cmdk-note--searching";
    note.dataset.commandBarSearching = "";
    note.setAttribute("role", "status");
    note.textContent = "Searching…";
    this.#resultsPane.append(note);
  }

  #byType(rows) {
    const groups = new Map();
    for (const row of rows) {
      if (!groups.has(row.type)) groups.set(row.type, []);
      groups.get(row.type).push(row);
    }
    return groups;
  }

  #section(source, type, rows) {
    const section = document.createElement("div");
    section.className = "cmdk-section";

    // A group is named for where its rows go, not for who answered. Usually
    // those are the same app. They are not when one app serves a row that
    // another owns: Weave offers "Open this person in Selvage". Such a group
    // belongs under Selvage, with Selvage's patch, because the person is
    // choosing a destination. Who answered is still said, after "via".
    const opens = rows[0]?.opensName;
    const hue = rows[0]?.opensHue;
    const foreign = opens && rows.every((row) => row.opensName === opens) && opens !== source.name;

    this.#paint(section, foreign ? hue : source.hue);

    let label = this.#typeTitle(type);
    if (foreign) {
      // An app whose rows are typed after itself ("selvage") would read
      // "Selvage · Selvage", so the type gives way to the name.
      const same = label.toLowerCase() === opens.toLowerCase();
      label = same ? `${opens} · via ${source.name}` : `${opens} · ${label} · via ${source.name}`;
    } else if (source.kind === "peer" || source.kind === "id") {
      // Rows from this app say nothing: the person is looking at it already.
      label = `${source.name} · ${label}`;
    }

    section.append(this.#sectionTitle(label, { patch: true }));
    for (const row of rows) section.append(this.#row(row));
    return section;
  }

  // Every app is a patch of one colour, named by a token so it follows the
  // light and dark values the host app already sets. This is the one thing the
  // bar draws that the apps do not: which cloth a row is cut from.
  #paint(element, hue) {
    if (hue) element.style.setProperty("--cmdk-patch", `var(--color-${hue})`);
  }

  #typeTitle(type) {
    const template = this.querySelector(`template[data-result-type="${CSS.escape(type)}"]`);
    if (template?.dataset.resultTitle) return template.dataset.resultTitle;
    return type.charAt(0).toUpperCase() + type.slice(1).replace(/[_-]/g, " ");
  }

  #sectionTitle(text, { patch = false } = {}) {
    const title = document.createElement("div");
    title.className = "cmdk-section-title";
    if (patch) {
      // Decoration only: the heading already says the app's name in words.
      const swatch = document.createElement("span");
      swatch.className = "cmdk-patch";
      swatch.setAttribute("aria-hidden", "true");
      title.append(swatch);
    }
    const label = document.createElement("span");
    label.textContent = text;
    title.append(label);
    return title;
  }

  // A host page may ship a <template data-result-type="user"> to control the
  // icon and shape of a row. Without one the bar builds a plain row, so an app
  // never has to declare a template for a type a peer invented.
  #row(row) {
    const template = this.querySelector(`template[data-result-type="${CSS.escape(row.type)}"]`);
    // A template may carry only a title, with no row of its own, so the shape
    // falls back to the plain row.
    const shape = template?.content.firstElementChild;
    const item = shape ? shape.cloneNode(true) : this.#plainRow();

    item.dataset.href = row.href;
    item.dataset.newTab = String(row.away);
    const label = item.querySelector("[data-label]") || item;
    label.textContent = row.label;
    const hint = item.querySelector("[data-hint]");
    if (hint) hint.textContent = row.hint;
    if (row.away) {
      item.classList.add("cmdk-item--peer");
      this.#paint(item, row.opensHue);
      // Tell everybody, not just the sighted, that this one leaves the app,
      // and which app it opens. The arrow is decoration on top of the words.
      item.append(this.#awayMark(row.opensName));
    }
    return item;
  }

  #plainRow() {
    const item = document.createElement("button");
    item.type = "button";
    item.className = "cmdk-item";
    item.setAttribute("role", "option");
    const label = document.createElement("span");
    label.className = "cmdk-item-label";
    label.dataset.label = "";
    const hint = document.createElement("span");
    hint.className = "cmdk-item-hint";
    hint.dataset.hint = "";
    item.append(label, hint);
    return item;
  }

  // An app that answered 401 gets one row that opens it, because signing in
  // there is the thing that makes its rows appear. An app that broke says so
  // and is not a button: there is nothing useful to click.
  #notice(source, reason) {
    const section = document.createElement("div");
    section.className = "cmdk-section";
    this.#paint(section, source.hue);
    // Its own heading, or it reads as one more row of whichever app happens to
    // be drawn above it.
    section.append(this.#sectionTitle(source.name, { patch: true }));

    if (reason === "signed-out") {
      const item = this.#plainRow();
      item.classList.add("cmdk-item--peer");
      item.dataset.href = source.origin;
      item.dataset.newTab = "true";
      item.querySelector("[data-label]").textContent = `Sign in to ${source.name} to search it`;
      item.querySelector("[data-hint]").textContent = new URL(source.origin).host;
      // This row certainly leaves the app, so it carries the same mark as any
      // other row that does.
      item.append(this.#awayMark(source.name));
      section.append(item);
    } else {
      const note = document.createElement("p");
      note.className = "cmdk-note";
      note.textContent = `${source.name} did not answer.`;
      section.append(note);
    }
    return section;
  }

  #clearResults() {
    this.#resultsPane.replaceChildren();
    this.#drawnFor = "";
    this.#emptyNote.hidden = this.#visibleItems().length > 0;
  }

  // ── Selection ─────────────────────────────────────────────────────────

  #visibleItems() {
    return Array.from(this.#list?.querySelectorAll(".cmdk-item") || []).filter(
      (item) => !item.hidden && !item.closest("[hidden]")
    );
  }

  // The input is the combobox, so aria-activedescendant is what tells a screen
  // reader which row the arrow keys are on.
  #select(index, items, { scroll = true } = {}) {
    this.#selected = items.length === 0 ? -1 : Math.max(0, Math.min(index, items.length - 1));
    this.#input.removeAttribute("aria-activedescendant");
    // Clear every row first, not only the visible ones: a row filtered out
    // while it was selected would otherwise keep aria-selected="true" and a
    // screen reader would hear two selected options.
    for (const stale of this.#list?.querySelectorAll('.cmdk-item[aria-selected="true"]') || []) {
      stale.setAttribute("aria-selected", "false");
    }
    items.forEach((item, i) => {
      const on = i === this.#selected;
      item.setAttribute("aria-selected", String(on));
      if (!on) return;
      if (!item.id) item.id = `command_bar_option_${++this.#optionCount}`;
      this.#input.setAttribute("aria-activedescendant", item.id);
      if (scroll) item.scrollIntoView({ block: "nearest" });
    });
  }

  #onListClick(event) {
    const item = event.target.closest(".cmdk-item");
    if (item) this.#run(item, { newTab: event.metaKey || event.ctrlKey });
  }

  #onListHover(event) {
    const item = event.target.closest(".cmdk-item");
    if (!item) return;
    const items = this.#visibleItems();
    const index = items.indexOf(item);
    if (index < 0 || index === this.#selected) return;
    this.#moved = true;
    this.#select(index, items, { scroll: false });
  }

  // ── Running a row ─────────────────────────────────────────────────────

  #run(item, { newTab = false } = {}) {
    const { href, command } = item.dataset;
    this.close();

    if (command) {
      // Signing out leaves nothing of this person's behind. The signed-out page
      // has no bar, so without this the labels, emails and ids sit in storage
      // until somebody else signs in at this browser. An app that signs out by
      // another route of its own calls forgetRecent() there.
      if (command === "signout") this.#forgetRecent();
      // An app's own commands (theme, sign out) stay the app's business.
      this.dispatchEvent(
        new CustomEvent("command-bar:command", { detail: { command }, bubbles: true })
      );
      return;
    }
    if (!href) return;

    this.#remember(
      href,
      item.querySelector("[data-label]")?.textContent?.trim() ||
        item.querySelector(".cmdk-item-label")?.textContent?.trim(),
      item.querySelector("[data-hint]")?.textContent?.trim()
    );

    // A static row in the page carries a plain path ("/profile"), so it must
    // be resolved against this page before its origin can be compared. Without
    // the base, new URL() throws and every static row stops working.
    let target;
    try {
      target = new URL(href, window.location.href);
    } catch {
      return;
    }

    // Anything that leaves this app opens beside it, so the person does not
    // lose the page they were on. ⌘↵ asks for a new tab even inside the app.
    if (newTab || target.origin !== window.location.origin) {
      // noopener so the new tab cannot reach back into this one.
      window.open(target.href, "_blank", "noopener");
      return;
    }

    // Turbo, where the app has it, keeps the visit a Turbo visit. Turbo cannot
    // follow a cross-origin URL, so that one goes through the browser.
    if (window.Turbo && target.origin === window.location.origin) {
      window.Turbo.visit(target.href);
    } else {
      window.location.assign(target.href);
    }
  }

  // Recent picks live in this browser only. Each one keeps the label it was
  // picked under, because a path is not a thing a person recognises, and the
  // row that produced it is long gone by the next visit.
  //
  // A remembered row is checked against the registry again on the way out, so
  // an app dropped from the registry stops opening from here.
  // Who the recent picks belong to: the `person` attribute, which the page sets
  // to a value that is stable for the signed-in person and means nothing
  // anywhere else. Without it nothing is stored at all, because the picks
  // carry labels and hints (a project's status, a member's email and public
  // id) and the next person at this browser must not read them.
  #personKey() {
    return (this.getAttribute("person") || "").trim();
  }

  // Who the stored copy belongs to:
  //
  //   null  nothing is stored, or this browser refuses to store. The picks can
  //         then live in this page and nowhere else, which is all a private
  //         window could ever do, so a list already in hand is left alone.
  //   ""    stored, and nobody's: the empty copy a sign out leaves behind, or
  //         the shape an older release wrote, which carried no owner.
  //   other the person it belongs to.
  //
  // The difference between null and "" is what lets a tab that stayed open find
  // out that the person it was showing has signed out.
  #storedOwner() {
    let raw;
    try {
      raw = localStorage.getItem(RECENT_KEY);
    } catch {
      return null;
    }
    if (raw === null) return null;
    let stored;
    try {
      stored = JSON.parse(raw);
    } catch {
      return "";
    }
    if (!stored || typeof stored !== "object" || Array.isArray(stored)) return "";
    return typeof stored.who === "string" ? stored.who : "";
  }

  // Drop the list here, and leave the browser an empty copy that belongs to
  // nobody. Sign out does this. Removing the key instead would leave no picks
  // either, but a second tab of the same person would read "nothing stored",
  // keep drawing the list it holds and write it back on the next pick.
  #forgetRecent() {
    this.#recent = [];
    this.#claimRecent("");
  }

  // Take the key for `person` ("" for nobody), with no picks in it. Whatever
  // the last person left is gone with this write, and the owner stays, which is
  // what a tab that is behind reads to find out that it is behind.
  #claimRecent(person) {
    try {
      localStorage.setItem(RECENT_KEY, JSON.stringify({ who: person, items: [] }));
      this.#claimed = true;
    } catch {
      /* a private window refuses to store; then nothing is stored at all */
    }
  }

  // Whether this page may read and write the stored picks. Every open asks
  // again, because a tab that stayed open across a sign out still holds the
  // last person's list: without this, person B presses the key in that tab and
  // reads person A's labels and hints.
  #checkRecentOwner() {
    const person = this.#personKey();
    const owner = this.#storedOwner();
    if (person && owner === person) {
      // The key is already this person's, so this page has seen it exist. If it
      // disappears later, that is the site's data cleared and not a browser
      // which stores nothing.
      this.#claimed = true;
      return true;
    }
    this.#recent = [];
    // This page names nobody, so it keeps nothing, and leaves the browser an
    // empty copy that belongs to nobody.
    if (!person) {
      this.#claimRecent("");
      return false;
    }
    // Somebody else's copy, or none yet. Either way this person takes the key,
    // which both removes what was there and tells the tab behind to clear.
    this.#claimRecent(person);
    return false;
  }

  // Clear the list this page holds when the browser says it is not this
  // person's: the page names nobody, this person signed out in another tab, or
  // a tab ahead of this one took the key. `null` is a browser with nothing
  // stored, which cannot say either way, so a list in hand is left alone.
  #dropRecentIfNotOurs() {
    const person = this.#personKey();
    const owner = this.#storedOwner();
    // The key was written for this person and is gone now: the site's data was
    // cleared, or another tab removed it. That is not a browser which stores
    // nothing, so the list goes too.
    if (owner === null && this.#claimed) {
      this.#claimed = false;
      this.#recent = [];
      return;
    }
    if (!person || (owner !== null && owner !== person)) this.#recent = [];
  }

  #loadRecent() {
    if (!this.#checkRecentOwner()) return [];
    let stored;
    try {
      stored = JSON.parse(localStorage.getItem(RECENT_KEY) || "null");
    } catch {
      return [];
    }
    if (!stored || !Array.isArray(stored.items)) return [];
    return stored.items
      .filter((entry) => entry && typeof entry.href === "string" && typeof entry.label === "string")
      .slice(0, RECENT_MAX);
  }

  #remember(href, label, hint) {
    const person = this.#personKey();
    // A page that names nobody keeps nothing. A page whose person is not the
    // one the stored copy belongs to must not write over it: the other tab is
    // ahead of this one, and its person is signed in now.
    if (!person) {
      this.#recent = [];
      return;
    }
    // Either this person signed out in another tab, or a tab ahead of this one
    // took the key. The pick is not written and this list is dropped. `null` is
    // a browser that stores nothing, and the picks stay in this page only.
    const owner = this.#storedOwner();
    if (owner !== null && owner !== person) {
      this.#recent = [];
      return;
    }
    const entry = { href, label: label || href, hint: hint || "" };
    this.#recent = [entry, ...this.#recent.filter((old) => old.href !== href)].slice(0, RECENT_MAX);
    try {
      localStorage.setItem(RECENT_KEY, JSON.stringify({ who: person, items: this.#recent }));
      this.#claimed = true;
    } catch {
      /* a private window refuses to store; the bar still works */
    }
  }

  /** Drop the recent picks, here and in this browser. An app calls this when
   * the person signs out by any route of its own, so nothing of theirs is left
   * for the next person at this browser. The bar also calls it for its own
   * sign out row. */
  forgetRecent() {
    this.#forgetRecent();
  }

  #rowFor(entry) {
    let url;
    try {
      url = new URL(entry.href, window.location.origin);
    } catch {
      return null;
    }
    const source =
      this.#apps.find((candidate) => candidate.origin === url.origin) ||
      (url.origin === window.location.origin ? { name: "" } : null);
    if (!source) return null;

    const away = url.origin !== window.location.origin;
    const item = this.#plainRow();
    item.dataset.href = url.href;
    item.dataset.newTab = String(away);
    item.querySelector("[data-label]").textContent = entry.label;
    // The away mark already names the app, so the hint must not name it too,
    // or the row reads "Weave … opens Weave".
    item.querySelector("[data-hint]").textContent = entry.hint || "";
    if (away) {
      item.classList.add("cmdk-item--peer");
      item.append(this.#awayMark(source.name));
      // Nothing above a recent row names its app, so the row carries the
      // app's own colour rather than the grey fallback.
      this.#paint(item, source.hue);
    }
    return item;
  }

  /* Every row that leaves this app ends with the same mark: an arrow in the
   * colour of the app it opens, and the words that say which app that is. The
   * colour is the quick read; the words are what a person who cannot see the
   * colour reads instead. */
  #awayMark(name) {
    const away = document.createElement("span");
    away.className = "cmdk-item-away";
    const arrow = document.createElement("span");
    arrow.className = "cmdk-item-arrow";
    arrow.setAttribute("aria-hidden", "true");
    arrow.textContent = "↗";
    away.append(arrow, document.createTextNode(`opens ${name}`));
    return away;
  }
}

if (!customElements.get("pw-command-bar")) {
  customElements.define("pw-command-bar", CommandBar);
}
