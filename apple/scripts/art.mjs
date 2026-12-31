import { cp, mkdir, readFile, readdir, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'

const [modules] = process.argv.slice(2)
if (modules === undefined) throw new Error('usage: node apple/scripts/art.mjs <path of a node_modules folder with katex and mermaid>')

const folder = join(import.meta.dirname, '../Memo/Resources/Art')
const katex = join(modules, 'katex')
const mermaid = join(modules, 'mermaid')
const PAGE = 'art.html'

for (const name of await readdir(folder).catch(() => [])) if (name !== PAGE) await rm(join(folder, name))
await mkdir(folder, { recursive: true })

/** Everything lies in one folder of the app, so the names of the fonts lose theirs, and only one kind of each stays. */
const css = (await readFile(join(katex, 'dist/katex.min.css'), 'utf8')).replaceAll(/src:url\(fonts\/([\w-]+\.woff2)\)[^;}]*/g, 'src:url($1) format("woff2")')
await writeFile(join(folder, 'katex.css'), css)
for (const [, name] of css.matchAll(/url\(([\w-]+\.woff2)\)/g)) await cp(join(katex, 'dist/fonts', name), join(folder, name))
await cp(join(katex, 'dist/katex.min.js'), join(folder, 'katex.min.js'))
await cp(join(mermaid, 'dist/mermaid.min.js'), join(folder, 'mermaid.min.js'))
await cp(join(katex, 'LICENSE'), join(folder, 'katex-license.txt'))
await cp(join(mermaid, 'LICENSE'), join(folder, 'mermaid-license.txt'))
