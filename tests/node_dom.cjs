// Minimal browser DOM shim for running Nim JS tests under Node (no external deps).
'use strict';

const VOID_TAGS = new Set(['area', 'base', 'br', 'col', 'embed', 'hr', 'img',
  'input', 'link', 'meta', 'param', 'source', 'track', 'wbr']);

function decodeEntities(s) {
  return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&amp;/g, '&');
}
function encodeText(s) {
  return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}
function encodeAttr(s) {
  return encodeText(s).replace(/"/g, '&quot;');
}

class DomNode {
  constructor(type) {
    this.nodeType = type;
    this.childNodes = [];
    this.parentNode = null;
    this.ownerDocument = null;
    this._listeners = {};
    this.nodeValue = null;
  }
  get nextSibling() {
    if (!this.parentNode) return null;
    const sib = this.parentNode.childNodes;
    const i = sib.indexOf(this);
    return i >= 0 && i + 1 < sib.length ? sib[i + 1] : null;
  }
  get previousSibling() {
    if (!this.parentNode) return null;
    const sib = this.parentNode.childNodes;
    const i = sib.indexOf(this);
    return i > 0 ? sib[i - 1] : null;
  }
  get firstChild() { return this.childNodes.length ? this.childNodes[0] : null; }
  get textContent() {
    if (this.nodeType === 3 || this.nodeType === 8) return this.nodeValue || '';
    return this.childNodes.filter(c => c.nodeType !== 8).map(c => c.textContent).join('');
  }
  set textContent(v) {
    if (this.nodeType === 3 || this.nodeType === 8) {
      this.nodeValue = String(v);
      return;
    }
    for (const c of this.childNodes) c.parentNode = null;
    this.childNodes = [];
    if (v !== '' && v !== null && v !== undefined) {
      const t = this.ownerDocument.createTextNode(String(v));
      this.appendChild(t);
    }
  }
  appendChild(c) { return this.insertBefore(c, null); }
  insertBefore(c, ref) {
    if (c === ref) return c;
    if (c.nodeType === 11) {
      for (const child of [...c.childNodes]) this.insertBefore(child, ref);
      return c;
    }
    if (c.parentNode) c.parentNode.removeChild(c);
    let idx = ref == null ? this.childNodes.length : this.childNodes.indexOf(ref);
    if (idx < 0) throw new Error('insertBefore: refChild is not a child');
    this.childNodes.splice(idx, 0, c);
    c.parentNode = this;
    c.ownerDocument = this.ownerDocument || this;
    return c;
  }
  removeChild(c) {
    const i = this.childNodes.indexOf(c);
    if (i >= 0) this.childNodes.splice(i, 1);
    c.parentNode = null;
    return c;
  }
  replaceChild(newC, oldC) {
    this.insertBefore(newC, oldC);
    return this.removeChild(oldC);
  }
  addEventListener(type, fn) {
    (this._listeners[type] || (this._listeners[type] = [])).push(fn);
  }
  removeEventListener(type, fn) {
    const list = this._listeners[type] || [];
    const i = list.indexOf(fn);
    if (i >= 0) list.splice(i, 1);
  }
  dispatchEvent(ev) {
    if (!ev.target) ev.target = this;
    if (ev.preventDefault === undefined) {
      ev.defaultPrevented = false;
      ev.preventDefault = () => { ev.defaultPrevented = true; };
    }
    let stopped = false;
    ev.stopPropagation = () => { stopped = true; };
    ev.stopImmediatePropagation = () => { stopped = true; };
    let curr = this;
    while (curr && !stopped) {
      ev.currentTarget = curr;
      for (const fn of [...(curr._listeners[ev.type] || [])]) {
        fn.call(curr, ev);
        if (stopped) break;
      }
      curr = curr.parentNode;
    }
    if (!stopped && this.ownerDocument) {
      ev.currentTarget = this.ownerDocument;
      for (const fn of [...(this.ownerDocument._listeners[ev.type] || [])]) fn(ev);
    }
    return !ev.defaultPrevented;
  }
}

class DomText extends DomNode {
  constructor(text) {
    super(3);
    this.nodeName = '#text';
    this.nodeValue = String(text);
  }
}
class DomComment extends DomNode {
  constructor(text) {
    super(8);
    this.nodeName = '#comment';
    this.nodeValue = String(text);
  }
}
class DomFragment extends DomNode {
  constructor() {
    super(11);
    this.nodeName = '#document-fragment';
  }
}

class DomElement extends DomNode {
  constructor(tag) {
    super(1);
    this._tagLower = String(tag).toLowerCase();
    this.tagName = String(tag).toUpperCase();
    this.nodeName = this.tagName;
    this._attrs = {};
    this.value = '';
    this.disabled = false;
    this.checked = false;
    this.hidden = false;
    this.namespaceURI = null;
  }
  get className() { return this._attrs.class || ''; }
  set className(v) { this._attrs.class = String(v); }
  get classList() {
    const self = this;
    return {
      add(c) {
        const parts = self.className.split(/\s+/).filter(Boolean);
        if (!parts.includes(c)) parts.push(c);
        self.className = parts.join(' ');
      },
      remove(c) {
        self.className = self.className.split(/\s+/).filter(p => p && p !== c).join(' ');
      },
      contains(c) { return self.className.split(/\s+/).includes(c); },
      toggle(c) {
        if (this.contains(c)) { this.remove(c); return false; }
        this.add(c); return true;
      }
    };
  }
  get innerHTML() { return this.childNodes.map(serialize).join(''); }
  set innerHTML(v) {
    for (const c of this.childNodes) c.parentNode = null;
    this.childNodes = [];
    if (v) {
      for (const n of parseHtml(String(v), this.ownerDocument)) this.appendChild(n);
    }
  }
  get outerHTML() { return serialize(this); }
  setAttribute(k, v) {
    this._attrs[k] = String(v);
    if (k === 'value') this.value = String(v);
  }
  getAttribute(k) { return k in this._attrs ? this._attrs[k] : null; }
  hasAttribute(k) { return k in this._attrs; }
  removeAttribute(k) { delete this._attrs[k]; }
  get pathname() { return this._urlPart('pathname'); }
  get search() { return this._urlPart('search'); }
  get hash() { return this._urlPart('hash'); }
  get origin() { return this._urlPart('origin'); }
  _urlPart(part) {
    const raw = this._attrs.href || '';
    try {
      return new URL(raw, globalThis.window.location.href)[part];
    } catch (_) { return part === 'origin' ? 'null' : ''; }
  }
  closest(selector) {
    const target = selector.toUpperCase();
    let n = this;
    while (n) {
      if (n.nodeType === 1 && (n.tagName === target || n._attrs.id === selector.slice(1))) return n;
      n = n.parentNode;
    }
    return null;
  }
  matches(selector) {
    return selector.toUpperCase() === this.tagName || (selector[0] === '#' && this._attrs.id === selector.slice(1));
  }
  querySelectorAll(selector) { return queryAll(this, selector); }
  querySelector(selector) { return queryAll(this, selector)[0] || null; }
}

class DomDocument extends DomNode {
  constructor() {
    super(9);
    this.nodeName = '#document';
    this.documentElement = this.createElement('html');
    this.head = this.createElement('head');
    this.body = this.createElement('body');
    this.appendChild(this.documentElement);
    this.documentElement.appendChild(this.head);
    this.documentElement.appendChild(this.body);
  }
  createElement(tag) {
    const el = new DomElement(tag);
    el.ownerDocument = this;
    return el;
  }
  createElementNS(ns, tag) {
    const el = new DomElement(tag);
    el.namespaceURI = ns;
    el.ownerDocument = this;
    return el;
  }
  createTextNode(text) {
    const t = new DomText(text);
    t.ownerDocument = this;
    return t;
  }
  createComment(text) {
    const c = new DomComment(text);
    c.ownerDocument = this;
    return c;
  }
  createDocumentFragment() {
    const f = new DomFragment();
    f.ownerDocument = this;
    return f;
  }
  getElementById(id) {
    return queryAll(this, '#' + id)[0] || null;
  }
  querySelector(selector) { return queryAll(this, selector)[0] || null; }
  querySelectorAll(selector) { return queryAll(this, selector); }
}

function matchesOne(node, sel) {
  if (node.nodeType !== 1) return false;
  if (sel[0] === '#') return node._attrs.id === sel.slice(1);
  const dot = sel.indexOf('.');
  if (dot === 0) return node.classList.contains(sel.slice(1));
  if (dot > 0) {
    return node.tagName === sel.slice(0, dot).toUpperCase() && node.classList.contains(sel.slice(dot + 1));
  }
  return node.tagName === sel.toUpperCase();
}
function matchesSel(node, sel) {
  return sel.split(',').some(s => matchesOne(node, s.trim()));
}
function queryAll(root, selector) {
  const out = [];
  const visit = (n) => {
    if (matchesSel(n, selector)) out.push(n);
    for (const c of n.childNodes) visit(c);
  };
  for (const c of root.childNodes) visit(c);
  return out;
}

function serialize(n) {
  if (n.nodeType === 3) return encodeText(n.nodeValue || '');
  if (n.nodeType === 8) return '<!--' + (n.nodeValue || '') + '-->';
  if (n.nodeType === 11) return n.childNodes.map(serialize).join('');
  if (n.nodeType === 9) return n.childNodes.map(serialize).join('');
  let s = '<' + n._tagLower;
  for (const [k, v] of Object.entries(n._attrs)) s += ' ' + k + '="' + encodeAttr(v) + '"';
  s += '>';
  if (VOID_TAGS.has(n._tagLower)) return s;
  s += n.childNodes.map(serialize).join('') + '</' + n._tagLower + '>';
  return s;
}

function parseHtml(html, doc) {
  const root = doc.createDocumentFragment();
  const stack = [root];
  const tokenRe = /<!--([\s\S]*?)-->|<\/([a-zA-Z0-9-]+)\s*>|<([a-zA-Z0-9-]+)((?:\s+[^\s=>]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))*)\s*(\/?)>|([^<]+)/g;
  let m;
  while ((m = tokenRe.exec(html)) !== null) {
    const parent = stack[stack.length - 1];
    if (m[1] !== undefined) {
      parent.appendChild(doc.createComment(m[1]));
    } else if (m[2] !== undefined) {
      const close = m[2].toLowerCase();
      for (let i = stack.length - 1; i > 0; i--) {
        if (stack[i]._tagLower === close) { stack.length = i; break; }
      }
    } else if (m[3] !== undefined) {
      const el = doc.createElement(m[3]);
      if (el._tagLower === 'svg' || (parent && parent.namespaceURI === 'http://www.w3.org/2000/svg' && el._tagLower !== 'foreignobject')) {
        el.namespaceURI = 'http://www.w3.org/2000/svg';
      }
      const attrStr = m[4] || '';
      const attrRe = /([^\s=]+)\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))/g;
      let a;
      while ((a = attrRe.exec(attrStr)) !== null) {
        const val = a[3] !== undefined ? a[3] : (a[4] !== undefined ? a[4] : a[5]);
        el.setAttribute(a[1], decodeEntities(val));
      }
      parent.appendChild(el);
      if (!VOID_TAGS.has(el._tagLower) && m[5] !== '/') stack.push(el);
    } else if (m[6] !== undefined) {
      parent.appendChild(doc.createTextNode(decodeEntities(m[6])));
    }
  }
  return [...root.childNodes];
}

const document = new DomDocument();
const windowListeners = {};
const location = {
  pathname: '/', search: '', hash: '',
  origin: 'http://localhost:3000',
  href: 'http://localhost:3000/'
};
function applyUrl(u) {
  const url = new URL(String(u), location.href);
  location.pathname = url.pathname;
  location.search = url.search;
  location.hash = url.hash;
  location.href = url.href;
}
const history = {
  pushed: [],
  pushState(state, title, url) {
    history.pushed.push(String(url));
    applyUrl(url);
  },
  replaceState(state, title, url) {
    applyUrl(url);
  }
};
const windowObj = {
  document,
  location,
  history,
  addEventListener(type, fn) { (windowListeners[type] || (windowListeners[type] = [])).push(fn); },
  removeEventListener(type, fn) {
    const l = windowListeners[type] || [];
    const i = l.indexOf(fn);
    if (i >= 0) l.splice(i, 1);
  }
};

globalThis.document = document;
globalThis.window = windowObj;
globalThis.history = history;
globalThis.location = location;
globalThis.__testDom = {
  document, window: windowObj, location, history,
  dispatchWindow(type) {
    for (const fn of [...(windowListeners[type] || [])]) fn({ type });
  }
};
