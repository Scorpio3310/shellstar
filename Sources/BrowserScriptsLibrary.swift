import Foundation

extension PageScripts {
    /// The page library's source. It runs in `world` in every frame, where the page's own scripts cannot see it
    /// or change the built-in objects it uses. Every call goes through `__shellstar.call`, which takes one JSON request
    /// and gives one JSON answer, so that a failure comes back as words rather than as an exception.
    /// The object is also there for Safari's Web Inspector, in the "Shellstar Agent" world: `__shellstar.snapshot({})`.
    static let source = #"""
    (() => {
      'use strict';
      if (globalThis.__shellstar) return;

      const NAME = 80, VALUE = 100, LINE = 100, CONTEXT = 150, CONTEXT_CHARS = 8000, WHOLE = 6000;
      const WIDGETS = new Set(['button', 'checkbox', 'combobox', 'link', 'menuitem', 'menuitemcheckbox', 'menuitemradio',
        'option', 'radio', 'scrollbar', 'searchbox', 'slider', 'spinbutton', 'switch', 'tab', 'textbox', 'treeitem']);
      // Listed themselves, and what they hold is listed too.
      const CONTAINERS = new Set(['dialog', 'alertdialog', 'listbox']);
      // Roles whose name is what they contain.
      const FROM_CONTENT = new Set(['button', 'cell', 'checkbox', 'columnheader', 'gridcell', 'heading', 'link', 'listitem',
        'menuitem', 'menuitemcheckbox', 'menuitemradio', 'option', 'paragraph', 'radio', 'row', 'rowheader', 'switch',
        'tab', 'text', 'tooltip', 'treeitem']);
      const TEXT_ROLES = new Set(['paragraph', 'listitem', 'cell', 'columnheader', 'heading', 'status', 'alert', 'row']);
      const SKIP = new Set(['script', 'style', 'noscript', 'template', 'head', 'title', 'meta', 'link', 'base',
        'datalist', 'option', 'optgroup']);
      // Their children are a value or fallback content, not what the page shows.
      const SEALED = new Set(['select', 'textarea', 'iframe', 'frame', 'object', 'embed', 'canvas', 'video', 'audio']);
      const TYPED = new Set(['text', 'search', 'email', 'url', 'tel', 'password', 'number']);
      const BUTTONS = new Set(['button', 'submit', 'reset', 'image']);
      const NOTED = new Set(['date', 'time', 'datetime-local', 'month', 'week', 'color', 'file']);
      const FORMATS = { date: 'YYYY-MM-DD', time: 'HH:MM', 'datetime-local': 'YYYY-MM-DDTHH:MM', month: 'YYYY-MM',
        week: 'YYYY-Www', color: '#rrggbb', number: 'a number', range: 'a number' };
      const SECRET = /(^|\s)(current-password|new-password|one-time-code|cc-number|cc-csc)(\s|$)/i;
      const CONTROLS = 'a[href],button,input:not([type=hidden]),select,textarea,summary,' +
        '[contenteditable]:not([contenteditable=false]),[role=button],[role=link],[role=checkbox],[role=radio],' +
        '[role=switch],[role=tab],[role=menuitem],[role=option],[role=textbox],[role=searchbox],[role=combobox],' +
        '[role=slider],[role=spinbutton]';
      const TEXTISH = ['textbox', 'searchbox', 'combobox', 'spinbutton'];
      // Words a model may use for a role.
      const SYNONYMS = {
        input: TEXTISH, field: TEXTISH, textfield: TEXTISH, textinput: TEXTISH, edit: TEXTISH, entry: TEXTISH,
        textarea: ['textbox'], text: ['textbox', 'text', 'paragraph'], search: ['searchbox', 'textbox', 'combobox'],
        dropdown: ['combobox', 'listbox'], select: ['combobox', 'listbox'], picker: ['combobox', 'listbox'],
        toggle: ['switch', 'checkbox', 'button'], checkbox: ['checkbox', 'switch'], image: ['img'], picture: ['img'],
        anchor: ['link'], hyperlink: ['link'], title: ['heading'], header: ['heading'], frame: ['iframe'],
        menu: ['menuitem', 'menuitemcheckbox', 'menuitemradio'], modal: ['dialog', 'alertdialog'],
        dialog: ['dialog', 'alertdialog'], radiobutton: ['radio'], option: ['option'], number: ['spinbutton']
      };

      // `start`: the tab's last ref when this page gave its first. The page goes on counting from there.
      let counter = 0, start = 0, refs = new WeakMap(), elements = new Map(), active = null;

      // What a list of the whole page had no room for: controls and rows, and lines of text. When one shows later, because
      // something before it went, it is not new.
      const past = new WeakSet(), unsaid = new Set();
      // The rows of long tables that the model has been told of, in that order: listed, looked for, or acted in.
      let told = [];
      const known = new WeakSet();
      const tell = row => { if (!known.has(row)) { known.add(row); told.push(new WeakRef(row)); } };

      // A page restored from the back-forward cache starts its refs again, as a new page does, so that a ref
      // from the page shown in between cannot name one of its elements.
      addEventListener('pageshow', event => {
        if (event.persisted) { counter = 0; start = 0; refs = new WeakMap(); elements = new Map(); told = []; }
      });

      const fail = (kind, message) => { const error = new Error(message); error.shellstar = kind; return error; };
      // Icon-font glyphs, zero-width and direction-changing characters and control characters mean nothing to a model.
      const clean = s => String(s)
        .replace(/[\u0000-\u0008\u000e-\u001f\u007f-\u009f\u200b\u202a-\u202e\u2066-\u2069\ufeff\ue000-\uf8ff]/g, '')
        .replace(/\s+/g, ' ').trim();
      const fold = s => clean(s).toLowerCase();
      const cut = (s, n) => {
        if (s.length <= n) return s;
        const points = Array.from(s);
        return points.length <= n ? s : points.slice(0, n - 1).join('').trimEnd() + '…';
      };
      const attr = (el, name) => { const v = el.getAttribute && el.getAttribute(name); return v ? clean(v) : ''; };
      // The parent in the composed tree: through shadow roots, not out of a frame.
      const up = n => n.parentElement || (n.parentNode && n.parentNode.host) || null;
      const viewOf = el => el.ownerDocument && el.ownerDocument.defaultView;
      const styleOf = el => { const v = viewOf(el); return v ? v.getComputedStyle(el) : null; };
      const isBlock = s => s.display !== 'contents' && s.display !== 'table-cell' && s.display !== 'none' &&
        !s.display.startsWith('inline');
      // Boxes side by side on a line, such as a button and a badge or the cells of a table, read as separate words.
      const isCell = s => s.display === 'table-cell', isBox = s => s.display.startsWith('inline-') || isCell(s);
      // A box that shows none of what it holds: a collapsed panel, text kept for screen readers only.
      function shut(el, s) {
        if (s.display === 'contents') return false;
        const x = s.overflowX === 'hidden' || s.overflowX === 'clip', y = s.overflowY === 'hidden' || s.overflowY === 'clip';
        if (!x && !y) return false;
        const r = el.getBoundingClientRect();
        return (x && r.width <= 1) || (y && r.height <= 1);
      }
      const round = v => Math.round(v * 10) / 10;
      // A line of page text that would read as one of the snapshot's own lines.
      const guard = s => /^(- |#{1,6} |…|Page:)/.test(s) ? '\\' + s : s;

      function frameDoc(frame) {
        try { const doc = frame.contentDocument; return doc && doc.documentElement ? doc : null; } catch (e) { return null; }
      }
      function hostFrame(doc) {
        try { const view = doc.defaultView; return view ? view.frameElement : null; } catch (e) { return null; }
      }
      // Where a frame's viewport starts in its parent's viewport.
      function frameInset(frame) {
        const r = frame.getBoundingClientRect(), s = styleOf(frame);
        return [r.left + frame.clientLeft + (parseFloat(s && s.paddingLeft) || 0),
                r.top + frame.clientTop + (parseFloat(s && s.paddingTop) || 0)];
      }
      function offsetOf(el) {
        let dx = 0, dy = 0;
        for (let doc = el.ownerDocument; doc && doc !== document;) {
          const frame = hostFrame(doc);
          if (!frame) break;
          const [x, y] = frameInset(frame);
          dx += x; dy += y; doc = frame.ownerDocument;
        }
        return [dx, dy];
      }
      // Still on the page: connected, and in a frame that still shows the document it was found in.
      function live(el) {
        if (!el.isConnected) return false;
        for (let doc = el.ownerDocument; doc !== document;) {
          const frame = hostFrame(doc);
          if (!frame || !frame.isConnected || frameDoc(frame) !== doc) return false;
          doc = frame.ownerDocument;
        }
        return true;
      }
      // The children as they are drawn: a shadow root instead of the light children, a slot's assigned nodes.
      function kids(n) {
        if (n.nodeType === 1) {
          if (n.shadowRoot) return n.shadowRoot.childNodes;
          const tag = n.localName;
          if (tag === 'slot') { const assigned = n.assignedNodes(); return assigned.length ? assigned : n.childNodes; }
          if (tag === 'details' && !n.open) {
            const summary = Array.prototype.find.call(n.children, c => c.localName === 'summary');
            return summary ? [summary] : [];
          }
          if (SEALED.has(tag)) return [];
        }
        return n.childNodes;
      }

      function refFor(el) {
        let ref = refs.get(el);
        if (!ref) {
          ref = 'e' + (++counter);
          refs.set(el, ref);
          elements.set(ref, new WeakRef(el));
          // A page that lives long and changes much, such as a chat, leaves refs to elements long gone.
          if (counter % 2000 === 0) for (const [key, held] of elements) if (!held.deref()) elements.delete(key);
        }
        return ref;
      }
      function resolve(given) {
        const ref = String(given == null ? '' : given).trim().replace(/^[@[]+|]+$/g, '').toLowerCase();
        if (!/^e\d+$/.test(ref)) throw fail('noElement', `"${given}" is not a ref: refs look like e12, from a snapshot or find.`);
        // A ref this page never gave: made up, or given by a page the tab showed before this one.
        const number = +ref.slice(1);
        if (number > counter || number < 1) throw fail('noElement', `This page has no ${ref}: take a snapshot to get refs.`);
        if (number <= start) throw fail('staleRef', ref);
        const holder = elements.get(ref), el = holder && holder.deref();
        if (!el || !live(el)) throw fail('staleRef', ref);
        return el;
      }

      function boxOf(el, depth) {
        const r = el.getBoundingClientRect();
        if (r.width > 1 && r.height > 1) return r;
        // An inline wrapper around blocks, or `display: contents`, has its box in its children.
        if ((depth || 0) < 3) for (const child of el.children) { const b = boxOf(child, (depth || 0) + 1); if (b) return b; }
        return null;
      }
      function shows(el, style) {
        style = style || styleOf(el);
        if (!style || style.visibility !== 'visible') return false;
        if (style.display !== 'contents' && el.checkVisibility && !el.checkVisibility()) return false;
        const r = boxOf(el), view = viewOf(el);
        // Placed above or left of the page, where no scrolling reaches: hidden the old way.
        return !!r && !!view && reached(el, r.right + view.scrollX, r.bottom + view.scrollY);
      }
      // Whether scrolling back brings it into view: the page's scroll is counted already, and here that of the boxes around
      // it. What a list or a page's main part has scrolled past stands above the page's top, and is there all the same.
      function reached(el, right, bottom) {
        if (right > 0 && bottom > 0) return true;
        const doc = el.ownerDocument, page = doc.scrollingElement || doc.documentElement;
        for (let n = el, above; (above = up(n)) && above !== page; n = above) {
          // One that keeps its place on the screen does not move with what is around it.
          if (styleOf(n).position === 'fixed') return false;
          right += Math.max(0, above.scrollLeft); bottom += Math.max(0, above.scrollTop);
          if (right > 0 && bottom > 0) return true;
        }
        return false;
      }
      function visibleControl(el) {
        const s = styleOf(el);
        return !!s && s.display !== 'none' && s.visibility === 'visible' && !!boxOf(el) &&
          (!el.checkVisibility || el.checkVisibility());
      }
      function blocked(el, aria) {
        for (let n = el; n;) {
          if (n.hasAttribute('inert') || (aria && n.getAttribute('aria-hidden') === 'true')) return true;
          n = up(n) || (n.ownerDocument !== document ? hostFrame(n.ownerDocument) : null);
        }
        return false;
      }
      function within(n, el) { for (; n; n = up(n)) if (n === el) return true; return false; }
      function topModal() {
        try { const all = document.querySelectorAll(':modal'); return all.length ? all[all.length - 1] : null; } catch (e) { return null; }
      }
      function deepActive() {
        let a = document.activeElement;
        for (let i = 0; a && i < 20; i++) {
          if (a.shadowRoot && a.shadowRoot.activeElement) { a = a.shadowRoot.activeElement; continue; }
          if (a.localName === 'iframe' || a.localName === 'frame') {
            const doc = frameDoc(a);
            if (doc && doc.activeElement && doc.activeElement !== doc.body) { a = doc.activeElement; continue; }
          }
          break;
        }
        return a;
      }
      // What would get a click at a point of the top viewport: into shadow roots and readable frames.
      function deepHit(x, y) {
        let hit = document.elementFromPoint(x, y), ox = 0, oy = 0;
        for (let i = 0; hit && i < 30; i++) {
          if (hit.shadowRoot) {
            const inner = hit.shadowRoot.elementFromPoint(x - ox, y - oy);
            if (inner && inner !== hit) { hit = inner; continue; }
          }
          if (hit.localName === 'iframe' || hit.localName === 'frame') {
            const doc = frameDoc(hit);
            if (doc) {
              const [ix, iy] = frameInset(hit);
              const inner = doc.elementFromPoint(x - ox - ix, y - oy - iy);
              if (inner) { ox += ix; oy += iy; hit = inner; continue; }
            }
          }
          break;
        }
        return hit;
      }

      function roleAttr(el) {
        const r = (el.getAttribute('role') || '').trim().toLowerCase();
        return r ? r.split(/\s+/)[0] : '';
      }
      function heading(el) {
        const tag = el.localName;
        if (/^h[1-6]$/.test(tag)) return +tag[1];
        if (roleAttr(el) === 'heading') return parseInt(el.getAttribute('aria-level'), 10) || 2;
        return 0;
      }
      function implicit(el) {
        switch (el.localName) {
          case 'a': case 'area': return el.hasAttribute('href') ? 'link' : 'generic';
          case 'button': case 'summary': return 'button';
          case 'input': {
            const type = el.type;
            if (BUTTONS.has(type) || type === 'file') return 'button';
            if (type === 'checkbox') return el.hasAttribute('switch') ? 'switch' : 'checkbox';
            if (type === 'radio') return 'radio';
            if (type === 'range') return 'slider';
            if (type === 'number') return 'spinbutton';
            if (el.hasAttribute('list')) return 'combobox';
            return type === 'search' ? 'searchbox' : 'textbox';
          }
          case 'select': return el.multiple || el.size > 1 ? 'listbox' : 'combobox';
          case 'textarea': return 'textbox';
          case 'img': return el.getAttribute('alt') === '' ? 'presentation' : 'img';
          case 'dialog': return 'dialog';
          case 'iframe': case 'frame': return 'iframe';
          case 'p': return 'paragraph';
          case 'li': return 'listitem';
          case 'td': return 'cell';
          case 'th': return 'columnheader';
          case 'tr': return 'row';
          case 'nav': return 'navigation';
          case 'main': return 'main';
          case 'form': return 'form';
          case 'progress': return 'progressbar';
          case 'meter': return 'meter';
          case 'output': return 'status';
        }
        if (heading(el)) return 'heading';
        if (el.isContentEditable) return 'textbox';
        return 'generic';
      }
      function roleOf(el) {
        const r = roleAttr(el);
        return r && r !== 'none' && r !== 'presentation' ? r : implicit(el);
      }
      function landmark(el) {
        if (heading(el)) return true;
        const r = roleAttr(el);
        if (r && r !== 'none' && r !== 'presentation' && r !== 'generic') return true;
        return el.localName === 'img' && !!attr(el, 'alt');
      }

      // The text an element shows, for names: aria-label and alt of what it holds, the text of shadow roots and
      // slots, no form values.
      function textFor(root, skip, hidden) {
        let out = '', budget = 3000;
        const visit = (n, top) => {
          if (out.length > 400 || --budget < 0) return;
          const type = n.nodeType;
          if (type === 3) { out += n.data; return; }
          if (type === 11) { for (const c of n.childNodes) visit(c, false); return; }
          if (type !== 1 || n === skip) return;
          const tag = n.localName;
          if (!top && SKIP.has(tag)) return;
          if (tag === 'select' || tag === 'textarea') return;
          const style = styleOf(n);
          if (!style) return;
          if (!hidden && (style.display === 'none' || style.visibility !== 'visible' ||
              (!top && n.getAttribute('aria-hidden') === 'true'))) return;
          if (!top) {
            const label = attr(n, 'aria-label');
            if (label) { out += ' ' + label + ' '; return; }
            if (tag === 'img' || tag === 'area') { out += ' ' + attr(n, 'alt') + ' '; return; }
            if (tag === 'input') { if (BUTTONS.has(n.type)) out += ' ' + clean(n.value || '') + ' '; return; }
          }
          if (tag === 'svg') { const t = n.querySelector('title'); if (t) out += ' ' + t.textContent + ' '; return; }
          if (tag === 'br') { out += ' '; return; }
          if (tag === 'iframe' || tag === 'frame') return;
          const apart = isBlock(style) || isBox(style);
          if (apart) out += ' ';
          for (const c of kids(n)) visit(c, false);
          if (apart) out += ' ';
        };
        visit(root, true);
        return clean(out);
      }
      function labelledBy(el) {
        const ids = (el.getAttribute('aria-labelledby') || '').trim();
        if (!ids) return '';
        const root = el.getRootNode();
        const parts = ids.split(/\s+/).map(id => {
          const t = root.getElementById ? root.getElementById(id) : el.ownerDocument.getElementById(id);
          if (!t) return '';
          return (t === el ? textFor(el, null, true) : textFor(t, el, true)) || clean(t.textContent || '');
        });
        return clean(parts.join(' '));
      }
      function labelText(el) {
        const labels = el.labels;
        return labels && labels.length ? clean(Array.from(labels).map(l => textFor(l, el)).join(' ')) : '';
      }
      // The text just after a checkbox that has no label: `<input type=checkbox> Remember me`.
      function nextText(el) {
        for (let n = el.nextSibling, i = 0; n && i < 3; n = n.nextSibling, i++) {
          if (n.nodeType === 3) { const s = clean(n.data); if (s) return s.length <= 40 ? s : ''; continue; }
          if (n.nodeType === 1) {
            if (n.matches(CONTROLS)) return '';
            const s = textFor(n);
            return s.length <= 40 ? s : '';
          }
        }
        return '';
      }
      function shortHref(el) {
        try {
          const u = new URL(el.getAttribute('href'), el.baseURI);
          if (!/^(https?|file):$/.test(u.protocol)) return '';
          return u.origin === location.origin ? u.pathname + u.search + u.hash : u.host + u.pathname;
        } catch (e) { return ''; }
      }
      const wordy = id => /^[A-Za-z][A-Za-z_-]{2,40}$/.test(id || '') ? id : '';
      // The accessible name, and whether it came from the element's content.
      function nameOf(el, role) {
        let n = labelledBy(el) || attr(el, 'aria-label');
        if (n) return [n, false];
        const tag = el.localName, type = tag === 'input' ? el.type : '';
        const field = tag === 'input' || tag === 'select' || tag === 'textarea' || el.isContentEditable;
        if (type === 'image') return [attr(el, 'alt') || attr(el, 'value') || attr(el, 'title') || 'Submit', false];
        if (BUTTONS.has(type)) {
          return [clean(el.value || '') || attr(el, 'title') || (type === 'submit' ? 'Submit' : type === 'reset' ? 'Reset' : ''), false];
        }
        if ((n = labelText(el))) return [n, false];
        if ((tag === 'img' || tag === 'area') && (n = attr(el, 'alt'))) return [n, false];
        if (tag === 'iframe' || tag === 'frame') return [attr(el, 'title') || el.src || '', false];
        if (FROM_CONTENT.has(role) && !field && (n = textFor(el))) return [n, true];
        if ((n = attr(el, 'title'))) return [n, false];
        if ((n = attr(el, 'placeholder') || attr(el, 'aria-placeholder'))) return [n, false];
        if (CONTAINERS.has(role)) {
          const h = el.querySelector('h1,h2,h3,h4,h5,h6,[role=heading]');
          if (h && (n = textFor(h))) return [n, false];
        }
        if ((type === 'checkbox' || type === 'radio') && (n = nextText(el))) return [n, false];
        if (role === 'link' && (n = shortHref(el))) return [n, false];
        if ((n = attr(el, 'name') || wordy(el.id) || attr(el, 'data-testid'))) return [n, false];
        if (!field && (n = textFor(el))) return [n, true];
        return ['', false];
      }

      // Once a password field, always one, for as long as the page stands: an eye beside it makes plain text of it, and some pages put
      // another field in its place then, by the same name. What a person types is heard of as it is typed, before any look at the page.
      const passwords = new WeakSet(), secrets = new Set();
      const namesOf = el => [el.id && '#' + el.id, el.name && '=' + el.name].filter(Boolean);
      function wasPassword(el, now) {
        if (now || el.type === 'password') { passwords.add(el); for (const n of namesOf(el)) secrets.add(n); }
        return passwords.has(el) || el.localName === 'input' && namesOf(el).some(n => secrets.has(n));
      }
      for (const type of ['focusin', 'input']) {
        addEventListener(type, e => { const el = e.composedPath()[0]; if (el && el.type === 'password') wasPassword(el); }, true);
      }
      new MutationObserver(list => {
        for (const m of list) if (m.target.localName === 'input' && /^password$/i.test(m.oldValue || '')) wasPassword(m.target, true);
      }).observe(document, { subtree: true, attributes: true, attributeFilter: ['type'], attributeOldValue: true });
      // One that the page masks by its style alone.
      function masks(el) {
        const view = viewOf(el) || window, style = view.getComputedStyle ? view.getComputedStyle(el) : null;
        return !!style && !['', 'none'].includes(String(style.webkitTextSecurity || style.getPropertyValue('-webkit-text-security') || 'none'));
      }
      // Each frame knows of its own.
      const secret = el => {
        const view = viewOf(el), there = view && view !== window && view.__shellstar;
        return (there && there.wasPassword || wasPassword)(el) || SECRET.test(el.getAttribute('autocomplete') || '') || masks(el);
      };
      function valueOf(el, role, fromContent) {
        const tag = el.localName;
        if (tag === 'input') {
          const type = el.type;
          if (BUTTONS.has(type) || type === 'checkbox' || type === 'radio' || type === 'file' || type === 'hidden') return '';
          return el.value ? (secret(el) ? '••••' : clean(el.value)) : '';
        }
        if (tag === 'textarea') return el.value ? (secret(el) ? '••••' : clean(el.value)) : '';
        if (tag === 'select') return Array.from(el.selectedOptions).map(o => clean(o.label || o.text)).join(', ');
        if (el.isContentEditable) return textFor(el);
        if (['slider', 'spinbutton', 'scrollbar', 'progressbar', 'meter'].includes(role)) {
          return attr(el, 'aria-valuetext') || attr(el, 'aria-valuenow');
        }
        if ((role === 'combobox' || role === 'textbox' || role === 'searchbox') && !fromContent) return textFor(el);
        return '';
      }
      // Where a link leads that names a port: at some no page opens, and WebKit does not always say so.
      function portOf(el) {
        const link = el.closest('a[href]');
        return link && link.port && /^https?:$/.test(link.protocol) ? link.href : null;
      }
      // A control that opens a list of options the page draws itself: a button that says so, or a combobox nobody types in.
      const opensList = el => attr(el, 'aria-haspopup') === 'listbox' && !editable(el) && el.localName !== 'select' ||
        roleAttr(el) === 'combobox' && el.localName !== 'input' && el.localName !== 'select' && !el.isContentEditable && !el.querySelector('input');
      // The name and the value as the model reads them. Such a control is often labelled by its label and itself, `Country
      // Slovenia`: what is chosen is its value, and the name stays the same whatever is.
      function calledOf(el, role) {
        let [name, fromContent] = nameOf(el, role), value = valueOf(el, role, fromContent);
        if (!opensList(el)) return [name, fromContent, value];
        if (!value && !fromContent) value = textFor(el);
        if (value && name.length > value.length && fold(name).endsWith(' ' + fold(value))) name = clean(name.slice(0, name.length - value.length));
        return [name, fromContent, value];
      }
      const disabled = el => el.matches(':disabled') || !!el.closest('[aria-disabled="true"]');
      function invalid(el) {
        const v = el.getAttribute('aria-invalid');
        if (v && v !== 'false') return true;
        try { return el.matches(':user-invalid'); } catch (e) { return false; }
      }
      function statesOf(el, role) {
        const s = [], tag = el.localName;
        if (disabled(el)) s.push('disabled');
        if (tag === 'input' && (el.type === 'checkbox' || el.type === 'radio')) {
          if (el.indeterminate) s.push('mixed'); else if (el.checked) s.push('checked');
        } else {
          const checked = el.getAttribute('aria-checked');
          if (checked === 'true') s.push('checked'); else if (checked === 'mixed') s.push('mixed');
        }
        if (el.getAttribute('aria-pressed') === 'true') s.push('pressed');
        const details = tag === 'summary' && el.parentElement && el.parentElement.localName === 'details' ? el.parentElement : null;
        const expanded = details ? String(details.open) : el.getAttribute('aria-expanded');
        if (expanded === 'true') s.push('expanded'); else if (expanded === 'false') s.push('collapsed');
        if (el.getAttribute('aria-selected') === 'true') s.push('selected');
        const current = el.getAttribute('aria-current');
        if (current && current !== 'false') s.push('current');
        if (el.required || el.getAttribute('aria-required') === 'true') s.push('required');
        if (((tag === 'input' || tag === 'textarea') && el.readOnly) || el.getAttribute('aria-readonly') === 'true') s.push('readonly');
        if (invalid(el)) s.push('invalid');
        if (active === el) s.push('focused');
        return s;
      }
      function editable(el) {
        if (disabled(el)) return false;
        const tag = el.localName;
        if (tag === 'input') return TYPED.has(el.type) && !el.readOnly;
        if (tag === 'textarea') return !el.readOnly;
        return !!el.isContentEditable;
      }
      // A field whose text is not for showing: a one-time code, a card's number or code, or one the page masks.
      function hidesText(el) {
        const tag = el.localName;
        if (tag !== 'input' && tag !== 'textarea' && !el.isContentEditable) return false;
        if (secret(el)) return true;
        const fill = String(el.getAttribute('autocomplete') || '').toLowerCase().split(/\s+/);
        return fill.some(t => t === 'one-time-code' || t.startsWith('cc-') || t.endsWith('password'));
      }
      const controlOf = el => el.localName === 'label' && el.control ? el.control : el;

      // Whether an element is something to act on, and how:
      // control: listed, and what it holds is part of it; container: listed, and what it holds is listed too;
      // proxy: a label that stands for a control drawn some other way; weak: focusable only, listed if well named;
      // pointer: drawn as clickable; group: a clickable area of many parts, whose parts are listed instead.
      function classify(el, tag, style, c) {
        if (tag === 'html') return null;
        if (tag === 'body') return el.isContentEditable && el.ownerDocument !== document ? 'control' : null;
        if (tag === 'label') {
          const control = el.control;
          return control && control !== el && !visibleControl(control) ? 'proxy' : null;
        }
        switch (tag) {
          case 'a': case 'area': if (el.hasAttribute('href')) return 'control'; break;
          case 'button': case 'select': case 'textarea': case 'summary': return 'control';
          case 'input': return el.type === 'hidden' ? null : 'control';
          case 'dialog': return el.open ? 'container' : null;
        }
        const role = roleAttr(el);
        if (CONTAINERS.has(role)) return 'container';
        if (WIDGETS.has(role)) return 'control';
        if (el.isContentEditable) { const p = up(el); return p && p.isContentEditable ? null : 'control'; }
        if (c.control) return null;
        const focusable = el.hasAttribute('tabindex') && el.tabIndex >= 0;
        const pointer = (style.cursor === 'pointer' && !(c.style && c.style.cursor === 'pointer')) || el.hasAttribute('onclick');
        if (!pointer || el.querySelector(CONTROLS)) return focusable ? 'weak' : null;
        if (textFor(el).length > NAME) {
          let parts = 0;
          for (const child of el.children) if ((child.textContent || '').trim() && ++parts > 1) return 'group';
        }
        return 'pointer';
      }
      // An element as the model sees it, without its ref: the caller gives the ref to the ones it keeps.
      function describe(el, kind, dx, dy, force) {
        const control = kind === 'proxy' ? el.control : el;
        let role = roleOf(control);
        if (kind === 'pointer' && !WIDGETS.has(role) && !CONTAINERS.has(role)) role = 'button';
        const [name, , value] = calledOf(control, role);
        if (kind === 'weak' && !force && (!name || name.length > NAME)) return null;
        const box = boxOf(el) || { left: 0, top: 0, width: 0, height: 0 };
        const note = control.localName === 'input' && NOTED.has(control.type) ? control.type : null;
        return {
          role, name: cut(name, NAME), value: value ? cut(value, VALUE) : null, states: statesOf(control, role), note,
          x: Math.round(box.left + dx), y: Math.round(box.top + dy), width: Math.round(box.width), height: Math.round(box.height)
        };
      }
      // A focusable element is listed only with a short name: a long one is a region, not a control.
      function wellNamed(el) { const name = nameOf(el, roleOf(el))[0]; return !!name && name.length <= NAME; }
      function unreadable(el, dx, dy) {
        const box = boxOf(el) || { left: 0, top: 0, width: 0, height: 0 };
        return {
          role: 'iframe', name: cut(el.src || attr(el, 'src') || 'about:blank', NAME), value: null, states: [],
          note: 'not readable', x: Math.round(box.left + dx), y: Math.round(box.top + dy),
          width: Math.round(box.width), height: Math.round(box.height)
        };
      }
      function excerpt(text, query) {
        const s = clean(text);
        if (s.length <= NAME) return s;
        const at = s.toLowerCase().indexOf(query);
        return at > 30 ? cut('…' + s.slice(at - 20), NAME) : cut(s, NAME);
      }

      // A long table of data, with a header and more than a dozen rows: a list of the page has its first five rows as text
      // alone, without their buttons, and says how many more there are. A small model takes the first Delete it sees for
      // the one it looks for: no button is listed that nobody asked for. A row the model looked for or acted in is listed
      // with all that is in it, so that what it does there is seen. A table without a header is as often a page's
      // layout: it is listed as it is.
      const ROWS = 12, SHOWN = 5;
      // Rows that were listed as text.
      const listed = new WeakSet();
      function folded(table, tag) {
        const role = roleAttr(table);
        let rows;
        if (tag === 'table') {
          const first = table.rows[0];
          if (!table.tHead && !(first && first.querySelector('th')) && role !== 'grid' && role !== 'treegrid') return null;
          rows = Array.prototype.filter.call(table.rows, r => r.closest('table') === table && r.parentElement !== table.tHead && r !== table.tFoot && !(r === first && r.querySelector('th')));
        } else if (['grid', 'table', 'treegrid'].includes(role)) {
          if (!table.querySelector('[role=columnheader]')) return null;
          rows = Array.prototype.filter.call(table.querySelectorAll('[role=row]'), r => !r.querySelector('[role=columnheader]'));
        } else return null;
        rows = rows.filter(r => { const s = styleOf(r); return s && s.display !== 'none'; });
        if (rows.length <= ROWS) return null;
        const all = new Set(rows), mine = new Set();
        for (let i = told.length - 1; i >= 0 && mine.size < 30; i--) {
          const row = told[i].deref();
          if (row && all.has(row)) mine.add(row);
        }
        // Of the first five, one that a list left out before only took the place of a row that went: no news. When none of
        // them was listed before, as after sorting, they are.
        const top = rows.slice(0, SHOWN), met = top.some(r => listed.has(r) || mine.has(r));
        const text = new Set(top.filter(r => !mine.has(r) && !(met && past.has(r) && !listed.has(r))));
        const out = new Set(rows.filter(r => !mine.has(r) && !text.has(r)));
        out.forEach(r => past.add(r));
        text.forEach(r => listed.add(r));
        // What can be done in every row, by the names that two of them share.
        const acts = r => { const els = []; return scan(r, { all: false, limit: 20, dx: 0, dy: 0, els }).out.map(i => i.role + (i.name ? ' "' + i.name + '"' : '')); };
        const second = new Set(acts(rows[1]));
        return { out, text, acts: [...new Set(acts(rows[0]).filter(a => second.has(a)))].slice(0, 8) };
      }
      const rowText = row => {
        const cells = row.cells ? Array.from(row.cells) : Array.from(row.querySelectorAll('[role=cell],[role=gridcell],[role=rowheader]'));
        return cut(cells.map(sayings).filter(Boolean).join(' | ') || sayings(row), LINE);
      };
      // The refs of elements that are on the page, though a list leaves them out: in the rows of a long table.
      function heldIn(rows) {
        const refs = [];
        for (const [ref, holder] of elements) for (let n = holder.deref(); n; n = up(n)) if (rows.has(n)) { refs.push(ref); break; }
        return refs;
      }

      // A part of the page that scrolls by itself: how far it can, and what it has above and below.
      const scrolls = value => /(auto|scroll|overlay)/.test(value);
      const isPage = el => { const doc = el.ownerDocument; return el === (doc.scrollingElement || doc.documentElement) || el === doc.documentElement; };
      function boxed(el, style) {
        if (!scrolls(style.overflowY) || isPage(el) || el.clientHeight < 60 || el.scrollHeight - el.clientHeight < 40) return null;
        const above = el.scrollTop > 2, below = el.scrollTop + el.clientHeight < el.scrollHeight - 2;
        return above || below ? { above, below } : null;
      }
      // Whether the box has drawn only what is in view, as a long list does to be quick: from the first or the last thing in
      // it to its end is more than it shows at once. An empty element that only keeps the room is nothing in it.
      const SHOWN_THINGS = new Set(['img', 'svg', 'canvas', 'video', 'iframe', 'input', 'button', 'select', 'textarea']);
      function partly(el) {
        const top = el.getBoundingClientRect().top - el.scrollTop;
        let first = Infinity, last = 0, seen = 0, count = 0;
        for (const thing of el.querySelectorAll('*')) {
          // So much is all of it.
          if (++count > 3000) return false;
          if (!thing.shadowRoot && !SHOWN_THINGS.has(thing.localName) &&
              !Array.prototype.some.call(thing.childNodes, n => n.nodeType === 3 && n.data.trim())) continue;
          const r = thing.getBoundingClientRect();
          if (r.height < 1) continue;
          seen++; first = Math.min(first, r.top - top); last = Math.max(last, r.bottom - top);
        }
        return seen > 2 && (first > el.clientHeight || el.scrollHeight - last > el.clientHeight);
      }

      // One walk over the page as drawn, in page order: the elements to act on and, with `all`, the headings and
      // short text between them.
      function scan(root, o) {
        const out = [], context = [], anchors = [], folds = [], beyond = [], boxes = [];
        let hidden = null, plain = null;
        // With `els` the elements themselves are wanted, and only those the caller keeps get a ref.
        const keep = (item, el) => { if (o.els) o.els.push(el); else item.ref = refFor(el); out.push(item); };
        let total = 0, run = '', chars = 0, left = false;
        // Headings go on a little past the text's limits: they say what else the page has.
        const line = (text, head) => {
          if (!o.all) return;
          if (total > o.limit || context.length >= CONTEXT + (head ? 40 : 0) || (!head && chars > CONTEXT_CHARS)) {
            left = true;
            if (o.page && unsaid.size < 5000) unsaid.add(text);
            return;
          }
          if (context.length && context[context.length - 1] === text && anchors[anchors.length - 1] === out.length) return;
          // The words just after a control that named it: `<input type=checkbox> Send me news`.
          if (out.length && fold(out[out.length - 1].name) === fold(text)) return;
          context.push(text); anchors.push(out.length); chars += text.length;
        };
        // Text just before a control that it names, as for aria-labelledby, is left to the control.
        const flush = upcoming => {
          if (!run) return;
          // Empty cells at the end of a row say nothing.
          const text = marked(clean(run).replace(/(\s*\|)+$/, ''));
          run = '';
          if (text && !(upcoming && fold(upcoming) === fold(text))) line(guard(cut(text, LINE)));
        };
        const frame = (el, style, c) => {
          if (!shows(el, style)) return;
          const doc = frameDoc(el);
          if (doc) {
            const [x, y] = frameInset(el);
            visit(doc.body || doc.documentElement,
                  { dx: c.dx + x, dy: c.dy + y, mute: c.mute, control: c.control, invisible: false, style: null, dark: c.dark || o.all && !left && veils(el, style) });
            flush();
            return;
          }
          total++;
          if (out.length < o.limit) { flush(); const item = unreadable(el, c.dx, c.dy); keep(item, el); }
        };
        const visit = (node, c) => {
          const type = node.nodeType;
          if (type === 3) {
            if (o.all && !c.mute && !c.invisible) run += halves(node.data, left ? node.data.length : seenOf(node, c, c.drawn));
            return;
          }
          if (type === 9 || type === 11) { for (const k of node.childNodes) visit(k, c); return; }
          if (type !== 1) return;
          const el = node, tag = el.localName;
          if (SKIP.has(tag)) return;
          const style = styleOf(el);
          if (!style || style.display === 'none' || el.hasAttribute('inert') || el.getAttribute('aria-hidden') === 'true') return;
          if (hidden && hidden.has(el)) return;
          if (plain && plain.has(el)) { flush(); line(guard(rowText(el))); return; }
          if (tag !== 'body' && tag !== 'html' && shut(el, style)) return;
          const block = isBlock(style), box = isBox(style);
          if (block || tag === 'br') flush();
          if (tag === 'iframe' || tag === 'frame') { frame(el, style, c); return; }
          const part = o.page && boxes.length < 5 && tag !== 'textarea' && tag !== 'select' ? boxed(el, style) : null, began = out.length;
          const long = o.page && !hidden ? folded(el, tag) : null;
          if (long) { hidden = long.out; plain = long.text; beyond.push(...heldIn(long.out), ...heldIn(long.text)); }
          const next = { dx: c.dx, dy: c.dy, mute: c.mute, control: c.control, invisible: style.visibility !== 'visible', style,
            el, drawn: style, dark: c.dark || o.all && !left && veils(el, style), shifted: c.shifted || o.all && !left && shifts(style), cuts: o.all && !left ? edges(el, style, c) : null };
          const kind = classify(el, tag, style, c);
          if (kind === 'group') next.style = null;
          else if (kind) {
            let listed = kind !== 'weak';
            if (shows(el, style)) {
              if (out.length < o.limit) {
                const item = describe(el, kind, c.dx, c.dy, false);
                if (item) { total++; flush(item.name); keep(item, el); listed = true; }
              } else if (kind !== 'weak' || wellNamed(el)) {
                total++; listed = true;
                if (o.page) { past.add(el); if (refs.has(el)) beyond.push(refs.get(el)); }
              }
            }
            if (listed && kind !== 'container') { next.mute = true; next.control = true; }
          } else if (tag === 'label' && el.control) next.mute = true;
          const level = o.all && !next.mute ? heading(el) : 0;
          if (level && shows(el, style)) {
            flush();
            const words = textFor(el), at = left ? standing(el) : next, text = words && (next.dark || at.dark || hushed(el, at.shifted, at.cuts)) ? '[not visible] ' + words : words;
            if (text) line('#'.repeat(Math.min(level, 6)) + ' ' + cut(text, LINE), true);
            next.mute = true;
          }
          // Cells stay apart, so that a 3 and a 20 do not read as 320.
          if (box && o.all) run += isCell(style) && clean(run) ? ' | ' : ' ';
          if (style.contentVisibility !== 'hidden') for (const k of kids(el)) visit(k, next);
          if (box && o.all) run += ' ';
          if (block) flush();
          if (long) { flush(); folds.push({ at: out.length, text: context.length, rows: long.out.size, acts: long.acts }); hidden = plain = null; }
          if (part && out.length > began) {
            flush();
            boxes.push({ at: out.length, text: context.length, above: part.above, below: part.below, partly: partly(el) });
          }
        };
        visit(root, { dx: o.dx, dy: o.dy, mute: false, control: false, invisible: false, style: null, ...(o.all && up(root) ? standing(up(root)) : {}) });
        flush();
        return { out, context, anchors, total, left, folds, beyond, boxes };
      }

      function snapshot(a) {
        active = deepActive();
        const limit = Math.max(1, Math.min(1000, (a.limit | 0) || 200));
        let root = document.documentElement, dx = 0, dy = 0;
        if (a.scope) { root = resolve(a.scope); [dx, dy] = offsetOf(root); }
        else { const modal = topModal(); if (modal) root = modal; }
        const els = [], s = scan(root, { all: !!a.all, limit, dx, dy, els, page: !a.scope });
        s.out.forEach((item, i) => {
          const el = els[i], row = el.closest('tr,[role=row]');
          if (past.has(el) || (row && past.has(row))) item.old = true;
          item.ref = refFor(el);
        });
        apart(s.out, els, 30);
        return {
          url: location.href, title: clean(document.title || ''), elements: s.out, context: s.context, anchors: s.anchors,
          truncated: s.total > s.out.length, omitted: Math.max(0, s.total - s.out.length), left: s.left, folds: s.folds, boxes: s.boxes,
          beyond: s.beyond, aged: s.context.map((line, i) => unsaid.has(line) ? i : -1).filter(i => i >= 0)
        };
      }

      // Controls that share a role and a name get a few words that stand beside each: the row of one Delete of many.
      function apart(items, els, most) {
        const twins = new Map();
        items.forEach((item, i) => { if (item.name) { const key = item.role + ' ' + item.name; twins.has(key) ? twins.get(key).push(i) : twins.set(key, [i]); } });
        for (const list of twins.values()) {
          if (list.length < 2) continue;
          const near = parts(list.map(i => els[i]));
          list.forEach((i, n) => { const words = beside(near[n], items[i]); if (words) items[i].near = cut(words, most); });
        }
      }
      // The row or card an element stands in, with its other controls and the lines of text a snapshot has for it, for
      // one that was looked for: from then on the agent knows that row.
      const rowAt = el => el.closest('tr,[role=row],li,[role=listitem],article');
      function rowOf(el) {
        const row = rowAt(el);
        if (!row) return null;
        tell(row);
        const els = [], [dx, dy] = offsetOf(row), s = scan(row, { all: true, limit: 40, dx, dy, els });
        const others = s.out.map((item, i) => ({ item, el: els[i] })).filter(c => c.el !== el);
        if (!others.length) return null;
        return { text: cut(sayings(row), 120), listed: guard(rowText(row)), lines: s.context, controls: others.map(c => { c.item.ref = refFor(c.el); return c.item; }) };
      }

      function roleSet(role) {
        const key = fold(role).replace(/[\s_-]+/g, '');
        return new Set(SYNONYMS[key] || [key]);
      }
      function find(a) {
        active = deepActive();
        const limit = Math.max(1, Math.min(200, (a.limit | 0) || 20));
        const roles = a.role ? roleSet(a.role) : null, name = a.name ? fold(a.name) : '', text = a.text ? fold(a.text) : '';
        const any = !roles && !name && !text;
        const found = [];
        let order = 0, hits = 0;
        const matches = (item, el, own, control) => {
          if (any) return control;
          if (roles && !roles.has(item.role)) return false;
          const n = fold(item.name);
          if (name && !n.includes(name)) return false;
          if (text && !(n.includes(text) || fold(own).includes(text) || fold(attr(el, 'placeholder')).includes(text) ||
              fold(labelText(el)).includes(text) || (el.localName === 'label' && el.control && fold(labelText(el.control)).includes(text)))) return false;
          return true;
        };
        // Gives the text of what it walked, so that a text is found in the smallest element that shows all of it.
        const visit = (node, c) => {
          const type = node.nodeType;
          if (type === 3) return c.invisible ? '' : node.data;
          if (type === 9 || type === 11) { let s = ''; for (const k of node.childNodes) s += visit(k, c); return s; }
          if (type !== 1) return '';
          const el = node, tag = el.localName;
          if (SKIP.has(tag)) return '';
          const style = styleOf(el);
          if (!style || style.display === 'none' || el.hasAttribute('inert') || el.getAttribute('aria-hidden') === 'true') return '';
          if (tag !== 'body' && tag !== 'html' && shut(el, style)) return '';
          const mine = order++;
          if (tag === 'iframe' || tag === 'frame') {
            if (!shows(el, style)) return '';
            const doc = frameDoc(el);
            if (doc) {
              const [x, y] = frameInset(el);
              return ' ' + visit(doc.body || doc.documentElement, { dx: c.dx + x, dy: c.dy + y, control: c.control, invisible: false, style: null }) + ' ';
            }
            const item = unreadable(el, c.dx, c.dy);
            if (!any && matches(item, el, '', true)) found.push({ el, item, order: mine, exact: false });
            return '';
          }
          if (tag === 'br') return ' ';
          const kind = classify(el, tag, style, c);
          // A focusable region that is not well named is no control: what it holds is found on its own, as in a snapshot.
          const listed = !!kind && kind !== 'group' && (kind !== 'weak' || wellNamed(el));
          const candidate = listed ? kind : landmark(el) || (roles && TEXT_ROLES.has(implicit(el)) && roles.has(implicit(el))) ? 'control' : null;
          const control = listed && kind !== 'container';
          const next = { dx: c.dx, dy: c.dy, control: c.control || control, invisible: style.visibility !== 'visible', style: kind === 'group' ? null : style };
          const before = hits;
          let s = '';
          if (style.contentVisibility !== 'hidden') for (const k of kids(el)) { const t = visit(k, next); if (s.length < 4000) s += t; }
          if (isBlock(style) || isBox(style)) s = ' ' + s + ' ';
          if (candidate && shows(el, style)) {
            const item = describe(el, candidate, c.dx, c.dy, true);
            if (item && matches(item, el, s, listed)) {
              const n = fold(item.name);
              if (!listed) item.plain = true;
              found.push({ el, item, order: mine, exact: !!(name || text) && n === (name || text) });
              hits++;
            } else if (text && fold(s).includes(text)) hits++;
          } else if (text && !roles && !c.control && hits === before && !(tag === 'label' && el.control) &&
                     fold(s).includes(text) && shows(el, style)) {
            const r = implicit(el), box = boxOf(el);
            found.push({
              el, order: mine, exact: fold(s) === text, item: {
                role: TEXT_ROLES.has(r) ? r : 'text', name: excerpt(s, text), value: null, states: [], note: null, plain: true,
                x: Math.round(box.left + c.dx), y: Math.round(box.top + c.dy), width: Math.round(box.width), height: Math.round(box.height)
              }
            });
            hits++;
          }
          return s;
        };
        const modal = topModal();
        visit(modal || document.documentElement, { dx: 0, dy: 0, control: false, invisible: false, style: null });
        found.sort((p, q) => (q.exact - p.exact) || (p.order - q.order));
        const kept = found.slice(0, limit), items = kept.map(f => { f.item.ref = refFor(f.el); return f.item; });
        apart(items, kept.map(f => f.el), 40);
        // A row is told once, with the first thing found in it.
        const told = new Set();
        if (kept.length <= 5) for (const f of kept) { const row = rowAt(f.el); if (row && !told.has(row)) { told.add(row); f.item.row = rowOf(f.el); } }
        return items;
      }

      // The element a model names by what is written on it: `Save`, `Sign In button`, or for one of several with a name,
      // `Delete #1042`, the name and words that stand beside it. Only a name as a snapshot gives it counts, never part of
      // one: of a page with Delete All, `Delete` names nothing. Two that fit are not chosen between.
      const FIELDS = new Set(['textbox', 'searchbox', 'combobox', 'spinbutton', 'listbox', 'checkbox', 'radio', 'switch', 'slider']);
      const NAMED = { button: ['button'], link: ['link'], tab: ['tab'], field: [...TEXTISH], input: [...TEXTISH], textbox: [...TEXTISH],
        checkbox: ['checkbox', 'switch'], switch: ['switch', 'checkbox'], toggle: ['switch', 'checkbox'], radio: ['radio'],
        dropdown: ['combobox', 'listbox'], select: ['combobox', 'listbox'], combobox: ['combobox', 'listbox'], menuitem: ['menuitem'], option: ['option'] };
      const FILLER = new Set(['the', 'a', 'an', 'in', 'on', 'of', 'for', 'at', 'to', 'with', 'by', 'next', 'beside', 'row', 'from', 'and']);
      const label = s => fold(s).replace(/\s*\((required|optional)\)$/, '').replace(/[\s:*…]+$/, '');
      const wordsOf = s => fold(s).split(/\s+/).map(w => w.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, '')).filter(Boolean);
      // For each of the elements the largest part of the page, up to a card or a row of some hundred letters, that holds
      // none of the others: what stands beside it, and not beside them.
      function parts(els) {
        const count = new Map();
        for (const el of els) for (let p = up(el); p; p = up(p)) count.set(p, (count.get(p) || 0) + 1);
        return els.map(el => {
          let at = el;
          for (let p = up(el); p && p.localName !== 'body' && p.localName !== 'html'; p = up(p)) {
            if (count.get(p) > 1 || (p.textContent || '').length > 600) break;
            at = p;
          }
          return at;
        });
      }
      // What a row or a card says, without the buttons and boxes in it, which are the same in each.
      const ACTS = 'button,input,select,textarea,summary,[role=button],[role=checkbox],[role=switch],[role=radio],[role=menuitem],[role=tab],[role=combobox]';
      function sayings(part) {
        let out = '', budget = 2000;
        const visit = n => {
          if (out.length > 400 || --budget < 0) return;
          if (n.nodeType === 3) { out += n.data; return; }
          if (n.nodeType === 11) { for (const k of n.childNodes) visit(k); return; }
          if (n.nodeType !== 1 || SKIP.has(n.localName) || n.matches(ACTS)) return;
          const style = styleOf(n);
          if (!style || style.display === 'none' || style.visibility !== 'visible' || n.getAttribute('aria-hidden') === 'true') return;
          if (n.localName === 'img') { out += ' ' + attr(n, 'alt') + ' '; return; }
          const apart = isBlock(style) || isBox(style) || n.localName === 'br';
          if (apart) out += ' ';
          for (const k of kids(n)) visit(k);
          if (apart) out += ' ';
        };
        visit(part);
        return clean(out);
      }
      function beside(part, item) {
        const text = sayings(part), name = item.name;
        const at = name ? text.lastIndexOf(name) : -1;
        return clean(at < 0 ? text : text.slice(0, at) + ' ' + text.slice(at + name.length));
      }
      function locate(a) {
        active = deepActive();
        const els = [], found = scan(topModal() || document.documentElement, { all: false, limit: 5000, dx: 0, dy: 0, els });
        const fills = c => FIELDS.has(c.item.role) || opensList(c.el) || (c.el.localName === 'input' && c.el.type === 'file');
        const all = found.out.map((item, i) => ({ item, el: els[i] })).filter(c => (!CONTAINERS.has(c.item.role) || c.el.localName === 'select') &&
          c.item.role !== 'iframe' && c.item.name && (!a.field || fills(c)));
        // Each with what stands beside it and not beside the others of its name, listed here or not.
        const placed = c => {
          const twins = all.filter(t => t.item.role === c.item.role && t.item.name === c.item.name);
          if (twins.length > 1) c.item.near = cut(beside(parts(twins.map(t => t.el))[twins.indexOf(c)], c.item), 60) || null;
          c.item.ref = refFor(c.el);
          return c.item;
        };
        const give = list => list.map(placed);
        const one = c => { placed(c); c.item.row = rowOf(c.el); return { found: c.item, count: 1, some: [] }; };
        // Two links to one address are the same to a click.
        const same = list => list.length > 1 && list.every(c => c.el.localName === 'a' && c.el.href && c.el.href === list[0].el.href && !c.el.target) ? [list[0]] : list;
        const settle = list => { list = same(list); return list.length === 1 ? one(list[0]) : { found: null, count: list.length, some: give(list.slice(0, 6)) }; };

        let given = clean(a.name || ''), role = null;
        // `button "Save"`, as a snapshot writes it, and `"Save" button`.
        const quoted = given.match(/^(?:- )?(?:(\p{L}+) )?["“'‘](.+?)["”'’](?: (\p{L}+))?(?: \[.*)?$/u);
        if (quoted) {
          const word = fold(quoted[1] || quoted[3] || '');
          if (!word || NAMED[word]) { given = quoted[2]; role = NAMED[word] || null; }
        }
        const fits = c => !role || role.includes(c.item.role);
        let hits = all.filter(c => fits(c) && label(c.item.name) === label(given));
        if (hits.length === 1) return one(hits[0]);
        // Radio buttons by what stands over them, `Size`, as a form says it: one of them is chosen by its own name then.
        if (a.field && !hits.length) {
          const groups = radioGroups().filter(g => label(g.name) === label(given));
          if (groups.length === 1) return { found: groupItem(groups[0]), count: 1, some: [] };
        }
        // The kind of element said with the name: `the Save button`, `Email field`, `link Home`.
        let rest = wordsOf(given);
        if (rest[0] === 'the') rest.shift();
        if (!role && rest.length > 1) {
          const last = rest[rest.length - 1], first = rest[0];
          const kind = NAMED[last] ? last : NAMED[first] ? first : null;
          if (kind) {
            const bare = kind === last ? rest.slice(0, -1) : rest.slice(1), wanted = NAMED[kind];
            const kinds = all.filter(c => wanted.includes(c.item.role) && wordsOf(c.item.name).join(' ') === bare.join(' '));
            if (kinds.length) { hits = kinds; if (kinds.length === 1) return one(kinds[0]); }
            if (!hits.length || kinds.length) { role = wanted; rest = bare; }
          }
        }
        if (hits.length && same(hits).length === 1) return one(hits[0]);
        // The name, before or after words that stand beside the one that is meant.
        const names = new Map();
        for (const c of all) if (fits(c)) { const key = wordsOf(c.item.name).join(' '); if (key) names.has(key) ? names.get(key).push(c) : names.set(key, [c]); }
        const sorted = [...names.keys()].sort((p, q) => q.length - p.length);
        for (const key of sorted) {
          const own = key.split(' ');
          if (own.length >= rest.length) continue;
          const leads = own.every((w, i) => rest[i] === w), trails = own.every((w, i) => rest[rest.length - own.length + i] === w);
          if (!leads && !trails) continue;
          const more = (leads ? rest.slice(own.length) : rest.slice(0, -own.length)).filter(w => !FILLER.has(w));
          if (!more.length) continue;
          const list = names.get(key), near = parts(list.map(c => c.el));
          const met = list.filter((c, i) => { const words = new Set(wordsOf(beside(near[i], c.item))); return more.every(w => words.has(w)); });
          if (met.length) return settle(met);
        }
        if (hits.length) return settle(hits);
        // Nothing has the name. What comes near it helps more than the whole page.
        const wanted = new Set(rest.filter(w => !FILLER.has(w)));
        const close = all.map(c => ({ c, score: wordsOf(c.item.name).filter(w => wanted.has(w)).length })).filter(s => s.score)
          .sort((p, q) => q.score - p.score).slice(0, 5).map(s => s.c);
        return { found: null, count: 0, some: give(close) };
      }

      // The radio buttons of the page that belong together, with the name of each group: its legend or label, else the name
      // that its buttons share.
      const RADIOS = 'input[type=radio],[role=radio]';
      function radioGroups() {
        const root = topModal() || document, out = [], met = new Set();
        for (const el of root.querySelectorAll('fieldset,[role=radiogroup],[role=group]')) {
          const legend = el.localName === 'fieldset' ? el.querySelector('legend') : null;
          const name = labelledBy(el) || attr(el, 'aria-label') || (legend ? textFor(legend) : '');
          if (!name || !el.querySelector(RADIOS) || el.querySelector('fieldset,[role=radiogroup]') || !shows(el)) continue;
          out.push({ el, name });
          for (const r of el.querySelectorAll('input[type=radio]')) met.add(r.name);
        }
        for (const first of root.querySelectorAll('input[type=radio][name]')) {
          if (met.has(first.name)) continue;
          met.add(first.name);
          const all = Array.from(root.querySelectorAll('input[type=radio]')).filter(r => r.name === first.name);
          let el = first;
          while (el && !all.every(r => el.contains(r))) el = up(el);
          if (el && all.length > 1 && el.localName !== 'body' && el.localName !== 'html') out.push({ el, name: first.name });
        }
        return out;
      }
      const groupAt = el => radioGroups().find(g => g.el === el) || null;
      function groupItem(group) {
        const box = boxOf(group.el) || { left: 0, top: 0, width: 0, height: 0 }, [dx, dy] = offsetOf(group.el);
        const on = Array.from(group.el.querySelectorAll(RADIOS)).find(r => r.checked || r.getAttribute('aria-checked') === 'true');
        return {
          ref: refFor(group.el), role: 'radiogroup', name: cut(group.name, NAME), value: on ? cut(nameOf(on, 'radio')[0], VALUE) : null, states: [], note: null,
          x: Math.round(box.left + dx), y: Math.round(box.top + dy), width: Math.round(box.width), height: Math.round(box.height)
        };
      }
      // One option by its label or value: of a group of radio buttons, or of the list that a control of the page has opened.
      function option(a) {
        const el = controlOf(resolve(a.ref)), w = fold(a.value == null ? '' : a.value), group = groupAt(el);
        let items;
        if (group) items = Array.from(el.querySelectorAll(RADIOS));
        else {
          const home = el.getRootNode(), ids = ((el.getAttribute('aria-controls') || '') + ' ' + (el.getAttribute('aria-owns') || '')).trim().split(/\s+/);
          let lists = ids.map(id => id && home.getElementById ? home.getElementById(id) : null).filter(l => l && shows(l));
          // The list is often drawn at the page's end, and nothing at the control says which it is: the one that shows.
          if (!lists.length) lists = Array.from(document.querySelectorAll('[role=listbox]')).filter(l => shows(l) && !l.contains(el)).slice(-1);
          items = lists.flatMap(l => Array.from(l.querySelectorAll('[role=option]'))).filter(i => shows(i));
          if (!items.length) throw fail('noElement', `${a.ref} has opened no list of options.`);
        }
        const named = i => nameOf(i, group ? 'radio' : 'option')[0] || clean(i.textContent || '');
        let hit = items.find(i => fold(named(i)) === w) || items.find(i => fold(i.getAttribute('data-value') || (group && i.value) || '') === w);
        if (!hit && w) { const near = items.filter(i => fold(named(i)).includes(w)); if (near.length === 1) hit = near[0]; }
        if (!hit) {
          const names = items.slice(0, 15).map(i => '"' + cut(named(i), 60) + '"').join(', ');
          throw fail('noElement', `${a.ref} has no option "${a.value}". Its options: ${names}${items.length > 15 ? ', …' : ''}.`);
        }
        if (disabled(hit)) throw fail('unsupported', `The option "${named(hit)}" is disabled.`);
        const item = itemFor(hit);
        item.ref = refFor(hit);
        return item;
      }

      // A few words for what is in the way of a click.
      function sketch(hit) {
        // Nothing of the page's own: the element lets clicks through, or something clips it.
        if (hit.localName === 'body' || hit.localName === 'html') return hit.localName;
        for (let n = hit, i = 0; n && i < 5; n = up(n), i++) {
          const style = styleOf(n), parent = up(n);
          if (!style || n.localName === 'body' || n.localName === 'html') break;
          const kind = classify(n, n.localName, style, { control: false, style: parent ? styleOf(parent) : null });
          if (kind && kind !== 'group' && kind !== 'weak') {
            const d = describe(n, kind, 0, 0, true);
            return d.role + (d.name ? ' "' + d.name + '"' : '') + ' [' + refFor(n) + ']';
          }
        }
        let el = hit, words = textFor(hit);
        for (let i = 0; !words && i < 4; i++) {
          const parent = up(el);
          if (!parent || parent.localName === 'body' || parent.localName === 'html') break;
          el = parent; words = textFor(el);
        }
        const first = typeof el.className === 'string' ? el.className.trim().split(/\s+/)[0] : '';
        return el.localName + (el.id ? '#' + el.id : first ? '.' + first : '') + (words ? ' "' + cut(words, 60) + '"' : '');
      }
      // A checkbox drawn by its label is clicked on the label.
      function aimOf(el, control) {
        return el === control && !visibleControl(control) && control.labels && Array.from(control.labels).find(visibleControl) || el;
      }
      const inView = (x, y) => x >= 0 && y >= 0 && x < innerWidth && y < innerHeight;
      // The middle of its first box in view.
      function middleOf(aim) {
        const [dx, dy] = offsetOf(aim);
        let rect = null;
        for (const r of aim.getClientRects()) {
          if (r.width <= 1 || r.height <= 1) continue;
          if (!rect) rect = r;
          if (inView(r.left + r.width / 2 + dx, r.top + r.height / 2 + dy)) { rect = r; break; }
        }
        rect = rect || boxOf(aim);
        return { rect, x: rect ? rect.left + rect.width / 2 + dx : 0, y: rect ? rect.top + rect.height / 2 + dy : 0 };
      }
      const strikes = (hit, aim, control) => !!hit && (within(hit, aim) || within(hit, control) ||
        (!!control.labels && Array.from(control.labels).some(l => within(hit, l))));
      // By what a control is known when the page draws it anew, as one that writes a list or a clock again each second: its
      // role, its name and the words of its row, or of what it stands in.
      function identity(el) {
        const control = controlOf(el), role = roleOf(control), box = control.closest('li, tr, [role=row], [role=listitem], article') || up(control);
        const whole = !box || box === control.ownerDocument.body || box === control.ownerDocument.documentElement;
        return [role, calledOf(control, role)[0], whole ? '' : clean(box.textContent || '').slice(0, 300)].join('\n');
      }
      const drawnAnew = (path, as) => path.slice(0, 6).find(n => n.nodeType === 1 && identity(n) === as) || null;
      // What the press of a click meets, as the events themselves tell it, in every document that is within reach.
      let press = null;
      const PRESSES = ['mousedown', 'contextmenu', 'click'];
      // The page itself, which every press has in its path: one that met nothing else has met no other element.
      const ground = n => n === n.ownerDocument.documentElement || n === n.ownerDocument.body;
      function expectPress(aim, control) {
        if (press) press.end();
        const views = [], met = {}, as = identity(control);
        for (let v = viewOf(aim) || window; v && views.length < 10; v = v.parent === v ? null : v.parent) {
          try { if (!v.document) break; } catch (_) { break; }
          views.push(v);
        }
        const hear = e => {
          if (!e.isTrusted) return;
          // Each press begins anew: the one before may have been the person's.
          if (e.type === 'mousedown') for (const k in met) delete met[k];
          const path = e.composedPath(), node = [aim, control, ...(control.labels || [])].find(n => path.includes(n)) || (aim.isConnected ? null : drawnAnew(path, as)), it = !!node;
          if (it && e.type === 'mousedown') met.node = node;
          if (!it && !met.other && e.type !== 'click') met.other = path.find(n => n.nodeType === 1) || null;
          met[e.type] = it ? 'it' : met.other && !ground(met.other) && path.includes(met.other) ? 'other' : 'page';
        };
        for (const v of views) for (const type of PRESSES) v.addEventListener(type, hear, true);
        press = { met, as, aim, end() { for (const v of views) for (const type of PRESSES) { try { v.removeEventListener(type, hear, true); } catch (_) {} } } };
      }
      // A place to let go of a press that met this by mistake: a click goes to what holds both, and is to find as little as possible.
      function letGo(other) {
        const right = innerWidth - 3, low = innerHeight - 3, mid = innerWidth / 2;
        let best = null, least = Infinity;
        for (const [x, y] of [[2, 2], [right, 2], [2, low], [right, low], [mid, 2], [mid, low]]) {
          const hit = deepHit(x, y);
          if (!hit || (other && within(hit, other))) continue;
          let both = hit, depth = 0;
          while (both && other && !within(other, both)) both = up(both);
          if (both === other && other) continue;
          for (let n = both; n; n = up(n)) depth++;
          if (depth < least) { least = depth; best = [x, y]; }
        }
        return best;
      }
      // Where a click on this element is to go. Before the press: where it is by now, if it is not at that point any more, as a
      // page may move when the pointer comes to one place and leaves another. After it (`pressed`): what the press has met, and
      // where to let go, which is the element, or beside what the press met in its place.
      // `sign` tells the hooks in the page that what it copies from now on is the agent's.
      function struck(a) {
        if (a.sign) {
          const tell = page => {
            try { page.dispatchEvent(new page.CustomEvent(a.sign)); } catch (_) {}
            for (let i = 0; i < page.length; i++) { try { if (page[i].document) tell(page[i]); } catch (_) {} }
          };
          tell(window);
        }
        // One that is gone is in no place, unless the same stands there drawn anew. What the press has met counts all the same.
        let el = null;
        try { el = resolve(a.ref); } catch (_) {
          const path = [];
          for (let n = deepHit(a.x, a.y); n && path.length < 6; n = up(n)) path.push(n);
          el = press && (press.aim.isConnected ? press.aim : drawnAnew(path, press.as));
          if (el && !a.pressed) expectPress(aimOf(el, controlOf(el)), controlOf(el));
        }
        const control = el && controlOf(el), aim = el && aimOf(el, control), met = a.pressed && press ? press.met : {};
        const under = !!el && strikes(deepHit(a.x, a.y), aim, control), out = { pressed: !!a.pressed, press: met.mousedown || null, menu: met.contextmenu || null, click: met.click || null,
          other: met.other && !ground(met.other) ? sketch(met.other) : null, under, anew: !!met.node && !met.node.isConnected && under, x: null, y: null };
        const astray = a.pressed && met.mousedown !== 'it' && (!under || !!met.mousedown);
        if (under && !astray) return out;
        let spot = null;
        if (astray) spot = letGo(met.other || null);
        else if (el) {
          const { rect, x, y } = middleOf(aim);
          if (rect && inView(x, y) && strikes(deepHit(x, y), aim, control)) spot = [x, y];
        }
        if (spot) { out.x = round(spot[0]); out.y = round(spot[1]); }
        return out;
      }
      function target(a) {
        active = deepActive();
        const el = resolve(a.ref), control = controlOf(el), aim = aimOf(el, control);
        try { aim.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' }); }
        catch (e) { aim.scrollIntoView({ block: 'center', inline: 'center' }); }
        look.begin(aim);
        expectPress(aim, control);
        const style = styleOf(aim), { rect, x, y } = middleOf(aim);
        const visible = !!rect && !!style && style.visibility === 'visible' && inView(x, y) && !blocked(aim, false) &&
          (style.display === 'contents' || !aim.checkVisibility || aim.checkVisibility());
        let covered = false, cover = null;
        if (visible) {
          const modal = topModal();
          if (modal && aim.ownerDocument === document && !within(aim, modal)) { covered = true; cover = sketch(modal); }
          else {
            const hit = deepHit(x, y);
            if (!strikes(hit, aim, control)) { covered = true; cover = hit ? sketch(hit) : null; }
          }
        }
        const group = control === el && !disabled(control) && el.querySelector(RADIOS) ? groupAt(el) : null, role = group ? 'radiogroup' : roleOf(control);
        // A row of a long table that no list has shown yet, before anything is done in it.
        const line = rowAt(el), row = line && (past.has(line) || listed.has(line)) && !known.has(line) ? rowOf(el) : null;
        // The box and its rounding, for the outline the agent's pointer draws round what it acts on.
        const w = rect ? rect.width : 0, h = rect ? rect.height : 0;
        let radius = null;
        const corner = style ? String(style.borderTopLeftRadius || '').trim().split(/\s+/)[0] : '';
        const r = parseFloat(corner);
        if (isFinite(r)) radius = round(Math.max(0, Math.min(corner.endsWith('%') ? Math.min(w, h) * r / 100 : r, Math.min(w, h) / 2)));
        return {
          x: round(x), y: round(y), visible, enabled: !disabled(control), editable: editable(control), covered,
          tag: control.localName, type: control.localName === 'input' ? control.type : '', secret: hidesText(control), role,
          name: cut(group ? group.name : calledOf(control, role)[0], NAME), opens: opensList(control) ? (control.getAttribute('aria-expanded') === 'true' ? 'open' : 'closed') : null, listed: control.localName === 'select' && (control.multiple || control.size > 1), link: portOf(el), cover, width: round(w), height: round(h), radius, row
        };
      }

      function dispatch(el, value) {
        const view = viewOf(el) || window;
        const input = typeof view.InputEvent === 'function'
          ? new view.InputEvent('input', { bubbles: true, composed: true, inputType: 'insertReplacementText', data: value })
          : new view.Event('input', { bubbles: true, composed: true });
        el.dispatchEvent(input);
        el.dispatchEvent(new view.Event('change', { bubbles: true }));
      }
      function setValue(a) {
        const el = controlOf(resolve(a.ref)), tag = el.localName, text = String(a.text == null ? '' : a.text);
        if (tag === 'select') return choose({ ref: a.ref, value: text });
        if (disabled(el)) throw fail('unsupported', `${a.ref} is disabled.`);
        if (tag === 'input' || tag === 'textarea') {
          const type = tag === 'input' ? el.type : 'textarea';
          if (type === 'file') throw fail('unsupported', 'File fields cannot be filled: uploads are not supported.');
          if (BUTTONS.has(type) || type === 'checkbox' || type === 'radio') throw fail('unsupported', `${a.ref} is a ${type}, not a text field: click it instead.`);
          if (el.readOnly) throw fail('unsupported', `${a.ref} is read-only.`);
          const view = viewOf(el) || window;
          const proto = tag === 'input' ? view.HTMLInputElement.prototype : view.HTMLTextAreaElement.prototype;
          try { el.focus({ preventScroll: true }); } catch (e) {}
          // The setter of the prototype, not the element's own property, which a framework may have wrapped.
          const setter = Object.getOwnPropertyDescriptor(proto, 'value').set, before = el.value;
          // No longer than a person could type.
          setter.call(el, el.maxLength > 0 && (tag === 'textarea' || TYPED.has(type)) ? text.slice(0, el.maxLength) : text);
          // A field that cannot hold the text empties itself, or, for a colour, turns black, or, for a range, goes to
          // its middle.
          const refused = text && (type === 'color' ? el.value.toLowerCase() !== text.trim().toLowerCase()
            : type === 'range' ? !isFinite(parseFloat(text)) : !el.value);
          if (refused && FORMATS[type]) {
            setter.call(el, before);
            throw fail('unsupported', `The ${type} field did not take "${text}": it wants ${FORMATS[type]}.`);
          }
          dispatch(el, text);
          return secret(el) ? '••••' : el.value;
        }
        if (el.isContentEditable) {
          // As if typed: editors that keep their own model hear of it through the events this sends.
          try { el.focus({ preventScroll: true }); } catch (e) {}
          const doc = el.ownerDocument, selection = (viewOf(el) || window).getSelection(), range = doc.createRange();
          range.selectNodeContents(el);
          selection.removeAllRanges();
          selection.addRange(range);
          let typed = false;
          try { typed = doc.execCommand(text ? 'insertText' : 'delete', false, text); } catch (e) {}
          if (!typed || fold(textFor(el)) !== fold(text)) {
            el.textContent = text;
            el.dispatchEvent(new (viewOf(el) || window).Event('input', { bubbles: true, composed: true }));
          }
          return textFor(el);
        }
        throw fail('unsupported', `${a.ref} is a ${roleOf(el)}, not a field.`);
      }
      function choose(a) {
        const el = controlOf(resolve(a.ref)), wanted = String(a.value == null ? '' : a.value);
        if (el.localName !== 'select') {
          throw fail('unsupported', `${a.ref} is a ${roleOf(el)}, not a select element: click it, then click the option.`);
        }
        if (disabled(el)) throw fail('unsupported', `${a.ref} is disabled.`);
        const options = Array.from(el.options), label = o => clean(o.label || o.text);
        const seek = given => {
          const w = fold(given), partial = options.filter(o => fold(label(o)).includes(w));
          return options.find(o => o.value === given) || options.find(o => fold(o.value) === w) || options.find(o => fold(label(o)) === w) ||
            (w && partial.length === 1 ? partial[0] : null);
        };
        // Several of a list that takes several: a line for each, or with commas where no option is called so.
        const lines = wanted.split('\n').map(s => s.trim()).filter(Boolean);
        if (lines.length > 1 && !el.multiple) throw fail('unsupported', `${a.ref} takes one option, not ${lines.length}.`);
        const parts = lines.length > 1 ? lines : !el.multiple || seek(wanted) ? [wanted] : wanted.split(',').map(s => s.trim()).filter(Boolean);
        const picked = parts.map(part => {
          const option = seek(part);
          if (!option) {
            const names = options.slice(0, 15).map(o => '"' + label(o) + '"').join(', ');
            throw fail('noElement', `${a.ref} has no option "${part}". Its options: ${names}${options.length > 15 ? ', …' : ''}.`);
          }
          if (option.disabled) throw fail('unsupported', `The option "${label(option)}" is disabled.`);
          return option;
        });
        if (el.multiple) for (const o of options) o.selected = picked.includes(o);
        else el.selectedIndex = picked[0].index;
        dispatch(el, picked.length ? picked[0].value : '');
        return picked.map(label).join(', ');
      }

      // Text that no person sees, though the page has it: see-through, cut away, moved off the page, or without a size. There a page can
      // speak to a model behind the person's back; a menu that waits off the screen and a part that fades in later are there too. So
      // it isn't left out, but marked. What is fading or moving just now is seen.
      const HID = '\ufdd0', HAD = '\ufdd1';
      // `changes`: whether a keyframe changes what hides it. Any other animation on it shows nothing.
      const going = (el, changes) => typeof el.getAnimations === 'function' &&
        el.getAnimations().some(a => a.playState === 'running' && a.effect && a.effect.getKeyframes().some(changes));
      const MOVES = ['transform', 'translate', 'scale', 'left', 'right', 'top', 'bottom', 'marginLeft', 'marginTop', 'textIndent', 'fontSize', 'color', 'webkitTextFillColor'];
      // The marks as words: all of a line, or a part of it.
      function marked(text) {
        if (!text.includes(HID)) return text;
        const s = text.replace(/\ufdd1(\s*)\ufdd0/g, '$1'), all = /^\ufdd0([^\ufdd0\ufdd1]*)\ufdd1$/.exec(s);
        if (all) return clean(all[1]) && '[not visible] ' + clean(all[1]);
        // A bracket in the hidden words would end the mark before they do. What the line says anyway, as a price that is there once more
        // to be read out, isn't said twice.
        const said = letters(s.replace(/\ufdd0[^\ufdd0\ufdd1]*\ufdd1/g, ' '));
        return clean(s.replace(/\ufdd0([^\ufdd0\ufdd1]*)\ufdd1/g, (_, part) => {
          const words = clean(part).replace(/[[\uff3b\u3010\u3014\u27e6]/g, '(').replace(/[\]\uff3d\u3011\u3015\u27e7]/g, ')'), same = letters(words);
          return words && !(same && said.includes(same)) ? '[not visible: ' + words + ']' : ' ';
        }));
      }
      const letters = s => fold(s).replace(/[^\p{L}\p{N}]/gu, '');
      // The marks are the app's own: a page that has such characters has them for nothing else.
      const unmarks = text => text.replace(/[\ufdd0\ufdd1]/g, '');
      const mark = text => text.trim() ? HID + unmarks(text) + HAD : text;
      // A text of which the first `end` characters are seen.
      const halves = (text, end) => end >= text.length ? unmarks(text) : unmarks(text.slice(0, end)) + mark(text.slice(end));
      // An element that hides all that is in it, whatever that is.
      function veils(el, style) {
        if (style.display !== 'contents' && parseFloat(style.opacity) < 0.05) return !going(el, k => parseFloat(k.opacity) >= 0.05);
        return cutAway(el, style) && !going(el, k => k.clipPath !== undefined);
      }
      function cutAway(el, style) {
        const path = style.clipPath, old = style.clip;
        if (old && old !== 'auto' && (style.position === 'absolute' || style.position === 'fixed')) {
          const [t, r, b, l] = old.replace(/^rect\(|\)$/g, '').split(/[\s,]+/).map(parseFloat);
          if (b - t <= 1 || r - l <= 1) return true;
        }
        if (!path || path === 'none') return false;
        const [, shape, inner] = /^([\w-]+)\((.*)\)/.exec(path) || [];
        if (shape === 'inset') {
          const n = inner.split(' round ')[0].trim().split(/\s+/), box = el.getBoundingClientRect();
          const part = (v, size) => parseFloat(v) / (v.endsWith('%') ? 100 : size || 1), [t, r = t, b = t, l = r] = n;
          return part(t, box.height) + part(b, box.height) >= 0.99 || part(l, box.width) + part(r, box.width) >= 0.99;
        }
        if (shape === 'circle' || shape === 'ellipse') return /^0(px|%)?(\s|$)/.test(inner.trim());
        if (shape !== 'polygon') return false;
        const points = inner.split(',').map(p => p.trim().split(/\s+/)).filter(p => p.length === 2);
        return points.length > 0 && [0, 1].some(i => points.every(p => parseFloat(p[i]) === parseFloat(points[0][i])));
      }
      // Whether it may have put what is in it somewhere else: then each text in it is asked where it is.
      function shifts(style) {
        const far = v => Math.abs(parseFloat(v)) > (String(v).endsWith('%') ? 90 : 200), place = style.position;
        return place === 'absolute' || place === 'fixed' || style.transform !== 'none' || (style.translate || 'none') !== 'none' || (style.scale || 'none') !== 'none' ||
          style.textIndent !== '0px' && far(style.textIndent) || parseFloat(style.marginLeft) < -200 || parseFloat(style.marginTop) < -200 ||
          place === 'relative' && (far(style.left) || far(style.top));
      }
      // `el`: what the text stands in. `shifted`: one around it, or itself, shifts.
      function unseen(node, el, style, shifted) {
        let hid = parseFloat(style.fontSize) < 2;
        if (!hid && /^rgba\(.*, 0\)$|\/ 0\)$/.test(style.webkitTextFillColor || style.color) && style.textShadow === 'none' && !(parseFloat(style.webkitTextStrokeWidth) > 0)) {
          // A gradient cut out by the letters is painted by the ground of one around them.
          hid = true;
          for (let n = el; n && hid; n = up(n)) { const s = styleOf(n); if ((s.webkitBackgroundClip || s.backgroundClip || '').includes('text')) hid = false; }
        }
        if (!hid && shifted) {
          const range = node.ownerDocument.createRange();
          range.selectNodeContents(node);
          hid = away(el, style, range.getBoundingClientRect());
        }
        if (hid) for (let n = el; n; n = up(n)) if (going(n, k => MOVES.some(name => k[name] !== undefined))) return false;
        return hid;
      }
      // The low boxes around a text that show only a part of what is in them, from the inside out. One that is half as high as the window
      // may be the page's own frame, which a script scrolls, and what a person scrolls shows the rest.
      function edges(el, style, c) {
        let cuts = c.cuts || null;
        if (/^(inline|contents)$|^table-(row|header|footer|column)/.test(style.display) || isPage(el) || el.localName === 'body') return cuts;
        if (style.position === 'fixed') cuts = null;
        // It is cut by the box it is placed in and those around that one alone.
        if (style.position === 'absolute') for (let n = up(el); n && cuts; n = up(n)) {
          const s = styleOf(n);
          if (s.position !== 'static' || s.transform !== 'none') break;
          if (cuts.el === n) cuts = cuts.next;
        }
        if (scrolls(style.overflowY)) return null;
        if (!/hidden|clip/.test(style.overflowY) || style.overflowY === 'hidden' && el.scrollHeight <= el.clientHeight + 1 && el.scrollWidth <= el.clientWidth + 1) return cuts;
        const r = el.getBoundingClientRect(), low = r.height < viewOf(el).innerHeight / 2;
        return { el, top: low ? r.top : -Infinity, bottom: low ? r.bottom : Infinity, left: r.left, right: r.right, next: cuts };
      }
      // How many of a text's characters are seen, from its beginning: all, none, or those above the edge of such a box.
      function seenOf(node, c, style) {
        const text = node.data, all = text.length;
        if (!text.trim()) return all;
        if (c.dark || c.el && unseen(node, c.el, style, c.shifted)) return 0;
        if (!c.cuts) return all;
        const range = node.ownerDocument.createRange(), box = (from, to) => { range.setStart(node, from); range.setEnd(node, to); return range.getBoundingClientRect(); };
        let end = text.trimEnd().length;
        const last = end;
        for (let rim = c.cuts; rim && end; rim = rim.next) {
          const r = box(0, end), edge = rim.bottom - 4;
          if (r.height < 1) return all;
          // A slide beside the one that is shown, of which the page itself says that it isn't.
          if (r.bottom <= rim.top + 4 || c.quiet && (r.right <= rim.left + 1 || r.left >= rim.right - 1)) { end = 0; break; }
          if (r.bottom <= rim.bottom + 1) continue;
          let low = 0, high = end;
          while (low < high) { const mid = (low + high) >> 1; if (box(mid, end).top >= edge) high = mid; else low = mid + 1; }
          end = low;
        }
        if (end >= last) return all;
        // What moves by itself just now shows the rest.
        for (let n = c.el; n; n = up(n)) if (going(n, k => MOVES.some(name => k[name] !== undefined) || k.height !== undefined || k.maxHeight !== undefined)) return all;
        return end;
      }
      // What a page keeps from screen readers is often there to be seen, as a price drawn in pieces beside one to be read out. Not so what
      // lies behind a dialog or on another slide, which has controls, nor the name of an icon that a font draws.
      const keptQuiet = (el, style, c) => (c.quiet || el.getAttribute('aria-hidden') === 'true') &&
        (!c.quiet && (el.matches(CONTROLS) || !!el.querySelector(CONTROLS)) || /icon|glyph|symbol/i.test(style.fontFamily.split(',')[0]));
      // What hides an element or what is in it, asked of all around it: past the limit of a list nobody has asked on the way.
      function standing(el) {
        const line = [];
        for (let n = el; n; n = up(n)) line.unshift(n);
        return line.reduce((c, n) => { const s = styleOf(n); return { dark: c.dark || veils(n, s), shifted: c.shifted || shifts(s), cuts: edges(n, s, c) }; }, { dark: false, shifted: false, cuts: null });
      }
      // A heading none of whose words is seen.
      function hushed(el, shifted, cuts) {
        const words = el.ownerDocument.createTreeWalker(el, 4);
        let any = false;
        for (let node, i = 0; i < 20 && (node = words.nextNode());) {
          if (!node.data.trim()) continue;
          i++; any = true;
          let hid = false, moved = shifted;
          for (let n = node.parentElement; n && n !== el && !hid; n = up(n)) { const s = styleOf(n); hid = shut(n, s) || veils(n, s); moved = moved || shifts(s); }
          if (!hid && seenOf(node, { el: node.parentElement, shifted: moved, cuts }, styleOf(node.parentElement)) > 0) return false;
        }
        return any;
      }
      // Where no scrolling brings it, or drawn without a size.
      function away(el, style, r) {
        // It has a size, and is drawn without one.
        if (r.width < 1 || r.height < 1) return el.offsetWidth > 1 && el.offsetHeight > 1;
        const view = viewOf(el), doc = el.ownerDocument;
        // What keeps its place on the screen is not brought back by the page's scroll.
        let still = false;
        if (r.right <= 0 || r.bottom <= 0) for (let n = el; n && !still; n = up(n)) still = styleOf(n).position === 'fixed';
        if (!reached(el, r.right + (still ? 0 : view.scrollX), r.bottom + (still ? 0 : view.scrollY))) return true;
        // Pushed out of the box it stands in, as the words under a picture that takes their place.
        if (style.textIndent !== '0px' && /hidden|clip/.test(style.overflowX)) { const box = el.getBoundingClientRect(); if (r.left >= box.right || r.right <= box.left) return true; }
        if (r.left < view.innerWidth && r.top < view.innerHeight) return false;
        for (let n = el, s; n && n !== doc.body && n !== doc.documentElement; n = up(n)) {
          s = styleOf(n);
          if (r.left >= view.innerWidth ? scrolls(s.overflowX) && n.scrollWidth > n.clientWidth : scrolls(s.overflowY) && n.scrollHeight > n.clientHeight) return false;
          if (s.position === 'fixed') return true;
        }
        if (r.left < view.innerWidth) return false;
        return [doc.documentElement, doc.body].some(n => n && /hidden|clip/.test(styleOf(n).overflowX)) || r.left + view.scrollX >= rootOf(doc).scrollWidth;
      }
      // Whether the line breaks of its text are lines on the page.
      const keeps = style => /^(pre|break-spaces)/.test(style.whiteSpace || '') || /^(preserve$|preserve-breaks|break-spaces)/.test(style.whiteSpaceCollapse || '');
      // The page's text in lines, as drawn: shadow roots, readable frames, no hidden parts, no form values.
      // `all`: what no person sees is in it too, unmarked, as to wait for a text.
      function lines(root, heads, all) {
        const out = [];
        // `dim`: the letters of the last line, if nobody sees it.
        let run = '', dim = '';
        const flush = () => {
          if (!run) return;
          const t = marked(clean(run)), hid = run.includes(HID) && t.startsWith('[not visible] '), same = hid ? letters(t.slice(14)) : '';
          run = '';
          if (!t) return;
          // The copy for screen readers of what is there to be seen: one of the two is enough.
          if (same && out.length && letters(out[out.length - 1]).includes(same)) return;
          if (!hid && dim && letters(t).includes(dim) && !(heads && heads.has(out.length))) out.pop();
          dim = same;
          out.push(t);
        };
        // Preformatted text, such as a stack trace in a dev server's error overlay, keeps its lines.
        const visit = (node, c) => {
          const type = node.nodeType;
          if (type === 3) {
            if (c.invisible) return;
            const text = node.data, end = all ? text.length : seenOf(node, c, c.style);
            if (!c.pre) { run += halves(text, end); return; }
            let from = 0;
            for (const part of text.split('\n')) { if (from) flush(); run += halves(part, Math.max(0, end - from)); from += part.length + 1; }
            return;
          }
          if (type === 9 || type === 11) { for (const k of node.childNodes) visit(k, c); return; }
          if (type !== 1) return;
          const el = node, tag = el.localName;
          if (SKIP.has(tag) || tag === 'svg' || tag === 'select' || tag === 'textarea') return;
          const style = styleOf(el);
          if (!style || style.display === 'none' || el.hasAttribute('inert') || keptQuiet(el, style, c)) return;
          if (tag !== 'body' && tag !== 'html' && shut(el, style)) return;
          if (tag === 'br') { flush(); return; }
          // Of a price drawn in pieces the small ones stand apart.
          const quiet = c.quiet || el.getAttribute('aria-hidden') === 'true', block = isBlock(style), box = isBox(style) || quiet && tag === 'sup';
          if (block) flush();
          const dark = c.dark || !all && veils(el, style);
          if (tag === 'iframe' || tag === 'frame') {
            if (!shows(el, style)) return;
            const doc = frameDoc(el);
            flush();
            if (doc) visit(doc.body || doc.documentElement, { dark });
            else out.push('[frame ' + cut(el.src || attr(el, 'src') || 'about:blank', LINE) + ': not readable]');
            flush();
            return;
          }
          // Where each heading's line is, for a part of the text.
          if (heads && heading(el)) heads.add(out.length);
          if (box) run += ' ';
          const inner = { invisible: style.visibility !== 'visible', pre: keeps(style), dark, shifted: c.shifted || !all && shifts(style), cuts: all ? null : edges(el, style, c), quiet, el, style };
          if (style.contentVisibility !== 'hidden') for (const k of kids(el)) visit(k, inner);
          if (box) run += ' ';
          if (block) flush();
        };
        // Of a part alone, what is around it hides it too.
        visit(root, all || !up(root) ? {} : standing(up(root)));
        flush();
        return out;
      }
      // What is in view and was not given before, for a scroll's reply: whole paragraphs, in page order, as readText has them. Nothing
      // counts as given that was in no reply. `known`: the lines the agent has from the page's list, which cuts long ones. `peek`: all
      // that is in view, given or not, to look for a text in it. `forget`: the reply never went out. What has no room any more stays
      // for the next call. A list that uses its rows again writes other words into the same nodes: those are new. `from`: where the
      // scroll was when it was read last. On a busy Mac a wheel can arrive after the app has given it up and moved the page itself:
      // then the page is further than one screen, and it goes back to where the next one begins (`far`), so that nothing between is
      // passed by unread.
      // A paragraph longer than a whole reply, as a text file or a log in one <pre>, is given in pieces, by lines where it has some:
      // `begun` has what of it was given so far, by its first piece of text. What is added to such a text later is given alone.
      // `given`: a text as it was then, and how much of it was seen. `spoken`: what an element said that has nothing but that text.
      let given = new WeakMap(), begun = new WeakMap(), spoken = new WeakMap();
      const BREAK = '\ufdd2';
      // The parts of the page that a reply has said scroll by themselves.
      let offered = new WeakSet();
      // Whether one has said that it leaves out what can't be seen.
      let hinted = false;
      function viewed(a) {
        if (a.forget) { given = new WeakMap(); spoken = new WeakMap(); begun = new WeakMap(); offered = new WeakSet(); hinted = false; return { lines: [], more: false }; }
        const had = new Set(a.known || []);
        const mover = scrolling && live(scrolling) ? scrolling : document.scrollingElement || document.documentElement, now = held(false);
        const at = a.across ? now.left : now.top, screen = a.across ? now.width : now.height;
        const limit = Math.max(1, (a.limit | 0) || 6000), out = [], boxes = [];
        let size = 0, more = false, hid = false, run = '', nodes = [], probing = false, unread = false;
        const rows = new Set(), has = p => { const g = given.get(p.node); return !!g && g.data === p.node.data && g.upTo >= p.upTo; };
        // A list that uses its rows again, or a table that shows its next page in them, writes other words into the same places and leaves
        // the ones that are the same: such a row is another row, and nothing of it was given.
        const renew = el => {
          let row = null;
          for (let n = el, i = 0; n && i < 7 && n !== mover && n.localName !== 'body' && n.getBoundingClientRect().height <= now.height / 3; n = up(n), i++) {
            row = n;
            if (n.matches('tr,[role=row],li,[role=listitem],article')) break;
          }
          if (!row || rows.has(row)) return;
          rows.add(row);
          const walk = row.ownerDocument.createTreeWalker(row, 4), words = [];
          for (let t; (t = walk.nextNode());) if (t.data.trim() && words.push(t) > 80) return;
          const other = t => {
            const g = given.get(t), p = t.parentElement;
            if (g) return g.data !== t.data && !(begun.has(t) && t.data.startsWith(g.data));
            return !!p && p.childNodes.length === 1 && spoken.has(p) && spoken.get(p) !== t.data;
          };
          if (!words.some(other)) return;
          // What stands still while the page goes by, as a header with a clock, is no row of a list.
          for (let n = row; n && n !== mover; n = up(n)) if (/^(fixed|sticky)$/.test(styleOf(n).position)) return;
          for (const t of words) { given.delete(t); begun.delete(t); }
        };
        // A part in view that scrolls by itself, and has more than is in view of it.
        const offer = (el, inner, clip) => {
          if (probing || a.peek || boxes.length > 2 || offered.has(el) || inner.clientHeight < 60 || inner.scrollHeight - inner.clientHeight < 40) return;
          const r = el.getBoundingClientRect(), above = inner.scrollTop > 2, below = inner.scrollTop + inner.clientHeight < inner.scrollHeight - 2;
          if (Math.min(r.bottom + clip.dy, clip.bottom) - Math.max(r.top + clip.dy, clip.top) < 20 || r.width < 40 || !shows(el)) return;
          offered.add(el);
          boxes.push({ ref: refFor(el), frame: inner !== el, above, below });
        };
        const across = (part, from, to) => {
          const range = part.node.ownerDocument.createRange();
          if (to === undefined) range.selectNodeContents(part.node); else { range.setStart(part.node, from); range.setEnd(part.node, to); }
          const r = range.getBoundingClientRect();
          return { top: r.top + part.clip.dy, bottom: r.bottom + part.clip.dy, drawn: r.width > 0 && r.height > 0 };
        };
        const seen = part => {
          const r = across(part);
          return r.drawn && r.bottom > part.clip.top + 2 && r.top < part.clip.bottom - 2;
        };
        // Of a paragraph longer than a reply, the lines that are in view.
        const inView = mine => mine.map(part => {
          const text = part.node.data.slice(0, part.upTo);
          if (part.blank) return text;
          if (!seen(part)) return '';
          // The least number from `low` on for which it is so. It is so for all after it.
          const least = (low, high, so) => { while (low < high) { const mid = (low + high) >> 1; if (so(mid)) high = mid; else low = mid + 1; } return low; };
          const first = least(1, text.length, n => across(part, 0, n).bottom > part.clip.top + 2) - 1;
          const last = least(first + 1, text.length, n => n >= text.length || across(part, n, text.length).top >= part.clip.bottom - 2);
          return text.slice(part.pre ? text.lastIndexOf('\n', first - 1) + 1 : first, last);
        }).join('');
        const tidy = (text, pre) => clean(pre ? text.replace(/\r\n?|\n/g, BREAK) : text).split(BREAK).map(l => l.trim()).filter(Boolean).join('\n');
        // As much of a text as there is room for: whole lines, else whole words.
        const piece = (text, room) => {
          const line = text.lastIndexOf('\n', room);
          if (line > room / 2) return line;
          const word = text.lastIndexOf(' ', room - 2);
          if (word > room / 2) return word;
          const code = text.charCodeAt(room - 3);
          return Math.max(1, code >= 0xd800 && code < 0xdc00 ? room - 3 : room - 2);
        };
        const flush = () => {
          if (probing) {
            unread = unread || nodes.some(p => !p.blank && !has(p) && seen(p));
            run = ''; nodes = [];
            return;
          }
          const mine = nodes, text = tidy(run, false), first = mine.find(p => !p.blank);
          run = ''; nodes = [];
          if (more || !text || !first || !mine.some(p => !p.blank && seen(p))) return;
          if (!a.peek && !a.glimpse) renew(up(first.node));
          if (!a.peek && mine.every(p => p.blank || has(p))) return;
          const flat = text.replace(/\n/g, ' '), long = text.length > WHOLE;
          if (a.peek) {
            // So much at once is no page that anybody reads, and all of it goes to the app.
            if (size > limit) { more = true; return; }
            out.push(long ? clean(inView(mine)) : flat); size += out[out.length - 1].length;
            return;
          }
          // A scroll to some words in it: what is in view of it, which does not count as given.
          if (long && a.glimpse) {
            const now = tidy(inView(mine), first.pre);
            if (size && size + now.length > limit) { more = true; return; }
            out.push(...cut(now, limit).split('\n')); size += now.length + 1;
            return;
          }
          const sofar = begun.get(first.node), from = sofar && text.startsWith(sofar) ? sofar.length : 0;
          if (from || !had.has(flat)) {
            const on = from > 0 && from < text.length && text[from] !== '\n' ? '… ' : '', left = on + text.slice(from).trim();
            // What does not fit is for the next reply, whole. Only a paragraph longer than a whole reply (`empty`: nothing is in this
            // one yet) is given in pieces.
            if (size + left.length > limit) {
              more = true;
              if (size || !a.empty) return;
              const end = piece(left, limit), cutUp = left[end] !== '\n';
              out.push(...(left.slice(0, end) + (cutUp ? ' …' : '')).split('\n')); size += end;
              begun.set(first.node, text.slice(0, text.length - (left.length - end)));
              return;
            }
            if (left) { out.push(...left.split('\n')); size += left.length + 1; }
          }
          if (from || first.pre) begun.set(first.node, text);
          for (const p of mine) if (!p.blank) {
            given.set(p.node, { data: p.node.data, upTo: p.upTo });
            const at = p.node.parentElement;
            if (at && at.childNodes.length === 1) spoken.set(at, p.node.data);
          }
        };
        // `clip`: the part of the viewport that is left inside the boxes that cut off what they hold. `dy`: where a frame starts.
        const visit = (node, clip, c) => {
          const type = node.nodeType;
          if (type === 3) {
            if (c.invisible) return;
            const { pre } = c, upTo = seenOf(node, c, c.style), text = node.data.slice(0, upTo);
            // What can't be seen did not come into view.
            if (upTo < node.data.length) hid = hid || !probing;
            if (!upTo && node.data) return;
            run += pre ? text.replace(/\r\n?|\n/g, BREAK) : text;
            nodes.push({ node, clip, pre, upTo, blank: !text.trim() });
            return;
          }
          if (type === 9 || type === 11) { for (const k of node.childNodes) visit(k, clip, c); return; }
          if (type !== 1) return;
          const el = node, tag = el.localName;
          if (SKIP.has(tag) || tag === 'svg' || tag === 'select' || tag === 'textarea') return;
          const style = styleOf(el);
          if (!style || style.display === 'none' || el.hasAttribute('inert') || keptQuiet(el, style, c)) return;
          if (tag !== 'body' && tag !== 'html' && shut(el, style)) return;
          if (tag === 'br') { flush(); return; }
          // Of a price drawn in pieces the small ones stand apart.
          const quiet = c.quiet || el.getAttribute('aria-hidden') === 'true', block = isBlock(style), box = isBox(style) || quiet && tag === 'sup';
          if (block) flush();
          const dark = c.dark || veils(el, style);
          if (block && tag !== 'body' && tag !== 'html') {
            // A block out of view that nothing sticks out of has nothing to give, and most of a long page is that.
            const r = el.getBoundingClientRect();
            if (r.height > 0 && el.scrollHeight <= r.height + 1 && (r.bottom + clip.dy < clip.top || r.top + clip.dy > clip.bottom)) return;
            if (el !== mover && !dark && scrolls(style.overflowY)) offer(el, el, clip);
            if (style.overflowY !== 'visible') clip = { dy: clip.dy, top: Math.max(clip.top, r.top + clip.dy), bottom: Math.min(clip.bottom, r.bottom + clip.dy) };
          }
          if (tag === 'iframe' || tag === 'frame') {
            const there = shows(el, style), doc = there && frameDoc(el);
            flush();
            // One of another site can't be read: said once, where it comes into view.
            if (there && !doc && !dark && !probing && !a.peek && !more && !offered.has(el)) {
              const r = el.getBoundingClientRect(), words = '[frame ' + cut(el.src || attr(el, 'src') || 'about:blank', LINE) + ': not readable]';
              if (r.width >= 40 && Math.min(r.bottom + clip.dy, clip.bottom) - Math.max(r.top + clip.dy, clip.top) >= 20) {
                if (size + words.length > limit) more = true; else { offered.add(el); out.push(words); size += words.length + 1; }
              }
            }
            if (doc) {
              const inner = framed(el);
              if (inner && !dark) offer(el, inner, clip);
              const r = el.getBoundingClientRect(), dy = clip.dy + frameInset(el)[1];
              visit(doc.body || doc.documentElement, { dy, top: Math.max(clip.top, r.top + clip.dy), bottom: Math.min(clip.bottom, r.bottom + clip.dy) }, { dark });
            }
            flush();
            return;
          }
          if (box) run += ' ';
          const inner = { invisible: style.visibility !== 'visible', pre: keeps(style), dark, shifted: c.shifted || shifts(style), cuts: edges(el, style, c), quiet, el, style };
          if (style.contentVisibility !== 'hidden') for (const k of kids(el)) visit(k, clip, inner);
          if (box) run += ' ';
          if (block) flush();
        };
        // A part that scrolls by itself is read in all its height, also where the window's edge cuts it: it moves by that height.
        const box = now.own && !isPage(mover) ? mover.getBoundingClientRect() : { top: 0, bottom: viewOf(mover).innerHeight };
        // It is read by scrolling in it, and needs no word.
        if (now.own && !a.peek) offered.add(isPage(mover) ? hostFrame(mover.ownerDocument) : mover);
        const front = now.own ? null : topModal(), root = now.own ? mover : front || document.body || document.documentElement;
        // Several screens in one go, as was asked for: whether a text that nobody was given lies between.
        let passed = false;
        // Further than a screen from the last place read: back, if a text that nobody was given lies between the two. A page that snaps to
        // its sections may leave a strip that no scrolling shows.
        if (typeof a.from === 'number' && Math.abs(at - a.from) > screen + 2) {
          const by = at - a.from;
          probing = true;
          if (!a.across) { visit(root, by > 0 ? { dy: 0, top: box.top + screen - by, bottom: box.top } : { dy: 0, top: box.top + screen, bottom: box.top - by }, {}); flush(); }
          probing = false;
          if (a.passing) passed = unread;
          else if (a.across || unread) {
            mover.scrollTo({ [a.across ? 'left' : 'top']: a.from + Math.sign(by) * screen * (a.back || 0.85), behavior: 'instant' });
            return { lines: [], more: false, at: a.from, far: true };
          }
        }
        visit(root, { dy: 0, top: box.top, bottom: box.bottom }, {});
        flush();
        const first = hid && !a.peek && !hinted;
        if (first) hinted = true;
        // A line that reads as one of the app's own, with the ref of a control.
        const own = /^\s*(?:[-+~] )+.*\[(?:t\d+:)?e\d+\]/;
        return { lines: a.peek ? out : out.map(l => own.test(l) ? '\\' + l : l), more, at, far: passed, boxes, hid: first, front: front && !a.peek ? refFor(front) : undefined };
      }
      // The parts of the text with some words: a line that has them under its heading, or all that stands under a heading
      // that has them. The words as they are, else lines that have each of them.
      function passages(root, given, limit) {
        const heads = new Set(), all = lines(root, heads), q = fold(given), words = wordsOf(given);
        if (!q) return '';
        let hits = [];
        all.forEach((l, i) => { if (fold(l).includes(q)) hits.push(i); });
        if (!hits.length && words.length > 1) all.forEach((l, i) => { const has = fold(l); if (words.every(w => has.includes(w))) hits.push(i); });
        const out = [], used = new Set();
        let size = 0, more = 0;
        const add = (i, text) => { if (used.has(i)) return; used.add(i); out.push([i, text]); size += text.length; };
        // Around the words, in a paragraph longer than a few lines.
        const part = l => {
          if (l.length <= 500) return l;
          const at = Math.max(0, fold(l).indexOf(q) - 200);
          return (at ? '…' : '') + cut(l.slice(at), 500);
        };
        for (const i of hits) {
          if (size > limit) { more++; continue; }
          let head = i;
          while (head >= 0 && !heads.has(head)) head--;
          if (head >= 0) add(head, all[head]);
          if (head === i) for (let j = i + 1; j < all.length && !heads.has(j) && size <= limit; j++) add(j, cut(all[j], 500));
          else add(i, part(all[i]));
        }
        out.sort((p, r) => p[0] - r[0]);
        const text = out.map(([i, l], n) => (n && out[n - 1][0] < i - 1 ? '…\n' : '') + l).join('\n');
        return more ? text + `\n… ${more} more lines have it.` : text;
      }
      function readText(a) {
        const limit = Math.max(1, (a.limit | 0) || 6000);
        const root = a.scope ? resolve(a.scope) : (document.body || document.documentElement);
        if (a.find) return passages(root, a.find, Math.min(limit, 2400));
        const all = lines(root).join('\n');
        if (all.length <= limit) return all;
        const points = Array.from(all);
        if (points.length <= limit) return all;
        let head = points.slice(0, limit).join('');
        const end = head.lastIndexOf('\n');
        if (end > limit * 0.8) head = head.slice(0, end);
        return head + `\n… cut at ${Array.from(head).length} of ${points.length} characters: use scope, or a larger amount.`;
      }
      function contains(a) {
        const wanted = fold(a.text || '');
        return !wanted || fold(lines(document.body || document.documentElement, null, true).join(' ')).includes(wanted);
      }
      function itemFor(el) {
        const style = styleOf(el), parent = up(el);
        if (el.localName === 'iframe' || el.localName === 'frame') {
          if (!frameDoc(el)) { const [dx, dy] = offsetOf(el); return unreadable(el, dx, dy); }
        }
        let kind = style ? classify(el, el.localName, style, { control: false, style: parent ? styleOf(parent) : null }) : null;
        if (!kind || kind === 'group') kind = 'control';
        const [dx, dy] = offsetOf(el);
        return describe(el, kind, dx, dy, true);
      }
      function focused() {
        active = deepActive();
        const el = active;
        if (!el || el.localName === 'body' || el.localName === 'html' || el.localName === 'iframe' || el.localName === 'frame') return null;
        const item = itemFor(el);
        item.ref = refFor(el);
        return item;
      }
      function element(a) {
        active = deepActive();
        const el = resolve(a.ref), item = itemFor(el);
        item.ref = refFor(el);
        return item;
      }
      function showing(a) {
        const el = resolve(a.ref);
        return shows(el) && !blocked(el, true);
      }
      // Whether a field holds exactly this text. What a snapshot shows of its value is tidied and shortened.
      function holds(a) {
        const el = controlOf(resolve(a.ref)), lines = s => String(s == null ? '' : s).replace(/\r\n?/g, '\n');
        return typeof el.value === 'string' && lines(el.value) === lines(a.text);
      }
      // Of each of these fields: whether it shows suggestions of the page's own and may want one of them, which in a search
      // it does not, and how often the words around it, up to the next field, have the text it is given.
      const ANY_FIELD = 'input:not([type=hidden]), select, textarea, [contenteditable]';
      function around(a) {
        return (a.refs || []).map((ref, i) => {
          let el;
          try { el = controlOf(resolve(ref)); } catch (_) { return { offers: false, free: false, named: 0 }; }
          let box = el;
          for (let n = up(el), k = 0; n && n.nodeType === 1 && k < 6 && n.querySelectorAll(ANY_FIELD).length < 2; n = up(n), k++) box = n;
          const text = fold((a.texts || [])[i] || ''), named = text && box !== el ? fold(lines(box).join(' ')).split(text).length - 1 : 0;
          const own = el.localName === 'select' || el.hasAttribute('list') || el.type === 'search' || !!el.closest('[role=search], search');
          return { named, free: own, offers: !own && (roleOf(el) === 'combobox' || /^(list|both)$/.test(el.getAttribute('aria-autocomplete') || '') || el.getAttribute('aria-haspopup') === 'listbox') };
        });
      }
      // Puts the caret at the end of a field's text, where typing goes on. False where only a key can, as in a field for a
      // number or an email address, which takes no selection from a script.
      function toEnd(a) {
        const el = controlOf(resolve(a.ref)), at = deepActive();
        if (at !== el && !within(at, el)) return true;
        if (el.isContentEditable) {
          const range = el.ownerDocument.createRange(), selection = (viewOf(el) || window).getSelection();
          range.selectNodeContents(el);
          range.collapse(false);
          selection.removeAllRanges();
          selection.addRange(range);
          return true;
        }
        if (typeof el.value !== 'string' || !el.value) return true;
        try { el.setSelectionRange(el.value.length, el.value.length); return true; } catch (e) { return false; }
      }
      // Whether the page shows a text, an element or both, told as soon as it does, or after `limit` milliseconds without.
      // It looks when the page changes, at most every 50 ms on one that changes all the time. What changes without a word
      // to the observer, as a style sheet that comes in or a frame's own page does, is seen at the end.
      function comes(a) {
        const met = () => (!a.text || contains(a)) && (!a.ref || showing(a));
        if (met()) return true;
        return new Promise((done, fail) => {
          let last = performance.now(), next = 0;
          const over = settle => { observer.disconnect(); clearTimeout(next); clearTimeout(end); settle(); };
          const look = final => {
            next = 0;
            last = performance.now();
            let there;
            try { there = met(); } catch (e) { over(() => fail(e)); return; }
            if (there || final) over(() => done(there));
          };
          const observer = new MutationObserver(() => {
            if (!next) next = setTimeout(look, Math.max(0, last + 50 - performance.now()), false);
          });
          observer.observe(document, { subtree: true, childList: true, characterData: true, attributes: true });
          const end = setTimeout(look, Math.max(0, a.limit | 0), true);
        });
      }
      // Where an element is now, as target has it but without scrolling to it: for the outline round what the agent
      // clicked, when the click moved it. Null when it is gone or hidden.
      function placed(a) {
        let el;
        try { el = resolve(a.ref); } catch (e) { return null; }
        const control = controlOf(el);
        let aim = el;
        if (aim === control && !visibleControl(control) && control.labels) {
          const label = Array.from(control.labels).find(visibleControl);
          if (label) aim = label;
        }
        const style = styleOf(aim);
        if (!style || style.visibility !== 'visible' || !shows(aim)) return null;
        const [dx, dy] = offsetOf(aim), width = innerWidth, height = innerHeight;
        let rect = null;
        for (const r of aim.getClientRects()) {
          if (r.width <= 1 || r.height <= 1) continue;
          if (!rect) rect = r;
          const x = r.left + r.width / 2 + dx, y = r.top + r.height / 2 + dy;
          if (x >= 0 && y >= 0 && x < width && y < height) { rect = r; break; }
        }
        rect = rect || boxOf(aim);
        if (!rect) return null;
        return { x: round(rect.left + rect.width / 2 + dx), y: round(rect.top + rect.height / 2 + dy), width: round(rect.width), height: round(rect.height) };
      }

      // The part of the page that a scroll moves, kept until the next one is asked for. With a ref, the nearest part around
      // that element that scrolls the way that is asked for. Without, what a wheel over the middle of the page moves; and
      // where that and the page itself have no more that way, the largest part in view that has.
      // A frame is a part of the page too: its own page scrolls in it.
      let scrolling = null;
      const rootOf = doc => doc.scrollingElement || doc.documentElement;
      // The parent on the page as drawn, out of a frame too.
      const over = n => up(n) || (n.ownerDocument !== document ? hostFrame(n.ownerDocument) : null);
      // The page of a frame that scrolls by itself. Nil for one that doesn't, and for one that can't be read.
      function framed(frame) {
        const doc = frame.localName === 'iframe' || frame.localName === 'frame' ? frameDoc(frame) : null, root = doc && rootOf(doc);
        return !root || frame.scrolling === 'no' || fast(doc) ? null : root;
      }
      // A page that nobody scrolls, as an application's whose parts do. A script still can.
      function fast(doc) {
        const shut = el => { const s = el && styleOf(el); return !!s && (s.overflowY === 'hidden' || s.overflowY === 'clip'); };
        return shut(doc.documentElement) || shut(doc.body) && styleOf(doc.documentElement).overflowY === 'visible';
      }
      function room(el, dx, dy) {
        const down = dy > 0 ? el.scrollTop + el.clientHeight < el.scrollHeight - 1 : el.scrollTop > 0;
        const right = dx > 0 ? el.scrollLeft + el.clientWidth < el.scrollWidth - 1 : el.scrollLeft > 0;
        return (dy !== 0 && down) || (dx !== 0 && right);
      }
      function sways(el, dy) {
        const style = styleOf(el);
        if (!style || el.localName === 'textarea' || el.localName === 'select') return false;
        if (isPage(el)) {
          const frame = hostFrame(el.ownerDocument);
          return !!frame && framed(frame) === el && (dy !== 0 ? el.scrollHeight > el.clientHeight + 1 : el.scrollWidth > el.clientWidth + 1);
        }
        return dy !== 0 ? scrolls(style.overflowY) && el.scrollHeight > el.clientHeight + 1 : scrolls(style.overflowX) && el.scrollWidth > el.clientWidth + 1;
      }
      function scroller(a) {
        const dx = a.x || 0, dy = a.y || 0, page = document.scrollingElement || document.documentElement;
        scrolling = null;
        if (a.ref) {
          let el = resolve(a.ref);
          // One that is out of view is brought into view first, which is what a direction beside its ref asks for then.
          const r = boxOf(el), [ox, oy] = offsetOf(el), x = r ? r.left + r.width / 2 + ox : -1, y = r ? r.top + r.height / 2 + oy : -1;
          const hit = x >= 0 && y >= 0 && x < innerWidth && y < innerHeight ? deepHit(x, y) : null;
          const inside = (n, of) => { for (; n; n = over(n)) if (n === of) return true; return false; };
          if (!hit || !inside(hit, el) && !inside(el, hit)) return null;
          for (el = framed(el) || el; el; el = over(el)) if (el === page || sways(el, dy)) { scrolling = el; break; }
          return held(false);
        }
        let under = null;
        const middle = deepHit(innerWidth / 2, innerHeight / 2);
        for (let el = middle; el && !under; el = up(el)) if (!isPage(el) && sways(el, dy) && room(el, dx, dy)) under = el;
        // A wheel over a frame would move what is in the frame, and the page goes on by script then.
        const wheel = !middle || middle.ownerDocument === document && middle.localName !== 'iframe' && middle.localName !== 'frame';
        // A page that is held fast may be a little higher than the window all the same: what scrolls in it goes first then.
        if (under || room(page, dx, dy) && !fast(document)) { scrolling = under || page; return held(wheel); }
        let most = 0;
        for (const el of document.querySelectorAll('*')) {
          const part = framed(el) || el;
          if (part === page || !sways(part, dy) || !room(part, dx, dy)) continue;
          const r = el.getBoundingClientRect(), w = Math.min(r.right, innerWidth) - Math.max(r.left, 0), h = Math.min(r.bottom, innerHeight) - Math.max(r.top, 0);
          if (w > 40 && h > 40 && w * h > most && shows(el) && !blocked(el, true)) { most = w * h; scrolling = part; }
        }
        if (!scrolling) scrolling = page;
        return held(scrolling === page);
      }
      // Where it is scrolled to. `wheel`: a wheel over the middle of the page moves it.
      function held(wheel) {
        const el = scrolling && live(scrolling) ? scrolling : document.scrollingElement || document.documentElement;
        const own = el !== (document.scrollingElement || document.documentElement), view = viewOf(el);
        const r = own && !isPage(el) ? el.getBoundingClientRect() : { left: 0, top: 0, width: view.innerWidth, height: view.innerHeight };
        const [dx, dy] = own ? offsetOf(el) : [0, 0];
        return {
          own, wheel: !!wheel, x: round(r.left + dx + r.width / 2), y: round(r.top + dy + r.height / 2), left: el.scrollLeft, top: el.scrollTop,
          full: el.scrollHeight, across: el.scrollWidth, height: own ? el.clientHeight : innerHeight, width: own ? el.clientWidth : innerWidth
        };
      }
      function shift(a) {
        const el = scrolling && live(scrolling) ? scrolling : document.scrollingElement || document.documentElement;
        const x = a.x || 0, y = a.y || 0, left = el.scrollLeft, top = el.scrollTop;
        el.scrollBy({ left: x, top: y, behavior: 'instant' });
        // One that snaps to its sections may have gone back to where it was: then as far as it goes.
        if (el.scrollLeft === left && el.scrollTop === top && room(el, x, y)) {
          el.scrollTo({ left: x > 0 ? el.scrollWidth : x < 0 ? 0 : left, top: y > 0 ? el.scrollHeight : y < 0 ? 0 : top, behavior: 'instant' });
        }
        return held(false);
      }

      // What the page tells the person without a control, for the replies to actions: live regions (status, alert,
      // log, aria-live), the message tied to an invalid field, an open dialog's text without its controls. And what
      // says that it is still busy: aria-busy, a progress bar. Through shadow roots and readable frames.
      const LIVE = new Set(['status', 'alert', 'log']), SAID = 12, BUSY = 3;
      function bare(root) {
        let out = '', budget = 3000;
        const visit = n => {
          if (out.length > 600 || --budget < 0) return;
          const type = n.nodeType;
          if (type === 3) { out += n.data; return; }
          if (type === 9 || type === 11) { for (const k of n.childNodes) visit(k); return; }
          if (type !== 1) return;
          const tag = n.localName;
          if (SKIP.has(tag) || SEALED.has(tag) || tag === 'svg') return;
          if (n !== root && n.matches(CONTROLS)) return;
          const style = styleOf(n);
          if (!style || style.display === 'none' || style.visibility !== 'visible' || n.getAttribute('aria-hidden') === 'true') return;
          const apart = isBlock(style) || isBox(style) || tag === 'br';
          if (apart) out += ' ';
          for (const k of kids(n)) visit(k);
          if (apart) out += ' ';
        };
        visit(root);
        return clean(out);
      }
      // What a step changes that no list of the page shows: classes, styles, another picture, where the page stands, the field
      // that has the focus, what a canvas shows, and a form that the page itself would not send. A step begins just before the
      // mouse goes down or the key does (`target`, `watch`), and `notices` tells what was seen since.
      // What moves by itself is not the step's doing: what changed again and again since the last reply, when nobody did
      // anything, or does so within the step, as an animation that a script draws. A text whose figures alone change, as a clock's,
      // is told by the hub as what it is (`movers`); where it is not known yet whether it goes on, `proof` looks for a moment.
      const look = (() => {
        // What the lists show of an element, or what nobody sees.
        const LISTED = /^(aria-.*|on.*|value|disabled|checked|selected|href|tabindex|role|id|open|name|type|for|placeholder|title|alt|readonly|required|maxlength|autocomplete|nonce)$/;
        const MOST = 400, IDLE = 3000, OFTEN = 3;
        // How soon after the mouse or a key a change is that step's own, how long a text is watched to see whether it goes on, and how
        // long a page is so new that its clocks may only begin.
        const AT_ONCE = 60, PROOF = 1200, NEW = 4000, SHADE = 6;
        // The texts that change by themselves, and those that were watched and don't.
        const movers = new Set(), steady = new WeakSet();
        let struck = -1e9, stirred = false, doubt = [], pending = [];
        let watcher = null, seen = new Map(), texts = new Map(), moving = new Map(), told = 0, begun = false, refused = [], sent = false, place = [0, 0], held = null, aimed = null, drawn = [], roots = [];
        const moves = (el, key) => { const keys = moving.get(el); return !!keys && keys.has(key); };
        // A text that was written: what stood there before, and the nodes that have it now. The lists leave out a text that is a
        // control's name again, as "next" under a button "Next", and cut a long line, whose end may be all that grew.
        const wrote = m => {
          const el = m.type === 'characterData' ? m.target.parentElement : m.target;
          if (!el || el.nodeType !== 1 || SKIP.has(el.localName)) return;
          let at = texts.get(el);
          if (!at) {
            if (texts.size >= 40) return;
            const before = m.type === 'characterData' ? m.oldValue || '' : Array.from(m.removedNodes, n => n.textContent || '').join(' ');
            texts.set(el, at = { was: before.slice(0, 4000), nodes: new Set(), times: 0, after: 0, alike: true, born: false, late: false, last: clean(before.slice(0, 4000)) });
          }
          at.times++; at.after++;
          if (m.type === 'characterData') at.nodes.add(m.target); else for (const n of m.addedNodes) if (at.nodes.size < 40) at.nodes.add(n);
          const now = present(at);
          if (now !== at.last && (figures(now) !== figures(at.last) || !/\d/.test(now))) {
            // A clock that is there and has said nothing yet.
            if (/\d/.test(now) && !/\d/.test(at.last) && !at.born) at.born = true; else at.alike = false;
          }
          at.last = now;
          if (performance.now() - struck > AT_ONCE) at.late = true;
        };
        const figures = text => text.replace(/\d+/g, '0');
        const present = at => clean(Array.from(at.nodes).filter(n => n.isConnected && !(n.nodeType === 1 && SKIP.has(n.localName))).map(n => n.textContent || '').join(' ').slice(0, 4000));
        // What such a text says now, or what it says at its end where only that is new. Empty when it is what it was.
        const written = (el, at) => {
          if (!shows(el) || blocked(el, true)) return '';
          const now = present(at), was = clean(at.was);
          if (!now || now === was) return '';
          const grew = was && now.startsWith(was) ? now.slice(was.length).trim() : '';
          return grew && now.length > 100 ? '… ' + cut(grew, 140) : guard(cut(now, 140));
        };
        const take = list => {
          if (told && list.length) stirred = true;
          // From here on it is enough to know that something changed.
          if (told && performance.now() - told > IDLE) { if (list.length) stop(); return; }
          for (const m of list) {
            if (m.type !== 'attributes') { wrote(m); continue; }
            const key = m.attributeName;
            if (LISTED.test(key) && m.target.localName !== 'link') continue;
            let keys = seen.get(m.target);
            if (!keys) { if (seen.size >= MOST) continue; seen.set(m.target, keys = new Map()); }
            const at = keys.get(key);
            if (at) { at.times++; at.after++; } else keys.set(key, { old: m.oldValue, times: 1, after: 1 });
          }
        };
        const stop = () => { if (watcher) watcher.disconnect(); watcher = null; };
        const start = () => { if (watcher) return; watcher = new MutationObserver(take); heed(document); for (const root of roots) if (root.isConnected || root.nodeType === 9) heed(root); };
        // A text that changes by itself, with the control it belongs to, if any.
        const named = list => Array.from(list).filter(el => el.isConnected && shows(el) && !blocked(el, true)).slice(0, 8).map(el => {
          let ref = null;
          for (let n = el, i = 0; n && i < 6 && !ref; n = up(n), i++) if (n.nodeType === 1 && refs.has(n)) ref = refs.get(n);
          return { now: clean((el.textContent || '').slice(0, 400)), ref };
        }).filter(m => m.now);
        const news = () => {
          const said = [];
          for (const [el, at] of texts) {
            if (said.length >= 5 || !el.isConnected || at.times > OFTEN || moves(el, '#text') || movers.has(el)) continue;
            const text = written(el, at);
            if (text && !said.includes(text)) said.push(text);
          }
          return said;
        };
        for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click', 'dblclick', 'contextmenu', 'keydown', 'keyup', 'input', 'change', 'submit'])
          addEventListener(type, () => { struck = performance.now(); }, { capture: true, passive: true });
        const heed = root => { try { watcher.observe(root, { subtree: true, attributes: true, attributeOldValue: true, childList: true, characterData: true, characterDataOldValue: true }); } catch (e) {} };
        // A small copy of each canvas. It is read only when nothing else was seen, as that takes the longest.
        const copies = () => Array.from(document.getElementsByTagName('canvas')).filter(c => c.width && c.height && shows(c)).slice(0, 4).map(c => {
          try { const copy = new OffscreenCanvas(24, 24); copy.getContext('2d').drawImage(c, 0, 0, 24, 24); return [c, copy]; } catch (e) { return [c, null]; }
        });
        // Its picture: null for one that cannot be read, 0 for one with nothing in it, as WebGL's own has afterwards.
        const read = copy => {
          try { const data = copy.getContext('2d').getImageData(0, 0, 24, 24).data; return data.some(v => v) ? data : 0; } catch (e) { return null; }
        };
        // On macOS 27 two copies of one picture can be a shade apart, though nothing was drawn between them.
        const apart = (a, b) => !a || !b ? a !== b : a.some((v, i) => Math.abs(v - b[i]) > SHADE);
        addEventListener('invalid', event => { if (begun && !told && refused.length < 3 && event.target instanceof Element) refused.push(event.target); }, true);
        addEventListener('submit', () => { sent = true; }, true);
        const what = el => {
          if (el === document.body || el === document.documentElement) return el.localName;
          const role = roleOf(el), listed = WIDGETS.has(role), name = cut(nameOf(el, role)[0] || attr(el, 'alt'), 40);
          const first = typeof el.className === 'string' ? el.className.trim().split(/\s+/)[0] : '';
          return (listed ? role : cut(el.localName + (el.id ? '#' + el.id : first ? '.' + first : ''), 60)) + (name ? ` "${name}"` : '');
        };
        const words = text => new Set((text || '').split(/\s+/).filter(Boolean));
        const quoted = list => list.slice(0, 3).map(w => '"' + cut(clean(w), 40) + '"').join(', ') + (list.length > 3 ? ', …' : '');
        const change = (el, key, old) => {
          const now = el.getAttribute(key);
          if (now === old) return '';
          if (key === 'class') {
            const was = words(old), is = words(now), got = [...is].filter(w => !was.has(w)), lost = [...was].filter(w => !is.has(w));
            return [got.length ? 'got class ' + quoted(got) : '', lost.length ? 'lost class ' + quoted(lost) : ''].filter(Boolean).join(' and ');
          }
          // A script writes `width: 10px;` where the page had `width:10px`.
          const plain = s => (s || '').replace(/\s+/g, '').replace(/;$/, '');
          if (key === 'style') return plain(now) === plain(old) ? '' : 'has another style';
          if (key === 'src' || key === 'srcset' || key === 'xlink:href' || key === 'poster') return 'shows another picture';
          if (key === 'hidden') return now === null ? 'shows' : 'is hidden';
          return now === null ? 'lost ' + cut(key, 40) : cut(key, 40) + ' is ' + quoted([now || 'on']);
        };
        return {
          begin(aim) {
            if (watcher) take(watcher.takeRecords());
            if (told) {
              const watched = Math.min(performance.now() - told, IDLE);
              for (const el of movers) if (!el.isConnected || (watched > 1500 && !(texts.has(el) && texts.get(el).after))) movers.delete(el);
              for (const [el, at] of texts) if (at.after > 2 || (at.alike && (at.after > 1 || (at.after && at.late && at.times > at.after)))) movers.add(el);
            }
            if (told && performance.now() - told > 1000) moving = new Map();
            if (told) for (const [el, keys] of seen) for (const [key, at] of keys) if (at.after > 1) moving.set(el, (moving.get(el) || new Set()).add(key));
            if (told) for (const [el, at] of texts) if (at.after > 1) moving.set(el, (moving.get(el) || new Set()).add('#text'));
            // Figures that changed once since then may be a clock's too.
            pending = told ? Array.from(texts.keys()).filter(el => { const at = texts.get(el); return at.after === 1 && at.alike && !movers.has(el) && !steady.has(el); }) : [];
            stirred = false; doubt = [];
            seen = new Map(); texts = new Map(); told = 0; begun = true; refused = []; sent = false; place = [scrollX, scrollY]; held = deepActive(); aimed = aim || null;
            start();
            const now = copies();
            // What changed since the last reply moves by itself.
            drawn = now.map(([c, copy]) => { const last = drawn.find(d => d.canvas === c); return { canvas: c, last: last ? last.after : null, before: copy, after: null }; });
          },
          // The shadow roots and frames met on the way through the page.
          meet(root) { if (!roots.includes(root) && roots.length < 40) { roots.push(root); if (watcher) heed(root); } },
          end() {
            // Before the first step too: what changes while nobody does anything is known by then.
            if (!begun) {
              start(); seen = new Map(); texts = new Map(); told = performance.now(); stirred = false;
              return { texts: [], movers: named(movers), doubt: [], looks: [], focus: null, scrolled: 0, refused: [], canvases: 0 };
            }
            if (watcher) take(watcher.takeRecords());
            const looks = [];
            for (const [el, keys] of seen) {
              if (!el.isConnected) continue;
              const sheet = el.localName === 'link', parts = [];
              if (!sheet && !WHOLE_PAGE(el) && SKIP.has(el.localName)) continue;
              for (const [key, at] of keys) {
                if (at.times > OFTEN || moves(el, key)) continue;
                const text = sheet ? (el.getAttribute(key) === at.old ? '' : 'is another') : change(el, key, at.old);
                if (text && !parts.includes(text)) parts.push(text);
              }
              if (parts.length) looks.push([sheet ? 1 : aimed && within(aimed, el) && !WHOLE_PAGE(el) ? 0 : WHOLE_PAGE(el) ? 1 : 2, (sheet ? 'a style sheet' : what(el)) + ' ' + parts.join(' and ') + (sheet || shows(el) ? '' : ' (not visible)')]);
              if (looks.length > 60) break;
            }
            looks.sort((a, b) => a[0] - b[0]);
            const said = news();
            // Figures that changed a while after the mouse or the key: the step's doing, or a clock's.
            doubt = Array.from(texts).filter(([el, at]) => el.isConnected && at.alike && at.late && !movers.has(el) && !steady.has(el) && at.last !== clean(at.was) && (figures(at.last) === figures(clean(at.was)) || (at.born && performance.now() < NEW))).map(([el]) => el);
            for (const el of pending) if (el.isConnected && !doubt.includes(el) && !movers.has(el) && !steady.has(el)) doubt.push(el);
            for (const at of texts.values()) at.after = 0;
            for (const [el, keys] of seen) for (const at of keys.values()) at.after = 0;
            told = performance.now(); stirred = false;
            const now = deepActive();
            for (const d of drawn) if (d.canvas.isConnected) { const again = copies().find(([c]) => c === d.canvas); d.after = again ? again[1] : null; }
            return {
              texts: said, movers: named(movers), doubt: named(doubt), looks: looks.length > 4 ? looks.slice(0, 3).map(l => l[1]).concat(`${looks.length - 3} more`) : looks.map(l => l[1]),
              focus: now && now !== held && !WHOLE_PAGE(now) ? what(now) : null, scrolled: Math.round(scrollY - place[1]),
              refused: sent ? [] : refused.map(el => what(el) + ': ' + cut(clean(el.validationMessage || 'not valid'), 120)), canvases: drawn.length
            };
          },
          // Whether a canvas shows something else than before the step, and whether one could not be read.
          pictures() {
            const other = [];
            let unread = false;
            for (const d of drawn) {
              const before = d.before && read(d.before), after = d.after && read(d.after), last = d.last && read(d.last);
              if (before == null || after == null || (!before && !after)) { unread = true; continue; }
              if (apart(before, after) && (last == null || !apart(last, before))) other.push(what(d.canvas) + (after ? ' shows another picture' : ' is empty now'));
            }
            return { other, unread };
          },
          // Whether the page changed since the last reply, when no step was under way.
          stirred() { if (watcher) take(watcher.takeRecords()); const was = stirred; stirred = false; return was; },
          // Whether figures that changed in the step go on by themselves: the next change shows it.
          async proof() {
            const list = doubt, end = performance.now() + PROOF;
            doubt = []; pending = [];
            const went = el => { const at = texts.get(el); return !!at && at.after > 0; };
            while (list.length && performance.now() < end && !list.every(went)) {
              await new Promise(done => setTimeout(done, 40));
              if (watcher) take(watcher.takeRecords());
            }
            for (const el of list) if (went(el) && texts.get(el).alike) movers.add(el); else steady.add(el);
            return { texts: news(), movers: named(movers) };
          }
        };
      })();
      function WHOLE_PAGE(el) { return el === document.body || el === document.documentElement; }
      function watch() { look.begin(); return true; }
      function pictures() { return look.pictures(); }
      function proof() { return look.proof(); }
      // What the page tells the person just before a step, where it changed since the last reply. Null where it didn't.
      function before() { return look.stirred() ? heard() : null; }
      function notices() { const now = heard(); return Object.assign(now, look.end()); }
      function heard() {
        const said = [], busy = [];
        const add = (list, text, most) => {
          text = cut(clean(text || ''), 300);
          if (text && list.length < most && !list.includes(text)) list.push(text);
        };
        const live = el => { const v = (el.getAttribute('aria-live') || '').trim().toLowerCase(); return LIVE.has(roleAttr(el)) || (!!v && v !== 'off'); };
        const inLive = el => { for (let n = up(el); n; n = up(n)) if (n.nodeType === 1 && live(n)) return true; return false; };
        const walk = (root, depth) => {
          if (depth > 8) return;
          for (const el of root.querySelectorAll('*')) {
            if (said.length >= SAID && busy.length >= BUSY) return;
            const role = roleAttr(el), tag = el.localName;
            if (live(el) && !inLive(el) && shows(el) && !blocked(el, true)) add(said, lines(el, null, true).join(' '), SAID);
            const invalid = el.getAttribute('aria-invalid');
            if (invalid && invalid !== 'false') {
              const ids = ((el.getAttribute('aria-describedby') || '') + ' ' + (el.getAttribute('aria-errormessage') || '')).split(/\s+/);
              const home = el.getRootNode();
              for (const id of ids) {
                const message = id && home.getElementById ? home.getElementById(id) : null;
                if (message && shows(message)) add(said, lines(message, null, true).join(' '), SAID);
              }
            }
            if ((tag === 'dialog' && el.open) || role === 'dialog' || role === 'alertdialog') {
              if (shows(el) && !blocked(el, true)) add(said, bare(el), SAID);
            }
            if (el.getAttribute('aria-busy') === 'true' && shows(el)) {
              const r = roleOf(el), name = cut(nameOf(el, r)[0], NAME);
              add(busy, (name ? `${r} "${name}"` : r) + ' (aria-busy)', BUSY);
            }
            if ((role === 'progressbar' || tag === 'progress') && shows(el)) {
              const name = cut(nameOf(el, 'progressbar')[0], NAME);
              let value = attr(el, 'aria-valuetext');
              if (!value && el.getAttribute('aria-valuenow')) value = attr(el, 'aria-valuenow');
              if (!value && tag === 'progress' && el.hasAttribute('value')) value = Math.round(el.position * 100) + '%';
              add(busy, 'progressbar' + (name ? ` "${name}"` : '') + (value ? ' ' + value : ''), BUSY);
            }
            if (el.shadowRoot) { look.meet(el.shadowRoot); walk(el.shadowRoot, depth + 1); }
            if (tag === 'iframe' || tag === 'frame') { const doc = frameDoc(el); if (doc) { look.meet(doc); walk(doc, depth + 1); } }
          }
        };
        walk(document, 0);
        return { said, busy };
      }

      // What makes the page wider than the screen, so that it scrolls sideways or is cut off: the page's width and the
      // outermost elements that reach past the edge, each as deep as one alone is to blame. What a box of its own
      // scrolls or clips does not count.
      function wide() {
        const root = document.documentElement, body = document.body, screen = root.clientWidth;
        const page = Math.max(root.scrollWidth, body ? body.scrollWidth : 0), parts = [];
        const hides = el => { const s = el && styleOf(el); return !!s && (s.overflowX === 'hidden' || s.overflowX === 'clip'); };
        const past = el => { const r = el.getBoundingClientRect(); return r.width > 1 && r.right + scrollX > screen + 1; };
        const WHOLE = new Set(['table', 'img', 'svg', 'video', 'canvas', 'iframe', 'pre', 'input', 'select', 'textarea', 'button']);
        let budget = 20000;
        const find = parent => {
          for (const el of parent.children) {
            if (parts.length >= 3 || --budget < 0) return;
            const style = styleOf(el);
            if (!style || style.display === 'none' || SKIP.has(el.localName)) continue;
            if (!past(el) || style.visibility !== 'visible') { if (style.overflowX === 'visible') find(el); continue; }
            let at = el;
            while (!WHOLE.has(at.localName)) {
              const inner = Array.prototype.filter.call(at.children, past);
              if (inner.length !== 1 || at.getBoundingClientRect().right - inner[0].getBoundingClientRect().right > 40) break;
              at = inner[0];
            }
            const first = typeof at.className === 'string' ? at.className.trim().split(/\s+/)[0] : '';
            const words = attr(at, 'aria-label') || attr(at, 'alt') || (at.caption ? textFor(at.caption) : '') || textFor(at);
            parts.push({ what: cut(at.localName + (at.id ? '#' + at.id : first ? '.' + first : ''), 60), name: cut(words, 40),
                         width: Math.round(at.getBoundingClientRect().width) });
          }
        };
        if (page > screen + 1 && body) find(body);
        return { screen: innerWidth, page: page > screen + 1 ? page : screen, clipped: hides(root) || hides(body), parts };
      }

      // What the person points at in the pane. Text of the page goes into a selector only short, plain and quoted.
      const MEDIA = new Set(['img', 'svg', 'picture', 'canvas', 'video', 'audio']);
      const TEST_IDS = ['data-testid', 'data-test', 'data-cy', 'data-qa'];
      const BLOCK_TEXT = 200;
      // An id a framework made up, such as `:r3:` or `item-48213`, changes from one build or visit to the next.
      const steady = id => /^[A-Za-z][\w-]{0,49}$/.test(id) && !/\d{3,}/.test(id);
      const plain = v => !!v && v.length <= 60 && v === clean(v);
      const quote = v => '"' + v.replace(/[\\"]/g, '\\$&') + '"';

      // The deepest element a snapshot would list on the way from the top of the page to what is under the point:
      // the way walked as a snapshot walks it, so that the same rules decide.
      function listedAt(hit) {
        const path = [];
        for (let n = hit, i = 0; n && i < 500; i++) {
          path.push(n);
          const doc = n.ownerDocument;
          n = n.assignedSlot || n.parentElement || (n.parentNode && n.parentNode.host) ||
            (doc && doc !== document && n === doc.documentElement ? hostFrame(doc) : null);
        }
        let c = { control: false, style: null }, found = null;
        for (let i = path.length - 1; i >= 0; i--) {
          const el = path[i], tag = el.localName, doc = el.ownerDocument;
          // A snapshot walks a frame's page from its body.
          if (doc !== document && el === doc.documentElement) { c = { control: c.control, style: null }; continue; }
          if (SKIP.has(tag)) break;
          const style = styleOf(el);
          if (!style || style.display === 'none' || el.hasAttribute('inert') || el.getAttribute('aria-hidden') === 'true') break;
          if (tag !== 'body' && tag !== 'html' && shut(el, style)) break;
          if (tag === 'iframe' || tag === 'frame') {
            if (!frameDoc(el)) { if (shows(el, style)) found = { el, kind: 'frame' }; break; }
            c = { control: c.control, style: null };
            continue;
          }
          const next = { control: c.control, style };
          const kind = classify(el, tag, style, c);
          if (kind === 'group') next.style = null;
          else if (kind) {
            let listed = kind !== 'weak';
            if (shows(el, style) && (kind !== 'weak' || wellNamed(el))) { found = { el, kind }; listed = true; }
            if (listed && kind !== 'container') next.control = true;
          } else if (tag === 'label' && el.control && el.control !== el && !c.control && visibleControl(el.control)) {
            // A label's text stands for its control, as a click on it does.
            found = { el: el.control, kind: 'control' };
          }
          if (style.contentVisibility === 'hidden') break;
          c = next;
        }
        return found;
      }
      // Else the nearest element that says what it is: a picture, a heading or a landmark, a short block of text.
      function nearestAt(hit) {
        for (let n = hit, i = 0; n && i < 12; n = up(n), i++) {
          const tag = n.localName;
          if (tag === 'body' || tag === 'html') break;
          if (MEDIA.has(tag) || landmark(n)) return n;
          const style = styleOf(n);
          if (!style) break;
          if (TEXT_ROLES.has(implicit(n)) || isBlock(style) || style.display === 'table-cell') {
            const words = textFor(n);
            // A bigger block around it says less.
            if (words.length > BLOCK_TEXT) break;
            if (words) return n;
          }
        }
        return hit;
      }
      // A CSS selector that finds the element again in its own document, or shadow root: short, and as stable
      // as the page allows.
      function selectorOf(el) {
        const root = el.getRootNode ? el.getRootNode() : null;
        if (!root || typeof root.querySelectorAll !== 'function') return '';
        const unique = (n, s) => {
          try { const all = root.querySelectorAll(s); return all.length === 1 && all[0] === n; } catch (e) { return false; }
        };
        const named = n => {
          const tag = CSS.escape(n.localName), id = n.getAttribute('id');
          if (id && steady(id) && unique(n, '#' + CSS.escape(id))) return '#' + CSS.escape(id);
          for (const key of TEST_IDS) {
            const v = n.getAttribute(key);
            if (!plain(v)) continue;
            const s = '[' + key + '=' + quote(v) + ']';
            if (unique(n, s)) return s;
            if (unique(n, tag + s)) return tag + s;
          }
          for (const key of ['name', 'aria-label']) {
            const v = n.getAttribute(key);
            if (plain(v) && unique(n, tag + '[' + key + '=' + quote(v) + ']')) return tag + '[' + key + '=' + quote(v) + ']';
          }
          return '';
        };
        const own = named(el);
        if (own) return own;
        const step = n => {
          const tag = CSS.escape(n.localName), parent = n.parentNode;
          if (!parent || !parent.children) return tag;
          let same = 0, index = 0;
          for (const sibling of parent.children) {
            if (sibling.localName !== n.localName) continue;
            same++;
            if (sibling === n) index = same;
          }
          return same > 1 ? tag + ':nth-of-type(' + index + ')' : tag;
        };
        // A path from the element up, as short as is unique: from the root, or from an ancestor with a name.
        const steps = [];
        for (let n = el, i = 0; n && n.nodeType === 1 && i < 40; n = n.parentElement, i++) {
          steps.unshift(step(n));
          const tail = steps.join(' > ');
          if (unique(el, tail)) return tail;
          const parent = n.parentElement;
          const anchor = parent && parent.localName !== 'body' && parent.localName !== 'html' ? named(parent) : '';
          if (anchor && unique(el, anchor + ' > ' + tail)) return anchor + ' > ' + tail;
        }
        // A path that names other elements too, as at the top of a shadow root, is no selector for this one.
        const path = steps.join(' > ');
        return unique(el, path) ? path : '';
      }
      // The element under a point of the top viewport, as near as a snapshot would name it. With `keep` it gets a
      // ref from the snapshots' own map and a selector; without, as the pointer moves, it only says what it is.
      function inspect(a) {
        const x = +a.x, y = +a.y;
        if (!isFinite(x) || !isFinite(y) || x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) return null;
        active = deepActive();
        const hit = deepHit(x, y);
        if (!hit || hit.nodeType !== 1) return null;
        const listed = listedAt(hit);
        const el = listed ? listed.el : nearestAt(hit), kind = listed ? listed.kind : 'control', tag = el.localName;
        // The page's own background is nothing to tell the agent about.
        if (tag === 'html' || tag === 'body') return null;
        const [dx, dy] = offsetOf(el), keep = a.keep === true;
        let item, text = null;
        if (kind === 'frame') item = unreadable(el, dx, dy);
        else {
          item = describe(el, kind, dx, dy, true);
          const control = kind === 'proxy' ? el.control : el, fromContent = nameOf(control, item.role)[1];
          if (!listed && ['generic', 'presentation', 'none'].includes(item.role)) {
            item.role = MEDIA.has(tag) ? (tag === 'video' || tag === 'audio' ? tag : 'img') : item.name ? 'text' : tag;
          }
          const own = fromContent ? '' : textFor(control);
          if (own && /[\p{L}\p{N}]/u.test(own) && !fold(item.name).includes(fold(own))) text = cut(own, NAME);
        }
        item.ref = keep ? refFor(el) : '';
        const selector = keep ? selectorOf(kind === 'proxy' ? el.control : el) : '';
        return { element: item, text, selector: selector || null, url: location.href, title: cut(clean(document.title || ''), 100) };
      }

      const api = { snapshot, find, target, setValue, holds, around, struck, toEnd, select: choose, text: readText, contains, comes, focused, element, showing, placed, inspect, notices, watch, before, proof, pictures, wide, locate, viewed, option, scroller, scrolled: () => held(false), shift };
      const tidy = (key, value) => typeof value === 'string' && value.toWellFormed ? value.toWellFormed() : value;
      // `base`: the last ref the tab's pages have given. A page that has given none yet goes on from it, so that a ref
      // names one element for as long as the tab lives, and an old one is known as old. Every answer says how far it got.
      function call(request, base) {
        if (counter === 0 && base > 0) counter = start = Math.floor(base);
        let r;
        try { r = JSON.parse(request); } catch (e) { return JSON.stringify({ ok: false, error: 'script', message: 'The request is not JSON.' }); }
        const f = Object.prototype.hasOwnProperty.call(api, r.method) ? api[r.method] : null;
        if (!f) return JSON.stringify({ ok: false, error: 'script', message: 'The page library has no call ' + r.method + '.' });
        const said = value => JSON.stringify({ top: counter, ok: true, value }, tidy);
        const failed = e => e && e.shellstar ? JSON.stringify({ top: counter, ok: false, error: e.shellstar, message: e.message }, tidy)
          : JSON.stringify({ ok: false, error: 'script', message: String(e && e.message || e) }, tidy);
        try {
          const value = f(r.args || {});
          return value instanceof Promise ? value.then(said, failed) : said(value);
        }
        catch (e) { return failed(e); }
        finally { active = null; }
      }
      Object.defineProperty(globalThis, '__shellstar', {
        value: Object.freeze(Object.assign({ call, version: 1, wasPassword }, api)), configurable: true
      });
    })();
    """#
}
