import hljs from 'highlight.js/lib/core'
import { createLowlight } from 'lowlight'
import bash from 'highlight.js/lib/languages/bash'
import c from 'highlight.js/lib/languages/c'
import cpp from 'highlight.js/lib/languages/cpp'
import csharp from 'highlight.js/lib/languages/csharp'
import css from 'highlight.js/lib/languages/css'
import diff from 'highlight.js/lib/languages/diff'
import dockerfile from 'highlight.js/lib/languages/dockerfile'
import go from 'highlight.js/lib/languages/go'
import ini from 'highlight.js/lib/languages/ini'
import java from 'highlight.js/lib/languages/java'
import javascript from 'highlight.js/lib/languages/javascript'
import json from 'highlight.js/lib/languages/json'
import kotlin from 'highlight.js/lib/languages/kotlin'
import markdown from 'highlight.js/lib/languages/markdown'
import php from 'highlight.js/lib/languages/php'
import python from 'highlight.js/lib/languages/python'
import ruby from 'highlight.js/lib/languages/ruby'
import rust from 'highlight.js/lib/languages/rust'
import shell from 'highlight.js/lib/languages/shell'
import sql from 'highlight.js/lib/languages/sql'
import swift from 'highlight.js/lib/languages/swift'
import typescript from 'highlight.js/lib/languages/typescript'
import xml from 'highlight.js/lib/languages/xml'
import yaml from 'highlight.js/lib/languages/yaml'

const grammars = {
  bash, c, cpp, csharp, css, diff, dockerfile, go, ini, java, javascript, json, kotlin,
  markdown, php, python, ruby, rust, shell, sql, swift, typescript, xml, yaml,
}
const lowlight = createLowlight(grammars)

const canonicalNames = new Map(Object.entries(grammars).flatMap(([name, grammar]) =>
  [name, ...(grammar(hljs).aliases ?? [])].map(alias => [alias.toLowerCase(), name])))

/** The bundled language that `language` names, such as `javascript` for `js`, or `null`. */
export function canonicalLanguage(language) {
  return canonicalNames.get(language?.toLowerCase()) ?? null
}

// Highlight.js has dozens of scopes. These are the kinds the app has colors
// for, and must match `CodeTokenKind` in VikuDesignSystem. `plain` resets the
// color, so code interpolated in a string doesn't look like part of the string.
const kinds = {
  keyword: 'keyword', literal: 'keyword', 'selector-tag': 'keyword', name: 'keyword',
  'template-tag': 'keyword', section: 'keyword',
  string: 'string', regexp: 'string', char: 'string', link: 'string',
  number: 'number', symbol: 'number', bullet: 'number',
  comment: 'comment', quote: 'comment', meta: 'comment', doctag: 'comment',
  type: 'type', class: 'type', built_in: 'type', 'selector-class': 'type', 'selector-id': 'type',
  title: 'function',
  attr: 'attribute', attribute: 'attribute', property: 'attribute', variable: 'attribute',
  'template-variable': 'attribute', 'selector-attr': 'attribute', 'selector-pseudo': 'attribute',
  addition: 'addition', deletion: 'deletion',
  subst: 'plain',
}

function kindOf(node, inherited) {
  const [scope, ...modifiers] = node.properties.className
  if (modifiers.includes('class_')) return 'type'
  return kinds[scope.replace(/^hljs-/, '')] ?? inherited
}

/**
 * Splits `code` into colored runs, as a flat `[length, kind, length, kind, ...]`
 * array that is cheap to hand over to Swift. Lengths count UTF-16 units and
 * add up to the whole string. Returns `null` for a language that isn't bundled.
 */
export function highlight(code, language) {
  if (!lowlight.registered(language)) return null

  const runs = []
  const visit = (node, kind) => {
    if (node.type === 'text') {
      if (runs.length > 0 && runs.at(-1) === kind) runs[runs.length - 2] += node.value.length
      else if (node.value.length > 0) runs.push(node.value.length, kind)
      return
    }
    const own = node.type === 'element' ? kindOf(node, kind) : kind
    node.children.forEach(child => visit(child, own))
  }
  visit(lowlight.highlight(language, code), 'plain')
  return runs
}
