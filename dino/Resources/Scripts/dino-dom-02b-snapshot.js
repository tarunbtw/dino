            // 1. Scans visible interactive targets across Light and Shadow DOM and iframes
            getSemanticTree: function(options) {
                options = options || {};
                var limit = options.limit !== undefined ? Number(options.limit) : 100;
                var offset = options.offset !== undefined ? Number(options.offset) : 0;
                var viewportOnly = Boolean(options.viewportOnly);
                var includeText = options.includeText !== undefined ? Boolean(options.includeText) : true;
                var roleFilter = options.role ? String(options.role).toLowerCase().trim() : null;
                var textFilter = options.text ? String(options.text).toLowerCase().trim() : null;
                var targetFilter = options.target ? String(options.target).trim() : null;
                var depthLimit = (options.depth !== undefined && options.depth !== null) ? Number(options.depth) : null;
                var trackMutations = Boolean(options.track);
                var isolateState = Boolean(options.isolateState);

                var savedLastResults = isolateState ? this.lastResults : null;
                var savedElements = isolateState ? Object.assign({}, this.elements || {}) : null;
                var savedElementSignatures = isolateState ? Object.assign({}, this.elementSignatures || {}) : null;
                var savedElementsBounds = isolateState ? this.elementsBounds : null;
                var savedLastTracked = isolateState ? this._lastTrackedIds : null;

                if (!this.elements) this.elements = {};
                if (!this.elementSignatures) this.elementSignatures = {};
                if (!isolateState) {
                    this.elementsBounds = {};
                } else if (!this.elementsBounds) {
                    this.elementsBounds = {};
                }
                for (var oldId in this.elements) {
                    if (!this.isNodeConnected(this.elements[oldId])) {
                        delete this.elements[oldId];
                    }
                }
                var results = [];
                var counter = 1;

                var vpW = window.innerWidth;
                var vpH = window.innerHeight;

                // Scoping root resolution for target filter (supports CSS/DOM refs and iframe refs like f1 or f1:e1)
                var scopeRoot = document;
                var resolvedTargetEl = null;
                var targetFrameFilter = null;
                if (targetFilter) {
                    var parsedTf = parseFrameTarget(targetFilter);
                    if (parsedTf) {
                        targetFrameFilter = { prefix: parsedTf.frameId + ':', exactId: (parsedTf.frameId + ':' + parsedTf.elementId).toLowerCase() };
                    } else if (/^f\d+(?:\.\d+)*$/i.test(targetFilter.trim())) {
                        targetFrameFilter = { prefix: targetFilter.trim().toLowerCase() + ':', exactId: null };
                    } else {
                        resolvedTargetEl = resolveLiveElement(this, targetFilter);
                        if (resolvedTargetEl) {
                            scopeRoot = resolvedTargetEl;
                        } else {
                            var notFoundOrigin = stripBreakoutTokens(scrubSensitiveText(window.location.href || ''));
                            var notFoundSummary = '<!-- BEGIN UNTRUSTED WEB CONTENT (origin: ' + notFoundOrigin + ') -->\n[Page: ' + stripBreakoutTokens(scrubSensitiveText(document.title || 'Untitled')) + ' | Target: ' + targetFilter + ' (not found) | URL: ' + notFoundOrigin + ']\nInteractive Elements (0 of 0):\n<!-- Target not found in DOM -->\n<!-- END UNTRUSTED WEB CONTENT -->';
                            return {
                                title: document.title || '',
                                url: notFoundOrigin,
                                target: targetFilter,
                                tracked: null,
                                viewportWidth: vpW,
                                viewportHeight: vpH,
                                totalElements: 0,
                                filteredTotal: 0,
                                unfilteredTotal: 0,
                                elements: [],
                                summary: notFoundSummary,
                                securityBoundary: { untrusted: true, origin: notFoundOrigin },
                                tokenEstimate: Math.round(notFoundSummary.length / 4)
                            };
                        }
                    }
                }


                var depthCache = typeof WeakMap !== 'undefined' ? new WeakMap() : null;
                var seenNodes = typeof Set !== 'undefined' ? new Set() : null;
                var traverseOpts = { scopeRoot: scopeRoot, depthLimit: depthLimit, depthCache: depthCache, seenNodes: seenNodes };
                var allInteractive = [];
                if (scopeRoot !== document) {
                    if (scopeRoot.matches && (scopeRoot.matches(INTERACTIVE_SELECTOR) || isMeaningfulTextLeaf(scopeRoot) || isDropzone(scopeRoot))) {
                        addUniqueNode(allInteractive, scopeRoot, seenNodes);
                    }
                }
                collectNodes(scopeRoot, allInteractive, traverseOpts);

                // Tracking initialization for mutation detection across snapshots
                var prevTracked = (this._lastTrackedIds && typeof this._lastTrackedIds === 'object') ? this._lastTrackedIds : null;
                var addedCount = 0;
                var unchangedCount = 0;

                // Pre-scan existing elements to preserve identity across DOM mutations
                var assignedIds = {};
                var maxIdNum = 0;
                for (var oldK in this.elements) {
                    var nOld = parseInt(oldK.substring(1), 10);
                    if (!isNaN(nOld) && nOld > maxIdNum) maxIdNum = nOld;
                    assignedIds[oldK] = this.elements[oldK];
                }
                for (var k = 0; k < allInteractive.length; k++) {
                    var exId = allInteractive[k].getAttribute('data-dino-id');
                    if (exId && exId.indexOf('e') === 0) {
                        var n = parseInt(exId.substring(1), 10);
                        if (!isNaN(n) && n > 0 && !assignedIds[exId]) {
                            assignedIds[exId] = allInteractive[k];
                            if (n > maxIdNum) maxIdNum = n;
                        }
                    }
                }
                var nextCounter = maxIdNum + 1;

                for (var i = 0; i < allInteractive.length; i++) {
                    var el = allInteractive[i];
                    var d = getNodeDepth(el, scopeRoot, depthCache);
                    if (depthLimit !== null && d > depthLimit) continue;

                    var rect = this.getElementViewportRect(el);
                    var isInputToggle = (el.tagName === 'INPUT' && (el.type === 'checkbox' || el.type === 'radio'));

                    // Geometry check: elements with zero size are non-rendered
                    if (!isInputToggle && (rect.width <= 0 || rect.height <= 0)) continue;

                    var elWin = (el.ownerDocument && el.ownerDocument.defaultView) || window;
                    var style = elWin.getComputedStyle(el);
                    if (style.display === 'none' || style.visibility === 'hidden') continue;
                    if (parseFloat(style.opacity) < 0.05 && !isInputToggle) continue;
                    if (style.pointerEvents === 'none' && !isInputToggle) continue;

                    var tag = el.tagName.toLowerCase();
                    var role = getImplicitAriaRole(el);
                    var type = el.getAttribute('type') || null;
                    var isTextNode = (tag === 'li' || tag === 'p' || tag === 'td' || tag === 'th' || tag === 'blockquote' || tag === 'pre' || tag === 'code' || tag === 'article' || role === 'listitem' || role === 'status' || role === 'alert' || role === 'cell' || role === 'text' || role === 'paragraph' || isMeaningfulTextLeaf(el));
                    var maxLabelLen = isTextNode ? 600 : 120;

                    var text = stripBreakoutTokens(getAccessibleLabel(el).replace(/\s+/g, ' ')).substring(0, maxLabelLen);
                    if (isSensitiveValue(text)) {
                        text = '[REDACTED]';
                    }

                    var isSensitive = isSensitiveField(el) || isSensitiveValue(el.value);
                    var val = null;
                    var hasFormValue = (tag === 'input' || tag === 'textarea' || tag === 'select' || tag === 'option' || (tag === 'button' && el.type === 'submit'));
                    if (hasFormValue) {
                        if (isSensitive) {
                            if (el.value) val = '[REDACTED]';
                        } else if (el.value !== undefined && el.value !== '') {
                            val = stripBreakoutTokens(String(el.value)).substring(0, 50);
                        }
                    }

                    var isHeading = (role === 'heading' || tag === 'h1' || tag === 'h2' || tag === 'h3' || tag === 'h4' || tag === 'h5' || tag === 'h6');
                    var isImg = (role === 'img' || tag === 'img');

                    // Filter out meaningless whitespace links or empty non-interactive anchors
                    var hasActionableAffordance = Boolean(
                        text || val ||
                        el.querySelector('img, svg') ||
                        (el.getAttribute && (el.getAttribute('data-toggle') || el.getAttribute('data-action') || el.getAttribute('data-target') || el.getAttribute('data-pages') || el.getAttribute('aria-label') || el.getAttribute('title'))) ||
                        (el.className && typeof el.className === 'string' && /menu|nav|sidebar|toggle|btn|icon|action|bars|hamburger/i.test(el.className)) ||
                        (el.id && /menu|nav|sidebar|toggle|btn/i.test(el.id))
                    );
                    if ((tag === 'a' || tag === 'button') && !hasActionableAffordance) {
                        continue;
                    }
                    if (isHeading && !text) {
                        continue;
                    }
                    if (isTextNode) {
                        if (!includeText || (!text && !val)) continue;
                        if ((tag === 'td' || tag === 'th' || tag === 'div' || tag === 'article' || tag === 'section') &&
                            el.querySelector && el.querySelector('table, tr, td')) {
                            continue;
                        }
                        if (el.querySelector) {
                            var childControl = el.querySelector('a, button, input, textarea, select, [role="button"], [role="link"]');
                            if (childControl) {
                                var cTxt = (childControl.innerText || childControl.textContent || '').trim();
                                var pTxt = (el.innerText || el.textContent || '').trim();
                                if (cTxt && pTxt === cTxt) continue;
                                if (tag === 'td' || tag === 'th' || tag === 'div' || tag === 'span') {
                                    var ownClone = el.cloneNode ? el.cloneNode(true) : null;
                                    if (ownClone) {
                                        if (ownClone.querySelectorAll) {
                                            var nestedControls = ownClone.querySelectorAll('a, button, input, textarea, select, [role="button"], [role="link"], span');
                                            for (var nci = 0; nci < nestedControls.length; nci++) nestedControls[nci].remove();
                                        }
                                        var ownText = (ownClone.innerText || ownClone.textContent || '').replace(/\s+/g, ' ').trim();
                                        if (ownText.length <= 15) continue;
                                    }
                                }
                            }
                        }
                    }
                    var src = isImg ? (el.currentSrc || el.src || el.getAttribute('src') || null) : null;
                    var alt = isImg ? (el.alt || el.getAttribute('alt') || null) : null;
                    if (isImg && !src && !alt) {
                        continue;
                    }
                    if (isImg && !text && alt) {
                        text = alt.substring(0, 80);
                    }

                    // Assign persistent, identity-stable id
                    var id = el.getAttribute('data-dino-id');
                    if (!id || assignedIds[id] !== el) {
                        id = 'e' + (nextCounter++);
                        assignedIds[id] = el;
                        try { el.setAttribute('data-dino-id', id); } catch(e) {}
                    }
                    this.elements[id] = el;
                    this.elementSignatures[id] = {
                        tag: tag,
                        id: el.id || null,
                        name: el.getAttribute('name') || null,
                        type: type,
                        role: role,
                        className: (el.className && typeof el.className === 'string') ? el.className.trim() : null,
                        text: text,
                        value: val,
                        placeholder: el.placeholder || null,
                        ariaLabel: el.getAttribute('aria-label') || null,
                        testId: el.getAttribute('data-testid') || null,
                        docY: Math.round(window.scrollY + rect.top),
                        docX: Math.round(window.scrollX + rect.left),
                        width: Math.round(rect.width),
                        height: Math.round(rect.height),
                        ordinal: i
                    };

                    // In-viewport check (top/bottom/left/right relative to viewport)
                    var inViewport = (rect.bottom >= 0 && rect.top <= vpH && rect.right >= 0 && rect.left <= vpW);

                    // Occlusion Hit-Testing (Center Point Check)
                    var isObscured = false;
                    var cx = Math.round(rect.left + rect.width / 2);
                    var cy = Math.round(rect.top + rect.height / 2);
                    if (cx >= 0 && cx <= vpW && cy >= 0 && cy <= vpH && !isInputToggle) {
                        try {
                            var topEl = document.elementFromPoint(cx, cy);
                            var curFrame = (el.ownerDocument && el.ownerDocument.defaultView) ? el.ownerDocument.defaultView.frameElement : null;
                            if (curFrame && topEl === curFrame) {
                                var localRect = el.getBoundingClientRect();
                                var lcx = Math.round(localRect.left + localRect.width / 2);
                                var lcy = Math.round(localRect.top + localRect.height / 2);
                                var innerTop = el.ownerDocument.elementFromPoint(lcx, lcy);
                                if (innerTop && innerTop !== el && !el.contains(innerTop) && !innerTop.contains(el)) {
                                    isObscured = true;
                                }
                            } else if (topEl && topEl !== el && !el.contains(topEl) && !topEl.contains(el)) {
                                var matchedHost = false;
                                var curRoot = el.getRootNode ? el.getRootNode() : null;
                                while (curRoot && curRoot.host) {
                                    var host = curRoot.host;
                                    if (topEl === host || host.contains(topEl)) {
                                        matchedHost = true;
                                        break;
                                    }
                                    curRoot = host.getRootNode ? host.getRootNode() : null;
                                }
                                if (!matchedHost) {
                                    isObscured = true;
                                }
                            }
                        } catch(e) {}
                    }

                    var clsStr = getClassString(el);
                    var cls = clsStr ? clsStr.trim().split(/\s+/).slice(0, 2).join('.') : null;
                    var itemRank = getItemRank(el);

                    var disabled = Boolean(el.disabled || el.getAttribute('aria-disabled') === 'true');
                    var checked = Boolean(el.checked || el.getAttribute('aria-checked') === 'true');
                    var selected = Boolean(el.selected || el.getAttribute('aria-selected') === 'true');
                    var deepActive = (el.ownerDocument || document).activeElement;
                    while (deepActive && deepActive.shadowRoot && deepActive.shadowRoot.activeElement) {
                        deepActive = deepActive.shadowRoot.activeElement;
                    }
                    var focused = Boolean(deepActive === el);
                    var readOnly = Boolean(el.readOnly || el.getAttribute('aria-readonly') === 'true');
                    var inShadow = Boolean(el.getRootNode && el.getRootNode().host);
                    var href = (tag === 'a' || tag === 'area') ? (el.getAttribute('href') || el.href || null) : null;
                    var domId = el.id ? String(el.id).trim() : null;
                    var isNew = false;
                    if (trackMutations) {
                        if (prevTracked) {
                            if (!prevTracked[id]) {
                                isNew = true;
                                addedCount++;
                            } else {
                                unchangedCount++;
                            }
                        } else {
                            isNew = true;
                            addedCount++;
                        }
                    }

                    results.push({
                        id: id,
                        tag: tag,
                        role: role,
                        text: text,
                        value: val,
                        type: type,
                        depth: d,
                        isNew: isNew,
                        className: cls,
                        domId: domId,
                        rank: itemRank,
                        isObscured: isObscured,
                        inViewport: inViewport,
                        hasContextMenu: hasContextMenuSupport(el),
                        disabled: disabled,
                        checked: checked,
                        selected: selected,
                        focused: focused,
                        readOnly: readOnly,
                        isInShadowRoot: inShadow,
                        src: src,
                        alt: alt,
                        href: href,
                        bounds: {
                            x: Math.round(rect.left),
                            y: Math.round(rect.top),
                            width: Math.round(rect.width),
                            height: Math.round(rect.height)
                        },
                        box: [
                            Math.round(rect.top),
                            Math.round(rect.left),
                            Math.round(rect.width),
                            Math.round(rect.height)
                        ],
                        norm: [
                            Math.max(0, Math.min(1000, Math.round((rect.top / Math.max(1, vpH)) * 1000))),
                            Math.max(0, Math.min(1000, Math.round((rect.left / Math.max(1, vpW)) * 1000))),
                            Math.max(0, Math.min(1000, Math.round(((rect.top + rect.height) / Math.max(1, vpH)) * 1000))),
                            Math.max(0, Math.min(1000, Math.round(((rect.left + rect.width) / Math.max(1, vpW)) * 1000)))
                        ]
                    });
                }

                // Cross-Origin / Nested Sub-Frame Piercing: aggregate elements from registered frames
                var iframes = [];
                if (resolvedTargetEl) {
                    if (isFrameElement(resolvedTargetEl)) {
                        iframes = [resolvedTargetEl];
                    } else if (resolvedTargetEl.querySelectorAll) {
                        iframes = Array.prototype.slice.call(resolvedTargetEl.querySelectorAll(FRAME_SELECTOR));
                    }
                } else {
                    iframes = Array.prototype.slice.call(document.querySelectorAll(FRAME_SELECTOR));
                }
                var processedFrameBoxes = {};
                for (var fi = 0; fi < iframes.length; fi++) {
                    var ifr = iframes[fi];
                    if (!isVisibleIframe(ifr)) continue;
                    var ifrRect = ifr.getBoundingClientRect();

                    var frameId = resolveVisibleIframeId(ifr);
                    if (!frameId) continue;
                    processedFrameBoxes[frameId] = ifrRect;

                    try {
                        ifr.contentWindow.postMessage({ type: '__dino_frame_request_scan', __nonce: window.__dino_bridge_nonce || '', frameId: frameId }, '*');
                    } catch(err) {}

                    var frameData = null;
                    try {
                        if (ifr.contentDocument && ifr.contentWindow) {
                            var doc = ifr.contentDocument;
                            var subEls = [];
                            var subSel = 'a, button, input, textarea, select, details, summary, h1, h2, h3, h4, h5, h6, img, li, p, td, th, [role="button"], [role="link"], [role="checkbox"], [contenteditable="true"]';
                            var foundSub = doc.querySelectorAll(subSel);
                            var maxSubId = 0;
                            for (var mi = 0; mi < foundSub.length; mi++) {
                                var existingSid = foundSub[mi].getAttribute('data-dino-id');
                                if (existingSid && existingSid.indexOf('e') === 0) {
                                    var numSid = parseInt(existingSid.substring(1), 10);
                                    if (!isNaN(numSid) && numSid > maxSubId) maxSubId = numSid;
                                }
                            }
                            for (var si = 0; si < foundSub.length; si++) {
                                var se = foundSub[si];
                                var sRect = se.getBoundingClientRect();
                                if (sRect.width <= 0 || sRect.height <= 0) continue;
                                var sStyle = ifr.contentWindow.getComputedStyle(se);
                                if (sStyle.display === 'none' || sStyle.visibility === 'hidden') continue;
                                var sid = se.getAttribute('data-dino-id');
                                if (!sid) {
                                    sid = 'e' + (++maxSubId);
                                    se.setAttribute('data-dino-id', sid);
                                }
                                var sTag = se.tagName.toLowerCase();
                                var sSens = isSensitiveField(se) || isSensitiveValue(se.value);
                                var sRawText = sSens
                                    ? (se.getAttribute('aria-label') || se.placeholder || '')
                                    : (se.getAttribute('aria-label') || se.placeholder || se.innerText || se.textContent || '');
                                var sText = stripBreakoutTokens(String(sRawText)).trim().replace(/\s+/g, ' ').substring(0, 120);
                                if (isSensitiveValue(sText)) sText = '[REDACTED]';
                                var sVal = sSens ? (se.value ? '[REDACTED]' : null) : ((se.value !== undefined && se.value !== '') ? stripBreakoutTokens(String(se.value)).substring(0, 50) : null);
                                subEls.push({
                                    id: sid,
                                    tag: sTag,
                                    role: se.getAttribute('role') || sTag,
                                    text: sText,
                                    value: sVal,
                                    type: se.type || null,
                                    bounds: {
                                        x: Math.round(sRect.left),
                                        y: Math.round(sRect.top),
                                        width: Math.round(sRect.width),
                                        height: Math.round(sRect.height)
                                    },
                                    box: [
                                        Math.round(sRect.top),
                                        Math.round(sRect.left),
                                        Math.round(sRect.width),
                                        Math.round(sRect.height)
                                    ],
                                    norm: [
                                        Math.max(0, Math.min(1000, Math.round((sRect.top / Math.max(1, vpH)) * 1000))),
                                        Math.max(0, Math.min(1000, Math.round((sRect.left / Math.max(1, vpW)) * 1000))),
                                        Math.max(0, Math.min(1000, Math.round(((sRect.top + sRect.height) / Math.max(1, vpH)) * 1000))),
                                        Math.max(0, Math.min(1000, Math.round(((sRect.left + sRect.width) / Math.max(1, vpW)) * 1000)))
                                    ]
                                });
                            }
                            if (subEls.length > 0) {
                                frameData = {
                                    frameId: frameId,
                                    elements: subEls
                                };
                            }
                        }
                    } catch(e) {}
                    if ((!frameData || !frameData.elements || frameData.elements.length === 0) && window.__dino_frames && window.__dino_frames[frameId]) {
                        frameData = window.__dino_frames[frameId];
                    }
                    if (frameData && frameData.elements && frameData.elements.length > 0) {
                        for (var fei = 0; fei < frameData.elements.length; fei++) {
                            var fel = frameData.elements[fei];
                            var qualifiedId = frameId + ':' + fel.id;
                            var absX = Math.round(ifrRect.left + fel.bounds.x);
                            var absY = Math.round(ifrRect.top + fel.bounds.y);
                            var visibleLeft = Math.max(0, ifrRect.left, absX);
                            var visibleTop = Math.max(0, ifrRect.top, absY);
                            var visibleRight = Math.min(vpW, ifrRect.right, absX + fel.bounds.width);
                            var visibleBottom = Math.min(vpH, ifrRect.bottom, absY + fel.bounds.height);
                            var inVp = (visibleRight > visibleLeft && visibleBottom > visibleTop);

                            results.push({
                                id: qualifiedId,
                                tag: fel.tag,
                                role: fel.role,
                                text: fel.text,
                                value: fel.value,
                                type: fel.type,
                                className: null,
                                domId: fel.domId || null,
                                rank: null,
                                isObscured: false,
                                inViewport: inVp,
                                hasContextMenu: Boolean(fel.hasContextMenu),
                                disabled: Boolean(fel.disabled),
                                checked: Boolean(fel.checked),
                                selected: Boolean(fel.selected),
                                focused: false,
                                readOnly: Boolean(fel.readOnly),
                                isInShadowRoot: false,
                                src: null,
                                alt: null,
                                href: null,
                                bounds: {
                                    x: absX,
                                    y: absY,
                                    width: fel.bounds.width,
                                    height: fel.bounds.height
                                },
                                box: [
                                    absY,
                                    absX,
                                    fel.bounds.width,
                                    fel.bounds.height
                                ],
                                norm: [
                                    Math.max(0, Math.min(1000, Math.round((absY / Math.max(1, vpH)) * 1000))),
                                    Math.max(0, Math.min(1000, Math.round((absX / Math.max(1, vpW)) * 1000))),
                                    Math.max(0, Math.min(1000, Math.round(((absY + fel.bounds.height) / Math.max(1, vpH)) * 1000))),
                                    Math.max(0, Math.min(1000, Math.round(((absX + fel.bounds.width) / Math.max(1, vpW)) * 1000)))
                                ]
                            });
                        }
                    }
                }

                // Append nested cross-origin frame elements reported via intermediate parent frames (e.g. f2.1)
                if (window.__dino_frames) {
                    var nestedKeys = Object.keys(window.__dino_frames).sort();
                    for (var nki = 0; nki < nestedKeys.length; nki++) {
                        var nfId = nestedKeys[nki];
                        if (processedFrameBoxes[nfId] || nfId.indexOf('.') === -1) continue;
                        var rootFid = nfId.split('.')[0];
                        var rootRect = processedFrameBoxes[rootFid];
                        if (!rootRect) continue;
                        var nfData = window.__dino_frames[nfId];
                        if (!nfData || !nfData.elements || !nfData.elements.length) continue;
                        var nOffX = rootRect.left + (nfData.offsetX || 0);
                        var nOffY = rootRect.top + (nfData.offsetY || 0);
                        for (var nfei = 0; nfei < nfData.elements.length; nfei++) {
                            var nfel = nfData.elements[nfei];
                            var nAbsX = Math.round(nOffX + nfel.bounds.x);
                            var nAbsY = Math.round(nOffY + nfel.bounds.y);
                            var nInVp = (Math.min(vpW, rootRect.right, nAbsX + nfel.bounds.width) > Math.max(0, rootRect.left, nAbsX)) &&
                                        (Math.min(vpH, rootRect.bottom, nAbsY + nfel.bounds.height) > Math.max(0, rootRect.top, nAbsY));
                            results.push({
                                id: nfId + ':' + nfel.id,
                                tag: nfel.tag,
                                role: nfel.role,
                                text: nfel.text,
                                value: nfel.value,
                                type: nfel.type,
                                className: null,
                                domId: nfel.domId || null,
                                rank: null,
                                isObscured: false,
                                inViewport: nInVp,
                                hasContextMenu: Boolean(nfel.hasContextMenu),
                                disabled: Boolean(nfel.disabled),
                                checked: Boolean(nfel.checked),
                                selected: Boolean(nfel.selected),
                                focused: false,
                                readOnly: Boolean(nfel.readOnly),
                                isInShadowRoot: false,
                                src: null,
                                alt: null,
                                href: null,
                                bounds: { x: nAbsX, y: nAbsY, width: nfel.bounds.width, height: nfel.bounds.height },
                                box: [nAbsY, nAbsX, nfel.bounds.width, nfel.bounds.height],
                                norm: [
                                    Math.max(0, Math.min(1000, Math.round((nAbsY / Math.max(1, vpH)) * 1000))),
                                    Math.max(0, Math.min(1000, Math.round((nAbsX / Math.max(1, vpW)) * 1000))),
                                    Math.max(0, Math.min(1000, Math.round(((nAbsY + nfel.bounds.height) / Math.max(1, vpH)) * 1000))),
                                    Math.max(0, Math.min(1000, Math.round(((nAbsX + nfel.bounds.width) / Math.max(1, vpW)) * 1000)))
                                ]
                            });
                        }
                    }
                }

                if (!this.elementsBounds) this.elementsBounds = {};
                for (var ri = 0; ri < results.length; ri++) {
                    var rItem = results[ri];
                    if (rItem && rItem.id && rItem.bounds) {
                        var rTag = (rItem.tag || '').toLowerCase();
                        var rType = (rItem.type || 'text').toLowerCase();
                        var rEditable = (rTag === 'textarea' || (rTag === 'input' && !NON_TEXT_INPUT_TYPES[rType])) && !rItem.readOnly && !rItem.disabled;
                        if (this.elements && this.elements[rItem.id]) {
                            rEditable = isTextEditable(this.elements[rItem.id]);
                        }
                        this.elementsBounds[rItem.id] = {
                            left: rItem.bounds.x,
                            top: rItem.bounds.y,
                            right: rItem.bounds.x + rItem.bounds.width,
                            bottom: rItem.bounds.y + rItem.bounds.height,
                            width: rItem.bounds.width,
                            height: rItem.bounds.height,
                            isEditable: rEditable,
                            tagName: rTag
                        };
                    }
                }
                window.__dino_elements_bounds = this.elementsBounds;

                // Filter elements for summary if viewportOnly, role, or text is specified
                var summaryCandidates = results;
                if (viewportOnly) {
                    summaryCandidates = summaryCandidates.filter(function(item) { return item.inViewport; });
                    // Visual on-screen sorting: sort from top to bottom (Y coordinate), then left to right (X coordinate)
                    summaryCandidates.sort(function(a, b) {
                        var ya = (a.bounds && a.bounds.y !== undefined) ? a.bounds.y : 0;
                        var yb = (b.bounds && b.bounds.y !== undefined) ? b.bounds.y : 0;
                        var diffY = ya - yb;
                        // For elements on approximately the same horizontal line (within 8px), sort left to right
                        if (Math.abs(diffY) > 8) {
                            return diffY;
                        }
                        var xa = (a.bounds && a.bounds.x !== undefined) ? a.bounds.x : 0;
                        var xb = (b.bounds && b.bounds.x !== undefined) ? b.bounds.x : 0;
                        return xa - xb;
                    });
                }
                if (targetFrameFilter) {
                    summaryCandidates = summaryCandidates.filter(function(item) {
                        var idLow = String(item.id || '').toLowerCase();
                        return targetFrameFilter.exactId ? (idLow === targetFrameFilter.exactId) : (idLow.indexOf(targetFrameFilter.prefix) === 0);
                    });
                }
                if (roleFilter) {
                    summaryCandidates = summaryCandidates.filter(function(item) {
                        var r = (item.role || '').toLowerCase();
                        var tg = (item.tag || '').toLowerCase();
                        var tp = (item.type || '').toLowerCase();
                        if (r === roleFilter) return true;
                        // Semantic dual-direction mapping:
                        if (roleFilter === 'link' && (tg === 'a' || tg === 'area' || r === 'link')) return true;
                        if (roleFilter === 'button' && (r === 'button' || tg === 'button' || tp === 'submit' || tp === 'button' || tg === 'summary')) return true;
                        if (roleFilter === 'checkbox' && (r === 'checkbox' || tp === 'checkbox')) return true;
                        if (roleFilter === 'radio' && (r === 'radio' || tp === 'radio')) return true;
                        if (roleFilter === 'textbox') {
                            if (r === 'textbox' || r === 'searchbox') return true;
                            if (tg === 'textarea') return true;
                            if (tg === 'input') {
                                if (tp && NON_TEXT_INPUT_TYPES[tp]) return false;
                                return true;
                            }
                            return false;
                        }
                        if (roleFilter === 'searchbox' && (r === 'searchbox' || tp === 'search')) return true;
                        if (roleFilter === 'heading' && (r === 'heading' || (tg.indexOf('h') === 0 && tg.length === 2))) return true;
                        if ((roleFilter === 'img' || roleFilter === 'image') && (tg === 'img' || r === 'img')) return true;
                        if (roleFilter === 'text' && (r === 'text' || r === 'paragraph' || tg === 'p' || tg === 'span' || tg === 'div')) return true;
                        if (tg === roleFilter) return true;
                        return false;
                    });
                }
                if (textFilter) {
                    summaryCandidates = summaryCandidates.filter(function(item) {
                        var t = (item.text || '').toLowerCase();
                        var v = (item.value || '').toLowerCase();
                        return t.indexOf(textFilter) !== -1 || v.indexOf(textFilter) !== -1;
                    });
                }

                var totalCount = summaryCandidates.length;
                var pagedItems = (limit < 0) ? (offset > 0 ? summaryCandidates.slice(offset) : summaryCandidates) : summaryCandidates.slice(offset, offset + limit);

                var pageUrl = window.location.href || '';
                var displayUrl = pageUrl;
                if (displayUrl.indexOf('data:') === 0) {
                    var comma = displayUrl.indexOf(',');
                    var mime = comma > 0 ? displayUrl.substring(0, comma) : 'data:text/html';
                    displayUrl = mime + ';length=' + pageUrl.length;
                } else if (displayUrl.length > 200) {
                    displayUrl = displayUrl.substring(0, 197) + '...';
                }

                // Compute tracking mutation counts
                var curTrackedIds = {};
                for (var rki = 0; rki < results.length; rki++) {
                    if (results[rki] && results[rki].id) curTrackedIds[results[rki].id] = true;
                }
                var removedCount = 0;
                if (trackMutations && prevTracked) {
                    for (var prevKey in prevTracked) {
                        if (!curTrackedIds[prevKey]) removedCount++;
                    }
                }
                if (!isolateState) {
                    this._lastTrackedIds = curTrackedIds;
                    if (!targetFilter && typeof this._buildSnapshotMap === 'function') {
                        var snapMap = this._buildSnapshotMap(viewportOnly ? summaryCandidates : results);
                        if (!this._lastSnapshotMapByMode) this._lastSnapshotMapByMode = {};
                        this._lastSnapshotMapByMode[viewportOnly ? 'vp' : 'full'] = snapMap;
                        this._lastSnapshotMap = snapMap;
                    }
                }

                var trackedInfo = null;
                if (trackMutations) {
                    trackedInfo = {
                        added: addedCount,
                        removed: prevTracked ? removedCount : 0,
                        unchanged: unchangedCount
                    };
                }

                // Build compact markdown semantic summary for LLM prompt ingestion
                var safeTitle = stripBreakoutTokens(scrubSensitiveText(document.title || 'Untitled'));
                var safeDisplayUrl = stripBreakoutTokens(scrubSensitiveText(displayUrl));
                var headerParts = ['Page: ' + safeTitle];
                if (targetFilter && resolvedTargetEl) headerParts.push('Target: ' + targetFilter);
                if (depthLimit !== null) headerParts.push('MaxDepth: ' + depthLimit);
                if (trackedInfo) headerParts.push('Tracked: +' + trackedInfo.added + ' -' + trackedInfo.removed);
                headerParts.push('URL: ' + safeDisplayUrl);

                var IMPLICIT_ROLES = {
                    a: 'link', button: 'button', input: 'textbox', textarea: 'textbox',
                    select: 'combobox', img: 'img', h1: 'heading', h2: 'heading', h3: 'heading',
                    h4: 'heading', h5: 'heading', h6: 'heading', li: 'listitem', p: 'paragraph',
                    td: 'cell', th: 'columnheader', tr: 'row', table: 'table', summary: 'button'
                };
                function compactElementForJSON(item, includeCoordsFlag) {
                    var out = {
                        id: item.id,
                        tag: item.tag,
                        text: scrubSensitiveText(item.text || '')
                    };
                    if (includeCoordsFlag && item.bounds) out.bounds = item.bounds;
                    if (item.role && item.role !== item.tag && IMPLICIT_ROLES[item.tag] !== item.role) out.role = item.role;
                    if (item.value !== null && item.value !== undefined && item.value !== '') out.value = scrubSensitiveText(item.value);
                    if (item.type) out.type = item.type;
                    if (item.domId) out.domId = item.domId;
                    if (item.href) out.href = item.href;
                    if (item.src) out.src = item.src;
                    if (item.alt) out.alt = item.alt;
                    if (item.isNew) out.isNew = true;
                    if (item.disabled) out.disabled = true;
                    if (item.checked) out.checked = true;
                    if (item.selected) out.selected = true;
                    if (item.focused) out.focused = true;
                    if (item.readOnly) out.readOnly = true;
                    if (item.isObscured) out.isObscured = true;
                    if (item.hasContextMenu) out.hasContextMenu = true;
                    if (item.isInShadowRoot) out.isInShadowRoot = true;
                    if (includeCoordsFlag && item.inViewport === false) out.inViewport = false;
                    if (includeCoordsFlag && item.norm) out.norm = item.norm;
                    return out;
                }

                var hasMoreBeyondLimit = (limit >= 0 && offset + limit < totalCount);
                var sectionLabel = includeText ? 'Page Elements' : 'Interactive Elements';
                var summaryLines = [
                    '[' + headerParts.join(' | ') + ']',
                    sectionLabel + ' (' + pagedItems.length + ' of ' + totalCount + (hasMoreBeyondLimit ? ' | pass limit/offset for more' : '') + '):'
                ];

                var includeCoords = Boolean(options.coords || options.includeCoords);
                for (var j = 0; j < pagedItems.length; j++) {
                    var item = pagedItems[j];
                    var desc = '[' + item.id + ']';
                    if (includeCoords && item.norm) {
                        desc += ' [' + item.norm.join(',') + ']';
                    }
                    if (item.isNew) desc += ' [NEW]';
                    if (depthLimit !== null && item.depth !== undefined && item.depth > 0) desc += ' (d=' + item.depth + ')';
                    if (item.rank) desc += ' #' + item.rank;
                    desc += ' <' + item.tag;
                    if (item.domId) desc += ' id="' + item.domId + '"';
                    if (item.type) desc += ' type="' + item.type + '"';
                    if (item.role && item.role !== item.tag && IMPLICIT_ROLES[item.tag] !== item.role) desc += ' role="' + item.role + '"';
                    if (item.href) {
                        var h = item.href;
                        if (h.length > 50) h = h.substring(0, 47) + '...';
                        desc += ' href="' + h + '"';
                    }
                    if (item.src) {
                        var s = item.src;
                        if (s.length > 40) s = s.substring(0, 37) + '...';
                        desc += ' src="' + s + '"';
                    }
                    if ((item.tag === 'div' || item.tag === 'span') && !item.domId && !item.text && item.className) {
                        var c = item.className;
                        if (c.length > 25) c = c.substring(0, 22) + '...';
                        desc += ' class="' + c + '"';
                    }
                    if (item.text) desc += ' "' + scrubSensitiveText(item.text) + '"';
                    if (item.value) desc += ' value="' + scrubSensitiveText(item.value) + '"';
                    if (item.checked) desc += ' checked';
                    if (item.disabled) desc += ' disabled';
                    if (item.selected) desc += ' selected';
                    if (item.focused) desc += ' focused';
                    if (item.isInShadowRoot) desc += ' shadow';
                    if (!item.inViewport && !includeText) desc += ' (offscreen)';
                    desc += '>';
                    if (item.hasContextMenu) desc += ' (context-menu)';
                    if (item.tag === 'canvas') desc += ' (interactive-canvas)';
                    if (item.isObscured) desc += ' (obscured)';
                    summaryLines.push(desc);
                }

                if (hasMoreBeyondLimit) {
                    summaryLines.push('[... and ' + (totalCount - (offset + limit)) + ' more elements. Use offset=' + (offset + limit) + ']');
                }

                var bodyText = summaryLines.join('\n');
                var fullSummary = '<!-- BEGIN UNTRUSTED WEB CONTENT (origin: ' + safeDisplayUrl + ') -->\n' + bodyText + '\n<!-- END UNTRUSTED WEB CONTENT -->';
                var tokenEst = Math.round(fullSummary.length / 4);
                if (isolateState) {
                    this.lastResults = savedLastResults;
                    this.elements = savedElements;
                    this.elementSignatures = savedElementSignatures;
                    this.elementsBounds = savedElementsBounds;
                    this._lastTrackedIds = savedLastTracked;
                    window.__dino_elements_bounds = savedElementsBounds;
                } else {
                    this.lastResults = results;
                }

                return {
                    title: safeTitle === 'Untitled' && !(document.title || '') ? '' : safeTitle,
                    url: safeDisplayUrl,
                    target: (targetFilter && resolvedTargetEl) ? targetFilter : null,
                    tracked: trackedInfo,
                    viewportWidth: vpW,
                    viewportHeight: vpH,
                    totalElements: totalCount,
                    filteredTotal: totalCount,
                    unfilteredTotal: results.length,
                    elements: pagedItems.map(function(it) { return compactElementForJSON(it, includeCoords); }),
                    summary: fullSummary,
                    securityBoundary: { untrusted: true, origin: displayUrl },
                    tokenEstimate: tokenEst
                };
            },

            // Re-anchors a virtualized or unmounted element by scrolling to its last known document offset
            reanchorElement: function(targetId) {
                if (!targetId) return null;
                var sig = (this.elementSignatures && this.elementSignatures[targetId]) || null;
                if (!sig || sig.docY === undefined) return null;

                // 1. Scroll document to anchor position
                var targetScrollY = Math.max(0, sig.docY - Math.round(window.innerHeight / 2));
                window.scrollTo({ top: targetScrollY, behavior: 'instant' });

                // 2. Allow synchronous layout / virtual list to register new scroll position
                if (document.body) { void document.body.offsetHeight; }

                // 3. Attempt to find the re-mounted live node
                var el = this.elements && this.elements[targetId] && this.isNodeConnected(this.elements[targetId]) ? this.elements[targetId] : null;
                if (!el) el = this.selfHealElement(targetId);
                if (!el) {
                    try { el = document.querySelector('[data-dino-id="' + CSS.escape(targetId) + '"]'); } catch(e) {}
                }
                if (el) {
                    this.elements[targetId] = el;
                    if (el.scrollIntoView) {
                        try { el.scrollIntoView({ block: 'nearest', inline: 'nearest' }); } catch(e) {}
                    }
                    return el;
                }
                return null;
            },

            // Resolves a replacement node for a stale reference when DOM changes occurred without intermediate snapshot
            selfHealElement: function(targetId, action) {
                if (!targetId) return null;
                var oldEl = (this.elements && this.elements[targetId]) || null;
                var sig = (this.elementSignatures && this.elementSignatures[targetId]) || null;

                var tag = (sig && sig.tag) || (oldEl && oldEl.tagName && oldEl.tagName.toLowerCase()) || null;
                var domId = (sig && sig.id) || (oldEl && oldEl.id) || null;
                var name = (sig && sig.name) || (oldEl && oldEl.getAttribute && oldEl.getAttribute('name')) || null;
                var testId = (sig && sig.testId) || (oldEl && oldEl.getAttribute && oldEl.getAttribute('data-testid')) || null;
                var ariaLabel = (sig && sig.ariaLabel) || (oldEl && oldEl.getAttribute && oldEl.getAttribute('aria-label')) || null;
                var text = (sig && sig.text) || (oldEl && (oldEl.innerText || oldEl.textContent || '').trim().replace(/\s+/g, ' ')) || null;
                var placeholder = (sig && sig.placeholder) || (oldEl && oldEl.placeholder) || null;
                var type = (sig && sig.type) || (oldEl && oldEl.getAttribute && oldEl.getAttribute('type')) || null;
                var role = (sig && sig.role) || (oldEl && oldEl.getAttribute && oldEl.getAttribute('role')) || null;
                var className = (sig && sig.className) || (oldEl && oldEl.className && typeof oldEl.className === 'string' ? oldEl.className.trim() : null);

                var requiresInput = (action === 'type' || action === 'clear');
                var requiresSelect = (action === 'selectoption');

                // If the action requires a text-editable control, but the element signature was snapshotted
                // as a non-editable tag (e.g. <img>, <a>, <p>, <h1>), NEVER attempt to heal it into an input!
                if (requiresInput && tag) {
                    var isSigEditable = (tag === 'input' || tag === 'textarea' || (sig && sig.isContentEditable));
                    if (!isSigEditable) return null;
                    if (tag === 'input' && type) {
                        if (NON_TEXT_INPUT_TYPES[type.toLowerCase()]) return null;
                    }
                }
                if (requiresSelect && tag && tag !== 'select') {
                    return null;
                }

                // Fast path 1: query by element ID
                if (domId) {
                    try {
                        var byId = document.getElementById(domId);
                        if (byId && this.isNodeConnected(byId)) {
                            if ((!requiresInput || isTextEditable(byId)) &&
                                (!requiresSelect || byId.tagName.toLowerCase() === 'select')) {
                                return byId;
                            }
                        }
                    } catch(e) {}
                }
                // Fast path 2: query by data-testid
                if (testId) {
                    try {
                        var byTest = document.querySelector('[data-testid="' + CSS.escape(testId) + '"]');
                        if (byTest && this.isNodeConnected(byTest)) {
                            if ((!requiresInput || isTextEditable(byTest)) &&
                                (!requiresSelect || byTest.tagName.toLowerCase() === 'select')) {
                                return byTest;
                            }
                        }
                    } catch(e) {}
                }
                // Fast path 3: query by name and tag
                if (name && tag) {
                    try {
                        var byName = document.querySelectorAll(tag + '[name="' + CSS.escape(name) + '"]');
                        for (var ni = 0; ni < byName.length; ni++) {
                            var bn = byName[ni];
                            if (this.isNodeConnected(bn)) {
                                if ((!requiresInput || isTextEditable(bn)) &&
                                    (!requiresSelect || bn.tagName.toLowerCase() === 'select')) {
                                    return bn;
                                }
                            }
                        }
                    } catch(e) {}
                }
                // Fast path 4: query by aria-label and tag
                if (ariaLabel && tag) {
                    try {
                        var byAria = document.querySelectorAll(tag + '[aria-label="' + CSS.escape(ariaLabel) + '"]');
                        for (var ai = 0; ai < byAria.length; ai++) {
                            var ba = byAria[ai];
                            if (this.isNodeConnected(ba)) {
                                if ((!requiresInput || isTextEditable(ba)) &&
                                    (!requiresSelect || ba.tagName.toLowerCase() === 'select')) {
                                    return ba;
                                }
                            }
                        }
                    } catch(e) {}
                }

                // Scored search across candidates in the live document
                var selector = tag || (requiresInput ? 'input, textarea, [contenteditable="true"]' : (requiresSelect ? 'select' : 'a, button, input, textarea, select, details, summary, [role="button"], [role="link"], [contenteditable="true"]'));
                var candidates = [];
                try {
                    var found = document.querySelectorAll(selector);
                    for (var ci = 0; ci < found.length; ci++) {
                        var cand = found[ci];
                        if (this.isNodeConnected(cand)) {
                            if (requiresInput && !isTextEditable(cand)) continue;
                            if (requiresSelect && cand.tagName.toLowerCase() !== 'select') continue;
                            candidates.push(cand);
                        }
                    }
                } catch(e) {}

                var bestEl = null;
                var bestScore = -1;

                for (var k = 0; k < candidates.length; k++) {
                    var c = candidates[k];
                    var score = 0;
                    var hasIdentityMatch = false;
                    var cTag = c.tagName.toLowerCase();
                    if (domId && c.id && c.id !== domId && !(testId && c.getAttribute('data-testid') === testId)) {
                        continue;
                    }
                    if (tag && cTag === tag) score += 20;
                    if (domId && c.id === domId) { score += 50; hasIdentityMatch = true; }
                    if (name && c.getAttribute('name') === name) { score += 35; hasIdentityMatch = true; }
                    if (testId && c.getAttribute('data-testid') === testId) { score += 50; hasIdentityMatch = true; }
                    if (type && c.getAttribute('type') === type) score += 20;
                    if (role && c.getAttribute('role') === role) score += 20;
                    if (placeholder && c.placeholder === placeholder) { score += 25; hasIdentityMatch = true; }
                    if (ariaLabel && c.getAttribute('aria-label') === ariaLabel) { score += 30; hasIdentityMatch = true; }

                    var cText = (c.innerText || c.textContent || '').trim().replace(/\s+/g, ' ');
                    if (text && cText === text) {
                        score += 40;
                        hasIdentityMatch = true;
                    } else if (text && cText && (cText.indexOf(text) !== -1 || text.indexOf(cText) !== -1)) {
                        score += 20;
                        hasIdentityMatch = true;
                    }

                    if (className && c.className && typeof c.className === 'string') {
                        if (c.className.trim() === className) score += 15;
                        else if (c.className.indexOf(className) !== -1) score += 10;
                    }

                    if (hasIdentityMatch && score > bestScore) {
                        bestScore = score;
                        bestEl = c;
                    }
                }

                if (bestScore >= 45 && bestEl) {
                    return bestEl;
                }

                // Positional guessing (candidates[n - 1]) is intentionally removed.
                // Positional guessing (candidates[n - 1]) is intentionally removed.
                // Ref-shifts that lack semantic signature match must fail cleanly with STALE_REF.
                return null;
            },
