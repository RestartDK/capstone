// The Nix store is public. Keep Next's per-instance secrets in private runtime files.
const fs = require('node:fs')
const { randomBytes } = require('node:crypto')
const { tmpdir } = require('node:os')
const { join } = require('node:path')

const prerender = '.next/prerender-manifest.json'
const actions = '.next/server/server-reference-manifest'
const pages = JSON.parse(fs.readFileSync(prerender, 'utf8'))
const refs = JSON.parse(fs.readFileSync(`${actions}.json`, 'utf8'))

if (process.argv[2] === '--prepare') {
  delete pages.preview
  delete refs.encryptionKey
  fs.writeFileSync(prerender, JSON.stringify(pages))
  fs.writeFileSync(`${actions}.json`, JSON.stringify(refs))
  fs.unlinkSync(`${actions}.js`)
  process.exit(0)
}

// Standalone resolves .next relative to server.js. Link immutable siblings,
// copying only the entrypoint and the manifests that need fresh secrets.
const root = fs.mkdtempSync(join(tmpdir(), 'capstone-'))
process.on('exit', () => fs.rmSync(root, { recursive: true, force: true }))
const privateFiles = new Set(['server.js', prerender, `${actions}.json`, '.next', '.next/server'])
fs.mkdirSync(join(root, '.next/server'), { recursive: true })
for (const dir of ['.', '.next', '.next/server']) {
  for (const name of fs.readdirSync(dir)) {
    const path = join(dir, name)
    if (!privateFiles.has(path)) fs.symlinkSync(join(__dirname, path), join(root, path))
  }
}
fs.copyFileSync('server.js', join(root, 'server.js'))
pages.preview = {
  previewModeId: randomBytes(16).toString('hex'),
  previewModeSigningKey: randomBytes(32).toString('hex'),
  previewModeEncryptionKey: randomBytes(32).toString('hex'),
}
refs.encryptionKey = randomBytes(32).toString('base64')
fs.writeFileSync(join(root, prerender), JSON.stringify(pages))
const manifest = JSON.stringify(refs)
fs.writeFileSync(join(root, `${actions}.json`), manifest)
fs.writeFileSync(join(root, `${actions}.js`), `self.__RSC_SERVER_MANIFEST=${JSON.stringify(manifest)}`)
require(join(root, 'server.js'))
