import { Editor } from '@tiptap/core'
import { EditorState } from '@tiptap/pm/state'
import StarterKit from '@tiptap/starter-kit'
import { TaskList } from '@tiptap/extension-list'
import { Table, TableRow, TableHeader } from '@tiptap/extension-table'
import Superscript from '@tiptap/extension-superscript'
import Subscript from '@tiptap/extension-subscript'
import Highlight from '@tiptap/extension-highlight'
import { Color, TextStyle } from '@tiptap/extension-text-style'
import { AttachmentImage } from './attachment-image.js'
import { IdentifiedTaskItem, ReplyBlockquote, ColoredTableCell, ExistingUserMention, additionalLinkProtocols } from './compatibility.js'

// Understand existing formatting without adding controls, shortcuts, or new
// Markdown input/paste behavior to the intentionally small editing interface.
function compatibilityMark(extension) {
  return extension.extend({
    addKeyboardShortcuts: () => ({}),
    addInputRules: () => [],
    addPasteRules: () => [],
  })
}

export function createEditor(element, content, onUpdate = () => {}, imagePreview) {
  return new Editor({
    element,
    content,
    parseOptions: { preserveWhitespace: true },
    extensions: [
      StarterKit.configure({
        blockquote: false,
        link: { openOnClick: false, protocols: additionalLinkProtocols },
      }),
      ReplyBlockquote,
      TaskList,
      IdentifiedTaskItem.configure({
        nested: true,
        // The live NodeView needs the same selector as serialized checklist items.
        HTMLAttributes: { 'data-type': 'taskItem' },
      }),
      Table.configure({ resizable: false }), TableRow, ColoredTableCell, TableHeader,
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
  bold: editor => editor.chain().focus().toggleBold().run(),
  italic: editor => editor.chain().focus().toggleItalic().run(),
  underline: editor => editor.chain().focus().toggleUnderline().run(),
  bulletList: editor => editor.chain().focus().toggleBulletList().run(),
  orderedList: editor => editor.chain().focus().toggleOrderedList().run(),
  taskList: editor => editor.chain().focus().toggleTaskList().run(),
  codeBlock: editor => editor.chain().focus().toggleCodeBlock().run(),
  table: editor => editor.chain().focus().insertTable({ rows: 2, cols: 2, withHeaderRow: true }).run(),
  undo: editor => editor.chain().focus().undo().run(),
  redo: editor => editor.chain().focus().redo().run(),
}

function configurePlaceholder(input, placeholder = '') {
  input.dataset.placeholder = placeholder
  if (placeholder) input.setAttribute('aria-placeholder', placeholder)
  else input.removeAttribute('aria-placeholder')
}

export function mountEditor(configuration) {
  for (const [key, value] of Object.entries(configuration.theme)) {
    document.documentElement.style.setProperty(`--${key}`, value)
  }
  document.documentElement.lang = configuration.language
  const mounted = window.editorBridge.editor
  if (mounted) {
    configurePlaceholder(mounted.view.dom, configuration.placeholder)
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
  let lastState = ''
  let importing = false
  let insertingImage = false
  const editor = createEditor(root, '', () => {
    // Selection, focus and import events carry no serialized document.
    if (!importing && !insertingImage && documentID !== null) {
      updatePlaceholderVisibility()
      publish(editor.state.doc.eq(originalDocument) ? originalHTML : editor.getHTML())
    }
  }, {
    labels: configuration.imageLabels,
    load: source => window.webkit?.messageHandlers?.editorImage?.postMessage(source),
  })
  editor.setEditable(configuration.isEditable, false)
  const input = editor.view.dom
  input.setAttribute('aria-label', configuration.editorLabel)
  input.setAttribute('role', 'textbox')
  input.setAttribute('aria-multiline', 'true')
  configurePlaceholder(input, configuration.placeholder)

  function updatePlaceholderVisibility() {
    input.classList.toggle('is-empty', editor.isEmpty)
  }

  function publish(html) {
    if (documentID === null || importing || documentID === transitioningDocumentID) return
    const state = {
      documentID,
      focused: editor.isFocused,
      isEmpty: editor.isEmpty,
      active: Object.keys(commands).filter(name => editor.isActive(name)),
      blockStyle: editor.isActive('paragraph') ? 0
        : headingLevels.find(level => editor.isActive('heading', { level })) ?? null,
      canUndo: editor.can().undo(),
      canRedo: editor.can().redo(),
    }
    const serialized = JSON.stringify(state)
    if (html === undefined && serialized === lastState) return
    lastState = serialized
    window.webkit?.messageHandlers?.editorState?.postMessage(
      html === undefined ? state : { ...state, html },
    )
  }

  function blurEditor() {
    // Tiptap defers blur to the next animation frame, which can undo an autofocus
    // requested by the native bridge after the import is reported as ready.
    input.blur()
    window.getSelection()?.removeAllRanges()
  }

  window.editorBridge.editor = editor
  function importDocument(html, id) {
    importing = true
    documentID = null
    try {
      blurEditor()
      if (!editor.commands.setContent(html, { parseOptions: { preserveWhitespace: true } })) {
        throw new Error('Could not load editor document')
      }
      editor.view.updateState(EditorState.create({
        schema: editor.schema, doc: editor.state.doc, plugins: editor.state.plugins,
      }))
      updatePlaceholderVisibility()
      originalHTML = html
      originalDocument = editor.state.doc
      documentID = id
      root.hidden = false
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
    if (documentID !== id || !editor.isEditable || !editor.isEmpty) return
    // Focus synchronously inside WebKit's native JavaScript call to show the iOS keyboard.
    input.focus()
  }
  window.editorBridge.insertImage = (id, source) => {
    if (id !== documentID || transitioningDocumentID !== null || !source) return null
    const before = editor.state.doc
    // Keep selected text and use the selection retained while the native picker is open.
    insertingImage = true
    try {
      editor.commands.insertContentAt(editor.state.selection.to, {
        type: 'image',
        attrs: { src: '#', 'data-src': source },
      })
    } finally {
      insertingImage = false
    }
    if (editor.state.doc.eq(before)) return null
    updatePlaceholderVisibility()
    publish()
    // The native caller receives the edit before it enables Save again.
    return editor.getHTML()
  }
  window.editorBridge.execute = (name, id, blockStyle) => {
    if (documentID === null || id !== documentID || !editor.isEditable) return false
    if (name === 'dismissKeyboard') {
      blurEditor()
      publish()
      return true
    }
    if (name === 'setBlockStyle') {
      if (blockStyle !== 0 && !headingLevels.includes(blockStyle)) return false
      const chain = editor.chain().focus()
      const result = blockStyle === 0 ? chain.setParagraph().run() : chain.setHeading({ level: blockStyle }).run()
      publish()
      return result
    }
    if (!Object.hasOwn(commands, name)) return false
    const result = commands[name](editor)
    publish()
    return result
  }
  editor.on('transaction', ({ transaction }) => {
    if (!transaction.docChanged) publish()
  })
  editor.on('focus', () => publish())
  editor.on('blur', () => publish())
  root.addEventListener('click', event => {
    if (event.target.closest('a')) event.preventDefault()
  })
}

window.editorBridge = { configure: mountEditor, editor: null }
