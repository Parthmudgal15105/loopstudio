const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function appWithImport(decodeAudioData) {
  const elements = new Map();
  const saved = [];
  const element = id => {
    if (!elements.has(id)) elements.set(id, { value: '', textContent: '' });
    return elements.get(id);
  };
  const context = {
    document: { getElementById: element },
    window: { addEventListener() {} },
    indexedDB: { open: () => ({}) },
    crypto: { randomUUID: () => 'new-layer' },
    Float32Array,
  };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'public', 'app.js'), 'utf8'), context);
  const first = { id: 'first', title: 'First', layers: [] };
  const second = { id: 'second', title: 'Second', layers: [] };
  context.decodeAudioData = decodeAudioData;
  context.saved = saved;
  context.first = first;
  context.second = second;
  vm.runInContext(`
    current = first;
    ideas = [first, second];
    ctx = { decodeAudioData };
    audio = async () => ctx;
    db = { transaction: () => ({ objectStore: () => ({ put: idea => saved.push(idea.id) }) }) };
    library = () => {};
    render = () => {};
  `, context);
  return { context, elements, first, second, saved };
}

test('an import remains with the sketch selected when decoding began', async () => {
  let release;
  const decoded = new Promise(resolve => { release = resolve; });
  const app = appWithImport(() => decoded);
  const target = { files: [{ name: 'take.wav', arrayBuffer: async () => new ArrayBuffer(0) }], value: 'take.wav' };
  const importing = app.elements.get('import').onchange({ target });
  vm.runInContext('current = second', app.context);
  release({ length: 2, numberOfChannels: 1, sampleRate: 48000, getChannelData: () => new Float32Array([0.25, -0.25]) });
  await importing;
  assert.equal(app.first.layers.length, 1);
  assert.equal(app.second.layers.length, 0);
  assert.deepEqual(app.saved, ['first']);
  assert.match(app.elements.get('status').textContent, /First/);
  assert.equal(target.value, '');
});

test('a failed file leaves a multi-file import unchanged', async () => {
  let calls = 0;
  const app = appWithImport(async () => {
    if (++calls === 2) throw new Error('bad audio');
    return { length: 1, numberOfChannels: 1, sampleRate: 48000, getChannelData: () => new Float32Array([0.5]) };
  });
  const target = { files: [
    { name: 'good.wav', arrayBuffer: async () => new ArrayBuffer(0) },
    { name: 'bad.wav', arrayBuffer: async () => new ArrayBuffer(0) },
  ], value: 'files' };
  await app.elements.get('import').onchange({ target });
  assert.equal(app.first.layers.length, 0);
  assert.deepEqual(app.saved, []);
  assert.match(app.elements.get('status').textContent, /Import failed/);
  assert.equal(target.value, '');
});
