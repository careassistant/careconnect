import path from 'path'
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import RailsPlugin from 'vite-plugin-rails'
import devtoolsJson from 'vite-plugin-devtools-json'
import basicSsl from '@vitejs/plugin-basic-ssl'

// Set by vite_ruby (config/vite.json "https", or `VITE_RUBY_HTTPS=true` env
// var) and re-exported into this process's env — see vite_ruby's
// Config#to_env. Opt into this when testing via a puma-dev *.test domain
// (needed for mic/getUserMedia, which requires a secure context): without
// it, a page loaded over https still fetches the Vite dev server/HMR
// socket over https on its own port, but that port has no TLS listener,
// producing ERR_SSL_PROTOCOL_ERROR.
const useHttps = process.env.VITE_RUBY_HTTPS === 'true'

// HMR is opt-in (VITE_HMR=true): with it off the client never opens the HMR
// websocket, so the waitForSuccessfulPing loop (and its
// ERR_SSL_PROTOCOL_ERROR spam when the page is served over puma-dev https
// without VITE_RUBY_HTTPS) never starts. The cost is no React Fast
// Refresh/live reload — refresh the page manually after edits.
const useHmr = process.env.VITE_HMR === 'true'

export default defineConfig({
  plugins: [
    RailsPlugin(),
    react(),
    tailwindcss(),
    devtoolsJson(),
    ...(useHttps ? [basicSsl()] : []),
  ],
  server: {
    // Vite's DNS-rebinding protection 403s any Host header other than
    // localhost/*.localhost/an IP by default — the client's HMR ping (which
    // hits this dev server directly, bypassing the Rails proxy) gets
    // rejected for a puma-dev *.test domain, and the reload-on-reconnect
    // logic then reloads the page in a loop once a ping does succeed.
    allowedHosts: ['lvh.test'],
    hmr: useHmr ? (useHttps ? { protocol: 'wss' } : true) : false,
  },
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
