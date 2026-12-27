import assert from 'node:assert/strict'
import test from 'node:test'
import { canonicalLanguage, highlight } from './src/code-highlighter.js'

function runs(code, language) {
  const flat = highlight(code, language)
  const result = []
  let offset = 0
  for (let i = 0; i < flat.length; i += 2) {
    result.push([code.slice(offset, offset + flat[i]), flat[i + 1]])
    offset += flat[i]
  }
  assert.equal(offset, code.length, 'runs must cover the whole string')
  return result
}

test('splits code into runs by kind', () => {
  assert.deepEqual(runs('let a = 1 // one', 'swift'), [
    ['let', 'keyword'], [' a = ', 'plain'], ['1', 'number'], [' ', 'plain'], ['// one', 'comment'],
  ])
})

test('code interpolated in a string goes back to plain', () => {
  const kinds = runs('const a = `x ${b} y`', 'javascript')
  assert.deepEqual(kinds.slice(-3), [['`x ', 'string'], ['${b}', 'plain'], [' y`', 'string']])
})

test('tells type names from function names', () => {
  const swift = runs('struct Task {}\nfunc run() {}', 'swift')
  assert.ok(swift.some(([text, kind]) => text === 'Task' && kind === 'type'))
  assert.ok(swift.some(([text, kind]) => text === 'run' && kind === 'function'))
})

test('accepts the aliases people type', () => {
  for (const alias of ['js', 'ts', 'tsx', 'py', 'sh', 'yml', 'html', 'rb', 'cs', 'kt', 'docker', 'toml']) {
    assert.notEqual(highlight('a', alias), null, alias)
  }
})

test('counts UTF-16 units and keeps every character', () => {
  runs('let s = "👩‍💻 ñ"\r\n\tprint(s)\n', 'swift')
  runs('<a href="x">&amp; </a>', 'html')
  assert.deepEqual(highlight('', 'swift'), [])
})

test('returns null for a language that is not bundled', () => {
  assert.equal(highlight('a', 'mermaid'), null)
})

test('resolves aliases to the language that is stored', () => {
  assert.equal(canonicalLanguage('js'), 'javascript')
  assert.equal(canonicalLanguage('HTML'), 'xml')
  assert.equal(canonicalLanguage('swift'), 'swift')
  assert.equal(canonicalLanguage('mermaid'), null)
  assert.equal(canonicalLanguage(null), null)
})
