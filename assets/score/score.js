'use strict';

const sheet = document.getElementById('sheet');
const state = document.getElementById('state');
const returnToPlayback = document.getElementById('returnToPlayback');
const buffers = { score: [], timeline: [], preview: [] };
const previewVersion = 2;
let toolkit;
let engineLoading = false;
let pendingSource;
let engraved = false;
let previewShown = false;
let pages = [];
let pageObserver;
let notes = [];
let latestEnd = [];
let highlighted = new Set();
let activeNotes = [];
let focusNote;
let position = -1;
let browsing = false;

function notify(message) {
  if (window.webkit?.messageHandlers?.scoreStatus) {
    window.webkit.messageHandlers.scoreStatus.postMessage(message);
  } else {
    window.ScoreStatus?.postMessage(message);
  }
}

function showError(stage = 'runtime') {
  state.hidden = false;
  state.textContent = 'Không thể hiển thị khuông nhạc.';
  console.error('Score engraving failed at ' + stage);
  notify('error');
}

function init() {
  try {
    if (toolkit) return;
    toolkit = new verovio.toolkit();
    toolkit.setOptions({
      expandNever: true,
      breaks: 'auto',
      pageWidth: 1500,
      pageHeight: 1600,
      pageMarginLeft: 32,
      pageMarginRight: 32,
      adjustPageHeight: true,
      lyricWordSpace: 4.5,
      svgViewBox: true,
    });
    if (pendingSource) continueEngraving();
  } catch (_) {
    showError('runtime');
  }
}

function startEngine() {
  if (toolkit) return continueEngraving();
  if (engineLoading) return;
  engineLoading = true;
  const script = document.createElement('script');
  script.src = 'verovio-toolkit-wasm.js';
  script.onerror = () => showError('runtime');
  script.onload = () => {
    if (typeof verovio === 'undefined') return showError('runtime');
    if (verovio.module.calledRun) init();
    else {
      verovio.module.onRuntimeInitialized = init;
      verovio.module.onAbort = () => showError('runtime');
    }
  };
  document.head.appendChild(script);
}

function continueEngraving() {
  // Paint the cached first page before doing the full layout in the background.
  if (previewShown) requestAnimationFrame(() => window.setTimeout(engrave, 0));
  else engrave();
}

function renderPage(number) {
  const container = pages[number - 1];
  if (!container || container.firstElementChild) return;
  container.innerHTML = toolkit.renderToSVG(number);
  pageObserver.unobserve(container);
}

function buildPages(count, firstPageSvg) {
  pages = Array.from({ length: count }, (_, index) => {
    const container = document.createElement('div');
    container.className = 'score-page';
    container.dataset.page = index + 1;
    return container;
  });
  pages[0].innerHTML = firstPageSvg;
  sheet.replaceChildren(...pages);
  pageObserver = new IntersectionObserver(entries => {
    try {
      for (const entry of entries) {
        if (entry.isIntersecting) renderPage(Number(entry.target.dataset.page));
      }
      highlightActive();
    } catch (_) {
      pageObserver.disconnect();
      showError('page');
    }
  }, { root: sheet, rootMargin: '100% 0px' });
  for (const container of pages.slice(1)) pageObserver.observe(container);
}

function startBrowsing() {
  if (!notes.length || browsing || sheet.scrollHeight <= sheet.clientHeight) return;
  browsing = true;
  returnToPlayback.hidden = false;
}

sheet.addEventListener('touchmove', startBrowsing, { passive: true });
sheet.addEventListener('wheel', startBrowsing, { passive: true });
sheet.addEventListener('keydown', ({ key }) => {
  if (['ArrowDown', 'ArrowUp', 'PageDown', 'PageUp', 'Home', 'End', ' '].includes(key)) {
    startBrowsing();
  }
});
returnToPlayback.addEventListener('click', () => {
  browsing = false;
  returnToPlayback.hidden = true;
  followCurrentNote(true);
  highlightActive();
});

function append(kind, encoded) {
  if (!Object.prototype.hasOwnProperty.call(buffers, kind)) return;
  const binary = atob(encoded);
  buffers[kind].push(Uint8Array.from(binary, char => char.charCodeAt(0)));
}

function read(kind) {
  const chunks = buffers[kind];
  const first = chunks[0] ?? [];
  const encoding = first[0] === 0xff || (first[0] === 60 && first[1] === 0)
    ? 'utf-16le'
    : first[0] === 0xfe || (first[0] === 0 && first[1] === 60)
      ? 'utf-16be'
      : 'utf-8';
  const decoder = new TextDecoder(encoding, { fatal: true });
  const result = chunks.map(chunk => decoder.decode(chunk, { stream: true })).join('')
    + decoder.decode();
  buffers[kind] = [];
  return result;
}

function load() {
  let stage = 'xml';
  try {
    const source = read('score');
    if (/<!ENTITY/i.test(source)) throw new Error('Unsupported entity');
    const xml = new DOMParser().parseFromString(
      source.replace(/<!DOCTYPE\s+[^>[]*>/i, ''), 'application/xml',
    );
    if (xml.documentElement.localName !== 'score-partwise' ||
        xml.getElementsByTagName('parsererror').length) {
      throw new Error('Invalid MusicXML');
    }

    const ids = new Map();
    let sequence = 0;
    for (const part of children(xml.documentElement, 'part')) {
      const partId = part.getAttribute('id');
      children(part, 'measure').forEach((measure, measureIndex) => {
        children(measure, 'note').forEach((note, noteIndex) => {
          const id = 'harmonia-score-n' + sequence++;
          note.setAttribute('id', id);
          ids.set([partId, measureIndex, noteIndex].join(':'), id);
        });
      });
    }
    pendingSource = new XMLSerializer().serializeToString(xml);

    stage = 'timeline';
    notes = JSON.parse(read('timeline')).flatMap(([locator, start, end]) => {
      const id = ids.get(locator);
      if (!id) return [];
      return [{ id, start, end }];
    }).sort((a, b) => a.start - b.start);
    let maxEnd = 0;
    latestEnd = notes.map(note => (maxEnd = Math.max(maxEnd, note.end)));
    if (buffers.preview.length) {
      try {
        const preview = JSON.parse(read('preview'));
        if (preview.version === previewVersion && Number.isInteger(preview.pageCount) &&
            preview.pageCount > 0 && typeof preview.svg === 'string' &&
            preview.svg.trimStart().startsWith('<svg ')) {
          sheet.innerHTML = preview.svg;
          state.hidden = true;
          previewShown = true;
          notify('loaded');
        }
      } catch (_) {
        // A missing/outdated preview falls back to the verified MusicXML.
      }
    }
    if (previewShown) requestAnimationFrame(() => window.setTimeout(startEngine, 0));
    else startEngine();
  } catch (_) {
    showError(stage);
  }
}

function engrave() {
  try {
    if (!toolkit.loadData(pendingSource)) throw new Error('Invalid score');
    pendingSource = null;
    const pageCount = toolkit.getPageCount();
    if (pageCount < 1) throw new Error('No engraving pages');
    const firstPageSvg = previewShown ? sheet.innerHTML : toolkit.renderToSVG(1);
    buildPages(pageCount, firstPageSvg);
    engraved = true;
    state.hidden = true;
    if (!previewShown) {
      notify('loaded');
      const preview = JSON.stringify({ version: previewVersion, svg: firstPageSvg, pageCount });
      if (preview.length <= 2 * 1024 * 1024) {
        for (let offset = 0; offset < preview.length;) {
          let end = Math.min(offset + 24 * 1024, preview.length);
          const last = preview.charCodeAt(end - 1);
          if (last >= 0xd800 && last <= 0xdbff) end--;
          notify('preview:' + preview.slice(offset, end));
          offset = end;
        }
        notify('preview-done');
      }
    }
    const currentPosition = position;
    position = -1;
    if (currentPosition >= 0) {
      focusNote = null;
      progress(currentPosition);
    }
    notify('engraved');
  } catch (_) {
    showError('engraving');
  }
}

function children(element, name) {
  return Array.from(element.children).filter(child => child.localName === name);
}

function followCurrentNote(force = false) {
  if (!focusNote) {
    if (force) sheet.scrollTop = 0;
    return;
  }
  let element = document.getElementById(focusNote.id);
  if (!element && engraved) {
    renderPage(toolkit.getPageWithElement(focusNote.id));
    element = document.getElementById(focusNote.id);
  }
  if (!element) return;
  const note = element.getBoundingClientRect();
  const viewport = sheet.getBoundingClientRect();
  if (force || note.top < viewport.top || note.bottom > viewport.bottom) {
    sheet.scrollTop += note.top + note.height / 2 - viewport.top - viewport.height / 2;
  }
}

function highlightActive() {
  const current = new Set(activeNotes.map(note => document.getElementById(note.id)).filter(Boolean));
  for (const element of highlighted) {
    if (!current.has(element)) element.classList.remove('active-note');
  }
  for (const element of current) {
    if (!highlighted.has(element)) element.classList.add('active-note');
  }
  highlighted = current;
}

function progress(seconds) {
  if ((!engraved && !previewShown) || position === seconds) return;
  position = seconds;
  let lo = 0;
  let hi = latestEnd.length;
  while (lo < hi) {
    const mid = (lo + hi) >>> 1;
    if (latestEnd[mid] <= seconds) lo = mid + 1;
    else hi = mid;
  }
  activeNotes = [];
  let end = lo;
  for (; end < notes.length && notes[end].start <= seconds; end++) {
    if (notes[end].end > seconds) activeNotes.push(notes[end]);
  }
  const latestStart = activeNotes[activeNotes.length - 1]?.start;
  const focus = activeNotes.find(note => note.start === latestStart) ?? notes[end - 1] ?? notes[0];
  const focusChanged = focus?.id !== focusNote?.id;
  focusNote = focus;
  if (!browsing && focusChanged) followCurrentNote();
  highlightActive();
}

window.HarmoniaScore = { append, load, progress };
notify('ready');
