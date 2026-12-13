        // Relative tree depth calculator with WeakMap cache
        function getNodeDepth(node, root, depthCache) {
            if (!node || node === root) return 0;
            if (depthCache && depthCache.has(node)) return depthCache.get(node);
            var d = 0;
            var cur = node;
            while (cur && cur !== root && cur !== document.documentElement && cur !== document.body) {
                d++;
                cur = cur.parentNode || (cur.getRootNode && cur.getRootNode().host);
            }
            if (depthCache) depthCache.set(node, d);
            return d;
        }

        // Recursive collector penetrating open Shadow DOM roots using O(1) Set dedup
        function addUniqueNode(list, node, seenNodes) {
            if (seenNodes) {
                if (!seenNodes.has(node)) {
                    seenNodes.add(node);
                    list.push(node);
                }
            } else if (list.indexOf(node) === -1) {
                list.push(node);
            }
        }

        function collectNodes(root, list, opts) {
            if (!root) return;
            if (root.shadowRoot) {
                collectNodes(root.shadowRoot, list, opts);
            }
            var selector = INTERACTIVE_SELECTOR + ', iframe';
            try {
                var found = root.querySelectorAll(selector);
                for (var i = 0; i < found.length; i++) {
                    var fn = found[i];
                    if (opts && opts.depthLimit !== null && getNodeDepth(fn, opts.scopeRoot, opts.depthCache) > opts.depthLimit) continue;
                    addUniqueNode(list, fn, opts ? opts.seenNodes : null);
                }
                var all = root.querySelectorAll('*');
                for (var j = 0; j < all.length; j++) {
                    var n = all[j];
                    if (opts && opts.depthLimit !== null && getNodeDepth(n, opts.scopeRoot, opts.depthCache) > opts.depthLimit) continue;
                    if (n.shadowRoot) {
                        collectNodes(n.shadowRoot, list, opts);
                    } else if (n.tagName === 'CANVAS' || n.draggable === true || n.id === 'hit' || (n.id && (n.id.indexOf('hit') !== -1 || n.id.indexOf('drag') !== -1 || n.id.indexOf('drop') !== -1)) || isMeaningfulTextLeaf(n) || isDropzone(n)) {
                        addUniqueNode(list, n, opts ? opts.seenNodes : null);
                    }
                }
            } catch(e) {}
        }

        // Resolves implicit ARIA role based on W3C HTML-AAM mapping if not explicitly defined
        function getImplicitAriaRole(el) {
            if (!el || !el.tagName) return 'generic';
            var explicit = el.getAttribute('role');
            if (explicit) return explicit.trim().toLowerCase();
            var tag = el.tagName.toLowerCase();
            if (tag === 'a' || tag === 'area') {
                return (el.hasAttribute('href') || el.href) ? 'link' : 'generic';
            }
            if (tag === 'button') return 'button';
            if (tag === 'input') {
                var type = (el.type || 'text').toLowerCase();
                if (type === 'button' || type === 'submit' || type === 'reset' || type === 'image') return 'button';
                if (type === 'checkbox') return 'checkbox';
                if (type === 'radio') return 'radio';
                if (type === 'search') return 'searchbox';
                if (type === 'number') return 'spinbutton';
                if (type === 'range') return 'slider';
                if (type === 'email' || type === 'password' || type === 'tel' || type === 'text' || type === 'url' || !type) return 'textbox';
                return type;
            }
            if (tag === 'textarea') return 'textbox';
            if (tag === 'select') return 'combobox';
            if (tag === 'option') return 'option';
            if (tag === 'summary') return 'button';
            if (tag === 'details') return 'group';
            if (tag === 'h1' || tag === 'h2' || tag === 'h3' || tag === 'h4' || tag === 'h5' || tag === 'h6') return 'heading';
            if (tag === 'img') return 'img';
            if (tag === 'li') return 'listitem';
            if (tag === 'ul' || tag === 'ol') return 'list';
            if (tag === 'table') return 'table';
            if (tag === 'tr') return 'row';
            if (tag === 'td') return 'cell';
            if (tag === 'th') return 'columnheader';
            if (tag === 'p' || tag === 'pre' || tag === 'code' || tag === 'blockquote') return 'paragraph';
            if (tag === 'nav') return 'navigation';
            if (tag === 'main') return 'main';
            if (tag === 'header') return 'banner';
            if (tag === 'footer') return 'contentinfo';
            if (tag === 'article') return 'article';
            if (tag === 'section') return 'region';
            if (tag === 'form') return 'form';
            if (isMeaningfulTextLeaf(el)) return 'text';
            return tag;
        }

        // Infers human-readable labels for icon-only buttons, menus, and controls
        function resolveIconLabel(el, rawText) {
            if (!el) return '';
            var txt = (rawText || '').trim();

            // 1. Check known icon unicode characters and common ligatures
            if (/[\u2630\u2261\uE5D2\u268C]/.test(txt) || txt === 'menu' || txt === 'bars') {
                return 'Navigation Menu (☰)';
            }
            if (/[\uD83D\uDD0D\u2315]/.test(txt) || txt === 'search') {
                return 'Search';
            }
            if (/[\u2715\u2716\u00D7\u2573]/.test(txt) || txt === 'close' || txt === 'clear') {
                return 'Close';
            }
            if (/[\uD83D\uDD14\u220E]/.test(txt) || txt === 'notifications' || txt === 'bell' || txt === 'notifications_none') {
                return 'Notifications';
            }
            if (txt === 'account_circle' || txt === 'person' || txt === 'user') {
                return 'Profile / Account';
            }
            if (txt === 'settings' || txt === 'tune' || txt === 'gear') {
                return 'Settings';
            }
            if (txt === 'arrow_back' || txt === 'chevron_left' || txt === '←') {
                return 'Back';
            }
            if (txt === 'arrow_forward' || txt === 'chevron_right' || txt === '→') {
                return 'Next';
            }

            // If rawText already has meaningful alphanumeric content (>1 char), use it
            if (txt && /[a-zA-Z0-9]{2,}/.test(txt)) {
                return txt;
            }

            // 2. Check tooltip, data attributes, and titles
            var dataToggle = el.getAttribute ? (
                el.getAttribute('data-toggle') ||
                el.getAttribute('data-action') ||
                el.getAttribute('data-target') ||
                el.getAttribute('data-pages') ||
                el.getAttribute('data-init') ||
                ''
            ) : '';
            if (dataToggle) {
                var dtLow = dataToggle.toLowerCase();
                if (dtLow.indexOf('sidebar') !== -1 || dtLow.indexOf('menu') !== -1 || dtLow.indexOf('nav') !== -1) {
                    return 'Navigation Menu (☰)';
                }
                if (dtLow.indexOf('dropdown') !== -1) return 'Dropdown Menu';
                if (dtLow.indexOf('collapse') !== -1) return 'Toggle Menu (☰)';
            }
            var origTitle = el.getAttribute ? (el.getAttribute('data-original-title') || el.getAttribute('title')) : null;
            if (origTitle && origTitle.trim()) return origTitle.trim();

            // 3. Check SVG title / desc / aria-label / data-icon
            if (el.querySelector) {
                var svg = el.querySelector('svg');
                if (svg) {
                    var st = svg.querySelector('title, desc');
                    if (st && st.textContent && st.textContent.trim()) return st.textContent.trim();
                    if (svg.getAttribute('aria-label')) return svg.getAttribute('aria-label').trim();
                    var dIcon = (svg.getAttribute('data-icon') || svg.getAttribute('id') || '').toLowerCase();
                    if (dIcon.indexOf('bars') !== -1 || dIcon.indexOf('menu') !== -1) return 'Navigation Menu (☰)';
                    if (dIcon.indexOf('search') !== -1) return 'Search';
                    if (dIcon.indexOf('bell') !== -1) return 'Notifications';
                    if (dIcon.indexOf('user') !== -1) return 'Profile / Account';
                    if (dIcon.indexOf('cog') !== -1 || dIcon.indexOf('gear') !== -1) return 'Settings';
                }
            }

            // 4. Check class names of element and child icon tags (i, span, svg)
            var classAndId = (
                (el.className && typeof el.className === 'string' ? el.className : '') + ' ' +
                (el.id || '')
            ).toLowerCase();

            if (el.querySelectorAll) {
                var iconNodes = el.querySelectorAll('i, span, em, svg');
                for (var idx = 0; idx < iconNodes.length && idx < 6; idx++) {
                    var inNode = iconNodes[idx];
                    if (inNode.className && typeof inNode.className === 'string') {
                        classAndId += ' ' + inNode.className.toLowerCase();
                    }
                    if (inNode.getAttribute) {
                        var dIconSub = inNode.getAttribute('data-icon') || inNode.getAttribute('data-feather') || '';
                        if (dIconSub) classAndId += ' ' + dIconSub.toLowerCase();
                    }
                }
            }

            if (/hamburger|fa-bars|icon-bars|icon-menu|navbar-toggler|sidebar-toggle|sidebar-nav|nav-toggle|menu-toggle|drawer-toggle|\bmenu\b|\bnavigation\b|\bnav-item\b/.test(classAndId)) {
                return 'Navigation Menu (☰)';
            }
            if (/search|magnif/.test(classAndId)) {
                return 'Search';
            }
            if (/close|dismiss|clear|times/.test(classAndId)) {
                return 'Close';
            }
            if (/bell|notif|alert/.test(classAndId)) {
                return 'Notifications';
            }
            if (/user|avatar|profile|account/.test(classAndId)) {
                return 'Profile / Account';
            }
            if (/gear|cog|settings|config/.test(classAndId)) {
                return 'Settings';
            }
            if (/filter/.test(classAndId)) {
                return 'Filter';
            }
            if (/refresh|reload|sync/.test(classAndId)) {
                return 'Refresh';
            }
            if (/download/.test(classAndId)) {
                return 'Download';
            }
            if (/upload/.test(classAndId)) {
                return 'Upload';
            }
            if (/chevron-down|caret-down|angle-down|dropdown/.test(classAndId)) {
                return 'Dropdown';
            }
            if (/chevron-up|caret-up|angle-up/.test(classAndId)) {
                return 'Collapse';
            }
            if (/chevron-right|caret-right|angle-right|arrow-right/.test(classAndId)) {
                return 'Next';
            }
            if (/chevron-left|caret-left|angle-left|arrow-left/.test(classAndId)) {
                return 'Back';
            }
            if (/grid|apps|th-large/.test(classAndId)) {
                return 'Apps Grid';
            }

            return txt;
        }

        // Resolve accessible label using ARIA, label tags, placeholder, title, adjacent labels, and text
        function getAccessibleLabel(el) {
            try {
                // Strict redaction of password and sensitive inputs: NEVER return value or prefilled text
                var rootScope = (el.getRootNode ? el.getRootNode() : document) || document;
                function lookupById(targetId) {
                    if (rootScope && rootScope.getElementById) {
                        var hit = rootScope.getElementById(targetId);
                        if (hit) return hit;
                    }
                    if (rootScope && rootScope.querySelector) {
                        try {
                            var scopedHit = rootScope.querySelector('[id="' + (typeof CSS !== 'undefined' && CSS.escape ? CSS.escape(targetId) : targetId) + '"]');
                            if (scopedHit) return scopedHit;
                        } catch(e) {}
                    }
                    return document.getElementById ? document.getElementById(targetId) : null;
                }
                function lookupLabelFor(targetId) {
                    var sel = 'label[for="' + (typeof CSS !== 'undefined' && CSS.escape ? CSS.escape(targetId) : targetId) + '"]';
                    if (rootScope && rootScope.querySelector) {
                        var hit = rootScope.querySelector(sel);
                        if (hit) return hit;
                    }
                    return (el.ownerDocument || document).querySelector(sel);
                }

                if (isSensitiveField(el) || isSensitiveValue(el.value)) {
                    if (el.getAttribute('aria-label')) return el.getAttribute('aria-label').trim();
                    if (el.placeholder) return el.placeholder.trim();
                    if (el.id) {
                        var pwL = lookupLabelFor(el.id);
                        if (pwL) return (pwL.innerText || pwL.textContent || '').trim();
                    }
                    return '';
                }

                if (el.getAttribute('aria-label')) {
                    return el.getAttribute('aria-label').trim();
                }
                var labelledBy = el.getAttribute('aria-labelledby');
                if (labelledBy) {
                    var lblIds = labelledBy.trim().split(/\s+/);
                    var lblParts = [];
                    for (var li = 0; li < lblIds.length; li++) {
                        var ref = lblIds[li] ? lookupById(lblIds[li]) : null;
                        if (ref) {
                            var rt = (ref.innerText || ref.textContent || '').trim();
                            if (rt) lblParts.push(rt);
                        }
                    }
                    if (lblParts.length > 0) return lblParts.join(' ');
                }
                if (el.id && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.tagName === 'SELECT')) {
                    var l = lookupLabelFor(el.id);
                    if (l) return (l.innerText || l.textContent || '').trim();
                }
                var parentLabel = el.closest('label');
                if (parentLabel) {
                    var cloned = parentLabel.cloneNode(true);
                    var inputs = cloned.querySelectorAll('input, select, textarea');
                    for (var k = 0; k < inputs.length; k++) inputs[k].remove();
                    var txt = (cloned.innerText || cloned.textContent || '').trim();
                    if (txt) return txt;
                }
                // Adjacent label ONLY for form controls (prevents <label> text bleeding onto unrelated links/buttons)
                if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.tagName === 'SELECT') {
                    var prev = el.previousElementSibling;
                    var next = el.nextElementSibling;
                    var adjLabel = (prev && prev.tagName === 'LABEL') ? prev : ((next && next.tagName === 'LABEL') ? next : null);
                    if (adjLabel) {
                        var adjText = (adjLabel.innerText || adjLabel.textContent || '').trim();
                        if (adjText) return adjText;
                    }
                }
                if (el.placeholder) return el.placeholder.trim();
                if (el.getAttribute('title')) return el.getAttribute('title').trim();
                if (el.tagName === 'INPUT' && (el.type === 'submit' || el.type === 'button') && el.value) {
                    return String(el.value).trim();
                }
                var fallbackVal = (isSensitiveField(el) || isSensitiveValue(el.value)) ? '' : (el.value || '');
                var rawText = (el.innerText || el.textContent || fallbackVal).trim();
                if (!rawText && (el.tagName === 'CANVAS' || el.draggable === true || el.getAttribute('draggable') !== null || el.id === 'hit' || (el.id && el.id.indexOf('hit') !== -1))) {
                    if (el.id) return '#' + el.id;
                    var clsLabel = getClassString(el);
                    if (clsLabel) return '.' + clsLabel.trim().split(' ')[0];
                    if (el.tagName === 'CANVAS') return 'canvas';
                }
                if (isSensitiveValue(rawText)) return '';
                var resolvedIcon = resolveIconLabel(el, rawText);
                if (resolvedIcon) return resolvedIcon;
                return rawText;
            } catch(e) {
                return '';
            }
        }

        // Extracts list ordinal index or rank (search results, table rows, ordered lists)
        function getItemRank(el) {
            try {
                var item = el.closest('li, tr, article, [role="listitem"]');
                if (!item) return null;
                var r = item.querySelector('.rank, [class*="rank"], [class*="index"]');
                if (r) {
                    var num = (r.innerText || r.textContent || '').replace(/\D/g, '');
                    if (num) return num;
                }
                if (item.tagName === 'LI' && item.parentElement && item.parentElement.tagName === 'OL') {
                    var idx = Array.prototype.indexOf.call(item.parentElement.children, item);
                    if (idx >= 0) return String(idx + 1);
                }
            } catch(e) {}
            return null;
        }

        var coreEngine = {
            elements: {},
            isTextEditable: isTextEditable,
            isSensitiveField: isSensitiveField,
            isSensitiveValue: isSensitiveValue,
            isLuhnValid: isLuhnValid,
            dispatchHtml5Drag: dispatchHtml5Drag,

            // Actively synchronize and scan all visible subframes (fixes async timing and in-frame navigation)
            syncSubframes: function(timeoutMs) {
                return new Promise(function(resolve) {
                    var iframes = document.querySelectorAll('iframe');
                    if (!iframes || iframes.length === 0) {
                        resolve({ count: 0 });
                        return;
                    }
                    var targets = [];
                    for (var fi = 0; fi < iframes.length; fi++) {
                        var ifr = iframes[fi];
                        var rect = ifr.getBoundingClientRect();
                        if (rect.width <= 5 || rect.height <= 5) continue;
                        var style = window.getComputedStyle(ifr);
                        if (style.display === 'none' || style.visibility === 'hidden') continue;
                        var fId = ifr.getAttribute('data-dino-frame') || ('f' + (fi + 1));
                        ifr.setAttribute('data-dino-frame', fId);
                        targets.push({ ifr: ifr, frameId: fId });
                    }
                    if (targets.length === 0) {
                        resolve({ count: 0 });
                        return;
                    }

                    var pending = targets.length;
                    var settled = false;
                    var timer = setTimeout(function() {
                        if (!settled) {
                            settled = true;
                            resolve({ count: targets.length, timedOut: true });
                        }
                    }, Math.max(50, timeoutMs || 180));

                    function checkDone() {
                        if (pending <= 0 && !settled) {
                            settled = true;
                            clearTimeout(timer);
                            resolve({ count: targets.length, ready: true });
                        }
                    }

                    for (var ti = 0; ti < targets.length; ti++) {
                        var target = targets[ti];
                        try {
                            if (target.ifr.contentWindow) {
                                var ch = new MessageChannel();
                                (function(tgt) {
                                    ch.port1.onmessage = function(ev) {
                                        if (ev && ev.data && ev.data.report) {
                                            var r = ev.data.report;
                                            var fid = ev.data.frameId || tgt.frameId;
                                            if (!window.__dino_frames) window.__dino_frames = {};
                                            window.__dino_frames[fid] = {
                                                frameId: fid,
                                                offsetX: r.offsetX || 0,
                                                offsetY: r.offsetY || 0,
                                                url: r.url || '',
                                                title: r.title || '',
                                                elements: r.elements || [],
                                                source: tgt.ifr.contentWindow,
                                                updatedAt: Date.now()
                                            };
                                        }
                                        pending--;
                                        checkDone();
                                    };
                                    tgt.ifr.contentWindow.postMessage({
                                        type: '__dino_frame_request_scan',
                                        __nonce: window.__dino_bridge_nonce || '',
                                        frameId: tgt.frameId
                                    }, '*', [ch.port2]);
                                })(target);
                            } else {
                                pending--;
                                checkDone();
                            }
                        } catch(e) {
                            pending--;
                            checkDone();
                        }
                    }
                    if (pending === 0) checkDone();
                });
            },

            // Viewport-relative bounding rect accounting for parent frame offsets
            getElementViewportRect: function(element) {
                if (!element) return { left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0, isEditable: false, tagName: '' };
                if (typeof element === 'string') {
                    var frameTarget = parseFrameTarget(element);
                    if (!frameTarget && /^f[0-9]+(?:\.[0-9]+)*$/i.test(element)) {
                        frameTarget = { frameId: element, elementId: null };
                    }
                    if (frameTarget) {
                        var fId = frameTarget.frameId;
                        var eId = frameTarget.elementId;
                        var ifr = document.querySelector('iframe[data-dino-frame="' + fId + '"]');
                        if (!ifr && /^f\d+$/i.test(fId)) {
                            var fIdx = parseInt(fId.substring(1), 10) - 1;
                            var allIframes = document.querySelectorAll('iframe');
                            if (fIdx >= 0 && fIdx < allIframes.length) {
                                ifr = allIframes[fIdx];
                                try { ifr.setAttribute('data-dino-frame', fId); } catch(e) {}
                            }
                        }
                        if (!ifr && this.findInTree) {
                            try {
                                ifr = this.findInTree(document, 'iframe[data-dino-frame="' + fId + '"]') || (fId === 'f1' ? this.findInTree(document, 'iframe') : null);
                            } catch(e) {}
                        }
                        function lookupFrameElementRect(baseLeft, baseTop, fData) {
                            if (!fData || !fData.elements) return null;
                            for (var ei = 0; ei < fData.elements.length; ei++) {
                                var fel = fData.elements[ei];
                                if (fel.id === eId || fel.id === element || fel.id === (fId + ':' + eId)) {
                                    var eb = fel.bounds;
                                    if (eb && (eb.width > 0 || eb.height > 0)) {
                                        var fTag = (fel.tag || '').toLowerCase();
                                        var fType = (fel.type || 'text').toLowerCase();
                                        var nonText = ['checkbox', 'radio', 'button', 'submit', 'reset', 'image', 'file', 'range', 'color', 'hidden'];
                                        var fEditable = (fTag === 'textarea' || (fTag === 'input' && nonText.indexOf(fType) === -1)) && !fel.readOnly && !fel.disabled;
                                        return {
                                            left: Math.round(baseLeft + eb.x),
                                            top: Math.round(baseTop + eb.y),
                                            right: Math.round(baseLeft + eb.x + eb.width),
                                            bottom: Math.round(baseTop + eb.y + eb.height),
                                            width: Math.round(eb.width),
                                            height: Math.round(eb.height),
                                            isEditable: fEditable,
                                            tagName: fTag
                                        };
                                    }
                                }
                            }
                            return null;
                        }
                        if (!ifr && fId.indexOf('.') !== -1) {
                            var rootFid = fId.split('.')[0];
                            var rootIfr = document.querySelector('iframe[data-dino-frame="' + rootFid + '"]');
                            if (!rootIfr && /^f\d+$/i.test(rootFid)) {
                                var rIdx = parseInt(rootFid.substring(1), 10) - 1;
                                var rootIfrs = document.querySelectorAll('iframe');
                                if (rIdx >= 0 && rIdx < rootIfrs.length) rootIfr = rootIfrs[rIdx];
                            }
                            var nestedData = window.__dino_frames && window.__dino_frames[fId];
                            if (rootIfr && nestedData && eId) {
                                var rRect = rootIfr.getBoundingClientRect();
                                var nestedHit = lookupFrameElementRect(rRect.left + (nestedData.offsetX || 0), rRect.top + (nestedData.offsetY || 0), nestedData);
                                if (nestedHit) return nestedHit;
                            }
                        }
                        if (ifr) {
                            var ifrRect = ifr.getBoundingClientRect();
                            if (eId) {
                                // 1. Attempt live resolution in same-origin frame DOM
                                try {
                                    var fDoc = ifr.contentDocument || (ifr.contentWindow ? ifr.contentWindow.document : null);
                                    if (fDoc) {
                                        var subEl = null;
                                        if (ifr.contentWindow && ifr.contentWindow.__dino && ifr.contentWindow.__dino.elements) {
                                            subEl = ifr.contentWindow.__dino.elements[eId];
                                        }
                                        if (!subEl) {
                                            try { subEl = fDoc.querySelector('[data-dino-id="' + CSS.escape(eId) + '"]'); } catch(e) {}
                                        }
                                        if (!subEl) {
                                            try { subEl = fDoc.querySelector('[data-dino-id="' + CSS.escape(element) + '"]'); } catch(e) {}
                                        }
                                        if (!subEl) {
                                            try { subEl = fDoc.querySelector(eId); } catch(e) {}
                                        }
                                        if (subEl) {
                                            var subRect = subEl.getBoundingClientRect();
                                            if (subRect.width > 0 && subRect.height > 0) {
                                                return {
                                                    left: Math.round(ifrRect.left + subRect.left),
                                                    top: Math.round(ifrRect.top + subRect.top),
                                                    right: Math.round(ifrRect.left + subRect.left + subRect.width),
                                                    bottom: Math.round(ifrRect.top + subRect.top + subRect.height),
                                                    width: Math.round(subRect.width),
                                                    height: Math.round(subRect.height),
                                                    isEditable: isTextEditable(subEl),
                                                    tagName: (subEl.tagName || '').toLowerCase()
                                                };
                                            }
                                        }
                                    }
                                } catch(e) {}

                                // 2. Cross-origin / postMessage cached frame elements
                                var directHit = lookupFrameElementRect(ifrRect.left, ifrRect.top, window.__dino_frames && window.__dino_frames[fId]);
                                if (directHit) return directHit;
                            } else {
                                return {
                                    left: Math.round(ifrRect.left),
                                    top: Math.round(ifrRect.top),
                                    right: Math.round(ifrRect.right),
                                    bottom: Math.round(ifrRect.bottom),
                                    width: Math.round(ifrRect.width),
                                    height: Math.round(ifrRect.height),
                                    isEditable: false,
                                    tagName: 'iframe'
                                };
                            }
                        }
                    }

                    // 3. Resolve live top-level DOM node first (accurate geometry & isTextEditable)
                    var resolvedNode = (this.elements && this.elements[element] && this.isNodeConnected(this.elements[element]) ? this.elements[element] : null) || this.findInTree(document, element);
                    if (!resolvedNode) {
                        resolvedNode = this.reanchorElement(element);
                    }
                    if (resolvedNode) {
                        element = resolvedNode;
                        this.lastInteractedElement = resolvedNode;
                    } else {
                        // 4. Fallback to elementsBounds cache from getSemanticTree (e.g. cross-origin subframes)
                        var cache = this.elementsBounds || window.__dino_elements_bounds;
                        if (cache && cache[element]) {
                            var cb = cache[element];
                            if (cb && (cb.width > 0 || cb.height > 0)) {
                                return cb;
                            }
                        }
                        return { left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0, isEditable: false, tagName: '' };
                    }
                }
                var r = element.getBoundingClientRect();
                var curWin = (element.ownerDocument && element.ownerDocument.defaultView) ? element.ownerDocument.defaultView : window;
                var x = r.left;
                var y = r.top;
                try {
                    while (curWin && curWin !== window && curWin.frameElement) {
                        var fr = curWin.frameElement.getBoundingClientRect();
                        x += fr.left;
                        y += fr.top;
                        curWin = curWin.parent;
                    }
                } catch(e) {}
                return {
                    left: Math.round(x),
                    top: Math.round(y),
                    right: Math.round(x + r.width),
                    bottom: Math.round(y + r.height),
                    width: Math.round(r.width),
                    height: Math.round(r.height),
                    isEditable: isTextEditable(element),
                    tagName: (element.tagName || '').toLowerCase()
                };
            },

            // Checks whether an element is connected to the live DOM tree, even inside nested frames
            isNodeConnected: function(node) {
                if (!node) return false;
                if (typeof node.isConnected === 'boolean') {
                    if (!node.isConnected) return false;
                    var doc = node.ownerDocument;
                    if (doc && doc !== document && doc.defaultView && doc.defaultView.frameElement) {
                        return this.isNodeConnected(doc.defaultView.frameElement);
                    }
                    return true;
                }
                var root = node.getRootNode ? node.getRootNode() : null;
                return root === document;
            },

            // Searches for an element by ID/selector across document, open Shadow DOM, and nested iframes
            findInTree: function(root, sel) {
                if (!root) return null;
                try {
                    var dinoId = root.querySelector('[data-dino-id="' + CSS.escape(sel) + '"]');
                    if (dinoId) return dinoId;
                } catch(e) {}
                try {
                    var byId = (root.getElementById ? root.getElementById(sel) : null) || root.querySelector('#' + CSS.escape(sel));
                    if (byId) return byId;
                } catch(e) {}
                try {
                    var byAttr = root.querySelector('[name="' + CSS.escape(sel) + '"]') ||
                                 root.querySelector('[data-testid="' + CSS.escape(sel) + '"]') ||
                                 root.querySelector('[aria-label="' + CSS.escape(sel) + '"]');
                    if (byAttr) return byAttr;
                } catch(e) {}
                try {
                    var found = root.querySelector(sel);
                    if (found) return found;
                } catch(e) {}
                try {
                    var all = root.querySelectorAll('*');
                    for (var i = 0; i < all.length; i++) {
                        var n = all[i];
                        if (n.shadowRoot) {
                            var sFound = this.findInTree(n.shadowRoot, sel);
                            if (sFound) return sFound;
                        } else if (n.tagName === 'IFRAME') {
                            try {
                                var fDoc = n.contentDocument || (n.contentWindow ? n.contentWindow.document : null);
                                if (fDoc) {
                                    var iFound = this.findInTree(fDoc, sel);
                                    if (iFound) return iFound;
                                }
                            } catch(err) {}
                        }
                    }
                } catch(e) {}
                return null;
            },

            // Reliably scrolls and focuses an editable target, verifying activeElement state
            focusElement: function(element) {
                if (!element) return { success: false, code: 'MISSING_TARGET', message: 'No target element to focus' };
                if (typeof element === 'string') {
                    var frameTarget = parseFrameTarget(element);
                    if (frameTarget) {
                        var fId = frameTarget.frameId;
                        var eId = frameTarget.elementId;
                        var ifr = document.querySelector('iframe[data-dino-frame="' + fId + '"]');
                        if (!ifr && fId.indexOf('f') === 0) {
                            var fIdx = parseInt(fId.substring(1), 10) - 1;
                            var allIfrs = document.querySelectorAll('iframe');
                            if (fIdx >= 0 && fIdx < allIfrs.length) ifr = allIfrs[fIdx];
                        }
                        if (ifr) {
                            try {
                                if (ifr.scrollIntoViewIfNeeded) ifr.scrollIntoViewIfNeeded();
                                else ifr.scrollIntoView({ block: 'nearest', inline: 'nearest' });
                            } catch(e) {}
                            try { if (ifr.contentWindow) ifr.contentWindow.focus(); } catch(e) {}
                            try {
                                if (ifr.contentDocument && eId) {
                                    var fEl = (ifr.contentWindow.__dino && ifr.contentWindow.__dino.elements && ifr.contentWindow.__dino.elements[eId]) ||
                                              ifr.contentDocument.querySelector('[data-dino-id="' + eId + '"]') ||
                                              ifr.contentDocument.querySelector(eId);
                                    if (fEl) {
                                        try { fEl.focus({ preventScroll: true }); } catch(e) {}
                                        return { success: true, activeTag: (fEl.tagName || '').toLowerCase(), code: 'SUCCESS', message: 'Element focused in frame' };
                                    }
                                }
                            } catch(e) {}
                            return { success: true, activeTag: 'iframe', code: 'SUCCESS', message: 'Frame focused' };
                        }
                    }
                    var resolvedNode = (this.elements && this.elements[element] && this.isNodeConnected(this.elements[element]) ? this.elements[element] : null) || this.findInTree(document, element);
                    if (resolvedNode) element = resolvedNode;
                    else return { success: false, code: 'ELEMENT_NOT_FOUND', message: 'Target element not found to focus' };
                }
                try {
                    if (element.ownerDocument && element.ownerDocument !== document && element.ownerDocument.defaultView && element.ownerDocument.defaultView.frameElement) {
                        try { element.ownerDocument.defaultView.frameElement.scrollIntoView({ block: 'nearest', inline: 'nearest' }); } catch(e) {}
                        try { element.ownerDocument.defaultView.focus(); } catch(e) {}
                    }
                    if (element.scrollIntoView) {
                        try { element.scrollIntoView({ block: 'nearest', inline: 'nearest' }); } catch(e) {}
                    }
                    element.focus({ preventScroll: true });
                } catch(e) {
                    return { success: false, code: 'FOCUS_ERROR', message: e.message || 'Error focusing element' };
                }
                var doc = element.ownerDocument || document;
                var active = doc.activeElement;
                var isFocused = (active === element) || (element.contains && element.contains(active));
                if (!isFocused && element.isContentEditable) {
                    try {
                        var win = doc.defaultView || window;
                        var sel = win.getSelection();
                        if (sel) {
                            var range = doc.createRange();
                            range.selectNodeContents(element);
                            range.collapse(false);
                            sel.removeAllRanges();
                            sel.addRange(range);
                        }
                        isFocused = true;
                    } catch(e) {}
                }
                var activeTag = active && active.tagName ? active.tagName.toLowerCase() : 'body';
                return {
                    success: isFocused,
                    activeTag: activeTag,
                    code: isFocused ? 'SUCCESS' : 'FOCUS_FAILED',
                    message: isFocused ? 'Element focused' : ('Failed to establish focus on <' + (element.tagName || '').toLowerCase() + '>; activeElement is <' + activeTag + '>')
                };
            },
