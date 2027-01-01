import { cp, mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const [lucide] = process.argv.slice(2)
if (lucide === undefined) throw new Error('usage: node apple/scripts/icons.mjs <path of lucide-react>')

const root = join(import.meta.dirname, '../Memo')
const assets = join(root, 'Resources/Icons.xcassets')
const names = (await readFile(join(import.meta.dirname, 'icons.txt'), 'utf8')).split(/\s+/).filter(Boolean).toSorted()

const readNode = async (name) => {
    const text = await readFile(join(lucide, 'dist/esm/icons', `${name}.mjs`), 'utf8')
    const alias = text.match(/export \{ default \} from '\.\/([\w-]+)\.mjs'/)
    if (alias !== null) return readNode(alias[1])
    const { __iconData } = await import(pathToFileURL(join(lucide, 'dist/esm/icons', `${name}.mjs`)).href)
    return __iconData.node
}

/** `star-filled` is a star with its inside in color. */
const FILLED = '-filled'

const toSvg = (nodes, isFilled) => {
    const shapes = nodes.map(([tag, { key, ...attributes }]) => `<${tag} ${Object.entries(attributes).map(([name, value]) => `${name}="${value}"`).join(' ')}/>`)
    return `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="${isFilled ? '#000' : 'none'}" stroke="#000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${shapes.join('')}</svg>\n`
}

const toCase = (name) => {
    const text = name.replace(/-(\w)/g, (_, letter) => letter.toUpperCase())
    return ['repeat', 'import'].includes(text) ? `\`${text}\`` : text
}

const writeJson = (path, value) => writeFile(path, `${JSON.stringify(value, null, 2)}\n`)
const info = { author: 'xcode', version: 1 }

await rm(assets, { recursive: true, force: true })
await mkdir(assets, { recursive: true })
await writeJson(join(assets, 'Contents.json'), { info })
for (const name of names) {
    const folder = join(assets, `${name}.imageset`)
    await mkdir(folder)
    await writeFile(join(folder, `${name}.svg`), toSvg(await readNode(name.replace(FILLED, '')), name.endsWith(FILLED)))
    await writeJson(join(folder, 'Contents.json'), {
        images: [{ filename: `${name}.svg`, idiom: 'universal' }],
        info,
        properties: { 'preserves-vector-representation': true, 'template-rendering-intent': 'template' },
    })
}
const cases = names.map((name) => (toCase(name) === name ? `    case ${name}` : `    case ${toCase(name)} = "${name}"`))
await mkdir(join(root, 'Design'), { recursive: true })
await writeFile(join(root, 'Design/IconName.swift'), `/// The pictures of Lucide that the app has. \`apple/scripts/icons.mjs\` makes this file.\nnonisolated enum IconName: String, CaseIterable {\n${cases.join('\n')}\n}\n`)
await cp(join(lucide, 'LICENSE'), join(root, 'Resources/lucide-license.txt'))
