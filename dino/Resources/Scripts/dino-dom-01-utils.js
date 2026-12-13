    (function() {
        if (window.__dino) return;

        var NON_TEXT_INPUT_TYPES = {
            checkbox: true, radio: true, button: true, submit: true,
            reset: true, image: true, file: true, range: true, color: true, hidden: true
        };

        var INTERACTIVE_SELECTOR = 'a, button, input, textarea, select, details, summary, h1, h2, h3, h4, h5, h6, img, li, p, td, th, pre, code, blockquote, canvas, [draggable], [ondragstart], [ondrop], [id*="hit"], [id*="drag"], [id*="drop"], [class*="drag"], [class*="drop"], [class*="dropzone"], [role="button"], [role="link"], [role="checkbox"], [role="radio"], [role="combobox"], [role="menuitem"], [role="tab"], [role="switch"], [role="option"], [role="heading"], [role="listitem"], [role="status"], [role="alert"], [role="cell"], [tabindex]:not([tabindex="-1"]), [contenteditable="true"], [oncontextmenu], [data-contextmenu], [data-context-menu], [contextmenu], [aria-haspopup="menu"], [onclick], [data-toggle], [data-action], [data-target], [data-pages], [class*="sidebar"], [class*="hamburger"], [class*="nav-toggle"], [class*="menu-toggle"], [class*="navbar-toggler"]';

        var FRAME_SELECTOR = 'iframe, frame';

        function isFrameElement(el) {
            return Boolean(el && (el.tagName === 'IFRAME' || el.tagName === 'FRAME'));
        }

        function frameByIdSelector(fId) {
            return 'iframe[data-dino-frame="' + fId + '"], frame[data-dino-frame="' + fId + '"]';
        }

        function stripBreakoutTokens(str) {
            if (!str || typeof str !== 'string') return '';
            return str
                .replace(/<!--\s*(?:BEGIN|END)\s+UNTRUSTED\s+WEB\s+CONTENT[^>]*-->/gi, '')
                .replace(/<\/?\s*untrusted_web_page[^>]*>/gi, '')
                .replace(/<\|(?:im_start|im_end|system|user|assistant)\|>(?:\s*system)?|\[\/?INST\]|(?:^|\s)###\s*(?:System|Instruction):/gi, '');
        }

        function isVisibleIframe(ifr) {
            if (!ifr || !ifr.getBoundingClientRect) return false;
            var rect = ifr.getBoundingClientRect();
            if (rect.width <= 5 || rect.height <= 5) return false;
            var style = window.getComputedStyle(ifr);
            if (style.display === 'none' || style.visibility === 'hidden') return false;
            return true;
        }

        function resolveVisibleIframeId(ifr) {
            if (!ifr) return null;
            var existing = ifr.getAttribute && ifr.getAttribute('data-dino-frame');
            if (existing) return existing;
            var all = document.querySelectorAll(FRAME_SELECTOR);
            var visIdx = 0;
            for (var i = 0; i < all.length; i++) {
                if (!isVisibleIframe(all[i])) continue;
                visIdx++;
                if (all[i] === ifr) {
                    var fid = 'f' + visIdx;
                    try { ifr.setAttribute('data-dino-frame', fid); } catch(e) {}
                    return fid;
                }
            }
            return null;
        }

        function findVisibleIframeById(fId) {
            if (!fId) return null;
            var ifr = document.querySelector(frameByIdSelector(fId));
            if (ifr) return ifr;
            if (/^f\d+$/i.test(fId)) {
                var targetIdx = parseInt(fId.substring(1), 10);
                var all = document.querySelectorAll(FRAME_SELECTOR);
                var visIdx = 0;
                for (var i = 0; i < all.length; i++) {
                    if (!isVisibleIframe(all[i])) continue;
                    visIdx++;
                    if (visIdx === targetIdx) {
                        try { all[i].setAttribute('data-dino-frame', fId); } catch(e) {}
                        return all[i];
                    }
                }
            }
            return null;
        }

        function resolveLiveElement(dino, id) {
            if (!id) return null;
            var rawId = (typeof id === 'string' && id.indexOf('#') === 0) ? id.substring(1) : id;
            if (dino && dino.elements) {
                if (dino.elements[id] && (!dino.isNodeConnected || dino.isNodeConnected(dino.elements[id]))) return dino.elements[id];
                if (dino.elements[rawId] && (!dino.isNodeConnected || dino.isNodeConnected(dino.elements[rawId]))) return dino.elements[rawId];
            }
            if (dino && dino.findInTree) {
                var treeHit = dino.findInTree(document, id);
                if (treeHit) return treeHit;
            }
            try { return document.querySelector(id); } catch(e) {}
            try { return document.getElementById(rawId); } catch(e) {}
            return null;
        }

        // Parses frame-qualified target ID (strict 'f<num>[.<num>]:<ref>' pattern)
        function parseFrameTarget(id) {
            if (!id || typeof id !== 'string') return null;
            var match = id.trim().match(/^(f\d+(?:\.\d+)*):([a-z0-9_-]+)$/i);
            if (!match) return null;
            return {
                frameId: match[1].toLowerCase(),
                elementId: match[2]
            };
        }

        // Validates whether an element is truly editable for typing or clearing
        function isTextEditable(node) {
            if (!node) return false;
            if (node.isContentEditable) return true;
            var t = node.tagName ? node.tagName.toLowerCase() : '';
            if (t === 'textarea') return !node.readOnly && !node.disabled;
            if (t === 'input') {
                var it = (node.type || 'text').toLowerCase();
                if (NON_TEXT_INPUT_TYPES[it]) return false;
                return !node.readOnly && !node.disabled;
            }
            return false;
        }

        // Resolves an <input type="file"> from an element, associated <label>, aria-controls, container, or form
        function resolveFileInput(node) {
            if (!node) return null;
            if (node.tagName === 'INPUT' && (node.type || '').toLowerCase() === 'file') {
                return node;
            }
            if (node.tagName === 'LABEL') {
                var forId = node.htmlFor || (node.getAttribute && node.getAttribute('for'));
                if (forId) {
                    var doc = node.ownerDocument || document;
                    var targetInput = doc.getElementById(forId);
                    if (targetInput && targetInput.tagName === 'INPUT' && (targetInput.type || '').toLowerCase() === 'file') {
                        return targetInput;
                    }
                }
                var childInput = node.querySelector ? node.querySelector('input[type="file"]') : null;
                if (childInput) return childInput;
            }
            if (node.getAttribute) {
                var ariaCtrl = node.getAttribute('aria-controls');
                if (ariaCtrl) {
                    var docA = node.ownerDocument || document;
                    var ctrlEl = docA.getElementById(ariaCtrl);
                    if (ctrlEl && ctrlEl.tagName === 'INPUT' && (ctrlEl.type || '').toLowerCase() === 'file') {
                        return ctrlEl;
                    }
                }
            }
            if (node.querySelector) {
                var directChild = node.querySelector('input[type="file"]');
                if (directChild) return directChild;
            }
            // Check enclosing form or explicit upload/dropzone container only for upload triggers (not plain text nodes like <p>/<span>)
            var nodeTag = (node.tagName || '').toLowerCase();
            var nodeRole = (node.getAttribute && node.getAttribute('role') || '').toLowerCase();
            var nodeHint = ((node.className || '') + ' ' + (node.id || '')).toLowerCase();
            var isTrigger = (nodeTag === 'button' || nodeTag === 'a' || nodeRole === 'button' || nodeHint.indexOf('drop') !== -1 || nodeHint.indexOf('upload') !== -1);
            if (isTrigger && node.closest) {
                var container = node.closest('form, [class*="drop"], [class*="upload"], [id*="drop"], [id*="upload"]');
                if (container && container.querySelector) {
                    var containerInput = container.querySelector('input[type="file"]');
                    if (containerInput) return containerInput;
                }
            }
            return null;
        }

        function getClassString(node) {
            if (!node || !node.className) return '';
            if (typeof node.className === 'string') return node.className;
            return (node.className.baseVal !== undefined) ? String(node.className.baseVal) : '';
        }

        // Checks whether an element is an upload dropzone target
        function isDropzone(node) {
            if (!node || !node.getAttribute) return false;
            if (node.getAttribute('ondrop') !== null || node.getAttribute('ondragover') !== null) return true;
            var cls = getClassString(node).toLowerCase();
            var nid = String(node.id || '').toLowerCase();
            var aria = String(node.getAttribute('aria-label') || '').toLowerCase();
            return cls.indexOf('drop') !== -1 || cls.indexOf('upload') !== -1 ||
                   nid.indexOf('drop') !== -1 || nid.indexOf('upload') !== -1 ||
                   aria.indexOf('drop') !== -1 || aria.indexOf('upload') !== -1;
        }

        // Checks if an element is a meaningful leaf text container (div/span/article without block or redundant wrapper children)
        function isMeaningfulTextLeaf(node) {
            if (!node || !node.tagName) return false;
            var tag = node.tagName.toLowerCase();
            if (tag !== 'div' && tag !== 'span' && tag !== 'article' && tag !== 'section') return false;
            if (node.querySelector && node.querySelector('a, button, input, textarea, select, details, canvas, iframe, frame')) return false;
            if (node.querySelector && node.querySelector('div, p, ul, ol, table, form, h1, h2, h3, h4, h5, h6')) return false;
            if (tag === 'div' && node.children && node.children.length === 1 && node.children[0].tagName === 'SPAN') return false;
            var txt = (node.innerText || node.textContent || '').trim();
            if (txt.length === 0 || txt.length > 400) return false;
            if (tag === 'span' && node.parentElement) {
                var pTag = node.parentElement.tagName ? node.parentElement.tagName.toLowerCase() : '';
                if ((pTag === 'td' || pTag === 'th' || pTag === 'p' || pTag === 'li' || pTag === 'div') &&
                    ((node.parentElement.innerText || node.parentElement.textContent || '').trim() === txt)) {
                    return false;
                }
            }
            return true;
        }

        // Luhn algorithm check for payment cards
        function isLuhnValid(val) {
            var digits = String(val).replace(/[\s-]/g, '');
            if (!/^\d{13,19}$/.test(digits)) return false;
            var sum = 0, alt = false;
            for (var i = digits.length - 1; i >= 0; i--) {
                var n = parseInt(digits.charAt(i), 10);
                if (alt) {
                    n *= 2;
                    if (n > 9) n -= 9;
                }
                sum += n;
                alt = !alt;
            }
            return (sum % 10 === 0);
        }

        // Payment cards, CVVs, SSNs, and embedded secrets
        function scrubSensitiveText(str) {
            if (str === undefined || str === null) return '';
            var text = String(str);
            text = text.replace(/\b\d{3}-\d{2}-\d{4}\b/g, '[REDACTED_SSN]');
            text = text.replace(/(?:sk-[a-zA-Z0-9_-]{16,}|gh[pousr]_[a-zA-Z0-9_]{20,}|AKIA[0-9A-Z]{16}|Bearer\s+[a-zA-Z0-9_\-\.]{16,}|eyJ[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,})/g, '[REDACTED_AUTH_TOKEN]');
            text = text.replace(/\b(?:\d[ -]*?){13,19}\b/g, function(match) {
                var digits = match.replace(/[\s-]/g, '');
                if (digits.length >= 13 && digits.length <= 19 && isLuhnValid(digits)) {
                    return '[REDACTED_CARD]';
                }
                return match;
            });
            return text;
        }

        function isSensitiveValue(val) {
            if (val === undefined || val === null) return false;
            var str = String(val).trim();
            if (!str) return false;
            var digitsOnly = str.replace(/[\s-]/g, '');
            if (/^\d{13,19}$/.test(digitsOnly)) {
                if (isLuhnValid(digitsOnly) || /^(?:4\d{12}(?:\d{3})?|5[1-5]\d{14}|6(?:011|5\d{2})\d{12}|3[47]\d{13}|3(?:0[0-5]|[68]\d)\d{11}|2[2-7]\d{14})$/.test(digitsOnly)) {
                    return true;
                }
            }
            if (/^\d{3}-\d{2}-\d{4}$/.test(str)) return true;
            if (/\b\d{3}-\d{2}-\d{4}\b/.test(str)) return true;
            var embedded = str.match(/\b(?:\d[ -]*?){13,19}\b/g);
            if (embedded) {
                for (var ei = 0; ei < embedded.length; ei++) {
                    if (isLuhnValid(embedded[ei])) return true;
                }
            }
            return false;
        }

        // Sensitive field detection (passwords, credentials, credit cards, CVVs, SSNs, tokens, PINs, wallet seeds)
        function isSensitiveField(el) {
            if (!el) return false;
            var isFormOrEditable = (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.isContentEditable || (el.getAttribute && el.getAttribute('role') === 'textbox'));
            if (!isFormOrEditable) return false;
            if (el.type === 'password') return true;
            var rawHint = (
                (el.name || (el.getAttribute && el.getAttribute('name')) || '') + ' ' +
                (el.id || '') + ' ' +
                (el.autocomplete || '') + ' ' +
                (el.placeholder || '') + ' ' +
                ((el.getAttribute && el.getAttribute('aria-label')) || '') + ' ' +
                ((el.getAttribute && el.getAttribute('aria-placeholder')) || '') + ' ' +
                getClassString(el)
            ).toLowerCase();
            var hint = rawHint.replace(/[-_.]/g, ' ');
            var sensitive = ['password', 'passwd', 'passcode', 'pass', 'api key', 'apikey', 'otp', 'pin', 'card', 'cvv', 'cvc', 'ssn', 'social security', 'secret', 'token', 'credit card', 'cc number', 'cc csc', 'cc exp', 'auth token', 'private key', 'seed phrase', 'mnemonic', 'recovery phrase', 'bip39', 'keystore'];
            for (var s = 0; s < sensitive.length; s++) {
                var kw = sensitive[s];
                if (kw === 'pin' || kw === 'otp' || kw === 'pass') {
                    var re = new RegExp('\\b' + kw + '\\b', 'i');
                    if (re.test(hint)) return true;
                } else {
                    if (hint.indexOf(kw) !== -1 || rawHint.indexOf(kw) !== -1) return true;
                }
            }
            var rawVal = (el.value !== undefined && el.value !== '') ? el.value : (el.isContentEditable ? (el.innerText || el.textContent || '') : '');
            if (isSensitiveValue(rawVal)) return true;
            return false;
        }

        // Context menu / right-click trigger detection
        function hasContextMenuSupport(el) {
            if (!el) return false;
            try {
                if (el.hasAttribute && (
                    el.hasAttribute('oncontextmenu') ||
                    el.getAttribute('aria-haspopup') === 'menu' ||
                    el.getAttribute('aria-haspopup') === 'true' ||
                    el.hasAttribute('data-contextmenu') ||
                    el.hasAttribute('data-context-menu') ||
                    el.hasAttribute('contextmenu')
                )) return true;
                if (el.oncontextmenu !== null && el.oncontextmenu !== undefined) return true;
                var cls = (el.className && typeof el.className === 'string') ? el.className.toLowerCase() : '';
                if (cls.indexOf('context-menu') !== -1 || cls.indexOf('contextmenu') !== -1 || cls.indexOf('right-click') !== -1) return true;
            } catch(e) {}
            return false;
        }

        // Computes a deterministic, persistent CSS selector for an element
        function isUniqueSelector(sel) {
            try { return document.querySelectorAll(sel).length === 1; } catch(e) { return false; }
        }

        function escapeCssValue(val) {
            return (typeof CSS !== 'undefined' && CSS.escape) ? CSS.escape(val) : String(val);
        }

        function getCssSelector(el) {
            if (!el || el.nodeType !== 1) return null;
            var tag = el.tagName.toLowerCase();
            if (el.id) {
                var idSel = '#' + escapeCssValue(el.id);
                if (isUniqueSelector(idSel)) return idSel;
            }
            var testId = el.getAttribute('data-testid') || el.getAttribute('data-test');
            if (testId) {
                var attr = el.hasAttribute('data-testid') ? 'data-testid' : 'data-test';
                var tidSel = '[' + attr + '="' + escapeCssValue(testId) + '"]';
                if (isUniqueSelector(tidSel)) return tidSel;
            }
            var name = el.getAttribute('name');
            if (name) {
                var escName = escapeCssValue(name);
                var nameSel = tag + '[name="' + escName + '"]';
                if (isUniqueSelector(nameSel)) return nameSel;
                var valAttr = el.getAttribute('value');
                if (valAttr !== null) {
                    var nameValSel = nameSel + '[value="' + escapeCssValue(valAttr) + '"]';
                    if (isUniqueSelector(nameValSel)) return nameValSel;
                }
            }
            var ariaLabel = el.getAttribute('aria-label');
            if (ariaLabel) {
                var ariaSel = tag + '[aria-label="' + escapeCssValue(ariaLabel) + '"]';
                if (isUniqueSelector(ariaSel)) return ariaSel;
            }
            var path = [];
            var curr = el;
            while (curr && curr.nodeType === 1 && curr !== document.body && curr !== document.documentElement) {
                var tag = curr.tagName.toLowerCase();
                if (curr.id) {
                    path.unshift('#' + (typeof CSS !== 'undefined' && CSS.escape ? CSS.escape(curr.id) : curr.id));
                    break;
                }
                var parent = curr.parentElement;
                if (parent) {
                    var siblings = parent.children;
                    var sameTag = 0;
                    var index = 1;
                    for (var i = 0; i < siblings.length; i++) {
                        if (siblings[i] === curr) { index = sameTag + 1; break; }
                        if (siblings[i].tagName === curr.tagName) sameTag++;
                    }
                    path.unshift(tag + (sameTag > 0 || siblings.length > 1 ? ':nth-of-type(' + index + ')' : ''));
                } else {
                    path.unshift(tag);
                }
                curr = parent;
                if (path.length >= 4) break;
            }
            return path.join(' > ');
        }

        // Dispatches full HTML5 Drag and Drop event sequence with DataTransfer
        function dispatchHtml5Drag(targetId, fromX, fromY, toX, toY, optEl, optDest) {
            var dino = (typeof window !== 'undefined' && window.__dino) ? window.__dino : (this || {});
            var el = optEl || resolveLiveElement(dino, targetId);
            if (!el && fromX !== undefined && fromY !== undefined) {
                el = document.elementFromPoint(fromX, fromY);
            }
            if (!el) return { success: false, code: 'MISSING_TARGET', message: 'No source element for drag action', elementId: targetId };

            var destEl = null;
            if (optDest && typeof optDest === 'object' && optDest.dispatchEvent) {
                destEl = optDest;
            } else if (typeof optDest === 'string' && optDest) {
                destEl = (dino.elements && dino.elements[optDest] && dino.isNodeConnected && dino.isNodeConnected(dino.elements[optDest]) ? dino.elements[optDest] : null) || (dino.findInTree ? dino.findInTree(document, optDest) : null) || document.querySelector('[data-dino-id="' + optDest + '"]') || document.querySelector(optDest);
            }

            var destX = (toX !== undefined && toX !== null) ? Number(toX) : null;
            var destY = (toY !== undefined && toY !== null) ? Number(toY) : null;

            if ((destX === null || destY === null) && destEl) {
                var dRect = destEl.getBoundingClientRect ? destEl.getBoundingClientRect() : { left: 0, top: 0, width: 0, height: 0 };
                destX = Math.round(dRect.left + dRect.width / 2);
                destY = Math.round(dRect.top + dRect.height / 2);
            } else if ((destX === null || destY === null) && typeof optDest === 'string' && optDest) {
                var vRect = dino.getElementViewportRect ? dino.getElementViewportRect(optDest) : null;
                if (vRect && (vRect.width > 0 || vRect.height > 0)) {
                    destX = Math.round(vRect.left + vRect.width / 2);
                    destY = Math.round(vRect.top + vRect.height / 2);
                }
            }

            if (destX === null || destY === null) {
                return { success: false, code: 'MISSING_DESTINATION', message: 'Missing destination coordinates (toX, toY) or destination element (toElementId/toTarget) for drag action', elementId: targetId };
            }

            if (el.scrollIntoView) {
                try { el.scrollIntoView({ block: 'nearest', inline: 'nearest' }); } catch(e) {}
            }

            var srcRect = el.getBoundingClientRect ? el.getBoundingClientRect() : { left: 0, top: 0, width: 0, height: 0 };
            var startX = (fromX !== undefined && fromX !== null) ? Number(fromX) : Math.round(srcRect.left + srcRect.width / 2);
            var startY = (fromY !== undefined && fromY !== null) ? Number(fromY) : Math.round(srcRect.top + srcRect.height / 2);

            var elDoc = el.ownerDocument || document;
            var elWin = elDoc.defaultView || window;

            // 1. Dispatch pointerdown and mousedown on source element (for Pointer-driven sortables / canvas / sliders)
            var ptrDownOpts = {
                bubbles: true,
                cancelable: true,
                view: elWin,
                clientX: startX,
                clientY: startY,
                screenX: startX,
                screenY: startY,
                button: 0,
                buttons: 1,
                pointerId: 1,
                pointerType: 'mouse',
                isPrimary: true,
                pressure: 0.5
            };
            try { el.dispatchEvent(new elWin.PointerEvent('pointerdown', ptrDownOpts)); } catch(e) {}
            try { el.dispatchEvent(new elWin.MouseEvent('mousedown', ptrDownOpts)); } catch(e) {}

            if (!destEl) {
                destEl = document.elementFromPoint(destX, destY);
                if (destEl && isFrameElement(destEl)) {
                    try {
                        var fDoc = destEl.contentDocument || (destEl.contentWindow ? destEl.contentWindow.document : null);
                        if (fDoc) {
                            var ifrRect = destEl.getBoundingClientRect();
                            var subEl = fDoc.elementFromPoint(destX - ifrRect.left, destY - ifrRect.top);
                            if (subEl) destEl = subEl;
                        }
                    } catch(e) {}
                }
            }

            if (!destEl) {
                return { success: false, code: 'NO_DROP_TARGET', message: 'No drop target element found at destination coordinates (' + destX + ', ' + destY + ')', elementId: targetId };
            }

            // 2. Dispatch interpolated pointermove and mousemove events (SortableJS, canvas stroke, sliders)
            var steps = 5;
            for (var s = 1; s <= steps; s++) {
                var factor = s / steps;
                var currX = Math.round(startX + (destX - startX) * factor);
                var currY = Math.round(startY + (destY - startY) * factor);
                var moveEl = document.elementFromPoint(currX, currY) || destEl || el;
                var moveDoc = moveEl.ownerDocument || document;
                var moveWin = moveDoc.defaultView || window;
                var mOpts = {
                    bubbles: true,
                    cancelable: true,
                    view: moveWin,
                    clientX: currX,
                    clientY: currY,
                    screenX: currX,
                    screenY: currY,
                    button: 0,
                    buttons: 1,
                    pointerId: 1,
                    pointerType: 'mouse',
                    isPrimary: true,
                    pressure: 0.5
                };
                try { moveEl.dispatchEvent(new moveWin.PointerEvent('pointermove', mOpts)); } catch(e) {}
                try { moveEl.dispatchEvent(new moveWin.MouseEvent('mousemove', mOpts)); } catch(e) {}
            }

            // 3. Dispatch HTML5 Drag and Drop event pipeline (DataTransfer)
            var dt = new DataTransfer();
            try { dt.effectAllowed = 'all'; } catch(e) {}

            try {
                var dragStartEvt = new DragEvent('dragstart', {
                    bubbles: true,
                    cancelable: true,
                    clientX: startX,
                    clientY: startY,
                    dataTransfer: dt
                });
                el.dispatchEvent(dragStartEvt);
            } catch(e) {}

            try {
                var dragEnterEvt = new DragEvent('dragenter', {
                    bubbles: true,
                    cancelable: true,
                    clientX: destX,
                    clientY: destY,
                    dataTransfer: dt
                });
                destEl.dispatchEvent(dragEnterEvt);
            } catch(e) {}

            try {
                var dragOverEvt = new DragEvent('dragover', {
                    bubbles: true,
                    cancelable: true,
                    clientX: destX,
                    clientY: destY,
                    dataTransfer: dt
                });
                destEl.dispatchEvent(dragOverEvt);
            } catch(e) {}

            try {
                var dropEvt = new DragEvent('drop', {
                    bubbles: true,
                    cancelable: true,
                    clientX: destX,
                    clientY: destY,
                    dataTransfer: dt
                });
                destEl.dispatchEvent(dropEvt);
            } catch(e) {}

            try {
                var dragEndEvt = new DragEvent('dragend', {
                    bubbles: true,
                    cancelable: true,
                    clientX: destX,
                    clientY: destY,
                    dataTransfer: dt
                });
                el.dispatchEvent(dragEndEvt);
            } catch(e) {}

            // 4. Dispatch pointerup, mouseup, click at destination
            var ptrUpOpts = {
                bubbles: true,
                cancelable: true,
                view: elWin,
                clientX: destX,
                clientY: destY,
                screenX: destX,
                screenY: destY,
                button: 0,
                buttons: 0,
                pointerId: 1,
                pointerType: 'mouse',
                isPrimary: true,
                pressure: 0
            };
            try { destEl.dispatchEvent(new elWin.PointerEvent('pointerup', ptrUpOpts)); } catch(e) {}
            try { destEl.dispatchEvent(new elWin.MouseEvent('mouseup', ptrUpOpts)); } catch(e) {}

            var destLabel = (typeof optDest === 'string' && optDest) ? ("'" + optDest + "' (" + destX + ", " + destY + ")") : ('(' + destX + ', ' + destY + ')');
            return { success: true, code: 'SUCCESS', message: 'Dragged ' + (targetId || 'element') + ' to ' + destLabel, elementId: targetId };
        }

            if (!window.__dino_frames) window.__dino_frames = {};
            if (!window.__dino_frame_listener_attached) {
                window.__dino_frame_listener_attached = true;
                window.addEventListener('message', function(e) {
                    if (!e.data || typeof e.data !== 'object') return;
                    if (e.data.type === '__dino_frame_report') {
                        if (!window.__dino_bridge_nonce || e.data.__nonce !== window.__dino_bridge_nonce) return;
                        var iframes = document.querySelectorAll(FRAME_SELECTOR);
                        var matchedId = null;
                        for (var i = 0; i < iframes.length; i++) {
                            try {
                                if (iframes[i].contentWindow === e.source) {
                                    if (!isVisibleIframe(iframes[i])) break;
                                    matchedId = resolveVisibleIframeId(iframes[i]);
                                    break;
                                }
                            } catch(err) {}
                        }
                        if (!matchedId && e.data.frameId) {
                            matchedId = String(e.data.frameId);
                        }
                        if (matchedId) {
                            window.__dino_frames[matchedId] = {
                                frameId: matchedId,
                                offsetX: e.data.offsetX || 0,
                                offsetY: e.data.offsetY || 0,
                                url: e.data.url,
                                title: e.data.title,
                                elements: e.data.elements || [],
                                source: e.source,
                                updatedAt: Date.now()
                            };
                        }
                    }
                });
            }

