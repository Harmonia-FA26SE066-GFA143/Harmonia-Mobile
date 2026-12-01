const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../assets/score/score.js'), 'utf8');

function start(preview, timeline = []) {
  const notifications = [], tasks = [], scripts = [], elements = new Map(), layouts = [];
  const rendered = [];
  const observers = [];
  const pageCount = timeline.length || 2;
  function element() {
    const classes = new Set();
    return {
      events: {}, dataset: {}, hidden: true, innerHTML: '', children: [],
      scrollTop: 0, scrollHeight: 300, clientHeight: 100,
      get firstElementChild() { return this.innerHTML ? {} : null; },
      addEventListener(name, handler) { this.events[name] = handler; },
      replaceChildren(...children) { this.children = children; this.innerHTML = ''; },
      classList: { add: value => classes.add(value), remove: value => classes.delete(value),
        contains: value => classes.has(value) },
      getBoundingClientRect() { return { top: 0, bottom: 100, height: 100 }; },
    };
  }
  const score = {
    localName: 'score-partwise', children: [{
      localName: 'part', getAttribute: () => 'P1', children: [{
        localName: 'measure', children: timeline.map(() => ({
          localName: 'note', setAttribute() {},
        })),
      }],
    }],
  };
  const context = {
    console: { error() {} }, TextDecoder, Uint8Array,
    atob: value => Buffer.from(value, 'base64').toString('binary'),
    requestAnimationFrame: callback => tasks.push(callback),
    DOMParser: class { parseFromString() { return {
      documentElement: score,
      getElementsByTagName: () => [],
    }; } },
    XMLSerializer: class { serializeToString() { return '<score-partwise/>'; } },
    IntersectionObserver: class {
      constructor(callback, options) { this.callback = callback; this.options = options; observers.push(this); }
      observe() {}
      unobserve() {}
      disconnect() {}
      reveal(target) { this.callback([{ target, isIntersecting: true }]); }
    },
    document: {
      getElementById(id) {
        if (id.startsWith('harmonia-score-n')) {
          const index = Number(id.substring('harmonia-score-n'.length));
          const sheet = elements.get('sheet');
          if (!sheet.children[index]?.firstElementChild) return null;
          if (!elements.has(id)) {
            const note = element();
            note.getBoundingClientRect = () => {
              const top = index * 100 + 50 - sheet.scrollTop;
              return { top, bottom: top + 12, height: 12 };
            };
            elements.set(id, note);
          }
        }
        if (!elements.has(id)) elements.set(id, element());
        return elements.get(id);
      },
      createElement: element, head: { appendChild: script => scripts.push(script) },
    },
    window: {
      ScoreStatus: { postMessage: message => notifications.push(message) },
      setTimeout: callback => tasks.push(callback),
    },
    verovio: { module: {}, toolkit: class {
      setOptions(options) { layouts.push(options); }
      loadData() { return true; }
      getPageCount() { return pageCount; }
      getPageWithElement(id) { return Number(id.substring('harmonia-score-n'.length)) + 1; }
      renderToSVG(page) { rendered.push(page); return `<svg data-page="${page}" width="1200"></svg>`; }
    } },
  };
  vm.runInNewContext(source, context);
  assert.deepEqual(notifications, ['ready'], 'Bridge must be ready before loading the engine');
  assert.equal(scripts.length, 0);
  for (const [kind, value] of [
    ['score', '<score-partwise/>'], ['timeline', JSON.stringify(timeline)],
    ...(preview ? [['preview', preview]] : []),
  ]) context.window.HarmoniaScore.append(kind, Buffer.from(value).toString('base64'));
  context.window.HarmoniaScore.load();
  return { context, notifications, tasks, scripts, elements, layouts, rendered, observers };
}

const cold = start();
cold.scripts[0].onload();
for (const task of cold.tasks) task();
assert.deepEqual(cold.notifications, ['ready'], 'Slow initialization must not be a permanent error');
cold.context.verovio.module.onRuntimeInitialized();
assert(cold.notifications.includes('loaded'));
assert.equal(cold.layouts[0].pageWidth, 1500);
assert.equal(cold.layouts[0].lyricWordSpace, 4.5);
assert(cold.notifications.some(message => message.startsWith('preview:{"version":2,')));
assert.equal(cold.notifications.at(-1), 'engraved');
cold.context.verovio.module.onAbort();
assert.equal(cold.notifications.at(-1), 'error', 'Actual engine failure must be reported');

const warm = start(JSON.stringify({ version: 2, svg: '<svg width="1500"></svg>', pageCount: 2 }));
assert.deepEqual(warm.notifications, ['ready', 'loaded']);
assert.equal(warm.scripts.length, 0, 'Cached sheet must paint before loading the large engine script');
assert.equal(warm.elements.get('sheet').children.length, 0);
for (const task of warm.tasks) task();
warm.tasks.length = 0;
warm.scripts[0].onload();
warm.context.verovio.module.onRuntimeInitialized();
for (const task of warm.tasks) task();
assert.equal(warm.elements.get('sheet').children.length, 2);
assert.equal(warm.elements.get('sheet').children[0].innerHTML, '<svg width="1500"></svg>');
assert.deepEqual(warm.rendered, [], 'Keep the verified preview as the first page');
assert.equal(warm.notifications.at(-1), 'engraved');

const old = start(JSON.stringify({ version: 1, svg: '<svg width="1200"></svg>', pageCount: 2 }));
assert.deepEqual(old.notifications, ['ready'], 'Older previews must not display the previous layout');
old.scripts[0].onload();
old.context.verovio.module.onRuntimeInitialized();
assert(old.notifications.some(message => message.startsWith('preview:{"version":2,')));

const corrupt = start('{invalid preview');
corrupt.scripts[0].onload();
corrupt.context.verovio.module.onRuntimeInitialized();
assert(corrupt.notifications.includes('loaded'), 'Corrupt previews must use the verified score');

const continuous = start(null, [
  ['P1:0:0', 0, 1], ['P1:0:1', 2, 3], ['P1:0:2', 4, 5],
]);
continuous.scripts[0].onload();
continuous.context.verovio.module.onRuntimeInitialized();
const { HarmoniaScore } = continuous.context.window;
const sheet = continuous.elements.get('sheet');
const returnButton = continuous.elements.get('returnToPlayback');
const observer = continuous.observers[0];
assert.equal(sheet.children.length, 3);
assert.equal(observer.options.root, sheet);
assert.deepEqual(continuous.rendered, [1], 'Render further pages only near the viewport or on seek');
HarmoniaScore.progress(2.5);
assert.deepEqual(continuous.rendered, [1, 2]);
assert.equal(sheet.scrollTop, 106, 'Playback follows the active note across pages');
assert(continuous.elements.get('harmonia-score-n1').classList.contains('active-note'));
sheet.events.touchmove();
assert.equal(returnButton.hidden, false);
sheet.scrollTop = 40;
HarmoniaScore.progress(4.5);
assert.equal(sheet.scrollTop, 40, 'Manual browsing is not interrupted by playback');
assert.deepEqual(continuous.rendered, [1, 2]);
observer.reveal(sheet.children[2]);
assert.deepEqual(continuous.rendered, [1, 2, 3]);
assert(continuous.elements.get('harmonia-score-n2').classList.contains('active-note'));
assert(!continuous.elements.get('harmonia-score-n1').classList.contains('active-note'));
returnButton.events.click();
assert.equal(returnButton.hidden, true);
assert.equal(sheet.scrollTop, 206, 'The return button resumes following the active note');
assert.equal(sheet.children.length, 3, 'Changing the playback position keeps every page in the same scroller');
console.log('Score startup, preview, continuous scrolling and playback follow checks passed');
