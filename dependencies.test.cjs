const assert = require('node:assert/strict');
const {createRequire} = require('node:module');
const {test} = require('node:test');

test('Cheerio parses fragments, matches selectors and serializes entities', () => {
  const $ = require('cheerio').load('<ul><li>A<li data-id="2">B &amp; C</ul>', {}, false);
  const item = $('ul > li:nth-child(2)[data-id="2"]');
  assert.equal(item.text(), 'B & C');
  assert.equal(item.html(), 'B &amp; C');
  assert.equal($('li:not([data-id])').text(), 'A');
});

test('webpack plugins can serialize cache keys and options', () => {
  for (const plugin of ['copy-webpack-plugin', 'css-minimizer-webpack-plugin', 'terser-webpack-plugin']) {
    const serialize = createRequire(require.resolve(plugin))('serialize-javascript');
    const options = {enabled: true, name: 'a & b', values: [1, 2]};
    assert.deepEqual(JSON.parse(serialize(options)), options);
    assert.match(serialize(/docs/i), /docs/);
  }
});

test('SockJS can load the CommonJS UUID v4 API', () => {
  const sockjs = require('sockjs');
  assert.equal(typeof sockjs.createServer, 'function');
  const {v4, validate, version} = createRequire(require.resolve('sockjs'))('uuid');
  const id = v4();
  assert.ok(validate(id));
  assert.equal(version(id), 4);
});
