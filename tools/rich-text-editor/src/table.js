import { Table, TableView } from '@tiptap/extension-table'
import { mergeAttributes } from '@tiptap/core'
import { closeHistory } from '@tiptap/pm/history'
import { Plugin, Selection } from '@tiptap/pm/state'
import {
  addColumn, addRow, cellAround, deleteColumn, deleteRow, findTable, moveTableColumn, moveTableRow, TableMap,
} from '@tiptap/pm/tables'
import { Decoration, DecorationSet } from '@tiptap/pm/view'

const axes = {
  column: { start: 'left', end: 'right', size: 'width', insert: addColumn, move: moveTableColumn, remove: deleteColumn },
  row: { start: 'top', end: 'bottom', size: 'height', insert: addRow, move: moveTableRow, remove: deleteRow },
}

function selectCell(transaction, table, row, column) {
  const map = TableMap.get(transaction.doc.nodeAt(table.pos))
  const offset = map.map[row * map.width + column]
  transaction.setSelection(Selection.near(transaction.doc.resolve(table.start + offset + 1)))
}

function cellActions(state, table, axis) {
  const cell = cellAround(state.selection.$head)
  const map = TableMap.get(table.node)
  const rect = map.findCell(cell.pos - table.start)
  const first = rect[axis.start]
  const last = rect[axis.end]
  const limit = map[axis.size]
  const insert = index => dispatch => {
    dispatch(axis.insert(state.tr, { table: table.node, map, tableStart: table.start }, index))
  }
  const move = (from, to) => dispatch => {
    axis.move({ from, to, pos: cell.pos, select: false })(state, transaction => {
      const movedTable = transaction.doc.nodeAt(table.pos)
      const movedMap = TableMap.get(movedTable)
      const content = cell.nodeAfter.content
      // The move replaces the table. Find the moved content again so the caret follows it.
      const row = axis.size === 'height' ? to : rect.top
      const column = axis.size === 'width' ? to : rect.left
      const target = movedMap.map[row * movedMap.width + column]
      const offset = movedTable.nodeAt(target)?.content === content ? target :
        movedMap.map.find(position => movedTable.nodeAt(position).content === content)
      if (offset !== undefined) {
        const position = table.start + offset + state.selection.head - cell.pos
        transaction.setSelection(Selection.near(transaction.doc.resolve(position)))
      }
      dispatch(transaction)
    })
  }
  const canMove = (from, to) => axis.move({ from, to, pos: cell.pos, select: false })(state)
  const remove = dispatch => axis.remove(state, transaction => {
    const remaining = transaction.doc.nodeAt(table.pos)
    const remainingMap = TableMap.get(remaining)
    const row = Math.min(rect.top, remainingMap.height - 1)
    const column = Math.min(rect.left, remainingMap.width - 1)
    selectCell(transaction, table, row, column)
    dispatch(transaction)
  })
  return {
    insertBefore: insert(first),
    insertAfter: insert(last),
    moveBefore: first > 0 && canMove(first, first - 1) && move(first, first - 1),
    moveAfter: last < limit && canMove(last - 1, last) && move(last - 1, last),
    remove: last - first < limit && remove,
  }
}

// Moves the current row or column one step from the formatting bar.
export function moveTableAxis(axisName, action) {
  return ({ editor, tr, dispatch }) => {
    // prosemirror-tables builds moves on `state.tr`, which is the shared chain transaction in a
    // Tiptap command. Plan the move on a real state so availability checks cannot change the chain.
    const state = tr.docChanged || tr.selectionSet ? editor.state.apply(tr) : editor.state
    const table = findTable(state.selection.$head)
    if (!table || !cellAround(state.selection.$head)) return false
    const move = cellActions(state, table, axes[axisName])[action]
    if (!move) return false
    if (dispatch) {
      move(transaction => {
        closeHistory(tr)
        transaction.steps.forEach(step => tr.step(step))
        tr.setSelection(Selection.fromJSON(tr.doc, transaction.selection.toJSON()))
      })
    }
    return true
  }
}

function markerFrame(marker, wrapper) {
  const { x, y, width, height } = marker.getBoundingClientRect()
  const clip = wrapper.getBoundingClientRect()
  if (x + width <= clip.left || x >= clip.right) return null
  const left = Math.max(x, clip.left)
  return { x: left, y, width: Math.min(x + width, clip.right) - left, height }
}

export function installTableControls(editor, currentDocumentID) {
  let request
  let serial = 0
  let previous
  let queued = false

  function publish() {
    queued = false
    if (window.editorBridge.editor !== editor) return
    const documentID = currentDocumentID()
    if (!documentID) return
    const state = editor.state
    const cell = editor.isEditable && editor.isFocused && cellAround(state.selection.$head)
    const wrapper = cell && editor.view.nodeDOM(cell.pos)?.closest('.tableWrapper')
    let payload = { documentID }
    if (wrapper) {
      if (request?.doc !== state.doc || request.cell !== cell.pos || request.documentID !== documentID) {
        const table = findTable(state.selection.$head)
        const actions = Object.fromEntries(Object.entries(axes).map(([name, axis]) => [
          name, cellActions(state, table, axis),
        ]))
        request = { documentID, doc: state.doc, cell: cell.pos, actions, id: ++serial }
      }
      payload = { documentID, requestID: request.id }
      for (const [axis, actions] of Object.entries(request.actions)) {
        const marker = wrapper.querySelector(`:scope > .table-layout > .table-${axis}-marker`)
        const frame = markerFrame(marker, wrapper)
        if (frame) payload[axis] = { frame, enabled: Object.keys(actions).filter(name => actions[name]) }
      }
    } else {
      request = undefined
    }
    const serialized = JSON.stringify(payload)
    if (serialized === previous) return
    previous = serialized
    window.webkit?.messageHandlers?.editorTableControls?.postMessage(payload)
  }

  function schedule() {
    if (queued) return
    queued = true
    queueMicrotask(publish)
  }

  editor.on('transaction', schedule)
  editor.on('focus', schedule)
  editor.on('blur', schedule)
  editor.view.dom.addEventListener('tablelayout', schedule)
  window.addEventListener('resize', schedule)
  window.addEventListener('scroll', schedule, true)
  editor.on('destroy', () => {
    window.removeEventListener('resize', schedule)
    window.removeEventListener('scroll', schedule, true)
  })

  return {
    refresh: schedule,
    execute(documentID, requestID, axis, action) {
      const state = editor.state
      const cell = cellAround(state.selection.$head)
      if (!request || !editor.isEditable || documentID !== currentDocumentID() ||
          requestID !== request.id || request.doc !== state.doc || request.cell !== cell?.pos ||
          !Object.hasOwn(axes, axis)) return false
      const actions = cellActions(state, findTable(state.selection.$head), axes[axis])
      if (!Object.hasOwn(actions, action) || !actions[action]) return false
      editor.view.focus()
      actions[action](transaction => {
        if (action === 'remove') transaction.setMeta('editorFeedback', 'tableContentRemoved')
        if (action === 'insertBefore' || action === 'insertAfter') {
          transaction.setMeta('editorFeedback', 'tableAxisInserted')
        }
        editor.view.dispatch(closeHistory(transaction).scrollIntoView())
      })
      return true
    },
  }
}

class EditorTableView extends TableView {
  constructor({ node, view, getPos, decorations }, attributes, { labels, getBottomOcclusion }) {
    // Keep narrow tables filling the editor and let wide ones scroll before their cells get cramped.
    super(node, 96, view, attributes)
    this.dom.className = 'table-shell'
    this.scroller = document.createElement('div')
    this.scroller.className = 'tableWrapper'
    this.scroller.addEventListener('scroll', () => this.updateScrollEdges())
    this.layout = document.createElement('div')
    this.layout.className = 'table-layout'
    const append = axis => {
      if (!view.editable) return
      const { $head } = view.state.selection
      const table = findTable($head)
      const cell = cellAround($head)
      if (!cell || !table || table.pos !== getPos()) return
      view.focus()
      const map = TableMap.get(table.node)
      const { left, top } = map.findCell(cell.pos - table.start)
      const index = map[axis.size]
      const transaction = axis.insert(closeHistory(view.state.tr), { table: table.node, map, tableStart: table.start }, index)
      const row = axis === axes.row ? index : top
      const column = axis === axes.column ? index : left
      selectCell(transaction, table, row, column)
      view.dispatch(transaction.setMeta('editorFeedback', 'tableAxisInserted').scrollIntoView())

      if (axis === axes.column) {
        // Keep the adjacent append button reachable for another tap.
        const overflow = this.addColumn.getBoundingClientRect().right - this.scroller.getBoundingClientRect().right
        if (overflow > 0) this.scroller.scrollLeft += Math.ceil(overflow)
      } else {
        this.revealAppendRow(view, getBottomOcclusion())
      }
    }
    this.addColumn = this.addButton('table-add-column', labels?.column, () => append(axes.column))
    this.addRow = this.addButton('table-add-row', labels?.row, () => append(axes.row))
    this.columnMarker = this.marker('column')
    this.rowMarker = this.marker('row')
    this.layout.append(this.table, this.addColumn, this.addRow, this.columnMarker, this.rowMarker)
    this.scroller.append(this.layout)
    this.dom.append(this.scroller)
    this.updateControls(decorations)
    if (typeof ResizeObserver !== 'undefined') {
      this.observer = new ResizeObserver(() => this.updateLayout())
      this.observer.observe(this.dom)
      this.observer.observe(this.table)
    }
  }

  revealAppendRow(view, bottomOcclusion) {
    const viewport = window.visualViewport
    const top = viewport?.offsetTop ?? 0
    const bottom = top + (viewport?.height ?? window.innerHeight) - bottomOcclusion
    const overflow = Math.ceil(this.addRow.getBoundingClientRect().bottom - bottom)
    if (overflow <= 0) return
    // Keep the caret visible if there is only enough room for part of the row and its button.
    const caret = view.coordsAtPos(view.state.selection.head)
    const correction = Math.min(overflow, Math.floor(caret.top - top))
    if (correction > 0) window.scrollBy({ top: correction, behavior: 'instant' })
  }

  addButton(className, label, action) {
    const button = document.createElement('button')
    button.type = 'button'
    button.className = className
    button.contentEditable = 'false'
    const icon = document.createElement('span')
    icon.className = 'table-plus-icon'
    icon.setAttribute('aria-hidden', 'true')
    button.append(icon)
    if (label) button.setAttribute('aria-label', label)
    button.addEventListener('mousedown', event => event.preventDefault())
    button.addEventListener('click', action)
    return button
  }

  marker(axis) {
    const marker = document.createElement('span')
    marker.className = `table-${axis}-marker`
    marker.contentEditable = 'false'
    marker.setAttribute('aria-hidden', 'true')
    return marker
  }

  update(node, decorations) {
    if (!super.update(node)) return false
    this.updateControls(decorations)
    return true
  }

  updateControls(decorations) {
    const offset = decorations.find(decoration => decoration.spec.cellOffset !== undefined)?.spec.cellOffset
    const active = offset !== undefined
    this.layout.classList.toggle('table-active', active)
    // ProseMirror updates the table cells after updating the node view.
    queueMicrotask(() => this.updateLayout())
  }

  updateLayout() {
    if (!this.dom.isConnected) return
    this.updateScrollEdges()
    this.positionMarkers()
  }

  updateScrollEdges() {
    const { scrollLeft, scrollWidth, clientWidth } = this.scroller
    this.dom.classList.toggle('table-scroll-left', scrollLeft > 1)
    this.dom.classList.toggle('table-scroll-right', scrollWidth - clientWidth - Math.max(0, scrollLeft) > 1)
  }

  positionMarkers() {
    const cell = this.contentDOM.querySelector('.focused-table-cell')
    if (!cell || !this.dom.isConnected || !this.layout.classList.contains('table-active')) return
    const layout = this.layout.getBoundingClientRect()
    const rect = cell.getBoundingClientRect()
    this.layout.style.setProperty('--table-column-center', `${rect.left - layout.left + rect.width / 2}px`)
    this.layout.style.setProperty('--table-row-center', `${rect.top - layout.top + rect.height / 2}px`)
    this.dom.dispatchEvent(new window.Event('tablelayout', { bubbles: true }))
  }

  stopEvent(event) {
    return [this.addRow, this.addColumn, this.rowMarker, this.columnMarker].includes(event.target)
  }

  destroy() {
    this.observer?.disconnect()
  }
}

export const EditorTable = Table.extend({
  addOptions() {
    return { ...this.parent(), labels: undefined, getBottomOcclusion: () => 0 }
  },

  addCommands() {
    const commands = this.parent()
    const withFeedback = (command, action) => () => props => {
      const stepCount = props.tr.steps.length
      const result = commands[command]()(props)
      if (result && props.dispatch && props.tr.steps.length > stepCount) {
        props.tr.setMeta('editorFeedback', action)
      }
      return result
    }
    return {
      ...commands,
      addColumnBefore: withFeedback('addColumnBefore', 'tableAxisInserted'),
      addColumnAfter: withFeedback('addColumnAfter', 'tableAxisInserted'),
      addRowBefore: withFeedback('addRowBefore', 'tableAxisInserted'),
      addRowAfter: withFeedback('addRowAfter', 'tableAxisInserted'),
      deleteColumn: withFeedback('deleteColumn', 'tableContentRemoved'),
      deleteRow: withFeedback('deleteRow', 'tableContentRemoved'),
      deleteTable: withFeedback('deleteTable', 'tableContentRemoved'),
    }
  },

  addNodeView() {
    return props => new EditorTableView(
      props, mergeAttributes(this.options.HTMLAttributes, props.HTMLAttributes), this.options,
    )
  },

  addProseMirrorPlugins() {
    return [...this.parent(), new Plugin({
      props: {
        decorations(state) {
          const head = state.selection.$head
          const cell = cellAround(head)
          const table = findTable(head)
          if (!cell || !table) return null
          return DecorationSet.create(state.doc, [
            Decoration.node(table.pos, table.pos + table.node.nodeSize, {}, { cellOffset: cell.pos - table.start }),
            Decoration.node(cell.pos, cell.pos + cell.nodeAfter.nodeSize, { class: 'focused-table-cell' }),
          ])
        },
      },
    })]
  },
})
