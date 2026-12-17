'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

// Load the WebView script in its own global scope without a DOM or a running app.
const context = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, 'ui', 'models.js'), 'utf8'), context);
const { rankModels, rankedTools, modelShare } = context;

function group(Model, source, Total, Cost, Requests = 1) {
  const Usage = { Total, Input: Total, Output: 0, Cache: 0, Creation: 0, Cost, Requests };
  return { Model, Usage, Tools: { [source]: Usage } };
}

test('six positive models have six named slices and zero values stay in the table', () => {
  const groups = Array.from({ length: 7 }, (_, i) => group(String(i), 'CodeX', i, 0));
  const data = rankModels(groups, 'Total');
  assert.equal(data.slices.length, 6);
  assert.equal(data.slices.at(-1).Model, '1');
  assert.equal(data.total, 21);
  assert.equal(data.ranked.at(-1).Model, '0');
  assert.equal(rankModels(groups, 'Cost').slices.length, 0);
  assert.equal(rankModels([], 'Total').total, 0);
});

test('Other combines all measures and tools, without changing the source groups', () => {
  const groups = Array.from({ length: 8 }, (_, i) =>
    group(String(i), i % 2 ? 'Hermes' : 'CodeX', i + 1, 10 - i, i === 1 ? 9 : 1));
  const data = rankModels(groups, 'Total');
  assert.equal(data.total, 36);
  assert.equal(data.slices.length, 6);
  const other = data.slices.at(-1);
  assert.equal(other.Models.length, 3);
  assert.equal(other.Usage.Total, 6);
  assert.equal(other.Usage.Cost, 27);
  assert.equal(other.Usage.Requests, 11);
  assert.equal(other.Tools.CodeX.Total, 4);
  assert.equal(other.Tools.Hermes.Total, 2);
  assert.equal(rankedTools(other, 'Requests')[0][0], 'Hermes');
  assert.equal(rankModels(groups, 'Cost').ranked[0].Model, '0');
  assert.equal(rankModels(groups, 'Requests').ranked[0].Model, '1');
  assert.equal(groups[0].Usage.Total, 1);
});

test('ties use model names and very small shares remain visible', () => {
  const groups = [group('b', 'CodeX', 1, 1), group('a', 'Hermes', 1, 1)];
  assert.equal(rankModels(groups, 'Cost').ranked[0].Model, 'a');
  assert.equal(modelShare(0, 0), '—');
  assert.equal(modelShare(1, 100000), '<0.1%');
  assert.equal(modelShare(99999, 100000), '>99.9%');
  assert.equal(modelShare(2, 3), '66.7%');
});
