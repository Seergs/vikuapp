import { build } from 'esbuild'
import { existsSync, readFileSync, writeFileSync } from 'node:fs'

const destination = '../../Packages/VikuDesignSystem/Sources/VikuDesignSystem/Resources/CodeHighlighter'
const result = await build({
  entryPoints: ['src/highlighter.js'], bundle: true, minify: true, format: 'iife',
  legalComments: 'none', target: 'safari17', metafile: true,
  outfile: `${destination}/code-highlighter.js`,
})
const dependencies = [...new Set(Object.keys(result.metafile.inputs)
  .map(path => path.match(/node_modules\/(?:@[^/]+\/)?[^/]+/)?.[0]).filter(Boolean))].sort()
const notices = dependencies.map(path => {
  const pkg = JSON.parse(readFileSync(`${path}/package.json`, 'utf8'))
  const file = ['LICENSE', 'LICENSE.md', 'license'].find(name => existsSync(`${path}/${name}`))
  if (!file) throw new Error(`Missing license for ${pkg.name}`)
  return `${pkg.name} ${pkg.version} (${pkg.license})\n\n${readFileSync(`${path}/${file}`, 'utf8')}`
})
writeFileSync(`${destination}/CODE_HIGHLIGHTER_NOTICES.txt`, notices.join('\n\n---\n\n'))
