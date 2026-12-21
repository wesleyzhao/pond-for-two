// Runs the workout web page's own script in a Node sandbox: no browser, no network, a clock the caller sets.
//
// The page is one closure. This module evaluates it unchanged, with one line appended inside the closure
// that hands out references to its functions, and with stand-ins for the few browser objects it touches.
// Clicks and typing are delivered to the page's own event listeners, so what a parity case records is what
// the page does, not a re-implementation of it.
import crypto from 'node:crypto';
import fs from 'node:fs';
import vm from 'node:vm';
import { join } from 'node:path';

/** The functions of the page that a parity case may call directly. */
const EXPOSED = ['P', 'blank', 'normalize', 'target', 'planText', 'bwPct', 'dayTitle', 'ssPartner', 'exList', 'canon', 'rkey',
  'key', 'initSets', 'viewSets', 'lastTime', 'prevSetVal', 'renderLast', 'daySuggest', 'lastW', 'suggestW', 'renderEx',
  'nextSet', 'dayHas', 'dispName', 'dayName', 'weekName', 'csv', 'fmt', 'staleTimer', 'render'];

/** Reads the page and checks it is the commit the bundled program was extracted from. */
export function readPage(repo, expectedSha256) {
  const html = fs.readFileSync(join(repo, 'public/index.html'), 'utf8');
  const sha256 = crypto.createHash('sha256').update(html).digest('hex');
  if (expectedSha256 && sha256 !== expectedSha256) {
    throw new Error(`public/index.html is not the page program.json was made from (sha256 ${sha256})`);
  }
  const program = html.match(/<script type="application\/json" id="prog">([\s\S]*?)<\/script>/)[1];
  const start = html.indexOf('<script>\n{\nconst WHO=');
  const script = html.slice(start + '<script>\n'.length, html.indexOf('</script>', start));
  return { program, script, sha256 };
}

/**
 * Starts the page as one person ('w' or 'e') with an empty log.
 * Returns the page's functions (`api`), its state through `api.S`, a settable `clock`, and helpers that
 * deliver events to the page's listeners.
 */
export function boot(page, who) {
  const clock = { now: 0 };
  class PageDate extends Date {
    constructor(...args) { if (args.length) super(...args); else super(clock.now); }
    static now() { return clock.now; }
  }
  const store = new Map();
  const listeners = {};
  const answers = {};           // what main.querySelector returns for a selector, set per event
  const elements = {};
  const element = id => ({
    id, dataset: {}, style: {}, hidden: false, value: '', innerHTML: '', text: '',
    classList: { add() {}, remove() {}, toggle() {} },
    get textContent() { return id === 'prog' ? page.program : this.text; },
    set textContent(v) { this.text = String(v); },
    querySelector: selector => (id === 'main' ? answers[selector] ?? null : null),
    querySelectorAll: () => [],
    addEventListener(type, fn) { ((listeners[id] ||= {})[type] ||= []).push(fn); },
    scrollIntoView() {}, contains: () => false, focus() {}, select() {},
  });
  const document = {
    getElementById: id => elements[id] || (elements[id] = element(id)),
    querySelectorAll: () => [], addEventListener() {}, documentElement: { style: {} }, hidden: false, activeElement: null,
  };
  const context = {
    window: { __lifts: { who }, scrollTo() {} }, document,
    localStorage: { getItem: k => (store.has(k) ? store.get(k) : null), setItem: (k, v) => store.set(k, String(v)), removeItem: k => store.delete(k) },
    navigator: {}, setInterval() {}, setTimeout: () => 0, clearTimeout() {}, addEventListener() {},
    matchMedia: () => ({ matches: false }), requestAnimationFrame() {}, console,
    Date: PageDate, Math, JSON, Object, Array, String, Number, Set, Map, Promise, parseFloat, parseInt, isNaN, out: {},
  };
  const handout = `\n;out.api={get S(){return S},set S(v){S=v},${EXPOSED.join(',')}};}`;
  vm.runInNewContext(page.script.replace(/\}\s*$/, '') + handout, context);
  const api = context.out.api;

  /** A stand-in for a button or field inside the exercise `exKey` and, when given, the set row `sid`. */
  const control = ({ id = '', dataset = {}, value = '', exKey = null, sid = null } = {}) => {
    const self = {
      id, value, dataset: { ...dataset, armed: '1' }, innerHTML: '', textContent: '', isConnected: false,
      classList: { add() {}, remove() {} }, focus() {}, select() {},
      closest(selector) {
        if (selector === '[data-ex]') return exKey == null ? null : { dataset: { ex: exKey }, querySelectorAll: () => [], querySelector: () => null };
        if (selector === '[data-sid]') return sid == null ? null : { dataset: { sid }, querySelector: () => null };
        return self;
      },
    };
    return self;
  };
  const fire = (id, type, target) => (listeners[id]?.[type] || []).forEach(fn => fn({ target, currentTarget: target, preventDefault() {} }));
  return {
    api, clock,
    /** The last message the page showed in its toast, and a way to clear it. */
    toast: () => document.getElementById('toast').text,
    clearToast: () => { document.getElementById('toast').text = ''; },
    /** A click on a control in the day view. */
    click: spec => fire('main', 'click', control(spec)),
    /** Typing into a field in the day view. */
    type: spec => fire('main', 'input', control(spec)),
    /** A click on one of the timer bar's buttons, by its id. */
    bar: id => fire('bbtn', 'click', control({ id })),
    /** A click on a rest-goal chip. */
    chip: seconds => fire('chips', 'click', control({ dataset: { rest: String(seconds) } })),
    /** Sets the value of a field the page looks up by id. */
    field: (id, value) => { document.getElementById(id).value = value; },
    /** Sets what the page finds when it looks for a rename field. */
    renameField: (exKey, value) => { answers[`[data-rn="${exKey}"]`] = { value, focus() {}, select() {} }; },
  };
}
