// A local, self-contained WKWebView entry. Classic script avoids file: module-origin restrictions.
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
    target: 'safari17', outDir: 'dist-xbox', modulePreload: false,
    rollupOptions: { input: 'xbox.html', output: { format: 'iife', inlineDynamicImports: true } },
  },
})
