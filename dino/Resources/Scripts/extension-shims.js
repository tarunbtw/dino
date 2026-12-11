(() => {
  const root = globalThis;
  const { URL, Response, Blob, DOMException } = root;
  const chrome = root.chrome || root.browser;
  const ours = (() => {
    try { return !!(chrome && chrome.runtime && chrome.runtime.id); } catch (e) { return false; }
  })();
  if (!ours || root.__dinoShim) return;

  // Define Symbol.dispose and Symbol.asyncDispose before extension modules run.
  const symbol = root.Symbol;
  if (symbol) {
    for (const name of ["dispose", "asyncDispose"]) {
      if (symbol[name] === undefined) {
        Object.defineProperty(symbol, name, { value: symbol.for("Symbol." + name) });
      }
    }
  }

  // WebKit requestIdleCallback fallback.
  const nativeIdle = typeof root.requestIdleCallback === "function" ? root.requestIdleCallback.bind(root) : null;
  const nativeCancelIdle = typeof root.cancelIdleCallback === "function" ? root.cancelIdleCallback.bind(root) : null;
  if (!nativeIdle || !nativeCancelIdle) {
    const idle = new Map();
    let idleId = 0;
    root.requestIdleCallback = (callback, options) => {
      const id = ++idleId;
      if (nativeIdle) {
        const nativeId = nativeIdle((deadline) => {
          if (idle.delete(id)) callback(deadline);
        }, options);
        idle.set(id, { nativeId });
      } else {
        const timer = setTimeout(() => {
          if (!idle.delete(id)) return;
          const start = Date.now();
          callback({ didTimeout: false, timeRemaining: () => Math.max(0, 50 - (Date.now() - start)) });
        }, 1);
        idle.set(id, { timer });
      }
      return id;
    };
    root.cancelIdleCallback = (id) => {
      const request = idle.get(id);
      if (request === undefined) {
        if (nativeCancelIdle) nativeCancelIdle(id);
        return;
      }
      idle.delete(id);
      if (request.timer !== undefined) clearTimeout(request.timer);
      else if (nativeCancelIdle) nativeCancelIdle(request.nativeId);
    };
  }

  Object.defineProperty(root, "__dinoShim", { value: true });

  // Keep chrome/browser accessible to WebKit even inside strict extension sandboxes.
  for (const key of ["browser", "chrome"]) {
    const d = Object.getOwnPropertyDescriptor(root, key);
    if (!d || !d.configurable) continue;
    let value = root[key];
    const carries = (v) => { try { return !!(v && v.runtime && v.runtime.id); } catch (e) { return false; } };
    try {
      Object.defineProperty(root, key, {
        configurable: false,
        enumerable: d.enumerable,
        get: () => value,
        set: (v) => { if (carries(v)) value = v; }
      });
    } catch (e) {}
  }

  const inContent = typeof location !== "undefined" && !/^(chrome|webkit)-extension:$/.test(location.protocol);
  const embedded = !inContent && typeof window !== "undefined" && window.top !== window && (() => {
    try {
      const a = location.ancestorOrigins;
      if (a && a.length) return [...a].some((o) => o !== location.origin);
    } catch (e) {}
    try { return window.top.location.origin !== location.origin; } catch (e) { return true; }
  })();
  const runtime = chrome.runtime;
  const worker = typeof ServiceWorkerGlobalScope !== "undefined" && root instanceof ServiceWorkerGlobalScope;
  const background = worker || (!inContent && typeof document !== "undefined" && (() => {
    try { return chrome.extension && typeof chrome.extension.getBackgroundPage === "function" && chrome.extension.getBackgroundPage() === root; }
    catch (e) { return false; }
  })());
  const manifest = (() => { try { return runtime.getManifest() || {}; } catch (e) { return {}; } })();

  // Retain touched WebKit namespace wrappers so GC does not drop shimmed properties.
  const kept = new Set();
  try { Object.defineProperty(root, "__dinoKept", { value: kept }); } catch (e) {}
  const put = (target, key, value) => {
    if (target && (typeof target === "object" || typeof target === "function")) kept.add(target);
    try { Object.defineProperty(target, key, { value, configurable: true, writable: true, enumerable: true }); }
    catch (e) { try { target[key] = value; } catch (e2) {} }
  };

  for (const space of Object.keys(chrome)) {
    let ns;
    try { ns = chrome[space]; } catch (e) { continue; }
    if (!ns || typeof ns !== "object") continue;
    kept.add(ns);
    const desc = Object.getOwnPropertyDescriptor(chrome, space);
    if (!desc || desc.get) {
      try { Object.defineProperty(chrome, space, { value: ns, configurable: true, writable: true, enumerable: true }); } catch (e) {}
    }
  }

  const withLastError = (error, callback) => {
    put(runtime, "lastError", { message: String((error && error.message) || error) });
    try { callback(); } finally { try { delete runtime.lastError; } catch (e) {} }
  };

  const native = (api, args) =>
    runtime.sendNativeMessage("dino", { api, args: JSON.parse(JSON.stringify(args ?? [])) })
      .then((reply) => {
        if (reply && reply.error) throw new Error(reply.error);
        return reply ? reply.value : undefined;
      });

  const call = (api) => (...args) => {
    const callback = args.length && typeof args[args.length - 1] === "function" ? args.pop() : null;
    const promise = native(api, args);
    if (!callback) return promise;
    promise.then((value) => callback(value), (error) => withLastError(error, callback));
  };

  const event = () => {
    const listeners = new Set();
    return {
      addListener: (f) => listeners.add(f),
      removeListener: (f) => listeners.delete(f),
      hasListener: (f) => listeners.has(f),
      hasListeners: () => listeners.size > 0,
      dispatch: (...args) => {
        for (const f of [...listeners]) {
          try { f(...args); } catch (e) { setTimeout(() => { throw e; }); }
        }
      },
      listeners
    };
  };

  const define = (name, methods, events = [], extra = {}) => {
    if (chrome[name]) return;
    const api = Object.assign({}, extra);
    for (const m of methods) api[m] = call(name + "." + m);
    for (const e of events) api[e] = event();
    put(chrome, name, api);
    if (root.browser && root.browser !== chrome && !root.browser[name]) put(root.browser, name, api);
  };

  const fill = (name, members) => {
    const target = chrome[name];
    if (!target) return;
    for (const [key, value] of Object.entries(members)) {
      let current;
      try { current = target[key]; } catch (e) {}
      if (current === undefined) put(target, key, value);
    }
  };

  const resolve = (value) => (...args) => {
    const callback = args.length && typeof args[args.length - 1] === "function" ? args.pop() : null;
    const v = typeof value === "function" ? value(...args) : value;
    if (!callback) return Promise.resolve(v);
    setTimeout(() => callback(v));
  };

  // WASM streaming compilation fallback when WebKit serves extension assets without application/wasm MIME type.
  if (root.WebAssembly && typeof WebAssembly.instantiateStreaming === "function") {
    const isExtAsset = (r) => r && typeof r.url === "string" && /^(chrome|webkit)-extension:/.test(r.url);
    const origInstantiate = WebAssembly.instantiateStreaming.bind(WebAssembly);
    WebAssembly.instantiateStreaming = async (source, imports) => {
      const response = await source;
      return isExtAsset(response)
        ? WebAssembly.instantiate(await response.arrayBuffer(), imports)
        : origInstantiate(response, imports);
    };
    if (typeof WebAssembly.compileStreaming === "function") {
      const origCompile = WebAssembly.compileStreaming.bind(WebAssembly);
      WebAssembly.compileStreaming = async (source) => {
        const response = await source;
        return isExtAsset(response)
          ? WebAssembly.compile(await response.arrayBuffer())
          : origCompile(response);
      };
    }
  }

  // Native-backed Chrome APIs not built into WebKit.
  if (!inContent) {
    define("bookmarks",
      ["get", "getChildren", "getRecent", "getSubTree", "getTree", "search", "create", "move", "update", "remove", "removeTree"],
      ["onCreated", "onRemoved", "onChanged", "onMoved", "onChildrenReordered", "onImportBegan", "onImportEnded"]);
    define("history",
      ["search", "getVisits", "addUrl", "deleteUrl", "deleteRange", "deleteAll"],
      ["onVisited", "onVisitRemoved"]);
    define("downloads",
      ["download", "search", "pause", "resume", "cancel", "open", "show", "showDefaultFolder", "erase", "removeFile", "getFileIcon"],
      ["onCreated", "onChanged", "onErased", "onDeterminingFilename"]);
    define("sidePanel", ["open", "setOptions", "getOptions", "setPanelBehavior", "getPanelBehavior"]);
    define("offscreen", ["createDocument", "closeDocument", "hasDocument"], [],
      { Reason: new Proxy({}, { get: (_, key) => String(key) }) });
    define("notifications", ["create", "update", "clear", "getAll", "getPermissionLevel"],
      ["onClicked", "onClosed", "onButtonClicked", "onPermissionLevelChanged", "onShowSettings"]);
    define("identity",
      ["launchWebAuthFlow", "getAuthToken", "getProfileUserInfo", "removeCachedAuthToken", "clearAllCachedAuthTokens"],
      ["onSignInChanged"],
      { getRedirectURL: (path = "") => "https://" + runtime.id + ".chromiumapp.org/" + String(path).replace(/^\//, "") });
    define("fontSettings",
      ["getFontList", "getFont", "setFont", "clearFont", "getDefaultFontSize", "setDefaultFontSize",
       "clearDefaultFontSize", "getDefaultFixedFontSize", "setDefaultFixedFontSize", "clearDefaultFixedFontSize",
       "getMinimumFontSize", "setMinimumFontSize", "clearMinimumFontSize"],
      ["onFontChanged", "onDefaultFontSizeChanged", "onDefaultFixedFontSizeChanged", "onMinimumFontSizeChanged"]);
    define("management", ["getSelf", "getAll", "get", "setEnabled", "uninstallSelf"],
      ["onInstalled", "onUninstalled", "onEnabled", "onDisabled"]);
    define("system", [], [], {
      cpu: { getInfo: call("system.cpu.getInfo") },
      memory: { getInfo: call("system.memory.getInfo") },
      storage: { getInfo: call("system.storage.getInfo"), onAttached: event(), onDetached: event() },
      display: { getInfo: call("system.display.getInfo"), onDisplayChanged: event() }
    });
  }

  // clients.matchAll() and service worker message channel across extension views.
  const clientsChannel = typeof BroadcastChannel === "function" && !inContent && !embedded
    ? new BroadcastChannel("dino-clients") : null;
  if (worker && clientsChannel && root.clients && typeof root.clients.matchAll === "function") {
    const matchAll = root.clients.matchAll.bind(root.clients);
    const makeClient = (p) => ({
      id: "dino-" + p.id,
      url: p.url,
      type: "window",
      frameType: "top-level",
      visibilityState: p.visible ? "visible" : "hidden",
      focused: !!p.focused,
      postMessage: (data) => { try { clientsChannel.postMessage({ url: p.url, data }); } catch (e) {} },
      focus() { return Promise.resolve(this); },
      navigate: () => Promise.resolve(null)
    });
    put(root.clients, "matchAll", async (options) => {
      const found = [...await matchAll(options)];
      const type = (options && options.type) || "window";
      if (type !== "window" && type !== "all") return found;
      let pages = [];
      try { pages = (await native("clients.pages", [])) || []; } catch (e) {}
      const listed = new Set(found.map((c) => c.url));
      return found.concat(pages.filter((p) => p && typeof p.url === "string" && !listed.has(p.url)).map(makeClient));
    });
  } else if (clientsChannel && !background && typeof navigator !== "undefined" && navigator.serviceWorker) {
    clientsChannel.onmessage = ({ data }) => {
      if (!data || data.url !== location.href) return;
      try {
        navigator.serviceWorker.dispatchEvent(new MessageEvent("message", { data: data.data, origin: location.origin }));
      } catch (e) {}
    };
  }

  // Convert blob: URLs to data: URLs before handing downloads to the browser process.
  if (chrome.downloads && typeof chrome.downloads.download === "function") {
    const downloads = chrome.downloads;
    const origDownload = downloads.download;
    const origSearch = downloads.search;
    put(downloads, "download", (options, ...rest) => {
      const callback = typeof rest[rest.length - 1] === "function" ? rest.pop() : null;
      const pending = (async () => {
        let request = options;
        if (options && typeof options.url === "string" && options.url.startsWith("blob:")) {
          const blob = await (await fetch(options.url)).blob();
          if (blob.size > 512 * 1024 * 1024) throw new Error("Download exceeds 512 MB limit.");
          const bytes = new Uint8Array(await blob.arrayBuffer());
          let binary = "";
          for (let i = 0; i < bytes.length; i += 8192) binary += String.fromCharCode(...bytes.subarray(i, i + 8192));
          request = { ...options, url: "data:" + (blob.type || "application/octet-stream") + ";base64," + btoa(binary) };
        }
        const id = await origDownload.call(downloads, request, ...rest);
        if (downloads.onChanged && downloads.onChanged.listeners && id != null) {
          const deadline = Date.now() + 120000;
          const poll = async () => {
            try {
              const items = await origSearch.call(downloads, { id });
              if (items && items.some((item) => item.id === id && item.state === "complete" && item.exists)) {
                downloads.onChanged.dispatch({ id, state: { current: "complete", previous: "in_progress" } });
                return;
              }
            } catch (e) {}
            if (Date.now() >= deadline) {
              downloads.onChanged.dispatch({ id, state: { current: "interrupted", previous: "in_progress" }, error: { current: "NETWORK_FAILED" } });
              return;
            }
            setTimeout(poll, 250);
          };
          setTimeout(poll, 0);
        }
        return id;
      })();
      if (!callback) return pending;
      pending.then((id) => callback(id), (error) => withLastError(error, callback));
    });
  }

  // Popup view detection (PopupPage returns NSNotFound index; extensions expect no current tab and type === "popup").
  if (typeof document !== "undefined") {
    let popup = (() => {
      try {
        const a = manifest.action || manifest.browser_action || {};
        return !!a.default_popup && new URL(a.default_popup, location.origin + "/").pathname === location.pathname;
      } catch (e) { return false; }
    })();
    if (!embedded && chrome.tabs && typeof chrome.tabs.getCurrent === "function") {
      const getCurrent = chrome.tabs.getCurrent.bind(chrome.tabs);
      const current = () => Promise.resolve(getCurrent()).then((t) => {
        if (t && !(t.index >= 0 && t.index < 1e6)) { popup = true; return undefined; }
        if (t) popup = false;
        return t;
      });
      put(chrome.tabs, "getCurrent", (callback) => {
        const p = current();
        if (typeof callback !== "function") return p;
        p.then((t) => callback(t), (e) => withLastError(e, callback));
      });
    }
    if (chrome.extension && typeof chrome.extension.getViews === "function") {
      const extension = chrome.extension;
      const getViews = extension.getViews.bind(extension);
      const views = (properties = {}) => {
        let list = [...(getViews(properties) || [])];
        if (popup && properties.type === "tab") list = list.filter((v) => v !== root);
        if (popup && (!properties.type || properties.type === "popup") && !list.includes(root)) list.push(root);
        return list;
      };
      put(extension, "getViews", views);
    }
  }

  // Native-backed shared storage.session across background, popups, tabs, and offscreen contexts.
  if (chrome.storage && !inContent && !chrome.storage.session) {
    const sessionChannel = typeof BroadcastChannel === "function" ? new BroadcastChannel("dino-session-" + runtime.id) : null;
    const _sessionOnChanged = event();
    if (sessionChannel) {
      kept.add(_sessionOnChanged);
      sessionChannel.onmessage = ({ data }) => {
        if (!data || !data.changes || !Object.keys(data.changes).length) return;
        _sessionOnChanged.dispatch(data.changes);
        if (chrome.storage.onChanged && chrome.storage.onChanged.dispatch) {
          chrome.storage.onChanged.dispatch(data.changes, "session");
        }
      };
    }
    const emitSessionChanges = (changes) => {
      if (!changes || typeof changes !== "object" || !Object.keys(changes).length) return;
      _sessionOnChanged.dispatch(changes);
      if (chrome.storage.onChanged && chrome.storage.onChanged.dispatch) {
        chrome.storage.onChanged.dispatch(changes, "session");
      }
      if (sessionChannel) {
        try { sessionChannel.postMessage({ changes }); } catch (e) {}
      }
    };
    const withSessionCb = (promise, callback) => {
      if (typeof callback !== "function") return promise;
      promise.then((v) => callback(v), (e) => withLastError(e, callback));
    };
    chrome.storage.session = {
      get: (keys, callback) => {
        if (typeof keys === "function") { callback = keys; keys = null; }
        return withSessionCb(native("storage.session.get", [keys ?? null]), callback);
      },
      set: (items, callback) => {
        const p = native("storage.session.set", [items || {}]).then((changes) => {
          emitSessionChanges(changes);
        });
        return withSessionCb(p, callback);
      },
      remove: (keys, callback) => {
        const p = native("storage.session.remove", [keys ?? []]).then((changes) => {
          emitSessionChanges(changes);
        });
        return withSessionCb(p, callback);
      },
      clear: (callback) => {
        const p = native("storage.session.clear", []).then((changes) => {
          emitSessionChanges(changes);
        });
        return withSessionCb(p, callback);
      },
      getBytesInUse: (keys, callback) => {
        if (typeof keys === "function") { callback = keys; keys = null; }
        return withSessionCb(native("storage.session.getBytesInUse", [keys ?? null]), callback);
      },
      setAccessLevel: (_opts, callback) => {
        const p = Promise.resolve();
        return withSessionCb(p, callback);
      },
      onChanged: _sessionOnChanged
    };
  }

  if (chrome.storage && !inContent && !embedded && typeof BroadcastChannel === "function") {
    const relay = new BroadcastChannel("dino-storage");
    let lastRelaySig = "";
    if (background && chrome.storage.onChanged) {
      kept.add(chrome.storage.onChanged);
      chrome.storage.onChanged.addListener((changes, area) => {
        if (area === "session") return;
        try { relay.postMessage({ changes, area }); } catch (e) {}
      });
    } else if (!background) {
      const all = new Set();
      const origDispatch = chrome.storage.onChanged && typeof chrome.storage.onChanged.dispatch === "function"
        ? chrome.storage.onChanged.dispatch.bind(chrome.storage.onChanged)
        : null;
      const dispatchAll = (changes, area) => {
        for (const f of [...all]) try { f(changes, area); } catch (e) {}
        if (origDispatch) try { origDispatch(changes, area); } catch (e) {}
      };
      if (chrome.storage.onChanged) {
        const nativeAdd = typeof chrome.storage.onChanged.addListener === "function"
          ? chrome.storage.onChanged.addListener.bind(chrome.storage.onChanged)
          : null;
        const nativeRemove = typeof chrome.storage.onChanged.removeListener === "function"
          ? chrome.storage.onChanged.removeListener.bind(chrome.storage.onChanged)
          : null;
        const wrappedListeners = new WeakMap();
        put(chrome.storage.onChanged, "addListener", (f) => {
          if (typeof f !== "function") return;
          all.add(f);
          if (nativeAdd) {
            let wf = wrappedListeners.get(f);
            if (!wf) {
              wf = (changes, area) => {
                try { lastRelaySig = area + ":" + JSON.stringify(changes); } catch (e) {}
                f(changes, area);
              };
              wrappedListeners.set(f, wf);
            }
            nativeAdd(wf);
          }
        });
        put(chrome.storage.onChanged, "removeListener", (f) => {
          all.delete(f);
          if (nativeRemove) nativeRemove(wrappedListeners.get(f) || f);
        });
        put(chrome.storage.onChanged, "hasListener", (f) => all.has(f));
        put(chrome.storage.onChanged, "hasListeners", () => all.size > 0);
        put(chrome.storage.onChanged, "dispatch", dispatchAll);
      }
      relay.onmessage = ({ data }) => {
        if (!data || !data.changes) return;
        let sig = "";
        try { sig = data.area + ":" + JSON.stringify(data.changes); } catch (e) {}
        if (sig && sig === lastRelaySig) {
          lastRelaySig = "";
          return;
        }
        for (const f of [...all]) try { f(data.changes, data.area); } catch (e) {}
      };
    }
  }

  for (const area of ["local", "sync", "session"]) {
    const store = chrome.storage && chrome.storage[area];
    if (!store || typeof store.set !== "function") continue;
    const set = store.set.bind(store);
    put(store, "set", (items, ...rest) =>
      set(items && typeof items === "object" && Object.getPrototypeOf(items) !== Object.prototype ? Object.assign({}, items) : items, ...rest)
    );
  }

  // Notify native action popup bridge when extension calls setPopup.
  for (const name of ["action", "browserAction"]) {
    const a = chrome[name];
    if (!a || typeof a.setPopup !== "function") continue;
    const setPopup = a.setPopup.bind(a);
    put(a, "setPopup", (details = {}, callback) => {
      native("action.popup", [details.popup || ""]).catch(() => {});
      return setPopup(details, callback);
    });
  }

  // declarativeNetRequest: strip unsupported resource types and retry past individual invalid rules.
  const dnr = chrome.declarativeNetRequest;
  if (dnr) {
    const unknownTypes = new Set(["webtransport", "webbundle", "object"]);
    const base = (() => { try { return runtime.getURL(""); } catch (e) { return ""; } })();
    const mendRule = (rule) => {
      if (!rule || typeof rule !== "object") return rule;
      const r = { ...rule, action: rule.action && { ...rule.action }, condition: rule.condition && { ...rule.condition } };
      const redirect = r.action && r.action.redirect;
      if (redirect && typeof redirect.url === "string" && base && redirect.url.startsWith(base)) {
        r.action.redirect = { extensionPath: "/" + redirect.url.slice(base.length) };
      }
      const c = r.condition;
      if (c && Array.isArray(c.resourceTypes)) {
        c.resourceTypes = c.resourceTypes.filter((t) => !unknownTypes.has(t));
        if (!c.resourceTypes.length) return null;
      }
      if (c && Array.isArray(c.excludedResourceTypes)) {
        c.excludedResourceTypes = c.excludedResourceTypes.filter((t) => !unknownTypes.has(t));
      }
      return r;
    };
    for (const name of ["updateSessionRules", "updateDynamicRules"]) {
      if (typeof dnr[name] !== "function") continue;
      const original = dnr[name].bind(dnr);
      put(dnr, name, (options = {}, callback) => {
        const nextOpts = options && Array.isArray(options.addRules)
          ? { ...options, addRules: options.addRules.map(mendRule).filter(Boolean) }
          : options;
        const attempt = async (opts, left) => {
          try { return await original(opts); }
          catch (e) {
            const at = /rule at index (\d+)/.exec(String(e && e.message));
            if (!at || !Array.isArray(opts.addRules) || left <= 0) throw e;
            const index = Number(at[1]);
            return attempt({ ...opts, addRules: opts.addRules.filter((_, i) => i !== index) }, left - 1);
          }
        };
        const p = attempt(nextOpts, 100);
        if (typeof callback !== "function") return p;
        p.then(() => callback(), (e) => withLastError(e, callback));
      });
    }
  }

  // Permissions safe wrapper over WebKit + native shim permissions.
  if (chrome.permissions) {
    const webkitPerms = new Set(["activeTab", "alarms", "clipboardWrite", "contextMenus", "cookies",
      "declarativeNetRequest", "declarativeNetRequestFeedback", "declarativeNetRequestWithHostAccess",
      "menus", "nativeMessaging", "scripting", "storage", "tabs", "unlimitedStorage", "webNavigation", "webRequest"]);
    const shimPerms = new Set(["bookmarks", "history", "downloads", "downloads.open", "downloads.shelf",
      "downloads.ui", "sidePanel", "offscreen", "notifications", "fontSettings", "management", "identity", "system.cpu",
      "system.memory", "system.storage", "system.display"]);
    const declared = new Set(manifest.permissions || []);
    const split = (list = []) => ({
      theirs: list.filter((p) => webkitPerms.has(p)),
      mine: list.filter((p) => shimPerms.has(p)),
      unknown: list.filter((p) => !webkitPerms.has(p) && !shimPerms.has(p))
    });
    const p = chrome.permissions;
    const contains = p.contains.bind(p), request = p.request.bind(p), getAll = p.getAll.bind(p), remove = p.remove.bind(p);
    const granted = () => native("permissions.granted", []).then((list) => new Set([...declared, ...(Array.isArray(list) ? list : [])]));
    const withCb = (f) => (arg, callback) => {
      const pr = f(arg || {});
      if (typeof callback !== "function") return pr;
      pr.then((v) => callback(v), (e) => withLastError(e, callback));
    };
    const forbiddenOrigins = (origins) => origins.some((o) => /^((chrome|webkit)-extension|file):/i.test(String(o)));

    put(p, "contains", withCb(async ({ permissions = [], origins = [] }) => {
      const { theirs, mine, unknown } = split(permissions);
      if (unknown.length || forbiddenOrigins(origins)) return false;
      if (mine.length) {
        const have = await granted();
        if (!mine.every((m) => have.has(m))) return false;
      }
      return theirs.length || origins.length ? contains({ permissions: theirs, origins }) : true;
    }));

    put(p, "request", withCb(async ({ permissions = [], origins = [] }) => {
      const { theirs, mine, unknown } = split(permissions);
      if (unknown.length || forbiddenOrigins(origins)) return false;
      if (mine.length) {
        const have = await granted();
        const missing = mine.filter((m) => !have.has(m));
        if (missing.length && !(await native("permissions.request", [missing]))) return false;
      }
      return theirs.length || origins.length ? request({ permissions: theirs, origins }) : true;
    }));

    put(p, "getAll", (callback) => {
      const pr = (async () => {
        const all = await getAll();
        const have = await granted();
        return { ...all, permissions: [...new Set([...(all.permissions || []), ...[...have].filter((m) => shimPerms.has(m))])] };
      })();
      if (typeof callback !== "function") return pr;
      pr.then((v) => callback(v), (e) => withLastError(e, callback));
    });

    put(p, "remove", withCb(async ({ permissions = [], origins = [] }) => {
      const { theirs, mine } = split(permissions);
      if (mine.length) await native("permissions.remove", [mine]);
      return theirs.length || origins.length ? remove({ permissions: theirs, origins }) : true;
    }));
  }

  // Fill common metadata members WebKit leaves undefined.
  if (chrome.i18n && !chrome.i18n.detectLanguage) put(chrome.i18n, "detectLanguage", call("i18n.detectLanguage"));
  if (runtime && !runtime.getContexts) put(runtime, "getContexts", call("runtime.getContexts"));
  fill("runtime", {
    onUpdateAvailable: event(),
    onRestartRequired: event(),
    onSuspend: event(),
    onSuspendCanceled: event(),
    onConnectNative: event(),
    ContextType: {
      TAB: "TAB", POPUP: "POPUP", BACKGROUND: "BACKGROUND",
      OFFSCREEN_DOCUMENT: "OFFSCREEN_DOCUMENT", SIDE_PANEL: "SIDE_PANEL", DEVELOPER_TOOLS: "DEVELOPER_TOOLS"
    }
  });
  fill("windows", {
    onBoundsChanged: event(),
    WindowType: { NORMAL: "normal", POPUP: "popup", PANEL: "panel", APP: "app", DEVTOOLS: "devtools" },
    WindowState: { NORMAL: "normal", MINIMIZED: "minimized", MAXIMIZED: "maximized", FULLSCREEN: "fullscreen", LOCKED_FULLSCREEN: "locked-fullscreen" }
  });

  // Forward uncaught errors from extension contexts to Dino logs.
  if (root.addEventListener) {
    const tell = (text) => { try { native("debug.error", [String(text).slice(0, 2000)]).catch(() => {}); } catch (e) {} };
    root.addEventListener("error", (e) => tell((e.message || "error") + " @ " + String(e.filename || "").split("/").slice(3).join("/") + ":" + e.lineno));
    root.addEventListener("unhandledrejection", (e) => tell("unhandled: " + (e.reason && ((e.reason.message || "") + " — " + (e.reason.stack || "")) || e.reason)));
  }
})();
