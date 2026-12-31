const assert = require('node:assert/strict');
const {createRequire} = require('node:module');
const {test} = require('node:test');

test('both parser trees use the patched feed and subset helpers', () => {
  const fixed = createRequire(require.resolve('domutils'))('domutils-fixed');
  for (const consumer of ['cheerio', 'renderkid']) {
    const load = createRequire(require.resolve(consumer));
    const parser = load('htmlparser2');
    const select = load('css-select');
    for (const dependency of ['htmlparser2', 'css-select']) {
      const utils = createRequire(load.resolve(dependency))('domutils');
      assert.equal(utils.getFeed, fixed.getFeed);
      assert.equal(utils.removeSubsets, fixed.removeSubsets);
    }
    const feed = parser.parseFeed(
      '<rss><channel><item><item><media:content url="a"/></item></item></channel></rss>',
    );
    assert.equal(feed.items.length, 1);
    assert.equal(feed.items[0].media.length, 1);
    const doc = parser.parseDocument('<div><p><b>one</b></p></div>');
    const roots = select.selectAll('div, p', doc);
    assert.equal(select.selectAll('b', [...roots, ...roots]).length, 1);
  }
});

test('Cheerio can traverse overlapping roots and filter tags', () => {
  const $ = require('cheerio').load('<div><p><b>one</b><b>two</b></p></div>');
  assert.equal($('div, p').find('b:first').text(), 'one');
  assert.equal($('p').children().last().text(), 'two');
});

test('renderkid renders nested markup with the shared parser', () => {
  const RenderKid = require('renderkid');
  assert.match(new RenderKid().render('<div><strong>docs</strong></div>'), /docs/);
});
