import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { JSDOM } from 'jsdom'

const assets = '../../Packages/VikuRichTextEditor/Sources/VikuRichTextEditor/Resources/Editor'
const dom = new JSDOM(readFileSync(`${assets}/index.html`, 'utf8'), { pretendToBeVisual: true })
for (const key of ['window', 'document', 'navigator', 'Node', 'HTMLElement', 'Element', 'MutationObserver', 'getComputedStyle']) {
  Object.defineProperty(globalThis, key, { configurable: true, value: dom.window[key] })
}
globalThis.requestAnimationFrame = dom.window.requestAnimationFrame.bind(dom.window)
globalThis.cancelAnimationFrame = dom.window.cancelAnimationFrame.bind(dom.window)
// JSDOM has no ClipboardEvent constructor. pasteHTML supplies the HTML directly;
// ProseMirror only needs an event object for its normal paste pipeline here.
globalThis.ClipboardEvent = dom.window.ClipboardEvent ?? dom.window.Event
const { createEditor, imageInsertion, mountEditor } = await import('./src/editor.js')
const { linkContext } = await import('./src/link.js')

function editorFor(content) {
  const element = document.createElement('div')
  document.body.append(element)
  return createEditor(element, content)
}
function parse(html) { return new dom.window.DOMParser().parseFromString(html, 'text/html') }

function checklistItems(editor) {
  return [...parse(editor.getHTML()).querySelectorAll('li[data-type="taskItem"]')]
}

test('a touch places the caret before requesting iOS focus without scrolling', () => {
  mountEditor({
    language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {}, refreshNativeKeyboard: true,
  })
  const bridge = window.editorBridge
  const editor = bridge.editor
  try {
    bridge.loadDocument('<p>Before</p><table><tr><td><p>Cell</p></td></tr></table>', 'touch-focus')
    const input = editor.view.dom
    const cell = input.querySelector('td p')
    const position = editor.view.posAtDOM(cell, 0) + 1
    const focusRequests = []
    editor.view.posAtCoords = () => ({ pos: position })
    const focus = input.focus.bind(input)
    input.focus = options => {
      focusRequests.push({ options, position: editor.state.selection.head })
      focus(options)
    }
    const tap = target => target.dispatchEvent(Object.assign(new window.Event('pointerup', { bubbles: true }), {
      pointerType: 'touch', isPrimary: true, clientX: 40, clientY: 200,
    }))

    const rowHandle = input.querySelector('.table-row-marker')
    // JSDOM does not reflect the contentEditable property to its attribute.
    rowHandle.setAttribute('contenteditable', 'false')
    tap(rowHandle)
    assert.deepEqual(focusRequests, [])
    tap(cell)
    assert.deepEqual(focusRequests, [{ options: { preventScroll: true }, position }])
    assert.equal(editor.state.selection.$head.parent.textContent, 'Cell')
    const selection = document.getSelection()
    assert.equal(selection.anchorNode, cell.firstChild)
    assert.equal(selection.anchorOffset, 1)
    assert.equal(editor.can().undo(), false)
  } finally {
    editor.destroy()
    bridge.editor = null
  }
})

test('a markdown shortcut that restarts a block refreshes the keyboard without publishing a blur', () => {
  mountEditor({
    language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {}, refreshNativeKeyboard: true,
  })
  const bridge = window.editorBridge
  const editor = bridge.editor
  try {
    // JSDOM has no layout.
    editor.view.coordsAtPos = () => ({ top: 0, bottom: 0, left: 0, right: 0 })
    const type = text => {
      const { from, to } = editor.state.selection
      const insert = () => editor.state.tr.insertText(text, from, to)
      const handled = editor.view.someProp('handleTextInput', handler =>
        handler(editor.view, from, to, text, insert),
      )
      if (!handled) editor.view.dispatch(insert())
    }
    const refreshes = (html, position, text) => {
      bridge.loadDocument(html, `keyboard-${html}`)
      editor.view.focus()
      editor.commands.setTextSelection(position)
      let transfers = 0
      let editorBlurs = 0
      const countTransfer = event => { if (event.target !== editor.view.dom) transfers++ }
      const countBlur = () => { editorBlurs++ }
      document.addEventListener('focusin', countTransfer)
      editor.on('blur', countBlur)
      for (const character of text) type(character)
      document.removeEventListener('focusin', countTransfer)
      editor.off('blur', countBlur)
      assert.equal(editorBlurs, 0)
      assert.ok(editor.view.hasFocus())
      return transfers
    }
    assert.equal(refreshes('<p></p>', 1, '# '), 1)
    assert.equal(editor.state.selection.$head.parent.type.name, 'heading')
    assert.equal(editor.state.selection.$head.parentOffset, 0)
    assert.equal(refreshes('<p></p>', 1, '- '), 1)
    assert.ok(editor.isActive('bulletList'))
    assert.equal(refreshes('<p></p>', 1, '``` '), 1, 'a code block refreshes only once')
    assert.ok(editor.isActive('codeBlock'))
    assert.equal(refreshes('<p>Some </p>', 6, '**bold**'), 0, 'inline shortcuts keep the caret inside the sentence')
    assert.ok(editor.getHTML().includes('<strong>bold</strong>'))
    assert.equal(refreshes('<p></p>', 1, 'plain'), 0)
  } finally {
    editor.destroy()
    bridge.editor = null
  }
})

test('code copy requests contain the current plain text and keep controls out of saved HTML', async () => {
  const requests = []
  window.webkit = { messageHandlers: { editorCopyCode: { postMessage: async request => {
    requests.push(request)
    return requests.length === 1
  } } } }
  mountEditor({
    language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {},
    codeLabels: { copy: 'Copy', copied: 'Copied', failed: 'Could not copy' },
  })
  const bridge = window.editorBridge
  const editor = bridge.editor
  try {
    const source = '<pre><code class="language-swift">  let a = 1\n  print(a)</code></pre>'
    bridge.loadDocument(source, 'code-copy')
    const button = editor.view.dom.querySelector('.code-block-toolbar button')
    const status = editor.view.dom.querySelector('.code-block-toolbar [role="status"]')
    const selection = editor.state.selection
    const original = editor.getHTML()
    button.click()
    await Promise.resolve()
    assert.deepEqual(requests, [{ documentID: 'code-copy', text: '  let a = 1\n  print(a)' }])
    assert.equal(status.textContent, 'Copied')
    assert.ok(editor.state.selection.eq(selection))
    assert.equal(editor.getHTML(), original)
    assert.equal(parse(original).querySelector('code').className, 'language-swift')

    editor.commands.insertContentAt(3, '// ')
    const edited = editor.getHTML()
    button.click()
    await Promise.resolve()
    assert.deepEqual(requests[1], { documentID: 'code-copy', text: '  // let a = 1\n  print(a)' })
    assert.equal(status.textContent, 'Could not copy')
    assert.equal(editor.getHTML(), edited)
  } finally {
    editor.destroy()
    bridge.editor = null
    delete window.webkit
  }
})

test('checklist text edits and toggles preserve IDs; split, undo and redo keep identities unique', () => {
  const editor = editorFor('<ul data-type="taskList"><li data-type="taskItem" data-task-id="original" data-checked="true"><p>Milk</p></li></ul>')
  editor.commands.insertContentAt(3, 'Buy ')
  editor.commands.setTextSelection(5)
  editor.commands.updateAttributes('taskItem', { checked: false })
  assert.equal(checklistItems(editor)[0].dataset.taskId, 'original')
  assert.equal(checklistItems(editor)[0].dataset.checked, 'false')
  // Isolate the split from preceding typing in the undo history.
  editor.commands.setContent(editor.getHTML())
  editor.commands.setTextSelection(7)
  assert.equal(editor.commands.splitListItem('taskItem'), true)
  const splitIds = checklistItems(editor).map(item => item.dataset.taskId)
  assert.equal(splitIds.length, 2)
  assert.equal(splitIds[0], 'original')
  assert.ok(splitIds[1])
  assert.notEqual(splitIds[1], splitIds[0])
  editor.commands.undo()
  assert.deepEqual(checklistItems(editor).map(item => item.dataset.taskId), ['original'])
  editor.commands.redo()
  assert.deepEqual(checklistItems(editor).map(item => item.dataset.taskId), splitIds)
  editor.destroy()
})

test('creating checklists and inserting duplicate or missing IDs yields distinct identities', () => {
  const editor = editorFor('<p>First</p><p>Second</p>')
  editor.commands.setTextSelection({ from: 1, to: 14 })
  editor.commands.toggleTaskList()
  const created = checklistItems(editor).map(item => item.dataset.taskId)
  assert.equal(created.length, 2)
  assert.ok(created.every(Boolean))
  assert.equal(new Set(created).size, 2)
  editor.commands.setContent('<ul data-type="taskList"><li data-type="taskItem" data-task-id="duplicate"><p>A</p></li><li data-type="taskItem" data-task-id="duplicate"><p>B</p></li><li data-type="taskItem"><p>C</p></li></ul>')
  editor.commands.insertContentAt(3, 'Edited ')
  const repaired = checklistItems(editor).map(item => item.dataset.taskId)
  assert.equal(repaired[0], 'duplicate')
  assert.ok(repaired.every(Boolean))
  assert.equal(new Set(repaired).size, 3)
  editor.destroy()
})

test('actual HTML paste before the original resets copied and nested IDs without changing originals', () => {
  const html = '<ul data-type="taskList"><li data-type="taskItem" data-task-id="parent" data-checked="true"><p>Parent</p><ul data-type="taskList"><li data-type="taskItem" data-task-id="child" data-checked="false"><p>Child</p></li></ul></li></ul>'
  const editor = editorFor(`<p>Paste here</p>${html}`)
  editor.commands.setTextSelection({ from: 1, to: 11 })
  assert.equal(editor.view.pasteHTML(html), true)
  const items = checklistItems(editor)
  const ids = items.map(item => item.dataset.taskId)
  assert.equal(ids.length, 4)
  assert.equal(new Set(ids).size, 4)
  assert.deepEqual(ids.slice(-2), ['parent', 'child'])
  assert.deepEqual(items.map(item => item.dataset.checked), ['true', 'false', 'true', 'false'])
  editor.commands.undo()
  assert.deepEqual(checklistItems(editor).map(item => item.dataset.taskId), ['parent', 'child'])
  editor.commands.redo()
  assert.deepEqual(checklistItems(editor).map(item => item.dataset.taskId), ids)
  editor.destroy()
})

test('reply metadata, colored cells, legacy mentions, protocols and whitespace survive repeated edits', () => {
  let html = readFileSync(new URL('./fixtures/vikunja-compatibility.html', import.meta.url), 'utf8')
  for (let pass = 0; pass < 3; pass++) {
    const editor = editorFor(html)
    editor.commands.insertContentAt(1, 'Edited ')
    html = editor.getHTML()
    const output = parse(html)
    assert.equal(output.querySelector('blockquote').dataset.commentId, '123')
    assert.equal(output.querySelector('td').dataset.backgroundColor, '#e03131')
    assert.equal(output.querySelector('td').style.backgroundColor, 'rgb(224, 49, 49)')
    assert.equal(output.querySelector('mention-user').dataset.id, 'alice')
    assert.equal(output.querySelector('mention-user').dataset.label, 'Alice')
    assert.equal(output.querySelector('mention-user').textContent, '@Alice')
    assert.ok(editor.getText().includes('@Alice'))
    assert.ok(output.body.textContent.includes('Two  spaces'))
    assert.deepEqual([...output.querySelectorAll('a')].map(link => link.getAttribute('href')), ['obsidian://vault/page', 'message://message-id'])
    editor.destroy()
  }
})

test('invalid reply IDs and injected cell styles are omitted; missing mention labels use the identity', () => {
  const editor = editorFor('<blockquote data-comment-id="-5"><p>Quote</p></blockquote>'
    + '<table><tbody><tr><td data-background-color="red; background-image:url(https://example.test)"><p>Cell</p></td></tr></tbody></table>'
    + '<p><mention-user data-id="alice"></mention-user><a href="javascript:alert(1)">Unsafe</a></p>')
  const output = parse(editor.getHTML())
  assert.equal(output.querySelector('blockquote').getAttribute('data-comment-id'), null)
  assert.equal(output.querySelector('td').getAttribute('data-background-color'), null)
  assert.equal(output.querySelector('td').style.backgroundImage, '')
  assert.equal(output.querySelector('mention-user').textContent, '@alice')
  assert.equal(output.querySelector('a'), null)
  editor.destroy()
})

test('formatting, links, nested checklists, tables, and attachment references survive an edit', () => {
  const editor = editorFor(`<h2>Heading</h2><p><strong>Bold</strong> <em>Italic</em> <u>Underline</u>
    <a href="https://vikunja.io/">Link</a></p>
    <ul data-type="taskList"><li data-type="taskItem" data-checked="true"><p>Parent</p>
    <ul data-type="taskList"><li data-type="taskItem" data-checked="false"><p>Child</p></li></ul></li></ul>
    <table><tbody><tr><th>Title</th><td>Cell</td></tr></tbody></table>
    <img src="#" data-src="https://example.test/api/v1/tasks/1/attachments/2" alt="Attachment">`)
  editor.commands.insertContentAt(1, 'Edited ')
  const output = parse(editor.getHTML())
  assert.equal(output.querySelector('h2').textContent, 'Edited Heading')
  for (const tag of ['strong', 'em', 'u', 'a', 'table', 'th', 'td']) assert.ok(output.querySelector(tag), tag)
  assert.equal(output.querySelector('a').getAttribute('href'), 'https://vikunja.io/')
  assert.deepEqual([...output.querySelectorAll('li[data-type="taskItem"]')].map(el => el.dataset.checked), ['true', 'false'])
  assert.equal(output.querySelector('img').dataset.src, 'https://example.test/api/v1/tasks/1/attachments/2')
  const again = editorFor(output.body.innerHTML)
  assert.equal(again.getText(), editor.getText())
  again.destroy()
  editor.destroy()
})

test('formatting and checkbox commands change exported HTML and undo restores it', () => {
  const editor = editorFor('<p>Hello</p>')
  editor.commands.setTextSelection({ from: 1, to: 6 })
  editor.commands.toggleBold()
  assert.equal(parse(editor.getHTML()).querySelector('strong').textContent, 'Hello')
  editor.commands.undo()
  assert.equal(parse(editor.getHTML()).querySelector('strong'), null)
  editor.commands.redo()
  assert.ok(parse(editor.getHTML()).querySelector('strong'))
  editor.commands.toggleTaskList()
  editor.commands.updateAttributes('taskItem', { checked: true })
  assert.equal(parse(editor.getHTML()).querySelector('li').dataset.checked, 'true')
  editor.destroy()
})

test('unrelated edits preserve superscript, subscript, highlight colors, and mixed text color across imports', () => {
  let html = `<h2>Change this heading</h2>
    <p>Math x<sup><strong>2</strong></sup> and H<sub>2</sub>O.</p>
    <p><mark>Plain highlight</mark> and
    <mark data-color="#00ff00" style="background-color:#00ff00">Colored highlight</mark>.</p>
    <p><span style="color:#e03131">Colored <em>emphasis</em></span> and plain text.</p>`
  for (let pass = 0; pass < 3; pass++) {
    const editor = editorFor(html)
    editor.commands.insertContentAt(1, 'Edited ')
    html = editor.getHTML()
    const output = parse(html)
    const superscript = output.querySelector('sup')
    assert.equal(superscript.textContent, '2')
    assert.ok(superscript.closest('strong') || superscript.querySelector('strong'))
    assert.equal(output.querySelector('sub').textContent, '2')
    assert.deepEqual([...output.querySelectorAll('mark')].map(el => el.textContent),
      ['Plain highlight', 'Colored highlight'])
    assert.equal(output.querySelector('mark[data-color]').style.backgroundColor, 'rgb(0, 255, 0)')
    const colored = [...output.querySelectorAll('span')].filter(el => el.style.color)
    assert.equal(colored.map(el => el.textContent).join(''), 'Colored emphasis')
    assert.ok(colored.every(el => el.style.color === 'rgb(224, 49, 49)'))
    const emphasis = output.querySelector('em')
    assert.equal(emphasis.textContent, 'emphasis')
    assert.ok(colored.some(el => el.contains(emphasis) || emphasis.contains(el)))
    assert.ok(output.querySelector('h2').textContent.startsWith('Edited '))
    editor.destroy()
  }
})

test('script tags are not exported and Unicode and literal markup stay text', () => {
  const editor = editorFor('<p>&lt;strong&gt; &amp; café 👩🏽‍💻</p><script>window.pocExecuted=true</script>')
  const output = parse(editor.getHTML())
  assert.equal(output.querySelector('script'), null)
  assert.equal(output.body.textContent, '<strong> & café 👩🏽‍💻')
  assert.equal(window.pocExecuted, undefined)
  editor.commands.setContent('')
  assert.equal(editor.getText(), '')
  editor.destroy()
})

test('the native bridge sends edits only and keeps selection, draft and undo scoped to the document', async () => {
  const messages = []
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  const configuration = { language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: { text: 'black' } }
  mountEditor({ ...configuration, placeholder: 'Add description...' })
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  const input = editor.view.dom
  assert.equal(bridge.execute('bold', 'first'), false)

  bridge.loadDocument('<p></p>', 'empty')
  assert.equal(input.getAttribute('aria-placeholder'), 'Add description...')
  assert.ok(input.classList.contains('is-empty'))
  assert.equal(messages.at(-1).isEmpty, true)
  assert.equal(messages.at(-1).editRevision, undefined)
  assert.equal(editor.getHTML(), '<p></p>')
  bridge.focusEmptyDocument('stale')
  assert.notEqual(document.activeElement, input)
  bridge.focusEmptyDocument('empty')
  await new Promise(requestAnimationFrame)
  assert.equal(document.activeElement, input)
  assert.equal(messages.at(-1).toolbarActive, true)
  input.blur()
  assert.equal(messages.at(-1).focused, false)
  assert.equal(messages.at(-1).toolbarActive, true, 'native menus can take focus temporarily')
  assert.equal(bridge.execute('dismissKeyboard', 'empty'), true)
  assert.equal(messages.at(-1).toolbarActive, false)
  editor.commands.insertContentAt(1, 'A description')
  assert.ok(!input.classList.contains('is-empty'))
  editor.commands.undo()
  assert.ok(input.classList.contains('is-empty'))
  editor.commands.toggleTaskList()
  assert.ok(!input.classList.contains('is-empty'), 'an empty checklist hides the placeholder')
  assert.equal(messages.at(-1).isEmpty, false)
  editor.commands.undo()
  assert.ok(input.classList.contains('is-empty'))
  for (const [html, label] of [
    ['<ul data-type="taskList"><li data-type="taskItem" data-checked="false"><p></p></li></ul>', 'checklist'],
    ['<ul><li><p></p></li></ul>', 'bullet list'],
    ['<h2></h2>', 'heading'],
    ['<blockquote><p></p></blockquote>', 'quote'],
  ]) {
    bridge.loadDocument(html, label)
    assert.ok(!input.classList.contains('is-empty'), `an empty ${label} hides the placeholder`)
    assert.equal(messages.at(-1).isEmpty, false)
  }
  bridge.loadDocument('<p></p>', 'empty')

  bridge.loadDocument('<img src="#" data-src="/api/v1/tasks/2/attachments/1">', 'image')
  assert.ok(!input.classList.contains('is-empty'))
  assert.equal(messages.at(-1).isEmpty, false)
  bridge.focusEmptyDocument('image')
  assert.notEqual(document.activeElement, input)

  const source = '<h2>Real task</h2><p><b>Original</b> two  spaces</p>'
  bridge.loadDocument(source, 'first')
  assert.ok(editor.getHTML().includes('two  spaces'))
  assert.equal(messages.at(-1).documentID, 'first')
  assert.equal(messages.at(-1).editRevision, undefined)
  assert.equal(messages.at(-1).canUndo, false)

  const getHTML = editor.getHTML.bind(editor)
  let serializations = 0
  editor.getHTML = () => { serializations++; return getHTML() }
  const messageStart = messages.length
  for (let position = 1; position <= 6; position++) editor.commands.setTextSelection(position)
  assert.equal(serializations, 0)
  assert.ok(messages.slice(messageStart).every(state => state.editRevision === undefined))

  editor.commands.setTextSelection({ from: 1, to: 5 })
  const selection = editor.state.selection.toJSON()
  for (const command of ['superscript', 'subscript', 'highlight', 'color', '__proto__']) {
    assert.equal(bridge.execute(command, 'first'), false)
  }
  assert.equal(bridge.execute('bold', 'first'), true)
  assert.deepEqual(editor.state.selection.toJSON(), selection)
  assert.ok(messages.at(-1).active.includes('bold'))
  assert.equal(messages.at(-1).canUndo, true)
  assert.equal(serializations, 0)
  assert.equal(messages.at(-1).editRevision, 1)

  mountEditor({ ...configuration, theme: { text: 'white' } })
  assert.equal(bridge.editor, editor)
  assert.ok(getHTML().includes('<strong>Real</strong>'))
  const eventCount = messages.length
  mountEditor({ ...configuration, isEditable: false })
  assert.equal(editor.view.dom.getAttribute('contenteditable'), 'false')
  assert.equal(bridge.execute('undo', 'first'), false)
  assert.equal(messages.slice(eventCount).some(state => state.editRevision !== undefined), false)
  mountEditor(configuration)
  assert.equal(bridge.execute('undo', 'first'), true)
  assert.equal(messages.at(-1).canRedo, true)
  assert.equal((await bridge.finalizeDocument('first')).html, source, 'undo restores the original HTML')
  mountEditor(configuration)
  bridge.loadDocument('<p>Another document</p>', 'second')
  assert.equal(bridge.execute('redo', 'first'), false)
  assert.equal(bridge.execute('undo', 'second'), false)
  assert.equal(editor.getText(), 'Another document')
  assert.equal(messages.at(-1).documentID, 'second')
  assert.equal(messages.at(-1).editRevision, undefined)

  let finishReveal
  const animations = []
  editor.view.dom.animate = keyframes => {
    animations.push({ keyframes, text: editor.getText() })
    const finished = new Promise(resolve => { finishReveal = resolve })
    return { finished, cancel() {} }
  }
  const replacement = bridge.loadDocument('<p>Saved description</p>', 'saved', true)
  assert.deepEqual(animations, [{
    keyframes: [{ opacity: 0.9 }, { opacity: 1 }],
    text: 'Saved description',
  }])
  assert.equal(editor.getText(), 'Saved description')
  editor.commands.setTextSelection(3)
  assert.equal(messages.at(-1).documentID, 'second')
  finishReveal()
  await replacement
  assert.equal(messages.at(-1).documentID, 'saved')
  assert.equal(messages.at(-1).editRevision, undefined)

  editor.destroy()
})

test('the bridge batches snapshots through a pause or a continuous edit deadline', async context => {
  context.mock.timers.enable({ apis: ['setTimeout'] })
  const { timers } = context.mock
  const states = []
  const snapshots = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: {
    editorState: { postMessage: state => states.push(state) },
    editorSnapshot: { postMessage: snapshot => snapshots.push(snapshot) },
  } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const editor = bridge.editor
  try {
    bridge.loadDocument('<p>Text</p>', 'draft')
    const getHTML = editor.getHTML.bind(editor)
    let serializations = 0
    editor.getHTML = () => { serializations++; return getHTML() }
    editor.commands.insertContentAt(1, 'a')
    timers.tick(100)
    editor.commands.insertContentAt(1, 'b')
    timers.tick(249)
    assert.equal(serializations, 0)
    assert.equal(snapshots.length, 0)
    assert.deepEqual(states.filter(state => state.editRevision).map(state => state.editRevision), [1, 2])
    assert.ok(states.every(state => state.html === undefined))
    timers.tick(1)
    assert.deepEqual(snapshots, [{ documentID: 'draft', revision: 2, html: '<p>baText</p>' }])

    for (let edit = 0; edit < 5; edit++) {
      editor.commands.insertContentAt(1, 'x')
      timers.tick(200)
    }
    assert.equal(snapshots.length, 2)
    assert.deepEqual(snapshots[1], { documentID: 'draft', revision: 7, html: '<p>xxxxxbaText</p>' })
    assert.equal(serializations, 2)
    timers.tick(250)
    assert.equal(snapshots.length, 2)

    editor.commands.insertContentAt(1, '!')
    const finalization = bridge.finalizeDocument('draft')
    timers.tick(16)
    assert.deepEqual(await finalization, { revision: 8, html: '<p>!xxxxxbaText</p>' })
    timers.tick(1000)
    assert.equal(snapshots.length, 2)
    assert.equal(serializations, 3)

    mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
    editor.commands.insertContentAt(1, '?')
    bridge.loadDocument('<p>Replacement</p>', 'replacement')
    timers.tick(1000)
    assert.equal(snapshots.length, 2)
    assert.equal(serializations, 3)
  } finally {
    editor.destroy()
    window.editorBridge.editor = null
    delete window.webkit
  }
})

test('block style commands apply H1–H6, preserve the selection, and restore paragraph formatting', async () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const editor = bridge.editor
  // jsdom has no layout to scroll when the editor restores focus.
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  const source = '<p><strong>Format me</strong></p><p>Keep this paragraph</p>'
  bridge.loadDocument(source, 'styles')
  editor.commands.setTextSelection({ from: 1, to: 7 })
  const selection = editor.state.selection.toJSON()
  assert.equal(messages.at(-1).blockStyle, 0)

  for (const level of [1, 2, 3, 4, 5, 6]) {
    assert.equal(bridge.execute('setBlockStyle', 'styles', level), true)
    assert.equal(messages.at(-1).blockStyle, level)
    assert.equal(editor.getHTML(), source.replace(
      '<p><strong>Format me</strong></p>', `<h${level}><strong>Format me</strong></h${level}>`,
    ))
    assert.deepEqual(editor.state.selection.toJSON(), selection)
  }
  await new Promise(requestAnimationFrame)
  assert.equal(document.activeElement, editor.view.dom)

  for (const level of [-1, 7, '2', null]) {
    assert.equal(bridge.execute('setBlockStyle', 'styles', level), false)
  }
  assert.equal(bridge.execute('setBlockStyle', 'other-document', 2), false)
  const editsBefore = messages.filter(state => state.editRevision !== undefined).length
  assert.equal(bridge.execute('setBlockStyle', 'styles', 6), true)
  assert.equal(editor.state.doc.firstChild.attrs.level, 6)
  assert.equal(messages.filter(state => state.editRevision !== undefined).length, editsBefore)

  const headingHTML = editor.getHTML()
  bridge.loadDocument(headingHTML, 'reopened')
  assert.equal(messages.at(-1).blockStyle, 6)
  assert.equal(messages.at(-1).editRevision, undefined)
  editor.commands.setTextSelection({ from: 1, to: 15 })
  assert.equal(messages.at(-1).blockStyle, null)
  editor.commands.setTextSelection(15)
  assert.equal(messages.at(-1).blockStyle, 0)
  editor.commands.setTextSelection(1)
  assert.equal(messages.at(-1).blockStyle, 6)

  assert.equal(bridge.execute('setBlockStyle', 'reopened', 0), true)
  assert.equal(messages.at(-1).blockStyle, 0)
  assert.equal(editor.getHTML(), source)
  assert.equal(bridge.execute('undo', 'reopened'), true)
  assert.equal(messages.at(-1).blockStyle, 6)
  assert.equal(editor.getHTML(), headingHTML)
  editor.destroy()
})

test('typing five or six hashes followed by a space creates the matching heading', () => {
  const editor = editorFor('<p></p>')
  for (const level of [5, 6]) {
    editor.commands.setContent(`<p>${'#'.repeat(level)}</p>`)
    const position = level + 1
    editor.commands.setTextSelection(position)
    const handled = editor.view.someProp('handleTextInput', handler =>
      handler(editor.view, position, position, ' ', () => editor.state.tr.insertText(' ')),
    )
    assert.equal(handled, true)
    editor.commands.insertContent('Heading')
    assert.equal(parse(editor.getHTML()).body.firstElementChild.outerHTML, `<h${level}>Heading</h${level}>`)
  }
  editor.destroy()
})

test('editor feedback follows applied checklist, Markdown, and table actions', () => {
  const feedback = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorFeedback: { postMessage: event => feedback.push(event) } } }
  const configuration = { language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} }
  mountEditor(configuration)
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  editor.view.coordsAtPos = () => ({ top: 0, bottom: 20 })
  try {
    bridge.loadDocument('<p>#</p><ul data-type="taskList"><li data-type="taskItem"><p>Milk</p></li></ul>', 'feedback')
    assert.deepEqual(feedback, [])

    editor.commands.setTextSelection(2)
    assert.equal(editor.view.someProp('handleTextInput', handler =>
      handler(editor.view, 2, 2, ' ', () => editor.state.tr.insertText(' ')),
    ), true)
    assert.equal(editor.state.doc.firstChild.type.name, 'heading')
    assert.equal(bridge.execute('setBlockStyle', 'feedback', 2), true)

    const checkbox = editor.view.dom.querySelector('input[type="checkbox"]')
    checkbox.click()
    assert.equal(checklistItems(editor)[0].dataset.checked, 'true')
    checkbox.click()
    assert.equal(checklistItems(editor)[0].dataset.checked, 'false')
    checkbox.dispatchEvent(new window.Event('change', { bubbles: true }))

    bridge.loadDocument('<table><tr><td><p>Cell</p></td></tr></table>', 'table-feedback')
    editor.commands.setTextSelection(textPosition(editor, 'Cell'))
    assert.equal(bridge.execute('addRowAfter', 'table-feedback', null), true)
    assert.equal(bridge.execute('addColumnAfter', 'table-feedback', null), true)
    assert.equal(bridge.execute('addColumnBefore', 'stale', null), false)
    assert.equal(bridge.execute('addColumnBefore', 'table-feedback', null), true)
    assert.equal(bridge.execute('deleteColumn', 'table-feedback', null), true)
    assert.equal(bridge.execute('deleteRow', 'table-feedback', null), true)
    assert.equal(bridge.execute('deleteTable', 'table-feedback', null), true)
    assert.equal(bridge.execute('deleteTable', 'table-feedback', null), false)
    assert.equal(bridge.execute('undo', 'table-feedback', null), true)

    assert.deepEqual(feedback, [
      { documentID: 'feedback', action: 'markdownShortcutConverted' },
      { documentID: 'feedback', action: 'checklistToggled' },
      { documentID: 'feedback', action: 'checklistToggled' },
      { documentID: 'table-feedback', action: 'tableAxisInserted' },
      { documentID: 'table-feedback', action: 'tableAxisInserted' },
      { documentID: 'table-feedback', action: 'tableAxisInserted' },
      { documentID: 'table-feedback', action: 'tableContentRemoved' },
      { documentID: 'table-feedback', action: 'tableContentRemoved' },
      { documentID: 'table-feedback', action: 'tableContentRemoved' },
    ])
  } finally {
    editor.destroy()
    bridge.editor = null
    delete window.webkit
  }
})

test('confirmed attachments insert into the current document and survive reopening without replacing selected text', async () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  const configuration = { language: 'en', editorLabel: 'Rich text editor', isEditable: false, theme: {} }
  mountEditor(configuration)
  const bridge = window.editorBridge
  const editor = bridge.editor
  const source = 'https://example.test/subpath/api/v1/tasks/1/attachments/2'
  // JSDOM has no layout to scroll. Outside an editing session the insertion scrolls into view.
  const scrolls = []
  editor.setOptions({ editorProps: { handleScrollToSelection: () => scrolls.push(true) } })

  bridge.loadDocument('<p>Keep this text</p><p>Last paragraph</p>', 'draft')
  editor.commands.setTextSelection({ from: 1, to: 15 })
  assert.equal(bridge.insertImage('stale', source), null)
  const { html, revision } = bridge.insertImage('draft', source)
  assert.equal(revision, 1)
  const content = parse(html).body.children
  assert.deepEqual([...content].map(el => el.tagName), ['P', 'IMG', 'P'])
  assert.equal(content[0].textContent, 'Keep this text')
  assert.equal(content[1].getAttribute('src'), '#')
  assert.equal(content[1].dataset.src, source)
  assert.equal(messages.at(-1).editRevision, undefined, 'native bridge receives the insertion HTML as its result')

  mountEditor({ ...configuration, isEditable: true })
  editor.commands.undo()
  assert.equal((await bridge.finalizeDocument('draft')).html, '<p>Keep this text</p><p>Last paragraph</p>')
  bridge.loadDocument(html, 'reopened')
  assert.equal(parse(editor.getHTML()).querySelector('img').dataset.src, source)
  bridge.loadDocument('', 'empty')
  const insertion = bridge.insertImage('empty', source)
  assert.deepEqual(await bridge.finalizeDocument('empty'), insertion)
  assert.equal(parse(insertion.html).querySelector('img').dataset.src, source)
  editor.destroy()
})

function textPosition(editor, needle, offset = needle.length) {
  let position = null
  editor.state.doc.descendants((node, nodePosition) => {
    if (position === null && node.isText && node.text.includes(needle)) {
      position = nodePosition + node.text.indexOf(needle) + offset
    }
  })
  return position
}

function insertImageAt(content, select) {
  const editor = editorFor(content)
  select(editor)
  editor.view.dispatch(imageInsertion(editor.state, 'SRC'))
  const { $head } = editor.state.selection
  const result = {
    html: editor.getHTML().replace(/<img[^>]*>/g, '<img>'),
    caretBlock: $head.parent.type.name,
    caretText: $head.parent.textContent,
    caretOffset: $head.parentOffset,
    afterImage: editor.state.doc.resolve($head.before()).nodeBefore?.type.name,
  }
  editor.destroy()
  return result
}

test('an image follows the caret and leaves the caret on the line right after it', () => {
  const middle = insertImageAt('<p>hello world</p>', editor => {
    editor.commands.setTextSelection(textPosition(editor, 'hello'))
  })
  assert.equal(middle.html, '<p>hello</p><img><p> world</p>')
  assert.deepEqual([middle.caretText, middle.caretOffset, middle.afterImage], [' world', 0, 'image'])

  const start = insertImageAt('<p>hello</p>', editor => {
    editor.commands.setTextSelection(textPosition(editor, 'hello', 0))
  })
  assert.equal(start.html, '<img><p>hello</p>')
  assert.deepEqual([start.caretText, start.caretOffset], ['hello', 0])

  const end = insertImageAt('<p>first</p><ul><li><p>item</p></li></ul>', editor => {
    editor.commands.setTextSelection(textPosition(editor, 'first'))
  })
  assert.equal(end.html, '<p>first</p><img><p></p><ul><li><p>item</p></li></ul><p></p>',
    'a new empty line follows the image when the next block is not text')
  assert.deepEqual([end.caretBlock, end.caretText, end.afterImage], ['paragraph', '', 'image'])

  const cell = insertImageAt('<table><tr><td><p>cell text</p></td></tr></table>', editor => {
    editor.commands.setTextSelection(textPosition(editor, 'cell'))
  })
  assert.match(cell.html, /<td[^>]*><p>cell<\/p><img><p> text<\/p><\/td>/, 'the image stays in the cell')
  assert.equal(cell.caretText, ' text')

  const selected = insertImageAt('<p>keep this text</p>', editor => {
    editor.commands.setTextSelection({ from: textPosition(editor, 'keep', 0), to: textPosition(editor, 'this') })
  })
  assert.equal(selected.html, '<p>keep this</p><img><p> text</p>', 'selected text is kept')

  const afterImage = insertImageAt('<p>a</p><img src="#" data-src="old"><p>b</p>', editor => {
    editor.state.doc.descendants((node, position) => {
      if (node.type.name === 'image') editor.commands.setNodeSelection(position)
    })
  })
  assert.equal(afterImage.html, '<p>a</p><img><img><p>b</p>')
  assert.equal(afterImage.caretText, 'b')
})

test('an image never splits a code block and the caret moves past the whole block', () => {
  for (const offset of [0, 4, 'line one\nline two'.length]) {
    const result = insertImageAt('<pre><code>line one\nline two</code></pre>', editor => {
      editor.commands.setTextSelection(textPosition(editor, 'line one', offset))
    })
    assert.equal(result.html, '<pre><code>line one\nline two</code></pre><img><p></p>')
    assert.deepEqual([result.caretBlock, result.afterImage], ['paragraph', 'image'])
  }
  const inCell = insertImageAt('<table><tr><td><pre><code>code</code></pre></td></tr></table>', editor => {
    editor.commands.setTextSelection(textPosition(editor, 'code', 2))
  })
  assert.match(inCell.html, /<td[^>]*><pre><code>code<\/code><\/pre><img><p><\/p><\/td>/,
    'a code block in a cell keeps the image in that cell')
})

test('resuming after a native picker restores the caret and keyboard only for an active editing session', () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  const configuration = { language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} }
  mountEditor(configuration)
  const bridge = window.editorBridge
  const editor = bridge.editor
  const input = editor.view.dom
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  editor.view.coordsAtPos = () => ({ top: 20, bottom: 40 })
  try {
    bridge.loadDocument('<p>hello world</p>', 'resume')
    assert.equal(bridge.resumeEditing('resume'), false, 'nothing resumes before the person starts editing')
    editor.view.focus()
    const caret = textPosition(editor, 'hello')
    editor.commands.setTextSelection(caret)

    // The sheet disables the editor while a picker or upload runs.
    mountEditor({ ...configuration, isEditable: false })
    assert.notEqual(document.activeElement, input)
    assert.equal(bridge.resumeEditing('resume'), false, 'a disabled editor stays unfocused')
    mountEditor(configuration)
    assert.equal(bridge.resumeEditing('stale'), false)
    assert.equal(bridge.resumeEditing('resume'), true)
    assert.equal(document.activeElement, input)
    assert.equal(editor.state.selection.head, caret, 'the caret returns where the person left it')
    assert.equal(messages.at(-1).focused, true)

    const { html } = bridge.insertImage('resume', 'SRC')
    assert.match(html, /<p>hello<\/p><img[^>]*><p> world<\/p>/)
    assert.equal(editor.state.selection.$head.parent.textContent, ' world')

    assert.equal(bridge.execute('openFormatPanel', 'resume'), true)
    assert.equal(bridge.resumeEditing('resume'), true)
    assert.notEqual(document.activeElement, input, 'the format panel keeps the keyboard hidden')
    assert.equal(messages.at(-1).formatPanelOpen, true)
    assert.equal(bridge.execute('closeFormatPanel', 'resume'), true)

    assert.equal(bridge.execute('dismissKeyboard', 'resume'), true)
    assert.equal(bridge.resumeEditing('resume'), false, 'a dismissed keyboard stays dismissed')
    assert.notEqual(document.activeElement, input)
  } finally {
    editor.destroy()
    bridge.editor = null
  }
})

test('finalizing waits for composition and captures the corrected DOM even before native receives the edit', async () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  const configuration = { language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} }
  mountEditor(configuration)
  const bridge = window.editorBridge
  const editor = bridge.editor
  try {
    bridge.loadDocument('<p>before</p>', 'composition')
    const input = editor.view.dom
    input.dispatchEvent(new window.CompositionEvent('compositionstart', { bubbles: true }))
    assert.equal(editor.view.composing, true)
    const snapshot = bridge.finalizeDocument('composition')
    // The keyboard can supply the last text and compositionend after blur.
    await new Promise(resolve => setTimeout(resolve, 10))
    assert.equal(editor.isEditable, true)
    input.querySelector('p').firstChild.nodeValue = '日本語'
    input.dispatchEvent(new window.CompositionEvent('compositionend', { bubbles: true, data: '日本語' }))
    const expected = { html: '<p>日本語</p>', revision: 1 }
    assert.deepEqual(await snapshot, expected)
    assert.equal(messages.findLast(message => message.editRevision).editRevision, expected.revision)
    assert.equal(editor.isEditable, false)
    mountEditor(configuration)
    assert.equal(editor.isEditable, true)
  } finally {
    editor.destroy()
    bridge.editor = null
    delete window.webkit
  }
})

test('a snapshot captures the latest formatting and keeps the original HTML on undo', async () => {
  window.editorBridge.editor = null
  delete window.webkit
  const configuration = { language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} }
  mountEditor(configuration)
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  try {
    const original = '<p class="original">First</p>'
    bridge.loadDocument(original, 'format')
    assert.equal(await bridge.finalizeDocument('stale'), null)
    assert.equal(bridge.execute('setBlockStyle', 'format', 2), true)
    assert.deepEqual(await bridge.finalizeDocument('format'), { html: '<h2>First</h2><p></p>', revision: 1 })
    mountEditor(configuration)
    // JSDOM does not lay out the caret that ProseMirror reveals after undo.
    editor.view.coordsAtPos = () => ({ top: 0, right: 0, bottom: 0, left: 0 })
    assert.equal(bridge.execute('undo', 'format'), true)
    assert.deepEqual(await bridge.finalizeDocument('format'), { html: original, revision: 2 })
  } finally {
    editor.destroy()
    bridge.editor = null
  }
})

test('the format panel keeps the selected text and applies styles without refocusing', async () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  editor.view.coordsAtPos = () => ({ top: 20, bottom: 40 })
  bridge.loadDocument('<p>Format only this</p>', 'format-panel')
  editor.view.focus()
  editor.commands.setTextSelection({ from: 1, to: 7 })
  assert.equal(messages.at(-1).hasTextSelection, true)
  assert.equal(bridge.execute('openFormatPanel', 'format-panel'), true)
  assert.equal(messages.at(-1).formatPanelOpen, true)
  assert.equal(messages.at(-1).focused, false)
  assert.equal(messages.at(-1).hasTextSelection, true)

  assert.equal(bridge.execute('strike', 'format-panel'), true)
  assert.equal(bridge.execute('setBlockStyle', 'format-panel', 1), true)
  await new Promise(requestAnimationFrame)
  assert.equal(messages.at(-1).focused, false)
  assert.equal(messages.at(-1).formatPanelOpen, true)
  const heading = parse(editor.getHTML()).querySelector('h1')
  assert.equal(heading.textContent, 'Format only this')
  assert.equal(heading.querySelector('s').textContent, 'Format')
  assert.equal(messages.findLast(state => state.editRevision !== undefined).editedCaretTop, 20)

  assert.equal(bridge.execute('closeFormatPanel', 'format-panel'), true)
  assert.equal(messages.at(-1).formatPanelOpen, false)
  assert.equal(messages.at(-1).focused, true)
  assert.equal(messages.at(-1).hasTextSelection, true)
  assert.equal(bridge.execute('openFormatPanel', 'format-panel'), true)
  bridge.loadDocument('<p>Next document</p>', 'next')
  assert.equal(messages.at(-1).formatPanelOpen, false)
  assert.equal(messages.at(-1).hasTextSelection, false)
  assert.equal(bridge.execute('closeFormatPanel', 'format-panel'), false)
  editor.destroy()
})

test('formatting availability follows the selection and excludes marks in code blocks', () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  editor.view.coordsAtPos = () => ({ top: 20, bottom: 40 })
  bridge.loadDocument('<pre><code>Code</code></pre><p>Text</p>', 'format-availability')
  const original = editor.getHTML()
  const select = selector => {
    const start = editor.view.posAtDOM(editor.view.dom.querySelector(selector), 0)
    editor.commands.setTextSelection({ from: start, to: start + 4 })
  }
  const state = () => messages.at(-1)
  const inlineMarks = ['bold', 'italic', 'strike', 'code']
  const execute = command => bridge.execute(command, 'format-availability')

  select('pre code')
  assert.equal(state().hasTextSelection, true)
  assert.ok(inlineMarks.every(mark => !state().availableCommands.includes(mark)))
  assert.equal(execute('openFormatPanel'), true)
  assert.ok([...inlineMarks, 'underline'].every(mark => !state().availableCommands.includes(mark)))
  assert.ok(state().availableCommands.includes('codeBlock'), 'the code block can still be toggled off')
  assert.equal(execute('bold'), false)
  assert.equal(editor.getHTML(), original)

  select('p')
  assert.ok([...inlineMarks, 'underline'].every(mark => state().availableCommands.includes(mark)))
  assert.ok(state().availableBlockStyles.includes(1))
  assert.equal(execute('bold'), true)
  assert.equal(parse(editor.getHTML()).querySelector('p strong').textContent, 'Text')
  editor.destroy()
})

function codeEditor(content, id) {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({
    language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {},
    codeLabels: { copy: 'Copy', copied: 'Copied', failed: 'Failed', languages: { swift: 'Swift', javascript: 'JavaScript' } },
  })
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  editor.view.coordsAtPos = () => ({ top: 20, bottom: 40 })
  bridge.loadDocument(content, id)
  const tokens = () => [...editor.view.dom.querySelectorAll('[class^="code-token-"]')]
    .map(element => [element.textContent, element.className.replace('code-token-', '')])
  // The end of the last code block's text.
  const codeEnd = () => {
    let end
    editor.state.doc.descendants((node, position) => {
      if (node.type.name === 'codeBlock') end = position + node.nodeSize - 1
    })
    return end
  }
  return { bridge, editor, tokens, codeEnd, state: () => messages.at(-1) }
}

test('code colors follow edits, undo and block changes without reaching the saved HTML', () => {
  const source = '<p>Intro</p><pre><code class="language-swift">let a = 1</code></pre><p></p>'
  const { bridge, editor, tokens, codeEnd } = codeEditor(source, 'code-colors')
  assert.deepEqual(tokens(), [['let', 'keyword'], ['1', 'number']])
  assert.equal(editor.getHTML(), source)

  // Edits elsewhere move the colors with their code.
  editor.commands.insertContentAt(1, 'An ')
  assert.deepEqual(tokens(), [['let', 'keyword'], ['1', 'number']])

  const end = codeEnd()
  editor.view.dispatch(editor.state.tr.insertText(' // one', end))
  assert.deepEqual(tokens(), [['let', 'keyword'], ['1', 'number'], ['// one', 'comment']])
  assert.doesNotMatch(editor.getHTML(), /code-token/)

  editor.commands.setTextSelection(end)
  assert.equal(bridge.execute('codeBlock', 'code-colors'), true)
  assert.deepEqual(tokens(), [])
  assert.equal(editor.commands.undo(), true)
  assert.equal(parse(editor.getHTML()).querySelectorAll('pre').length, 1)
  assert.equal(tokens()[0]?.[0], 'let')
  editor.destroy()
})

test('the code language can be read, changed, removed and undone', () => {
  const { bridge, editor, tokens, state } = codeEditor('<pre><code class="language-js">let a</code></pre><p>Text</p>', 'language')
  const label = () => editor.view.dom.querySelector('.code-block-language').textContent
  const stored = () => parse(editor.getHTML()).querySelector('code').className
  const setLanguage = value => bridge.execute('setCodeLanguage', 'language', value)

  editor.commands.setTextSelection(3)
  assert.deepEqual(state().codeBlock, { language: 'javascript' })
  assert.equal(label(), 'JavaScript')
  assert.equal(stored(), 'language-js', 'an alias is not rewritten just by opening the document')

  assert.equal(setLanguage('swift'), true)
  assert.equal(stored(), 'language-swift')
  assert.equal(label(), 'Swift')
  assert.deepEqual(state().codeBlock, { language: 'swift' })
  assert.equal(editor.state.selection.head, 3)

  assert.equal(setLanguage(null), true)
  assert.equal(stored(), '')
  assert.equal(label(), '')
  assert.deepEqual(state().codeBlock, { language: null })
  assert.deepEqual(tokens(), [])

  assert.equal(setLanguage('mermaid'), false)
  editor.commands.setTextSelection(10)
  assert.equal(state().codeBlock, null)
  assert.equal(setLanguage('swift'), false, 'only the block being edited can change')
  editor.destroy()
})

test('an unknown language is preserved, shown as written and left without colors', () => {
  const source = '<pre><code class="language-mermaid">graph TD</code></pre><p></p>'
  const { editor, tokens, state } = codeEditor(source, 'unknown-language')
  editor.commands.setTextSelection(2)
  assert.deepEqual(state().codeBlock, { language: 'mermaid' })
  assert.equal(editor.view.dom.querySelector('.code-block-language').textContent, 'mermaid')
  assert.deepEqual(tokens(), [])
  assert.equal(editor.getHTML(), source)
  editor.destroy()
})

test('long blocks and composed text get their colors on a pause', async () => {
  const pause = () => new Promise(resolve => setTimeout(resolve, 300))
  const { editor, tokens, codeEnd } = codeEditor(
    `<pre><code class="language-swift">${'let a = 1\n'.repeat(450)}</code></pre><pre><code class="language-swift">a</code></pre>`,
    'long-code',
  )
  const initial = tokens().length
  assert.equal(initial, 900)
  editor.view.dispatch(editor.state.tr.insertText('let b\n', 1))
  assert.equal(tokens().length, initial)
  await pause()
  assert.equal(tokens().length, initial + 1)

  editor.view.dispatch(editor.state.tr.insertText(' // b', codeEnd()).setMeta('composition', 1))
  assert.equal(tokens().length, initial + 1)
  await pause()
  assert.equal(tokens().length, initial + 2)

  // Past the shared limit a block stays plain.
  editor.view.dispatch(editor.state.tr.insertText('let a = 1\n'.repeat(60), 1))
  await pause()
  assert.deepEqual(tokens(), [['// b', 'comment']])
  editor.destroy()
})

test('table context distinguishes a caret from selected text and supports row and column edits', () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  bridge.loadDocument('<p>Before</p><table><tr><td><p>Cell</p></td></tr></table>', 'table')
  assert.equal(messages.at(-1).inTable, false)
  editor.commands.setTextSelection({ from: 12, to: 16 })
  assert.equal(messages.at(-1).hasTextSelection, true)
  assert.equal(messages.at(-1).inTable, true)
  editor.commands.setTextSelection(12)
  assert.equal(messages.at(-1).hasTextSelection, false)
  assert.equal(messages.at(-1).inTable, true)
  assert.ok(messages.at(-1).availableCommands.includes('addRowAfter'))
  assert.ok(messages.at(-1).availableCommands.includes('addColumnAfter'))
  assert.equal(bridge.execute('addRowAfter', 'table'), true)
  assert.equal(bridge.execute('addColumnAfter', 'table'), true)
  const rows = [...parse(editor.getHTML()).querySelectorAll('tr')]
  assert.deepEqual(rows.map(row => row.cells.length), [2, 2])
  assert.equal(rows[0].cells[0].textContent, 'Cell')
  assert.equal(bridge.execute('deleteTable', 'table'), true)
  assert.equal(messages.at(-1).inTable, false)
  assert.match(editor.getHTML(), /^<p>Before<\/p>/)
  editor.destroy()
})

test('the formatting bar moves the current row and column and the caret follows its cell', () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  const grid = () => [...parse(editor.getHTML()).querySelectorAll('tr')]
    .map(row => [...row.cells].map(cell => cell.textContent))
  const available = () => ['moveRowUp', 'moveRowDown', 'moveColumnLeft', 'moveColumnRight']
    .filter(name => messages.at(-1).availableCommands.includes(name))
  try {
    bridge.loadDocument('<table><tr><td><p>A</p></td><td><p>B</p></td></tr>'
      + '<tr><td><p>C</p></td><td><p>D</p></td></tr></table>', 'move')
    editor.commands.setTextSelection(textPosition(editor, 'A'))
    assert.deepEqual(available(), ['moveRowDown', 'moveColumnRight'])
    assert.equal(bridge.execute('moveRowUp', 'move'), false)

    assert.equal(bridge.execute('moveRowDown', 'move'), true)
    assert.deepEqual(grid(), [['C', 'D'], ['A', 'B']])
    assert.equal(editor.state.selection.$head.parent.textContent, 'A')
    assert.deepEqual(available(), ['moveRowUp', 'moveColumnRight'])

    assert.equal(bridge.execute('moveColumnRight', 'move'), true)
    assert.deepEqual(grid(), [['D', 'C'], ['B', 'A']])
    assert.equal(editor.state.selection.$head.parent.textContent, 'A')
    assert.deepEqual(available(), ['moveRowUp', 'moveColumnLeft'])

    assert.equal(bridge.execute('undo', 'move'), true)
    assert.deepEqual(grid(), [['C', 'D'], ['A', 'B']])
  } finally {
    editor.destroy()
    bridge.editor = null
    delete window.webkit
  }
})

test('first-row header toggle follows the current table and leaves other rows intact', () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  bridge.loadDocument('<p>Before</p><table><tr><th><p>One</p></th><td data-background-color="#e03131"><p>Two</p></td></tr>'
    + '<tr><th><p>Three</p></th><td><p>Four</p></td></tr></table>', 'headers')
  assert.equal(messages.at(-1).hasHeaderRow, false)
  assert.equal(bridge.execute('toggleHeaderRow', 'headers'), false)

  let position
  editor.state.doc.descendants((node, offset) => {
    if (node.isText && node.text === 'Four') position = offset
  })
  editor.commands.setTextSelection(position)
  assert.ok(messages.at(-1).availableCommands.includes('toggleHeaderRow'))
  const tags = () => [...parse(editor.getHTML()).querySelectorAll('tr')]
    .map(row => [...row.cells].map(cell => cell.tagName))
  assert.equal(bridge.execute('toggleHeaderRow', 'headers'), true)
  assert.equal(messages.at(-1).hasHeaderRow, true)
  assert.deepEqual(tags(), [['TH', 'TH'], ['TH', 'TD']])
  assert.equal(parse(editor.getHTML()).querySelector('tr').cells[1].dataset.backgroundColor, '#e03131')
  assert.equal(bridge.execute('toggleHeaderRow', 'headers'), true)
  assert.equal(messages.at(-1).hasHeaderRow, false)
  assert.deepEqual(tags(), [['TD', 'TD'], ['TH', 'TD']])
  assert.equal(parse(editor.getHTML()).querySelector('tr').cells[1].dataset.backgroundColor, '#e03131')
  assert.equal(editor.getText().replaceAll(/\s+/g, ' ').trim(), 'Before One Two Three Four')
  editor.destroy()
})

test('format panel indents checklist items and reports when indentation is available', () => {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const editor = bridge.editor
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  editor.view.coordsAtPos = () => ({ top: 20, bottom: 40 })
  bridge.loadDocument('<p>Paragraph</p><ul data-type="taskList">'
    + '<li data-type="taskItem" data-task-id="parent"><p>Parent</p></li>'
    + '<li data-type="taskItem" data-task-id="child"><p>Child</p></li></ul>', 'indentation')
  assert.equal(bridge.execute('openFormatPanel', 'indentation'), true)
  assert.ok(!messages.at(-1).availableCommands.includes('indent'))
  assert.ok(!messages.at(-1).availableCommands.includes('outdent'))

  let childPosition
  editor.state.doc.descendants((node, position) => {
    if (node.isText && node.text === 'Child') childPosition = position
  })
  editor.commands.setTextSelection(childPosition)
  assert.ok(messages.at(-1).availableCommands.includes('indent'))
  assert.equal(bridge.execute('indent', 'indentation'), true)
  let output = parse(editor.getHTML())
  assert.ok(output.querySelector('[data-task-id="parent"] [data-task-id="child"]'))
  assert.ok(messages.at(-1).availableCommands.includes('outdent'))
  assert.equal(bridge.execute('outdent', 'indentation'), true)
  output = parse(editor.getHTML())
  assert.ok(output.querySelector('[data-task-id="parent"] + [data-task-id="child"]'))
  assert.equal(messages.at(-1).focused, false)
  editor.destroy()
})

// Describes lists as nested arrays, so tests can compare structure without markup.
function outline(list) {
  return [list.matches('[data-type="taskList"]') ? 'task' : list.localName, ...[...list.children].map(item => {
    const content = item.querySelector(':scope > div') ?? item
    const nested = [...content.children].filter(child => child.matches('ul, ol')).map(outline)
    const text = content.querySelector(':scope > p').textContent
    return nested.length ? [text, ...nested] : text
  })]
}

function listSession(html, text) {
  const messages = []
  window.editorBridge.editor = null
  window.webkit = { messageHandlers: { editorState: { postMessage: state => messages.push(state) } } }
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const { editor } = bridge
  editor.setOptions({ editorProps: { handleScrollToSelection: () => true } })
  editor.view.coordsAtPos = () => ({ top: 20, bottom: 40 })
  bridge.loadDocument(html, 'lists')
  editor.state.doc.descendants((node, position) => {
    if (node.isText && node.text === text) editor.commands.setTextSelection(position + 1)
  })
  return {
    editor,
    state: () => messages.at(-1),
    run: name => bridge.execute(name, 'lists'),
    lists: () => [...parse(editor.getHTML()).body.children].filter(node => node.matches('ul, ol')).map(outline),
    caret: () => [editor.state.selection.$head.parent.textContent, editor.state.selection.$head.parentOffset],
  }
}

const task = (text, nested = '') => `<li data-type="taskItem"><p>${text}</p>${nested}</li>`
const item = (text, nested = '') => `<li><p>${text}</p>${nested}</li>`
const taskList = items => `<ul data-type="taskList">${items}</ul>`

test('the base toolbar reports list indentation only where it applies', () => {
  const first = listSession(`<ul>${item('One')}${item('Two')}</ul>`, 'One')
  assert.ok(!first.state().availableCommands.includes('indent'))
  first.editor.destroy()
  const second = listSession(`<ul>${item('One')}${item('Two')}</ul>`, 'Two')
  assert.equal(second.state().formatPanelOpen, false)
  assert.ok(second.state().availableCommands.includes('indent'))
  assert.equal(second.run('indent'), true)
  assert.deepEqual(second.lists(), [['ul', ['One', ['ul', 'Two']]]])
  assert.equal(second.run('outdent'), true)
  assert.deepEqual(second.lists(), [['ul', 'One', 'Two']])
  second.editor.destroy()
  const paragraph = listSession('<p>Text</p>', 'Text')
  assert.ok(!paragraph.state().availableCommands.some(name => ['indent', 'outdent'].includes(name)))
  paragraph.editor.destroy()
})

test('lists convert to checklists and back without losing nested items', () => {
  for (const tag of ['ul', 'ol']) {
    const html = `<${tag}>${item('A')}${item('B', `<ul>${item('B1')}${item('B2')}</ul>`)}${item('C')}</${tag}>`
    const session = listSession(html, 'B')
    const original = session.lists()
    assert.ok(session.state().availableCommands.includes('taskList'))
    assert.equal(session.run('taskList'), true)
    assert.deepEqual(session.lists(), [['task', 'A', ['B', ['ul', 'B1', 'B2']], 'C']])
    assert.deepEqual(session.caret(), ['B', 1])
    const ids = checklistItems(session.editor).map(node => node.dataset.taskId)
    assert.ok(ids.every(Boolean))
    assert.equal(new Set(ids).size, 3)

    const command = tag === 'ul' ? 'bulletList' : 'orderedList'
    assert.ok(session.state().availableCommands.includes(command))
    assert.equal(session.run(command), true)
    assert.deepEqual(session.lists(), original)
    session.editor.destroy()
  }
})

test('converting a nested list leaves its parent alone and can be undone', () => {
  const session = listSession(`<ul>${item('A', `<ul>${item('A1')}${item('A2')}</ul>`)}${item('B')}</ul>`, 'A2')
  session.run('taskList')
  assert.deepEqual(session.lists(), [['ul', ['A', ['task', 'A1', 'A2']], 'B']])
  session.run('undo')
  assert.deepEqual(session.lists(), [['ul', ['A', ['ul', 'A1', 'A2']], 'B']])
  session.editor.destroy()
})

test('a checklist started on an extra line of an item leaves the outer list alone', () => {
  const session = listSession('<ol><li><p>One</p></li><li><p>Two</p><p>Extra</p></li><li><p>Three</p></li></ol>', 'Extra')
  assert.ok(session.state().availableCommands.includes('taskList'))
  assert.equal(session.run('taskList'), true)
  assert.deepEqual(session.lists(), [['ol', 'One', ['Two', ['task', 'Extra']], 'Three']])
  assert.deepEqual(session.caret(), ['Extra', 1])
  session.editor.destroy()
})

test('a converted list joins neighbors of the same kind', () => {
  const session = listSession(`${taskList(task('A'))}<ul>${item('B')}</ul>${taskList(task('C'))}`, 'B')
  session.run('taskList')
  assert.deepEqual(session.lists(), [['task', 'A', 'B', 'C']])
  assert.deepEqual(session.caret(), ['B', 1])
  session.editor.destroy()
})

test('indentation acts on the closest item when list kinds are mixed', () => {
  const session = listSession(
    taskList(task('A') + task('B', `<ul>${item('B1')}${item('B2')}</ul>`)), 'B2')
  session.run('indent')
  assert.deepEqual(session.lists(), [['task', 'A', ['B', ['ul', ['B1', ['ul', 'B2']]]]]])
  session.editor.destroy()
})

test('outdenting from another kind of list keeps the item, its kind and the numbering', () => {
  const session = listSession(`<ol>${item('One')}${item('Two', taskList(task('X') + task('Y') + task('Z')))}${item('Three')}</ol>`, 'Y')
  assert.ok(session.state().availableCommands.includes('outdent'))
  assert.equal(session.run('outdent'), true)
  assert.deepEqual(session.lists(), [
    ['ol', 'One', ['Two', ['task', 'X']]], ['task', ['Y', ['task', 'Z']]], ['ol', 'Three'],
  ])
  assert.deepEqual(session.caret(), ['Y', 1])
  assert.equal(parse(session.editor.getHTML()).querySelectorAll('ol')[1].start, 3)
  session.editor.state.doc.check()
  session.editor.destroy()
})

test('the link form targets the captured selection and keeps formatting and undo history', async () => {
  window.editorBridge.editor = null
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const { editor } = bridge
  try {
    bridge.loadDocument('<p>See <strong>the docs</strong> here</p>', 'selection')
    const original = editor.getHTML()
    editor.commands.setTextSelection({ from: 5, to: 13 })
    assert.deepEqual(bridge.beginLink('selection'), { href: null, atCaret: false })
    editor.commands.setTextSelection(2)
    assert.equal(bridge.finishLink('selection', 'example.com/guide', ''), 'applied')
    const linkedText = parse(editor.getHTML()).querySelector('a')
    assert.equal(linkedText.getAttribute('href'), 'https://example.com/guide')
    assert.equal(linkedText.textContent, 'the docs')
    assert.equal(parse(editor.getHTML()).querySelector('strong').textContent, 'the docs')
    assert.equal(editor.commands.undo(), true)
    assert.equal(editor.getHTML(), original)
    assert.equal(editor.commands.redo(), true)
    const snapshot = await bridge.finalizeDocument('selection')
    bridge.loadDocument(snapshot.html, 'reopened-draft')
    const reopenedLink = parse(editor.getHTML()).querySelector('a')
    assert.equal(reopenedLink.href, linkedText.href)
    assert.equal(reopenedLink.textContent, 'the docs')
  } finally {
    editor.destroy()
    bridge.editor = null
  }
})

test('links at a caret use literal display text and support editing and removal', () => {
  window.editorBridge.editor = null
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const { editor } = bridge
  try {
    bridge.loadDocument('<p></p>', 'caret')
    assert.deepEqual(bridge.beginLink('caret'), { href: null, atCaret: true })
    for (const input of ['javascript:alert(1)', 'https:///example.test', 'invalid address', 'file:///tmp/a']) {
      assert.equal(bridge.finishLink('caret', input, 'docs'), 'invalidURL')
      assert.equal(editor.isEmpty, true)
    }
    assert.equal(bridge.finishLink('caret', 'https://example.test', '<Docs>'), 'applied')
    assert.equal(parse(editor.getHTML()).querySelector('a').textContent, '<Docs>')
    assert.equal(editor.state.selection.head, 7)

    editor.commands.setTextSelection(3)
    assert.deepEqual(bridge.beginLink('caret'), { href: 'https://example.test/', atCaret: false })
    assert.equal(bridge.finishLink('caret', 'http://localhost:8080', ''), 'applied')
    assert.equal(parse(editor.getHTML()).querySelector('a').getAttribute('href'), 'http://localhost:8080/')
    assert.deepEqual(bridge.beginLink('caret'), { href: 'http://localhost:8080/', atCaret: false })
    assert.equal(bridge.finishLink('caret', null, ''), 'applied')
    assert.equal(editor.getHTML(), '<p>&lt;Docs&gt;</p>')

    editor.commands.setTextSelection(7)
    assert.deepEqual(bridge.beginLink('caret'), { href: null, atCaret: true })
    assert.equal(bridge.finishLink('caret', 'https://example.test/guide', ''), 'applied')
    assert.equal(parse(editor.getHTML()).querySelector('a').textContent, 'https://example.test/guide')

    bridge.loadDocument('<p>See <strong><a href="https://example.test/tasks/1">https://example.test/tasks/1</a></strong> now</p>', 'address')
    editor.commands.setTextSelection(8)
    assert.equal(bridge.beginLink('address').href, 'https://example.test/tasks/1')
    assert.equal(bridge.finishLink('address', 'https://example.test/tasks/22', ''), 'applied')
    const moved = parse(editor.getHTML())
    assert.equal(moved.querySelector('strong a, a strong').textContent, 'https://example.test/tasks/22')
    assert.equal(moved.querySelector('a').getAttribute('href'), 'https://example.test/tasks/22')
    assert.equal(moved.querySelector('p').textContent, 'See https://example.test/tasks/22 now')
    editor.commands.undo()
    assert.equal(parse(editor.getHTML()).querySelector('a').textContent, 'https://example.test/tasks/1')
  } finally {
    editor.destroy()
    bridge.editor = null
  }
})

test('typing at the edge of a link adds plain text and typing inside extends it', () => {
  const link = '<a href="https://example.test">docs</a>'
  const other = '<a href="https://example.org">more</a>'
  for (const { name, html, at, text, linked, plain } of [
    { name: 'end', html: `<p>${link}</p>`, at: 5, text: ', then', linked: ['docs'], plain: 'docs, then' },
    { name: 'start of paragraph', html: `<p>${link}</p>`, at: 1, text: 'See ', linked: ['docs'], plain: 'See docs' },
    { name: 'after text', html: `<p>See ${link}</p>`, at: 5, text: 'the ', linked: ['docs'], plain: 'See the docs' },
    { name: 'inside', html: `<p>${link}</p>`, at: 3, text: 'XX', linked: ['doXXcs'], plain: 'doXXcs' },
    { name: 'between links', html: `<p>${link}${other}</p>`, at: 5, text: ' ', linked: ['docs', 'more'], plain: 'docs more' },
  ]) {
    const editor = editorFor(html)
    try {
      editor.commands.setTextSelection(at)
      for (const character of text) editor.view.dispatch(editor.state.tr.insertText(character))
      const output = parse(editor.getHTML())
      assert.deepEqual([...output.querySelectorAll('a')].map(a => a.textContent), linked, name)
      assert.equal(output.body.textContent, plain, name)
    } finally {
      editor.destroy()
    }
  }
})

test('text after a link keeps other formatting, and the link stays editable from its edges', () => {
  const editor = editorFor('<p><strong><a href="https://example.test">docs</a></strong></p>')
  try {
    for (const edge of [1, 5]) {
      editor.commands.setTextSelection(edge)
      assert.equal(linkContext(editor.state).mark?.attrs.href, 'https://example.test')
    }
    editor.view.dispatch(editor.state.tr.insertText('!'))
    const output = parse(editor.getHTML())
    assert.equal(output.querySelector('a').textContent, 'docs')
    assert.equal([...output.querySelectorAll('strong')].map(node => node.textContent).join(''), 'docs!')
  } finally {
    editor.destroy()
  }
})

test('a typed web address still becomes a link that ends at the space', () => {
  const editor = editorFor('<p></p>')
  try {
    for (const character of 'example.com then') editor.view.dispatch(editor.state.tr.insertText(character))
    const output = parse(editor.getHTML())
    assert.equal(output.querySelector('a').textContent, 'example.com')
    assert.equal(output.body.textContent, 'example.com then')
  } finally {
    editor.destroy()
  }
})

test('cancelling a link restores the selection and a stale request cannot change a document', () => {
  window.editorBridge.editor = null
  mountEditor({ language: 'en', editorLabel: 'Rich text editor', isEditable: true, theme: {} })
  const bridge = window.editorBridge
  const { editor } = bridge
  try {
    bridge.loadDocument('<p><a href="obsidian://notes/a">Notes</a> here</p><pre><code>Example</code></pre>', 'original')
    editor.commands.setTextSelection(3)
    assert.deepEqual(bridge.beginLink('original'), { href: 'obsidian://notes/a', atCaret: false })
    editor.commands.setTextSelection(8)
    bridge.resumeAfterLink('original')
    assert.equal(editor.state.selection.head, 3)
    assert.equal(editor.can().undo(), false)
    assert.equal(parse(editor.getHTML()).querySelector('a').getAttribute('href'), 'obsidian://notes/a')

    assert.notEqual(bridge.beginLink('original'), null)
    editor.commands.insertContentAt(9, '!')
    assert.equal(bridge.finishLink('original', null, ''), 'unavailable')
    assert.notEqual(bridge.beginLink('original'), null)
    bridge.loadDocument('<p>Different task</p>', 'replacement')
    assert.equal(bridge.finishLink('original', 'example.com', ''), 'unavailable')
    assert.equal(bridge.finishLink('replacement', 'example.com', ''), 'unavailable')
    assert.equal(editor.getHTML(), '<p>Different task</p>')

    bridge.loadDocument('<pre><code>Example</code></pre>', 'code')
    assert.equal(bridge.beginLink('code'), null)
  } finally {
    editor.destroy()
    bridge.editor = null
  }
})
