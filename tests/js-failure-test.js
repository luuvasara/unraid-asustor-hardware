// js-failure-test.js - js/asustor-hardware.js shows a failed request next to the control that sent it and runs no success
// step for it (2026.12.11). Before, no caller of post() handled a failure: ex. "Installing..." stayed for ever.
// Runs the page script in node with a small stand-in for jQuery (only what the script calls) whose $.post answers the
// way jQuery does: a thenable that rejects with the jqXHR (status, statusText) or resolves with the parsed JSON.
// Run: node tests/js-failure-test.js
'use strict';
const fs = require('fs');
const vm = require('vm');
const path = require('path');
const SRC = path.join(__dirname, '../src/usr/local/emhttp/plugins/asustor-hardware/js/asustor-hardware.js');

let fail = 0;
const ok = (m) => console.log('ok   ' + m);
const bad = (m) => { console.log('FAIL ' + m); fail = 1; };
// a failure nobody handles is the defect itself: report it, then let the checks show where nothing was said
process.on('unhandledRejection', (x) => bad('a failed request was not handled (' + JSON.stringify(x) + ')'));

function makeEnv(answer, ticked) {   // answer(action, data) -> {reject: jqXHR} | {resolve: value}; ticked === false: no checkbox is ticked
  const el = {};   // selector -> {text, classes:Set, shown}
  const get = (sel) => (el[sel] = el[sel] || {text: '', classes: new Set(), shown: false});
  const posts = [];
  const timers = [];
  const wrap = (sel) => {
    const o = get(typeof sel === 'string' ? sel : '?');
    const me = {
      text(v) { if (v === undefined) return o.text; o.text = String(v); return me; },
      html(v) { if (v === undefined) return o.text; o.text = String(v); return me; },
      addClass(c) { c.split(/\s+/).forEach((x) => o.classes.add(x)); return me; },
      removeClass(c) { c.split(/\s+/).forEach((x) => o.classes.delete(x)); return me; },
      toggle(v) { o.shown = !!v; return me; }, show() { o.shown = true; return me; }, hide() { o.shown = false; return me; },
      val() { return ''; }, prop() { return me; }, is() { return ticked !== false; }, data() { return false; }, css() { return me; },
      each() { return me; }, on() { return me; }, append() { return me; }, children() { return {length: 1}; },
    };
    return me;
  };
  const $ = function (x) { if (typeof x === 'function') return; return wrap(x); };
  $.post = function (url, data) {
    posts.push(data.action);
    const a = answer(data.action, data);
    return {then(res, rej) { return a.reject ? rej(a.reject) : res(a.resolve); }};   // jQuery calls reject(jqXHR, ...)
  };
  const ctx = {window: {}, $, document: {getElementById: () => ({})}, setTimeout: (f) => timers.push(f), setInterval: () => 1,
               clearInterval() {}, Promise, console, JSON, Object, Array, String, Math, Date};
  vm.createContext(ctx);
  vm.runInContext(fs.readFileSync(SRC, 'utf8'), ctx);
  return {ctx, el: get, posts, timers};
}
const tick = () => new Promise((r) => setTimeout(r, 20));

(async () => {
  const http500 = {status: 500, statusText: 'Internal Server Error'};
  const cases = [
    // [what, call, element, expected text part]
    ['driver install', 'kmodsInstall()', '#ac-kmods-result', 'The driver install failed: HTTP 500 Internal Server Error.'],
    ['locate', 'locateBay(3)', '#ac-locate-result', 'Locate failed: HTTP 500 Internal Server Error.'],
    ['LED settings', 'saveLedConfig()', '#ac-bay-note', 'Saving the LED settings failed: HTTP 500'],
    ['LCD apply', 'saveLcdConfig()', '#ac-lcd-result', 'Saving the LCD settings failed: HTTP 500'],
    ['Overview action', "doAction('stopLcd')", '#ac-action-result', 'Stopping the LCD failed: HTTP 500'],
    ['status', 'refreshStatus()', '#ac-status-text', 'Reading the status failed: HTTP 500'],
    ['action log', 'refreshLog()', '#ac-action-log', 'Reading the action log failed: HTTP 500'],
    ['LEDs', 'refreshLeds()', '#ac-leds-note', 'Reading the LEDs failed: HTTP 500'],
    ['LCD settings', 'loadLcdConfig()', '#ac-lcd-result', 'Reading the LCD settings failed: HTTP 500'],
  ];
  for (const [what, call, sel, want] of cases) {
    const env = makeEnv(() => ({reject: http500}));
    vm.runInContext(call, env.ctx); await tick();
    const t = env.el(sel).text;
    if (t.indexOf(want) === 0) ok(what + ': HTTP 500 shown in ' + sel); else bad(what + ': ' + sel + ' = ' + JSON.stringify(t));
    if (env.timers.length === 0) ok(what + ': no success step ran'); else bad(what + ': a success step was scheduled after the failure');
  }
  // the status bar turns red; the LED banner is shown
  let env = makeEnv(() => ({reject: http500}));
  vm.runInContext('refreshStatus(); refreshLeds()', env.ctx); await tick();
  env.el('#ac-status').classes.has('ac-status-error') ? ok('status failure: the status bar is red') : bad('status bar class ' + [...env.el('#ac-status').classes]);
  env.el('#ac-leds-note').shown ? ok('LED failure: the banner is shown') : bad('LED banner not shown');
  // no answer at all (status 0), a reply that is not JSON (jQuery: parsererror on a 200), an {error} reply
  env = makeEnv(() => ({reject: {status: 0, statusText: 'error'}}));
  vm.runInContext('kmodsInstall()', env.ctx); await tick();
  env.el('#ac-kmods-result').text === 'The driver install failed: no answer from the server.' ? ok('no answer: said so') : bad('status 0: ' + env.el('#ac-kmods-result').text);
  env = makeEnv(() => ({reject: {status: 200, statusText: 'OK'}}));
  vm.runInContext('kmodsInstall()', env.ctx); await tick();
  env.el('#ac-kmods-result').text.indexOf('not readable (not JSON)') > 0 ? ok('unreadable reply: said so') : bad('parsererror: ' + env.el('#ac-kmods-result').text);
  env = makeEnv(() => ({resolve: {error: 'bad bay'}}));
  vm.runInContext('locateBay(9)', env.ctx); await tick();
  env.el('#ac-locate-result').text === 'Locate failed: bad bay.' && env.timers.length === 0 ? ok('{error} reply: shown, no refresh') : bad('{error}: ' + env.el('#ac-locate-result').text);
  // a good answer: no failure text; the result is shown; a later success clears an earlier failure
  env = makeEnv(() => ({resolve: {status: 'ok', rc: 0, lines: ['leds_gpio: loaded']}}));
  vm.runInContext('kmodsInstall()', env.ctx); await tick();
  env.el('#ac-kmods-result').text === 'leds_gpio: loaded' && env.timers.length === 1 ? ok('success: the install result is shown, refresh scheduled') : bad('success: ' + env.el('#ac-kmods-result').text);
  let n = 0;
  env = makeEnv(() => (n++ === 0 ? {reject: http500} : {resolve: {status: 'ok'}}));
  vm.runInContext("doAction('ledOn')", env.ctx); await tick();
  vm.runInContext("doAction('ledOn')", env.ctx); await tick();
  env.el('#ac-action-result').text === '' && !env.el('#ac-action-result').classes.has('ac-hot') ? ok('a new click clears the earlier failure') : bad('stale failure: ' + env.el('#ac-action-result').text);
  // LCD tab, Apply with no screen ticked: nothing is sent (an empty list would be saved and come back as the defaults)
  env = makeEnv(() => ({resolve: {status: 'ok'}}), false);
  vm.runInContext('saveLcdConfig()', env.ctx); await tick();
  env.posts.length === 0 && env.el('#ac-lcd-result').text === 'Choose at least one screen.' && env.el('#ac-lcd-result').classes.has('ac-hot') && env.timers.length === 0
    ? ok('no screen ticked: nothing sent, said so next to the button') : bad('no screen ticked: sent ' + JSON.stringify(env.posts) + ', text ' + JSON.stringify(env.el('#ac-lcd-result').text));
  env = makeEnv(() => ({resolve: {status: 'ok'}}));
  vm.runInContext('saveLcdConfig()', env.ctx); await tick();
  env.posts.join() === 'saveLcdConfig,restartLcd' && env.el('#ac-lcd-result').text === '' ? ok('screens ticked: saved and restarted as before') : bad('screens ticked: sent ' + JSON.stringify(env.posts) + ', text ' + JSON.stringify(env.el('#ac-lcd-result').text));
  console.log(fail ? 'js-failure: FAILED' : 'js-failure: ALL PASSED');
  process.exit(fail);
})();
