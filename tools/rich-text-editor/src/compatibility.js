import { Node, mergeAttributes } from '@tiptap/core'
import { Fragment, Slice } from '@tiptap/pm/model'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { AddMarkStep, RemoveMarkStep, ReplaceStep } from '@tiptap/pm/transform'
import { TaskItem } from '@tiptap/extension-list'
import Blockquote from '@tiptap/extension-blockquote'
import { TableCell, TableHeader } from '@tiptap/extension-table'

// Match the stored identities used by Vikunja's web editor, without importing
// its Vue views or adding authoring controls to the PoC.
function newTaskId() {
  return window.crypto.randomUUID()
}

function pastedContent(fragment) {
  const nodes = []
  fragment.forEach(node => {
    const content = pastedContent(node.content)
    nodes.push(node.type.name === 'taskItem'
      ? node.type.create({ ...node.attrs, taskId: null }, content, node.marks)
      : node.copy(content))
  })
  return Fragment.fromArray(nodes)
}

function canChangeChecklistIdentity(step, doc) {
  if (step instanceof AddMarkStep || step instanceof RemoveMarkStep) return false
  if (!(step instanceof ReplaceStep) || step.slice.openStart || step.slice.openEnd) return true
  const from = doc.resolve(step.from)
  const to = doc.resolve(step.to)
  // Replacing text within a single textblock keeps all enclosing checklist items.
  if (!from.parent.isTextblock || !from.sameParent(to)) return true
  const { content } = step.slice
  for (let index = 0; index < content.childCount; index++) {
    if (!content.child(index).isText) return true
  }
  return false
}

export const IdentifiedTaskItem = TaskItem.extend({
  addNodeView() {
    const createTaskItem = this.parent()
    return props => {
      const nodeView = createTaskItem(props)
      const { editor, getPos } = props
      const label = nodeView.dom.querySelector(':scope > label')
      const checkbox = label.querySelector('input[type="checkbox"]')
      label.addEventListener('pointerdown', event => event.preventDefault())
      // Keep Tiptap's DOM and accessibility updates, but skip its focus command on edits.
      label.addEventListener('change', event => {
        if (event.target !== checkbox || !editor.isEditable) return
        event.stopImmediatePropagation()
        editor.commands.command(({ tr }) => {
          const position = getPos()
          const item = position === undefined ? null : tr.doc.nodeAt(position)
          if (!item || item.type !== props.node.type || item.attrs.checked === checkbox.checked) return false
          tr.setNodeMarkup(position, undefined, { ...item.attrs, checked: checkbox.checked })
          tr.setMeta('editorFeedback', 'checklistToggled')
          return true
        })
      }, true)
      return {
        ...nodeView,
        stopEvent: event => label.contains(event.target) || nodeView.stopEvent?.(event) === true,
      }
    }
  },
  addAttributes() {
    return {
      ...this.parent?.(),
      taskId: {
        default: null,
        keepOnSplit: false,
        parseHTML: element => element.getAttribute('data-task-id') || newTaskId(),
        renderHTML: attributes => attributes.taskId ? { 'data-task-id': attributes.taskId } : {},
      },
    }
  },
  addProseMirrorPlugins() {
    return [
      ...(this.parent?.() ?? []),
      new Plugin({
        key: new PluginKey('vikunjaTaskItemIdentity'),
        props: {
          // A pasted copy must get a new identity even when inserted BEFORE the
          // original. Existing items keep their IDs. Plain document loads do not
          // go through this clipboard hook.
          transformPasted: slice => new Slice(pastedContent(slice.content), slice.openStart, slice.openEnd),
        },
        appendTransaction(transactions, _oldState, state) {
          if (!transactions.some(transaction => transaction.steps.some(
            (step, index) => canChangeChecklistIdentity(step, transaction.docs[index]),
          ))) return null
          const used = new Set()
          const repair = []
          state.doc.descendants((node, position) => {
            if (node.type.name !== 'taskItem') return
            const id = node.attrs.taskId
            if (!id || used.has(id)) repair.push({ node, position })
            else used.add(id)
          })
          if (!repair.length) return null
          const transaction = state.tr
          for (const { node, position } of repair) {
            let id
            do { id = newTaskId() } while (used.has(id))
            used.add(id)
            transaction.setNodeMarkup(position, undefined, { ...node.attrs, taskId: id })
          }
          return transaction
        },
      }),
    ]
  },
})

export const ReplyBlockquote = Blockquote.extend({
  addAttributes() {
    return {
      ...this.parent?.(),
      commentId: {
        default: null,
        parseHTML: element => {
          const value = Number(element.getAttribute('data-comment-id'))
          return Number.isSafeInteger(value) && value > 0 ? value : null
        },
        renderHTML: attributes => attributes.commentId ? { 'data-comment-id': attributes.commentId } : {},
      },
    }
  },
})

function safeColor(value) {
  return typeof value === 'string' && /^(#[0-9a-f]{3,4}|#[0-9a-f]{6}|#[0-9a-f]{8}|rgba?\([\d\s.,%]+\)|[a-z]+)$/i.test(value.trim())
    ? value.trim() : null
}

function withCellBackground(extension) {
  return extension.extend({
    addAttributes() {
      return {
        ...this.parent?.(),
        backgroundColor: {
          default: null,
          parseHTML: element => safeColor(element.getAttribute('data-background-color')),
          renderHTML: attributes => {
            const color = safeColor(attributes.backgroundColor)
            return color ? { 'data-background-color': color, style: `background-color: ${color}` } : {}
          },
        },
      }
    },
  })
}

export const ColoredTableCell = withCellBackground(TableCell)
export const ColoredTableHeader = withCellBackground(TableHeader)

// Older Vikunja descriptions contain empty mention-user elements whose label
// was drawn by a Vue NodeView. Serialize readable text as well as identity so
// the PoC's HTML preview can display them without that Vue component.
export const ExistingUserMention = Node.create({
  name: 'userMention',
  group: 'inline',
  inline: true,
  atom: true,
  selectable: true,
  addAttributes() {
    return Object.fromEntries([
      ['id', 'data-id'], ['label', 'data-label'], ['suggestionChar', 'data-mention-suggestion-char'],
    ].map(([name, attribute]) => [name, {
      default: null,
      parseHTML: element => element.getAttribute(attribute),
      renderHTML: attributes => attributes[name] !== null ? { [attribute]: attributes[name] } : {},
    }]))
  },
  parseHTML() { return [{ tag: 'mention-user' }] },
  renderHTML({ node, HTMLAttributes }) {
    return ['mention-user', mergeAttributes(HTMLAttributes), `@${node.attrs.label ?? node.attrs.id ?? ''}`]
  },
  renderText({ node }) { return `@${node.attrs.label ?? node.attrs.id ?? ''}` },
})

export const additionalLinkProtocols = ['ftp', 'git', 'obsidian', 'notion', 'message']
