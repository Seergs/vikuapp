import Image from '@tiptap/extension-image'

export const AttachmentImage = Image.extend({
  addAttributes() {
    return {
      ...this.parent?.(),
      'data-src': {
        default: null,
        parseHTML: element => element.getAttribute('data-src'),
        renderHTML: attributes => attributes['data-src'] ? { 'data-src': attributes['data-src'] } : {},
      },
    }
  },

  parseHTML() {
    return [...this.parent(), { tag: 'img[data-src]:not([src])' }]
  },

  addNodeView() {
    const preview = this.options.imagePreview
    if (!preview) return null

    return ({ node }) => {
      const source = [node.attrs['data-src'], node.attrs.src]
        .map(value => value?.trim())
        .find(value => value && value !== '#')
      const embedded = /^data:image\//i.test(source ?? '')
      const dom = document.createElement('div')
      dom.className = 'editor-image'
      dom.contentEditable = 'false'
      const image = document.createElement('img')
      image.alt = node.attrs.alt ?? ''
      for (const attribute of ['title', 'width', 'height']) {
        const value = node.attrs[attribute]
        if (value !== null) image.setAttribute(attribute, value)
      }

      const placeholder = document.createElement('div')
      placeholder.className = 'editor-image-placeholder'
      const width = Number(node.attrs.width)
      const height = Number(node.attrs.height)
      if (Number.isFinite(width) && width > 0 && Number.isFinite(height) && height > 0) {
        placeholder.style.inlineSize = `${width}px`
        placeholder.style.aspectRatio = `${width} / ${height}`
      }
      const status = document.createElement('span')
      status.setAttribute('role', 'status')
      const retry = document.createElement('button')
      retry.type = 'button'
      retry.textContent = preview.labels?.retry
      placeholder.append(status, retry)
      dom.append(image, placeholder)

      let destroyed = false

      function updatePreview(update) {
        if (preview.preserveScroll && dom.isConnected) {
          preview.preserveScroll(dom, update)
        } else {
          update()
        }
      }

      async function showPreview() {
        updatePreview(() => {
          image.hidden = true
          placeholder.hidden = false
          status.textContent = ''
          retry.hidden = true
        })
        try {
          const dataURL = embedded ? source : source && await preview.load(source)
          if (destroyed) return
          if (!dataURL) throw new Error('Image unavailable')
          image.src = dataURL
          await image.decode()
          if (destroyed) return
          updatePreview(() => {
            image.hidden = false
            placeholder.hidden = true
          })
        } catch {
          if (destroyed) return
          image.removeAttribute('src')
          updatePreview(() => {
            status.textContent = preview.labels?.unavailable
            retry.hidden = !source || embedded
          })
        }
      }

      retry.addEventListener('click', showPreview)
      void showPreview()
      return {
        dom,
        stopEvent: event => event.target === retry,
        destroy() { destroyed = true },
      }
    }
  },
})
