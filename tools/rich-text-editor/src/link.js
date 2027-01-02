import { getMarkRange } from '@tiptap/core'
import Link from '@tiptap/extension-link'
import { closeHistory } from '@tiptap/pm/history'
import { TextSelection } from '@tiptap/pm/state'

// Typing at either edge of a link adds plain text. Tiptap extends links there
// while autolink is on, which leaves no way out of a link without a new line.
export const BoundedLink = Link.extend({ inclusive: () => false })

export function linkContext(state) {
  const { doc, selection } = state
  const { from, to, $from, $to } = selection
  const type = state.schema.marks.link
  if (!(selection instanceof TextSelection) ||
      !$from.parent.type.allowsMarkType(type) || !$to.parent.type.allowsMarkType(type)) return null

  let containsText = selection.empty
  let containsCodeBlock = false
  doc.nodesBetween(from, to, node => {
    if (node.isText) containsText = true
    if (node.type.spec.code) containsCodeBlock = true
  })
  if (!containsText || containsCodeBlock) return null

  const range = getMarkRange($from, type)
  if (range && to <= range.to) {
    const start = doc.resolve(range.from)
    const mark = type.isInSet(start.nodeAfter.marks)
    return { ...range, mark }
  }
  return { from, to, mark: null }
}

function webURL(input) {
  const value = input.trim()
  const absolute = /^https?:\/\//i.test(value)
  // A missing scheme is only inferred for a domain or IP address with dots.
  if (!absolute && !/^[^/:?#@]+\.[^/:?#@.]+(?::\d+)?(?:[/?#]|$)/.test(value)) return null
  if (/[\s\\\u0000-\u001f\u007f]/u.test(value)) return null
  const address = absolute ? value : 'https://' + value
  if (!/^https?:\/\/[^/?#]/i.test(address)) return null
  try {
    const url = new URL(address)
    return url.hostname && !url.username && !url.password ? url.href : null
  } catch {
    return null
  }
}

export function applyLink(editor, session, input, label) {
  const { doc, selection, from, to, mark } = session
  if (doc !== editor.state.doc) return 'unavailable'

  const type = editor.schema.marks.link
  const remove = input === null
  if (remove && !mark) return 'unavailable'
  if (mark && input?.trim() === mark.attrs.href) return 'applied'
  const href = remove ? null : webURL(input)
  if (!remove && !href) return 'invalidURL'

  const tr = closeHistory(editor.state.tr.setSelection(selection))
  // Avoid converting the dialog's label to HTML. Inherit the caret's other marks.
  if (from === to) {
    const text = label.trim() || href
    const marks = type.removeFromSet(editor.state.storedMarks ?? selection.$from.marks())
    const linkedText = editor.schema.text(text, type.create({ href }).addToSet(marks))
    tr.replaceSelectionWith(linkedText, false)
    tr.setStoredMarks(marks)
  } else if (remove) {
    tr.removeMark(from, to, type)
  } else if (mark && doc.textBetween(from, to).trim() === mark.attrs.href) {
    // A link that shows its own address keeps doing so, rather than naming the old one.
    const marks = type.create({ ...mark.attrs, href }).addToSet(doc.resolve(from).nodeAfter.marks)
    tr.replaceWith(from, to, editor.schema.text(href, marks))
  } else {
    tr.addMark(from, to, type.create({ ...mark?.attrs, href }))
  }
  tr.setMeta('preventAutolink', true)
  if (tr.docChanged) {
    editor.view.dispatch(tr)
    editor.view.dispatch(closeHistory(editor.state.tr))
  }
  return 'applied'
}
