import { build } from 'esbuild'
import { readFileSync, writeFileSync, existsSync } from 'node:fs'

async function bundle({ entry, output, notices, ...options }) {
  const result = await build({
    entryPoints: [entry], bundle: true, minify: true,
    legalComments: 'eof', target: 'safari17', metafile: true,
    outfile: output, ...options,
  })
  const dependencies = [...new Set(Object.keys(result.metafile.inputs)
    .map(path => path.match(/node_modules\/(?:@[^/]+\/)?[^/]+/)?.[0]).filter(Boolean))].sort()
  const licenses = dependencies.map(path => {
    const pkg = JSON.parse(readFileSync(`${path}/package.json`, 'utf8'))
    const file = ['LICENSE', 'LICENSE.md', 'LICENSE-MIT', 'license'].find(name => existsSync(`${path}/${name}`))
    if (!file) throw new Error(`Missing license for ${pkg.name}`)
    return `${pkg.name} ${pkg.version} (${pkg.license})\n\n${readFileSync(`${path}/${file}`, 'utf8')}`
  })
  writeFileSync(notices, licenses.join('\n\n---\n\n'))
}

const editor = '../../Packages/VikuRichTextEditor/Sources/VikuRichTextEditor/Resources/Editor'
await bundle({
  entry: 'src/editor.js', output: `${editor}/editor.js`, notices: `${editor}/THIRD_PARTY_NOTICES.txt`,
})

const highlighter = '../../Packages/VikuDesignSystem/Sources/VikuDesignSystem/Resources/CodeHighlighter'
await bundle({
  entry: 'src/code-highlighter-bundle.js', output: `${highlighter}/code-highlighter.js`,
  notices: `${highlighter}/CODE_HIGHLIGHTER_NOTICES.txt`, format: 'iife', legalComments: 'none',
})
