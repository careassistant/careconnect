import path from 'path'
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import RailsPlugin from 'vite-plugin-rails'
import devtoolsJson from 'vite-plugin-devtools-json'

export default defineConfig({
  plugins: [
    RailsPlugin(),
    react(),
    tailwindcss(),
    devtoolsJson(),
  ],
  resolve: {
    alias: {
      '@': path.resolve(__dirname, 'app/frontend'),
    },
  },
  // transformers.js must NOT be pre-bundled by esbuild — doing so mangles
  // onnxruntime-web's wasm asset URLs and pipeline() fails at backend init
  // before any model/wasm fetch. Serve it as native ESM instead.
  optimizeDeps: {
    exclude: ['@huggingface/transformers'],
  },
})
