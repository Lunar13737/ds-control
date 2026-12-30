// Append the Xbox panel to the main bundle. Its WKWebView loads a local file URL,
// which needs a classic script rather than the other windows' dscontrol: modules.
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'

export default defineConfig({
  base: './', publicDir: false,
  plugins: [react(), tailwindcss(), {
    name: 'xbox-local-script', apply: 'build',
    transformIndexHtml: { order: 'post', handler: html => html
      .replace('<script type="module" crossorigin', '<script defer')
      .replace('rel="stylesheet" crossorigin', 'rel="stylesheet"') },
  }],
  build: {
    target: 'safari17', emptyOutDir: false, modulePreload: false,
    rollupOptions: { input: 'xbox.html', output: { format: 'iife', inlineDynamicImports: true } },
  },
})
