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
    // The listen host lives in config/vite.json ("host": "127.0.0.1"), not
    // here: vite-plugin-ruby's config hook overrides server.host, so setting
    // it in this file has no effect. IPv4 loopback matters — with the default
    // `localhost` Node picks ::1 and vite listens on IPv6 only, while
    // puma-dev dials 127.0.0.1 and every vite.test request 502s.
    // Vite's DNS-rebinding protection 403s any Host header other than
    // localhost/*.localhost/an IP by default — the client's HMR ping (which
    // hits this dev server directly, bypassing the Rails proxy) gets
    // rejected for a puma-dev *.test domain, and the reload-on-reconnect
    // logic then reloads the page in a loop once a ping does succeed.
    allowedHosts: ['lvh.test', 'vite.test'],
    // Two HMR transports (rack-proxy can't proxy websockets, so the socket
    // never goes through Rails):
    // - default: through puma-dev at wss://vite.test:443 (~/.puma-dev/vite ->
    //   3036), which terminates TLS with its trusted CA cert and proxies the
    //   websocket to the plain-http vite server. Requires VITE_RUBY_HTTPS to
    //   be off — puma-dev speaks plain http to its backends (502 otherwise).
    // - with VITE_RUBY_HTTPS=true: straight to vite's own TLS listener; the
    //   client adopts the page's hostname and vite-plugin-ruby injects
    //   clientPort 3036 (which it only does into object configs — never
    //   pass `true` here). Needs the basicSsl cert accepted once.
    hmr: useHmr
      ? (useHttps
          ? { protocol: 'wss' }
          : { host: 'vite.test', protocol: 'wss', clientPort: 443 })
      : false,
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
