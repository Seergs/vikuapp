import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
import { canonicalLanguage, highlight } from './code-highlighter.js'

// Same limits as `CodeHighlightRequest` in VikuDesignSystem.
const maximumLineCount = 500
const maximumLength = 30000
// Longer blocks keep their previous colors while typing and catch up on a pause.
const immediateLength = 4000
const refreshDelay = 200

const key = new PluginKey('codeHighlighting')
// Nodes are immutable, so a block that didn't change never runs through the highlighter again.
const cachedRuns = new WeakMap()

function runsFor(node) {
  if (cachedRuns.has(node)) return cachedRuns.get(node)
  const code = node.textContent
  const language = canonicalLanguage(node.attrs.language)
  const runs = language && code.length <= maximumLength && code.split('\n', maximumLineCount + 1).length <= maximumLineCount
    ? highlight(code, language) : []
  cachedRuns.set(node, runs)
  return runs
}

function decorationsFor(node, position) {
  const decorations = []
  const runs = runsFor(node)
  let offset = position + 1
  for (let i = 0; i < runs.length; i += 2) {
    const end = offset + runs[i]
    if (runs[i + 1] !== 'plain') {
      decorations.push(Decoration.inline(offset, end, { class: `code-token-${runs[i + 1]}` }))
    }
    offset = end
  }
  return decorations
}

// The part of the new document touched by a transaction.
function changedRange({ mapping, doc }) {
  let from = Infinity
  let to = -Infinity
  mapping.maps.forEach((map, index) => map.forEach((_oldStart, _oldEnd, start, end) => {
    const later = mapping.slice(index + 1)
    from = Math.min(from, later.map(start, -1))
    to = Math.max(to, later.map(end, 1))
  }))
  return from <= to ? { from: Math.max(0, from), to: Math.min(doc.content.size, to) } : null
}

/** Colors code blocks with decorations, so the colors never reach the saved HTML. */
export function codeHighlighting(nodeName) {
  function highlightAll(doc) {
    const decorations = []
    doc.descendants((node, position) => {
      if (node.type.name === nodeName) decorations.push(...decorationsFor(node, position))
      return !node.isTextblock
    })
    return { decorations: DecorationSet.create(doc, decorations), stale: false }
  }

  return new Plugin({
    key,
    state: {
      init: (_config, state) => highlightAll(state.doc),
      apply(transaction, previous) {
        if (transaction.getMeta(key)) return highlightAll(transaction.doc)
        if (!transaction.docChanged) return previous

        let decorations = previous.decorations.map(transaction.mapping, transaction.doc)
        let stale = previous.stale
        const range = changedRange(transaction)
        // Redrawing text while the keyboard composes it can interrupt the composition.
        const composing = transaction.getMeta('composition') !== undefined
        if (range) {
          transaction.doc.nodesBetween(range.from, range.to, (node, position) => {
            if (!node.isTextblock) return true
            const isCode = node.type.name === nodeName
            if (isCode && (composing || (node.content.size > immediateLength && !cachedRuns.has(node)))) {
              stale = true
              return false
            }
            // Also clears a block that just stopped being code.
            decorations = decorations.remove(decorations.find(position, position + node.nodeSize))
            if (isCode) decorations = decorations.add(transaction.doc, decorationsFor(node, position))
            return false
          })
        }
        return { decorations, stale }
      },
    },
    props: {
      decorations: state => key.getState(state).decorations,
    },
    view() {
      let timer
      function schedule(view) {
        clearTimeout(timer)
        timer = setTimeout(() => {
          if (view.composing) schedule(view)
          else view.dispatch(view.state.tr.setMeta(key, true))
        }, refreshDelay)
      }
      return {
        update(view) {
          if (key.getState(view.state).stale) schedule(view)
        },
        destroy: () => clearTimeout(timer),
      }
    },
  })
}
