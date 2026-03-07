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
})
