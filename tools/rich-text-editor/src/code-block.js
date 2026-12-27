import CodeBlock from '@tiptap/extension-code-block'
import { codeHighlighting } from './code-highlighting.js'
import { canonicalLanguage } from './code-highlighter.js'

export const CopyableCodeBlock = CodeBlock.extend({
  addProseMirrorPlugins() {
    return [...(this.parent?.() ?? []), codeHighlighting(this.name)]
  },
  addNodeView() {
    const { codeControls, languageClassPrefix } = this.options
    if (!codeControls) return null

    return ({ node }) => {
      const dom = document.createElement('div')
      dom.className = 'code-block'

      const toolbar = document.createElement('div')
      toolbar.className = 'code-block-toolbar'
      toolbar.contentEditable = 'false'
      const language = document.createElement('span')
      language.className = 'code-block-language'
      const button = document.createElement('button')
      button.type = 'button'
      const icon = document.createElement('span')
      icon.className = 'code-copy-icon'
      icon.setAttribute('aria-hidden', 'true')
      button.append(icon, codeControls.labels.copy)
      const status = document.createElement('span')
      status.setAttribute('role', 'status')
      toolbar.append(language, status, button)

      const pre = document.createElement('pre')
      const contentDOM = document.createElement('code')
      pre.append(contentDOM)
      dom.append(toolbar, pre)

      function update(next) {
        if (next.type !== node.type) return false
        node = next
        contentDOM.className = node.attrs.language && languageClassPrefix
          ? languageClassPrefix + node.attrs.language : ''
        language.textContent = codeControls.labels.languages?.[canonicalLanguage(node.attrs.language)] ??
          node.attrs.language ?? ''
        return true
      }
      update(node)

      let timer
      let destroyed = false
      let copying = false
      button.addEventListener('pointerdown', event => event.preventDefault())
      button.addEventListener('click', async () => {
        if (copying) return
        copying = true
        let copied
        try {
          copied = await codeControls.copy(node.textContent)
        } catch {
          copied = false
        } finally {
          copying = false
        }
        if (destroyed) return
        status.textContent = copied ? codeControls.labels.copied : codeControls.labels.failed
        window.clearTimeout(timer)
        timer = window.setTimeout(() => { status.textContent = '' }, 2000)
      })

      return {
        dom, contentDOM, update,
        stopEvent: event => toolbar.contains(event.target),
        ignoreMutation: mutation => toolbar.contains(mutation.target) ||
          (mutation.type === 'attributes' && mutation.target === contentDOM && mutation.attributeName === 'class'),
        destroy() {
          destroyed = true
          window.clearTimeout(timer)
        },
      }
    }
  },
})
