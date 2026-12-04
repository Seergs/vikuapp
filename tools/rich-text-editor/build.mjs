import { build } from 'esbuild'
import { readFileSync, writeFileSync, existsSync } from 'node:fs'

const destination = '../../Packages/VikuRichTextEditor/Sources/VikuRichTextEditor/Resources/Editor'
const result = await build({
  entryPoints: ['src/editor.js'], bundle: true, minify: true,
  legalComments: 'eof', target: 'safari17', metafile: true,
  outfile: `${destination}/editor.js`,
})
const dependencies = [...new Set(Object.keys(result.metafile.inputs)
  .map(path => path.match(/node_modules\/(?:@[^/]+\/)?[^/]+/)?.[0]).filter(Boolean))].sort()
const notices = dependencies.map(path => {
  const pkg = JSON.parse(readFileSync(`${path}/package.json`, 'utf8'))
  const file = ['LICENSE', 'LICENSE.md', 'LICENSE-MIT', 'license'].find(name => existsSync(`${path}/${name}`))
  if (!file) throw new Error(`Missing license for ${pkg.name}`)
  return `${pkg.name} ${pkg.version} (${pkg.license})\n\n${readFileSync(`${path}/${file}`, 'utf8')}`
})
writeFileSync(`${destination}/THIRD_PARTY_NOTICES.txt`, notices.join('\n\n---\n\n'))
