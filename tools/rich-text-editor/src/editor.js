import { Editor, Extension } from '@tiptap/core'
import { EditorState, Plugin, PluginKey, TextSelection } from '@tiptap/pm/state'
import { findTable } from '@tiptap/pm/tables'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
import StarterKit from '@tiptap/starter-kit'
import { TaskList } from '@tiptap/extension-list'
import { TableRow } from '@tiptap/extension-table'
import Superscript from '@tiptap/extension-superscript'
import Subscript from '@tiptap/extension-subscript'
import Highlight from '@tiptap/extension-highlight'
import { Color, TextStyle } from '@tiptap/extension-text-style'
import { AttachmentImage } from './attachment-image.js'
import { CopyableCodeBlock } from './code-block.js'
import { canonicalLanguage } from './code-highlighter.js'
import { applyLink, BoundedLink, linkContext } from './link.js'
import { EditorTable, installTableControls, moveTableAxis } from './table.js'
import { listItemType, outdent, toggleList } from './list.js'
import {
  IdentifiedTaskItem, ReplyBlockquote, ColoredTableCell, ColoredTableHeader,
  ExistingUserMention, additionalLinkProtocols,
} from './compatibility.js'

// Understand existing formatting without adding controls, shortcuts, or new
// Markdown input/paste behavior to the intentionally small editing interface.
function compatibilityMark(extension) {
  return extension.extend({
    addKeyboardShortcuts: () => ({}),
    addInputRules: () => [],
    addPasteRules: () => [],
  })
}

const formatPanelKey = new PluginKey('formatPanel')
const FormatPanelSelection = Extension.create({
  name: 'formatPanelSelection',
  addProseMirrorPlugins() {
    return [new Plugin({
      key: formatPanelKey,
      state: {
        init: () => false,
        apply: (transaction, open) => transaction.getMeta(formatPanelKey) ?? open,
      },
      props: {
        decorations(state) {
          const { selection } = state
          if (!formatPanelKey.getState(state) || !(selection instanceof TextSelection)) return null
          if (selection.empty) {
            return DecorationSet.create(state.doc, [
              Decoration.widget(selection.head, () => {
                const caret = document.createElement('span')
                caret.className = 'format-caret'
                caret.setAttribute('aria-hidden', 'true')
                return caret
              }, { key: 'format-caret', side: -1 }),
            ])
          }
          // Paint the editor's retained selection while the keyboard is hidden.
          return DecorationSet.create(state.doc, [
            Decoration.inline(selection.from, selection.to, { class: 'format-selection' }),
          ])
        },
      },
    })]
  },
})

export function createEditor(element, content, onUpdate = () => {}, imagePreview, codeControls) {
  return new Editor({
    element,
    content,
    parseOptions: { preserveWhitespace: true },
    extensions: [
      StarterKit.configure({
        blockquote: false,
        codeBlock: false,
        link: false,
      }),
      BoundedLink.configure({ openOnClick: false, protocols: additionalLinkProtocols }),
      ReplyBlockquote,
      CopyableCodeBlock.configure({ codeControls }),
      FormatPanelSelection,
      TaskList,
      IdentifiedTaskItem.configure({
        nested: true,
        // The live NodeView needs the same selector as serialized checklist items.
        HTMLAttributes: { 'data-type': 'taskItem' },
      }),
      EditorTable.configure({ resizable: false }), TableRow, ColoredTableCell, ColoredTableHeader,
      ExistingUserMention,
      AttachmentImage.configure({ allowBase64: true, imagePreview }),
      compatibilityMark(Superscript),
      compatibilityMark(Subscript),
      compatibilityMark(Highlight).configure({ multicolor: true }),
      TextStyle,
      Color,
    ],
    onUpdate,
  })
}

const headingLevels = [1, 2, 3, 4, 5, 6]

const commands = {
  bold: chain => chain.toggleBold(),
  italic: chain => chain.toggleItalic(),
  underline: chain => chain.toggleUnderline(),
  strike: chain => chain.toggleStrike(),
  code: chain => chain.toggleCode(),
  bulletList: (chain, editor) => toggleList(chain, editor, 'bulletList'),
  orderedList: (chain, editor) => toggleList(chain, editor, 'orderedList'),
  taskList: (chain, editor) => toggleList(chain, editor, 'taskList'),
  blockquote: chain => chain.toggleBlockquote(),
  codeBlock: chain => chain.toggleCodeBlock(),
  horizontalRule: chain => chain.setHorizontalRule(),
  table: chain => chain.insertTable({ rows: 2, cols: 2, withHeaderRow: true }),
  addRowAfter: chain => chain.addRowAfter(),
  addColumnAfter: chain => chain.addColumnAfter(),
  addRowBefore: chain => chain.addRowBefore(),
  addColumnBefore: chain => chain.addColumnBefore(),
  toggleHeaderRow: chain => chain.command(toggleFirstRowHeader),
  moveRowUp: chain => chain.command(moveTableAxis('row', 'moveBefore')),
  moveRowDown: chain => chain.command(moveTableAxis('row', 'moveAfter')),
  moveColumnLeft: chain => chain.command(moveTableAxis('column', 'moveBefore')),
  moveColumnRight: chain => chain.command(moveTableAxis('column', 'moveAfter')),
  deleteRow: chain => chain.deleteRow(),
  deleteColumn: chain => chain.deleteColumn(),
  deleteTable: chain => chain.deleteTable(),
  undo: chain => chain.undo(),
  redo: chain => chain.redo(),
  indent: (chain, editor) => chain.sinkListItem(listItemType(editor)),
  outdent: (chain, editor) => outdent(chain, editor),
}

const marksAndBlocks = [
  'bold', 'italic', 'underline', 'strike', 'code', 'bulletList', 'orderedList',
  'taskList', 'blockquote', 'codeBlock',
]
const baseCommands = [
  'taskList', 'bulletList', 'orderedList', 'indent', 'outdent',
  'table', 'codeBlock', 'blockquote', 'horizontalRule',
]
const textCommands = ['bold', 'italic', 'strike', 'code']
const panelCommands = [...marksAndBlocks, 'indent', 'outdent']
const tableCommands = [
  'addRowAfter', 'addColumnAfter', 'addRowBefore', 'addColumnBefore',
  'toggleHeaderRow',
  'moveRowUp', 'moveRowDown', 'moveColumnLeft', 'moveColumnRight',
  'deleteRow', 'deleteColumn', 'deleteTable',
]

function setBlockStyle(chain, style) {
  return style === 0 ? chain.setParagraph() : chain.setHeading({ level: style })
}

// The code block that holds the whole selection, if any.
function selectedCodeBlock({ $from, $to }) {
  return $from.parent.type.name === 'codeBlock' && $from.sameParent($to) ? $from.parent : null
}

function firstRowCells(selection) {
  const table = findTable(selection.$from)
  const cells = []
  table?.node.firstChild?.forEach((node, offset) => {
    // The first row's content starts one position inside the table.
    cells.push({ node, position: table.start + 1 + offset })
  })
  return cells
}

function isHeaderRow(cells) {
  return cells.length > 0 && cells.every(({ node }) => node.type.name === 'tableHeader')
}

function toggleFirstRowHeader({ tr, dispatch }) {
  const cells = firstRowCells(tr.selection)
  if (!cells.length) return false
  if (dispatch) {
    const type = tr.doc.type.schema.nodes[isHeaderRow(cells) ? 'tableCell' : 'tableHeader']
    for (const { node, position } of cells) {
      tr.setNodeMarkup(position, type, node.attrs)
    }
  }
  return true
}

// Tiptap's isEmpty ignores structure, so an empty checklist, list, heading or
// quote would still count as empty and the placeholder would overlap it.
export function isEmptyDocument(doc) {
  if (doc.childCount !== 1) return false
  const block = doc.firstChild
  return block.type.name === 'paragraph' && block.content.size === 0
}

function configurePlaceholder(input, placeholder = '') {
  input.dataset.placeholder = placeholder
  if (placeholder) input.setAttribute('aria-placeholder', placeholder)
  else input.removeAttribute('aria-placeholder')
}

function installBottomOcclusion(editor, updateFocusReveal) {
  const { view } = editor
  let bottomOcclusion = 0
  let scrollClearance = 0

  function setScrollClearance(height) {
    if (scrollClearance === height) return
    scrollClearance = height
    document.documentElement.style.setProperty('--bottom-scroll-clearance', `${height}px`)
  }

  editor.on('blur', () => setScrollClearance(bottomOcclusion))

  return height => {
    if (bottomOcclusion === height) return
    bottomOcclusion = height
    // Keep the end of the document stable while SwiftUI and WebKit resize independently.
    setScrollClearance(view.hasFocus() ? Math.max(scrollClearance, height) : height)
    view.setProps({
      scrollThreshold: { top: 0, right: 0, bottom: height, left: 0 },
      scrollMargin: { top: 5, right: 5, bottom: height + 5, left: 5 },
    })
    updateFocusReveal(height)
  }
}

function installFocusReveal(editor) {
  const { view } = editor
  const viewport = window.visualViewport
  let pending = false
  let frame
  let previousGeometry
  let stableFrames
  let bottomOcclusion = 0
  let startingViewportTop
  let startingViewportHeight
  let startingScroll

  function cancel() {
    pending = false
    if (frame !== undefined) window.cancelAnimationFrame(frame)
    frame = undefined
  }

  function measure() {
    frame = undefined
    const formatPanelOpen = formatPanelKey.getState(view.state)
    if (!pending || !editor.isEditable || (!formatPanelOpen && !view.hasFocus())) return
    const top = viewport?.offsetTop ?? 0
    const height = viewport?.height ?? window.innerHeight
    const viewportTop = window.scrollY + top
    const visibleBottom = top + height - bottomOcclusion
    const geometry = [viewportTop, height, bottomOcclusion].map(Math.round).join(',')
    const { selection } = view.state
    if (visibleBottom <= top || !(selection instanceof TextSelection) || (!formatPanelOpen && !selection.empty)) return
    const openingKeyboardMovedPage = !formatPanelOpen && height < startingViewportHeight - 1 &&
      Math.abs(window.scrollY - startingScroll) > 1 && Math.abs(top) < 1
    if (openingKeyboardMovedPage) {
      const caret = view.coordsAtPos(selection.head)
      const overlap = caret.bottom - visibleBottom
      // Finish the native keyboard pan in the same frame. A tap on visible text never
      // needs to move the page back toward the top of the document to reveal that text.
      const scrollTop = Math.max(startingScroll, window.scrollY, Math.ceil(window.scrollY + overlap))
      const correction = scrollTop - window.scrollY
      if (correction > 1) {
        cancel()
        window.scrollBy({ top: correction, behavior: 'auto' })
      }
      return
    }
    // Wait for both the viewport and WebKit's own scroll to stop moving.
    stableFrames = geometry === previousGeometry ? stableFrames + 1 : 0
    previousGeometry = geometry
    if (stableFrames < 2) {
      frame = window.requestAnimationFrame(measure)
      return
    }

    const caret = view.coordsAtPos(selection.head)
    const overlap = caret.bottom - visibleBottom
    if (formatPanelOpen) {
      // The docked panel and a newly shown draft status both change the writing area.
      const correction = caret.top < top ? Math.floor(caret.top - top) : Math.ceil(overlap)
      if (caret.top >= top && overlap <= 1) return
      cancel()
      window.scrollBy({ top: correction, behavior: 'auto' })
      return
    }
    if (overlap <= 1) return
    cancel()
    // Avoid animating a second trip in the opposite direction after WebKit moved the page.
    const reversesNativeScroll = viewportTop < startingViewportTop - 1
    const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches
    window.scrollBy({
      top: Math.ceil(overlap),
      behavior: reversesNativeScroll || reduceMotion ? 'auto' : 'smooth',
    })
  }

  function schedule() {
    if (!pending || frame !== undefined) return
    previousGeometry = undefined
    stableFrames = 0
    frame = window.requestAnimationFrame(measure)
  }

  editor.on('focus', () => {
    startingScroll = window.scrollY
    startingViewportHeight = viewport?.height ?? window.innerHeight
    startingViewportTop = window.scrollY + (viewport?.offsetTop ?? 0)
    pending = true
  })
  editor.on('blur', cancel)
  view.dom.addEventListener('beforeinput', cancel)
  view.dom.addEventListener('touchmove', cancel, { passive: true })
  view.dom.addEventListener('wheel', cancel, { passive: true })
  window.addEventListener('resize', schedule)
  viewport?.addEventListener('resize', schedule)
  editor.on('destroy', () => {
    cancel()
    view.dom.removeEventListener('beforeinput', cancel)
    view.dom.removeEventListener('touchmove', cancel)
    view.dom.removeEventListener('wheel', cancel)
    window.removeEventListener('resize', schedule)
    viewport?.removeEventListener('resize', schedule)
  })
  return {
    updateBottomOcclusion(height) {
      bottomOcclusion = height
      schedule()
    },
    revealPanelSelection() {
      pending = true
      schedule()
    },
    cancel,
  }
}

function installImageScrollAnchor(editor, getBottomOcclusion) {
  const { view } = editor
  const controls = new window.AbortController()
  const passive = { passive: true, signal: controls.signal }
  let dragging = false
  let lastScrollGesture = -Infinity
  const isCoasting = () => performance.now() - lastScrollGesture < 150
  const markScrollGesture = () => { lastScrollGesture = performance.now() }
  window.addEventListener('touchmove', () => {
    dragging = true
    markScrollGesture()
  }, passive)
  for (const event of ['touchend', 'touchcancel']) {
    window.addEventListener(event, () => { dragging = false }, passive)
  }
  window.addEventListener('wheel', markScrollGesture, passive)
  // Scroll events continue during momentum after the touch or wheel event ends.
  window.addEventListener('scroll', () => {
    if (dragging || isCoasting()) markScrollGesture()
  }, passive)
  editor.on('destroy', () => controls.abort())

  return (image, update) => {
    if (dragging || isCoasting()) return update()

    const viewport = window.visualViewport
    const visibleTop = viewport?.offsetTop ?? 0
    const visibleBottom = visibleTop + (viewport?.height ?? window.innerHeight) - getBottomOcclusion()
    const imageBottom = image.getBoundingClientRect().bottom
    const { selection } = view.state
    let anchor

    if (selection instanceof TextSelection && (view.hasFocus() || formatPanelKey.getState(view.state))) {
      anchor = () => view.coordsAtPos(selection.head)
    } else if (window.scrollY > 0) {
      // At the start of a document, leave newly revealed images in view.
      const block = [...view.dom.querySelectorAll('p, h1, h2, h3, h4, h5, h6, pre')].find(element => {
        const rect = element.getBoundingClientRect()
        return rect.bottom > visibleTop && rect.top < visibleBottom
      })
      if (block) anchor = () => block.getBoundingClientRect()
    }

    const before = anchor?.()
    update()
    if (!before || before.bottom <= visibleTop || before.top >= visibleBottom || imageBottom > before.top) return

    const relativeTop = before.top - visibleTop
    const delta = Math.round(anchor().top - (viewport?.offsetTop ?? 0) - relativeTop)
    // Apply only the remaining movement if the browser already anchored the viewport.
    if (delta) window.scrollBy({ top: delta, behavior: 'instant' })
  }
}

function installKeyboardUpdates(editor, refreshNativeKeyboard) {
  const view = editor.view
  const input = view.dom
  const traits = { autocorrect: 'off', autocapitalize: 'off', spellcheck: 'false', writingsuggestions: 'false' }
  let inCode = false
  let refreshing = false

  function ignoreTransientFocus(event) {
    if (refreshing) event.stopImmediatePropagation()
  }
  input.addEventListener('focus', ignoreTransientFocus, true)
  input.addEventListener('blur', ignoreTransientFocus, true)

  function update(convertedShortcut = false) {
    if (view.composing) return
    const { empty, $head } = view.state.selection
    const nextInCode = $head.parent.type.name === 'codeBlock'
    const changesTraits = nextInCode !== inCode
    // Typing "# " turns off Shift before the marker is removed. iOS does not notice that the
    // caret is back at the start of a block, so it would leave the first letter in lowercase.
    const restartsBlock = convertedShortcut && empty && $head.parentOffset === 0
    if (!changesTraits && !restartsBlock) return
    inCode = nextInCode
    for (const [name, value] of Object.entries(traits)) {
      if (inCode) input.setAttribute(name, value)
      else input.removeAttribute(name)
    }
    if (!refreshNativeKeyboard || !view.hasFocus()) return

    // WebKit reads keyboard traits and capitalization when the focused element changes.
    // A synchronous focus transfer keeps the keyboard open and preserves selection.
    const target = input.ownerDocument.createElement('input')
    target.tabIndex = -1
    target.setAttribute('aria-hidden', 'true')
    target.style.cssText = 'position:fixed; width:1px; height:1px; opacity:0; pointer-events:none'
    input.after(target)
    refreshing = true
    target.focus({ preventScroll: true })
    view.focus()
    refreshing = false
    target.remove()
  }

  return update
}

// Inserts an image at the end of the selection and leaves the caret right after it.
// Selected text is kept. A code block cannot hold an image, so it stays whole and
// the image follows the entire block.
export function imageInsertion(state, source) {
  const { schema, selection } = state
  const image = schema.nodes.image.create({ src: '#', 'data-src': source })
  const $end = selection.$to
  let position = selection.to
  if ($end.parent.isTextblock && $end.parent.type.spec.code) position = $end.after()
  const tr = state.tr
  const $position = state.doc.resolve(position)
  if ($position.parent.isTextblock) {
    if ($position.parentOffset === 0) {
      position = $position.before()
    } else if ($position.parentOffset === $position.parent.content.size) {
      position = $position.after()
    } else {
      // Split the paragraph, heading or cell text at the caret.
      tr.split(position)
      position += 1
    }
  }
  tr.insert(position, image)
  const after = position + image.nodeSize
  const next = tr.doc.resolve(after).nodeAfter
  if (!next?.isTextblock) tr.insert(after, schema.nodes.paragraph.create())
  return tr.setSelection(TextSelection.create(tr.doc, after + 1))
}

export function mountEditor(configuration) {
  for (const [key, value] of Object.entries(configuration.theme)) {
    document.documentElement.style.setProperty(`--${key}`, value)
  }
  document.documentElement.lang = configuration.language
  const mounted = window.editorBridge.editor
  if (mounted) {
    configurePlaceholder(mounted.view.dom, configuration.placeholder)
    window.editorBridge.setBottomOcclusion(configuration.bottomOcclusion ?? 0)
    window.editorBridge.refreshTableControls()
    if (mounted.isEditable !== configuration.isEditable) {
      mounted.setEditable(configuration.isEditable, false)
      if (!configuration.isEditable) mounted.view.dom.blur()
    }
    return
  }

  const root = document.getElementById('editor')
  let documentID = null
  let transitioningDocumentID = null
  let replacementFade = null
  let originalHTML
  let originalDocument
  let revision = 0
  let lastSnapshot
  let snapshotDebounce
  let snapshotDeadline
  let lastState = ''
  let importing = false
  let insertingImage = false
  let toolbarActive = false
  let linkSession = null
  let bottomOcclusion = 0
  const editor = createEditor(root, '', () => {
    // Selection, focus and import events carry no serialized document.
    if (!importing && !insertingImage && documentID !== null) {
      revision++
      updatePlaceholderVisibility()
      publish(true)
      scheduleSnapshot()
    }
  }, {
    labels: configuration.imageLabels,
    load: source => window.webkit?.messageHandlers?.editorImage?.postMessage(source),
    preserveScroll: (image, update) => preserveImageScroll(image, update),
  }, configuration.codeLabels && {
    labels: configuration.codeLabels,
    copy: text => window.webkit?.messageHandlers?.editorCopyCode?.postMessage({ documentID, text }),
  })
  editor.setEditable(configuration.isEditable, false)
  const focusReveal = installFocusReveal(editor)
  const preserveImageScroll = installImageScrollAnchor(editor, () => bottomOcclusion)
  window.editorBridge.setBottomOcclusion = installBottomOcclusion(editor, height => {
    bottomOcclusion = height
    focusReveal.updateBottomOcclusion(height)
  })
  window.editorBridge.setBottomOcclusion(configuration.bottomOcclusion ?? 0)
  const tableControls = installTableControls(editor, () => documentID)
  window.editorBridge.refreshTableControls = tableControls.refresh
  window.editorBridge.executeTableAction = tableControls.execute
  const input = editor.view.dom
  let composing = false
  input.addEventListener('compositionstart', () => { composing = true })
  input.addEventListener('compositionend', () => { composing = false })
  if (configuration.refreshNativeKeyboard) {
    input.addEventListener('pointerup', event => {
      if (event.defaultPrevented || event.pointerType !== 'touch' || !event.isPrimary ||
          !editor.isEditable || editor.view.hasFocus() ||
          event.target.closest('[contenteditable="false"]')) return
      const point = editor.view.posAtCoords({ left: event.clientX, top: event.clientY })
      if (!point || !editor.state.doc.resolve(point.pos).parent.inlineContent) return
      // Place the tapped caret before iOS opens the keyboard and scrolls the editable surface.
      editor.commands.setTextSelection(point.pos)
      editor.view.focus()
    })
  }
  const updateKeyboard = installKeyboardUpdates(editor, configuration.refreshNativeKeyboard)
  input.setAttribute('aria-label', configuration.editorLabel)
  input.setAttribute('role', 'textbox')
  input.setAttribute('aria-multiline', 'true')
  configurePlaceholder(input, configuration.placeholder)

  function updatePlaceholderVisibility() {
    input.classList.toggle('is-empty', isEmptyDocument(editor.state.doc))
  }

  function cancelSnapshotTimers() {
    clearTimeout(snapshotDebounce)
    clearTimeout(snapshotDeadline)
    snapshotDebounce = undefined
    snapshotDeadline = undefined
  }

  function captureSnapshot() {
    cancelSnapshotTimers()
    if (lastSnapshot?.revision !== revision) {
      const html = editor.state.doc.eq(originalDocument) ? originalHTML : editor.getHTML()
      lastSnapshot = { html, revision }
    }
    return lastSnapshot
  }

  function sendSnapshot() {
    const snapshot = captureSnapshot()
    window.webkit?.messageHandlers?.editorSnapshot?.postMessage({ documentID, ...snapshot })
  }

  function scheduleSnapshot() {
    clearTimeout(snapshotDebounce)
    snapshotDebounce = setTimeout(sendSnapshot, 250)
    snapshotDeadline ??= setTimeout(sendSnapshot, 1000)
  }

  function setFormatPanelOpen(open) {
    if (formatPanelKey.getState(editor.state) !== open) {
      editor.view.dispatch(editor.state.tr.setMeta(formatPanelKey, open))
    }
  }

  function publish(edited = false) {
    if (documentID === null || importing || documentID === transitioningDocumentID) return
    const formatPanelOpen = formatPanelKey.getState(editor.state)
    const { selection } = editor.state
    const hasTextSelection = selection instanceof TextSelection && !selection.empty
    const inTable = editor.isActive('table')
    const codeBlock = selectedCodeBlock(selection)
    const contextualCommands = formatPanelOpen ? panelCommands
      : codeBlock ? baseCommands
      : hasTextSelection ? textCommands : inTable ? tableCommands : baseCommands
    const availableCommands = contextualCommands.filter(name => commands[name](editor.can().chain(), editor).run())
    const availableBlockStyles = formatPanelOpen
      ? [0, ...headingLevels].filter(style => setBlockStyle(editor.can().chain(), style).run())
      : []
    const link = linkContext(editor.state)
    const state = {
      documentID,
      canLink: link !== null,
      editingLink: link?.mark != null,
      focused: editor.isFocused,
      toolbarActive,
      isEmpty: isEmptyDocument(editor.state.doc),
      formatPanelOpen,
      hasTextSelection,
      inTable,
      codeBlock: codeBlock && {
        // An unbundled language is kept, so show it as it was written.
        language: canonicalLanguage(codeBlock.attrs.language) ?? (codeBlock.attrs.language || null),
      },
      hasHeaderRow: inTable && isHeaderRow(firstRowCells(selection)),
      active: marksAndBlocks.filter(name => editor.isActive(name)),
      availableCommands,
      availableBlockStyles,
      canUndo: editor.can().undo(),
      canRedo: editor.can().redo(),
      blockStyle: editor.isActive('paragraph') ? 0
        : headingLevels.find(level => editor.isActive('heading', { level })) ?? null,
    }
    const serialized = JSON.stringify(state)
    if (!edited && serialized === lastState) return
    lastState = serialized
    if (edited) {
      const editedCaretTop = selection instanceof TextSelection &&
        (formatPanelOpen || (state.focused && selection.empty))
        ? editor.view.coordsAtPos(selection.head).top : undefined
      window.webkit?.messageHandlers?.editorState?.postMessage({ ...state, editRevision: revision, editedCaretTop })
    } else {
      window.webkit?.messageHandlers?.editorState?.postMessage(state)
    }
  }

  function blurEditor() {
    // Tiptap defers blur to the next animation frame, which can undo an autofocus
    // requested by the native bridge after the import is reported as ready.
    input.blur()
    window.getSelection()?.removeAllRanges()
  }

  window.editorBridge.editor = editor
  function importDocument(html, id) {
    cancelSnapshotTimers()
    lastSnapshot = undefined
    linkSession = null
    importing = true
    toolbarActive = false
    documentID = null
    focusReveal.cancel()
    try {
      blurEditor()
      composing = false
      if (!editor.commands.setContent(html, { parseOptions: { preserveWhitespace: true } })) {
        throw new Error('Could not load editor document')
      }
      editor.view.updateState(EditorState.create({
        schema: editor.schema, doc: editor.state.doc, plugins: editor.state.plugins,
      }))
      updateKeyboard()
      updatePlaceholderVisibility()
      originalHTML = html
      originalDocument = editor.state.doc
      revision = 0
      documentID = id
      root.hidden = false
      tableControls.refresh()
    } finally {
      importing = false
    }
  }
  async function revealReplacement(html, id) {
    transitioningDocumentID = id
    try {
      importDocument(html, id)
      // Give the restored text a brief reveal without dimming the outgoing text.
      replacementFade = input.animate([{ opacity: 0.9 }, { opacity: 1 }], {
        duration: 135, easing: 'ease-out',
      })
      await replacementFade.finished
    } catch (error) {
      if (transitioningDocumentID !== id) return
      throw error
    } finally {
      if (transitioningDocumentID === id) {
        transitioningDocumentID = null
        replacementFade = null
      }
    }
    if (documentID === id) publish()
  }

  window.editorBridge.loadDocument = (html, id, animate = false) => {
    replacementFade?.cancel()
    replacementFade = null
    transitioningDocumentID = null
    if (animate && !root.hidden && typeof input.animate === 'function') {
      return revealReplacement(html, id)
    }
    importDocument(html, id)
    publish()
  }
  window.editorBridge.focusEmptyDocument = id => {
    if (documentID !== id || !editor.isEditable || !isEmptyDocument(editor.state.doc)) return
    // Focus synchronously inside WebKit's native JavaScript call to show the iOS keyboard.
    input.focus()
  }
  window.editorBridge.finalizeDocument = async id => {
    if (id !== documentID || transitioningDocumentID !== null) return null
    // Let the keyboard finish marked text while the DOM is still editable.
    input.blur()
    const deadline = performance.now() + 1000
    do {
      await new Promise(resolve => setTimeout(resolve, 16))
      if (id !== documentID || editor.isDestroyed) return null
    } while ((composing || editor.view.composing) && performance.now() < deadline)
    if (composing || editor.view.composing) return null

    // Safari can leave a delayed DOM read even after compositionend.
    editor.view.domObserver.forceFlush()
    editor.view.domObserver.flush()
    editor.setEditable(false, false)
    linkSession = null
    toolbarActive = false
    setFormatPanelOpen(false)
    publish()
    return captureSnapshot()
  }
  window.editorBridge.insertImage = (id, source) => {
    if (id !== documentID || transitioningDocumentID !== null || !source) return null
    const before = editor.state.doc
    insertingImage = true
    try {
      const tr = imageInsertion(editor.state, source)
      // An editing session reveals the caret when it resumes, above the keyboard and toolbar.
      editor.view.dispatch(toolbarActive ? tr : tr.scrollIntoView())
    } catch {
      return null
    } finally {
      insertingImage = false
    }
    if (editor.state.doc.eq(before)) return null
    revision++
    updatePlaceholderVisibility()
    publish()
    // The native caller receives the edit before it enables Save again.
    return captureSnapshot()
  }
  window.editorBridge.beginLink = id => {
    if (id !== documentID || transitioningDocumentID !== null || !editor.isEditable ||
        composing || editor.view.composing) return null
    editor.view.domObserver.flush()
    const link = linkContext(editor.state)
    if (!link) return null
    const { doc, selection } = editor.state
    linkSession = { ...link, doc, selection }
    return { href: link.mark?.attrs.href ?? null, atCaret: link.from === link.to }
  }
  window.editorBridge.finishLink = (id, href, label) => {
    if (id !== documentID || transitioningDocumentID !== null ||
        !editor.isEditable || !linkSession) return 'unavailable'
    const result = applyLink(editor, linkSession, href, label)
    if (result === 'applied') linkSession = null
    return result
  }
  window.editorBridge.resumeAfterLink = id => {
    if (id !== documentID || transitioningDocumentID !== null || !editor.isEditable) return false
    if (linkSession?.doc === editor.state.doc) editor.view.dispatch(editor.state.tr.setSelection(linkSession.selection))
    linkSession = null
    return window.editorBridge.resumeEditing(id)
  }
  window.editorBridge.resumeEditing = id => {
    if (id !== documentID || !editor.isEditable || !toolbarActive) return false
    // A native picker or dialog ended the keyboard session, not the editing interaction.
    if (!formatPanelKey.getState(editor.state)) editor.view.focus()
    focusReveal.revealPanelSelection()
    publish()
    return true
  }
  window.editorBridge.execute = (name, id, value) => {
    if (documentID === null || id !== documentID || !editor.isEditable) return false
    if (name === 'dismissKeyboard') {
      toolbarActive = false
      blurEditor()
      publish()
      return true
    }
    if (name === 'openFormatPanel') {
      setFormatPanelOpen(true)
      // Keep ProseMirror's selection while WebKit dismisses the keyboard.
      input.blur()
      focusReveal.revealPanelSelection()
      publish()
      return true
    }
    if (name === 'closeFormatPanel') {
      setFormatPanelOpen(false)
      // Run synchronously within the native call, as with initial editor focus.
      editor.view.focus()
      publish()
      return true
    }
    const chain = editor.chain()
    if (!formatPanelKey.getState(editor.state)) chain.focus()
    let result
    if (name === 'setBlockStyle') {
      if (value !== 0 && !headingLevels.includes(value)) return false
      result = setBlockStyle(chain, value).run()
    } else if (name === 'setCodeLanguage') {
      if (value !== null && canonicalLanguage(value) !== value) return false
      if (!selectedCodeBlock(editor.state.selection)) return false
      result = chain.updateAttributes('codeBlock', { language: value }).run()
    } else {
      if (!Object.hasOwn(commands, name)) return false
      result = commands[name](chain, editor).run()
    }
    if (result && formatPanelKey.getState(editor.state)) focusReveal.revealPanelSelection()
    publish()
    return result
  }
  editor.on('transaction', ({ transaction }) => {
    // Tiptap tags applied input rules for undo. Imports, paste rules, and
    // formatting commands do not carry that tag.
    const convertedShortcut = editor.state.plugins.some(plugin => plugin.spec.isInputRules && transaction.getMeta(plugin))
    updateKeyboard(convertedShortcut)
    if (!transaction.docChanged) {
      publish()
      return
    }
    if (documentID === null || transitioningDocumentID !== null || !editor.isEditable) return

    let action = transaction.getMeta('editorFeedback')
    if (!action && convertedShortcut) action = 'markdownShortcutConverted'
    if (action) window.webkit?.messageHandlers?.editorFeedback?.postMessage({ documentID, action })
  })
  editor.on('focus', () => {
    // Native menus can blur WebKit without ending the editing interaction.
    toolbarActive = true
    setFormatPanelOpen(false)
    publish()
  })
  editor.on('blur', () => publish())
  editor.on('destroy', cancelSnapshotTimers)
  root.addEventListener('click', event => {
    if (event.target.closest('a')) event.preventDefault()
  })
}

window.editorBridge = { configure: mountEditor, editor: null }
