import { Fragment } from '@tiptap/pm/model'
import { TextSelection } from '@tiptap/pm/state'
import { canJoin } from '@tiptap/pm/transform'

const itemTypes = { bulletList: 'listItem', orderedList: 'listItem', taskList: 'taskItem' }

function isListItem(node) {
  return node.type.name === 'listItem' || node.type.name === 'taskItem'
}

// Lists of different kinds can be nested, so only the closest item counts.
export function listItemType({ state }) {
  const { $from } = state.selection
  for (let depth = $from.depth; depth > 0; depth--) {
    if (isListItem($from.node(depth))) return $from.node(depth).type.name
  }
  return 'listItem'
}

// The closest list whose items hold the whole selection, and the items it covers.
function selectedItems({ $from, $to }) {
  const range = $from.blockRange($to, node => Object.hasOwn(itemTypes, node.type.name))
  return range && {
    list: range.parent, depth: range.depth, position: $from.before(range.depth),
    from: range.startIndex, to: range.endIndex,
  }
}

function restoreSelection(tr, { anchor, head }, offset = 0) {
  tr.setSelection(TextSelection.create(tr.doc, anchor + offset, head + offset))
}

// Tiptap can only switch between lists that share an item type. For checklists it
// lifts the text out instead, which breaks up nested lists and reports no support.
function convertList(name) {
  return ({ tr, dispatch }) => {
    const selected = selectedItems(tr.selection)
    if (!selected) return false
    if (!dispatch) return true
    const { list, position } = selected
    const { nodes } = tr.doc.type.schema
    const items = []
    list.forEach(item => items.push(nodes[itemTypes[name]].create(null, item.content)))
    const { selection } = tr
    // Every node keeps its size, so the selection stays at the same positions.
    tr.replaceWith(position, position + list.nodeSize, nodes[name].create(null, items))
    restoreSelection(tr, selection)
    for (const boundary of [position + list.nodeSize, position]) {
      const { nodeBefore, nodeAfter } = tr.doc.resolve(boundary)
      if (nodeBefore?.type === nodes[name] && nodeAfter?.type === nodes[name] && canJoin(tr.doc, boundary)) {
        tr.join(boundary)
      }
    }
    return true
  }
}

export function toggleList(chain, editor, name) {
  const { selection } = editor.state
  const selected = selection instanceof TextSelection && selectedItems(selection)
  // An extra line below an item's text starts its own nested list instead.
  const isExtraLine = selected && selected.to - selected.from === 1 && selection.$from.index(selected.depth + 1) > 0
  if (selected && !isExtraLine && itemTypes[selected.list.type.name] !== itemTypes[name]) return chain.command(convertList(name))
  return {
    bulletList: () => chain.toggleBulletList(),
    orderedList: () => chain.toggleOrderedList(),
    taskList: () => chain.toggleTaskList(),
  }[name]()
}

// An outer list of another kind can't hold the items, so split it around them. They
// keep their own kind of list, and any items after them continue the outer list.
function outdentFromOtherList({ tr, dispatch }) {
  const selected = selectedItems(tr.selection)
  if (!selected) return false
  if (!dispatch) return true
  const { selection } = tr
  const { list, depth, position, from, to } = selected
  const $list = tr.doc.resolve(position)
  const outerItem = $list.node(depth - 1)
  const outerList = $list.node(depth - 2)
  const outerIndex = $list.index(depth - 2)
  const listIndex = $list.index(depth - 1)

  const slice = (node, start, end = node.childCount) => {
    const children = []
    for (let index = start; index < end; index++) children.push(node.child(index))
    return children
  }
  const listOrNothing = (node, items, attrs = node.attrs) => items.length ? [node.type.create(attrs, items)] : []

  const remaining = [...slice(outerItem, 0, listIndex), ...listOrNothing(list, slice(list, 0, from))]
  const before = outerList.copy(Fragment.from([
    ...slice(outerList, 0, outerIndex), outerItem.copy(Fragment.from(remaining)),
  ]))
  // Whatever followed the items in their parent stays below them, like any other outdent.
  const moved = slice(list, from, to)
  const last = moved.pop()
  moved.push(last.copy(last.content.append(Fragment.from([
    ...listOrNothing(list, slice(list, to)), ...slice(outerItem, listIndex + 1),
  ]))))
  const attrs = outerList.type.name === 'orderedList'
    ? { ...outerList.attrs, start: (outerList.attrs.start ?? 1) + outerIndex + 1 } : outerList.attrs
  const after = listOrNothing(outerList, slice(outerList, outerIndex + 1), attrs)

  const start = $list.before(depth - 2)
  let oldItems = position + 1
  for (let index = 0; index < from; index++) oldItems += list.child(index).nodeSize
  tr.replaceWith(start, start + outerList.nodeSize, [before, list.copy(Fragment.from(moved)), ...after])
  restoreSelection(tr, selection, start + before.nodeSize + 1 - oldItems)
  return true
}

export function outdent(chain, editor) {
  const { selection } = editor.state
  const selected = selection instanceof TextSelection && selectedItems(selection)
  const outerItem = selected && selected.depth > 2 && selection.$from.node(selected.depth - 1)
  if (outerItem && isListItem(outerItem) && outerItem.type.name !== itemTypes[selected.list.type.name]) {
    return chain.command(outdentFromOtherList)
  }
  return chain.liftListItem(listItemType(editor))
}
