import { defineConfig, type Plugin } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import { createHash } from 'node:crypto'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'

const modelHash = '534f153ab1ff1e0c9c8213a75bc9167ec6b5336fea9e3536ca8e6f6e81605efc'
const modelURL = 'https://raw.githubusercontent.com/ParthJadhav/codex-controller/8935a0ded29de7fc7f0399447b0a7de7aa8a2eb8/src/renderer/public/models/DualSenseController.glb'

// The large upstream asset lives outside Git. Build and browser preview both
// verify the same bytes before exposing the model.
async function verifiedModel(): Promise<{ source: Buffer; downloaded: boolean }> {
  const directory = process.env.DS_CONTROL_MODEL_CACHE || join(homedir(), 'Library', 'Caches', 'ds-control', 'models')
  const file = join(directory, `${modelHash}.glb`)
  let source: Buffer
  let downloaded = false
  try {
    source = await readFile(file)
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error
    const response = await fetch(modelURL, { signal: AbortSignal.timeout(30_000), redirect: 'error' })
    if (!response.ok) throw new Error(`Model download failed: HTTP ${response.status}`)
    source = Buffer.from(await response.arrayBuffer())
    downloaded = true
  }
  if (createHash('sha256').update(source).digest('hex') !== modelHash) {
    throw new Error('Model SHA-256 mismatch; refusing to build. Remove the invalid external cache before retrying.')
  }
  if (downloaded) {
    await mkdir(directory, { recursive: true })
    await writeFile(file, source, { mode: 0o600 })
  }
  return { source, downloaded }
}

function offlineModel(): Plugin {
  return {
    name: 'verified-offline-model',
    apply: 'build',
    async buildStart() {
      const { source, downloaded } = await verifiedModel()
      this.emitFile({ type: 'asset', fileName: 'models/DualSenseController.glb', source })
      this.info(`Verified offline model SHA-256 ${modelHash} (${downloaded ? 'download' : 'external cache'})`)
    },
  }
}

function previewModel(): Plugin {
  return {
    name: 'verified-preview-model',
    apply: 'serve',
    configureServer(server) {
      let model: Buffer | undefined
      server.middlewares.use((request, response, next) => {
        if (request.method !== 'GET' || request.url?.split('?')[0] !== '/') return next()
        response.writeHead(302, { Location: '/preview.html' }).end()
      })
      // Pages in sub-folders (the showcase's 滤镜台) ask for the model next to themselves: serve it at any depth.
      server.middlewares.use(async (request, response, next) => {
        if (!request.url?.split('?')[0].endsWith('/models/DualSenseController.glb')) return next()
        try {
          model ??= (await verifiedModel()).source
          response.setHeader('Content-Type', 'model/gltf-binary')
          response.end(model)
        } catch (error) { next(error as Error) }
      })
    },
  }
}

export default defineConfig({ plugins: [react(), tailwindcss(), offlineModel(), previewModel()], base: './', build: { target: 'safari17', manifest: true, rollupOptions: { input: { index: 'index.html', wheel: 'wheel.html', memoEditor: 'memo-editor.html', aida: 'aida.html', guide: 'guide.html', keyboard: 'keyboard.html', microphone: 'microphone.html', pick: 'pick.html', pickPart: 'pick-part.html' } } } })
